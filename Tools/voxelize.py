"""Blender batch script: textured Meshy GLB -> voxelized, solid-color, part-rigged USDZ.

Usage: Blender -b --factory-startup --python voxelize.py -- in.glb out.usdz cfg.json preview.png report.json
All geometry math happens in the game frame (Y up, -Z forward, +X right).
"""
import bpy, sys, json, math
import numpy as np
from mathutils import Vector, geometry
from mathutils.bvhtree import BVHTree

argv = sys.argv[sys.argv.index('--') + 1:]
GLB, OUT, CFG, PREVIEW, REPORT = argv
cfg = json.load(open(CFG))
NAME = cfg['name']
V = float(cfg.get('voxel', 1 / 16))

# ---------------------------------------------------------------- import
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=GLB)

img_cache = {}


def mat_source(mat):
    """Return ('img', key) or ('col', rgb) for a material's base color."""
    if mat is None or not mat.use_nodes:
        return ('col', (0.8, 0.8, 0.8))
    for node in mat.node_tree.nodes:
        if node.type == 'BSDF_PRINCIPLED':
            sock = node.inputs['Base Color']
            if sock.is_linked:
                src = sock.links[0].from_node
                while src.type != 'TEX_IMAGE' and src.inputs and any(i.is_linked for i in src.inputs):
                    src = next(i for i in src.inputs if i.is_linked).links[0].from_node
                if src.type == 'TEX_IMAGE' and src.image:
                    key = src.image.name
                    if key not in img_cache:
                        im = src.image
                        w, h = im.size
                        px = np.empty(w * h * 4, dtype=np.float32)
                        im.pixels.foreach_get(px)
                        # Blender stores linear floats for sRGB images? pixels are in the image's
                        # colorspace (sRGB bytes -> 0..1 sRGB). Keep sRGB.
                        img_cache[key] = px.reshape(h, w, 4)
                    return ('img', key)
            c = sock.default_value
            return ('col', (c[0], c[1], c[2]))
    return ('col', (0.8, 0.8, 0.8))


verts, tris, tri_uv, tri_src = [], [], [], []
dg = bpy.context.evaluated_depsgraph_get()
for ob in [o for o in bpy.context.scene.objects if o.type == 'MESH']:
    me = ob.evaluated_get(dg).to_mesh()
    me.calc_loop_triangles()
    M = ob.matrix_world
    base = len(verts)
    for v in me.vertices:
        w = M @ v.co
        verts.append((w.x, w.z, -w.y))  # Blender Z-up -> game Y-up
    uvl = me.uv_layers.active.data if me.uv_layers.active else None
    srcs = [mat_source(s.material) for s in ob.material_slots] or [('col', (0.8, 0.8, 0.8))]
    for lt in me.loop_triangles:
        tris.append(tuple(base + i for i in lt.vertices))
        tri_uv.append([tuple(uvl[l].uv) for l in lt.loops] if uvl else [(0, 0)] * 3)
        tri_src.append(srcs[min(lt.material_index, len(srcs) - 1)])

P = np.array(verts, dtype=np.float64)
T = np.array(tris, dtype=np.int64)
src_tri_count = len(T)

# ---------------------------------------------------------------- orient / crop / normalize
yaw = math.radians(cfg.get('yaw', 0))
c, s = math.cos(yaw), math.sin(yaw)
P = np.stack([P[:, 0] * c + P[:, 2] * s, P[:, 1], -P[:, 0] * s + P[:, 2] * c], axis=1)
if 'roll' in cfg:  # rotate about Z (e.g. stand a coin up)
    r = math.radians(cfg['roll']); cr, sr = math.cos(r), math.sin(r)
    P = np.stack([P[:, 0] * cr - P[:, 1] * sr, P[:, 0] * sr + P[:, 1] * cr, P[:, 2]], axis=1)

if 'drop_below' in cfg:  # crop pedestals / stubs: fraction of height
    lo, hi = P[:, 1].min(), P[:, 1].max()
    cut = lo + cfg['drop_below'] * (hi - lo)
    keep = (P[T][:, :, 1] >= cut).any(axis=1)
    T = T[keep]
    tri_uv = [u for u, k in zip(tri_uv, keep) if k]
    tri_src = [u for u, k in zip(tri_src, keep) if k]
    used = np.unique(T)
    lo_y = P[used, 1].min()
    # clamp anything below the cut so the base becomes flat
    P[:, 1] = np.maximum(P[:, 1], cut)

used = np.unique(T)
mn, mx = P[used].min(axis=0), P[used].max(axis=0)
ext = mx - mn
fit = cfg.get('fit', {'axis': 'max', 'size': 0.9})
ax = fit['axis']
if ax == 'max':
    e = max(ext[0], ext[2])
else:
    e = ext['xyz'.index(ax)]
scale = fit['size'] / e
P = (P - np.array([(mn[0] + mx[0]) / 2, mn[1], (mn[2] + mx[2]) / 2])) * scale
SQ = np.array(cfg.get('squash', [1, 1, 1]), dtype=np.float64)
P = P * SQ
mn, mx = P[used].min(axis=0), P[used].max(axis=0)

bvh = BVHTree.FromPolygons([Vector(p) for p in P], [tuple(t) for t in T], all_triangles=True)

# ---------------------------------------------------------------- voxelize
x0 = math.floor(mn[0] / V) * V - V
z0 = math.floor(mn[2] / V) * V - V
y0 = 0.0
nx = int(math.ceil((mx[0] - x0) / V)) + 2
ny = int(math.ceil((mx[1] - y0) / V)) + 1
nz = int(math.ceil((mx[2] - z0) / V)) + 2
origin = np.array([x0, y0, z0])


def center(i, j, k):
    return Vector((x0 + (i + .5) * V, y0 + (j + .5) * V, z0 + (k + .5) * V))


dirs = [Vector(d) for d in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1))]
near_thr = V * float(cfg.get('shell', 0.5))
filled = np.zeros((nx, ny, nz), dtype=bool)
for i in range(nx):
    for j in range(ny):
        for k in range(nz):
            cpt = center(i, j, k)
            hit = bvh.find_nearest(cpt, near_thr)
            if hit[0] is not None:
                filled[i, j, k] = True
                continue
            votes = 0
            for d in dirs:
                loc, n, idx, dist = bvh.ray_cast(cpt, d)
                if loc is not None and n.dot(d) > 0:
                    votes += 1
            filled[i, j, k] = votes >= 5

# drop tiny floating islands (6-connectivity)
def components(mask):
    lab = -np.ones(mask.shape, dtype=np.int64)
    comps = []
    for idx in zip(*np.nonzero(mask)):
        if lab[idx] >= 0:
            continue
        cid = len(comps); stack = [idx]; lab[idx] = cid; members = []
        while stack:
            p = stack.pop(); members.append(p)
            for d in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)):
                q = (p[0] + d[0], p[1] + d[1], p[2] + d[2])
                if 0 <= q[0] < mask.shape[0] and 0 <= q[1] < mask.shape[1] and 0 <= q[2] < mask.shape[2] \
                        and mask[q] and lab[q] < 0:
                    lab[q] = cid; stack.append(q)
        comps.append(members)
    return comps


min_island = int(cfg.get('min_island', 3))
for comp in components(filled):
    if len(comp) < min_island:
        for p in comp:
            filled[p] = False

for b in cfg.get('carve', []):  # hollow regions, pre-squash coords
    b = [b[0] * SQ[0], b[1] * SQ[1], b[2] * SQ[2], b[3] * SQ[0], b[4] * SQ[1], b[5] * SQ[2]]
    for i in range(nx):
        for j in range(ny):
            for k in range(nz):
                c3 = center(i, j, k)
                if b[0] <= c3.x <= b[3] and b[1] <= c3.y <= b[4] and b[2] <= c3.z <= b[5]:
                    filled[i, j, k] = False
if cfg.get('fill_box'):
    filled[1:-1, :, 1:-1] = True
if cfg.get('solid_columns'):
    for i in range(nx):
        for k in range(nz):
            js = np.nonzero(filled[i, :, k])[0]
            if len(js):
                filled[i, :js.max() + 1, k] = True

pad = np.pad(filled, 1)
exposed = filled & ~(pad[2:, 1:-1, 1:-1] & pad[:-2, 1:-1, 1:-1] & pad[1:-1, 2:, 1:-1] &
                     pad[1:-1, :-2, 1:-1] & pad[1:-1, 1:-1, 2:] & pad[1:-1, 1:-1, :-2])

# ---------------------------------------------------------------- color sampling
def sample(tri_index, loc):
    src = tri_src[tri_index]
    if src[0] == 'col':
        return np.array(src[1][:3])
    a, b, cc = (Vector(P[t]) for t in T[tri_index])
    uv = tri_uv[tri_index]
    w = geometry.barycentric_transform(loc, a, b, cc,
                                       Vector((uv[0][0], uv[0][1], 0)), Vector((uv[1][0], uv[1][1], 0)),
                                       Vector((uv[2][0], uv[2][1], 0)))
    img = img_cache[src[1]]
    h, wdt = img.shape[:2]
    u = w.x % 1.0; v = w.y % 1.0
    return img[min(int(v * h), h - 1), min(int(u * wdt), wdt - 1), :3].astype(np.float64)


exp_idx = list(zip(*np.nonzero(exposed)))
colors = np.zeros((len(exp_idx), 3))
for n, (i, j, k) in enumerate(exp_idx):
    cpt = center(i, j, k)
    loc, nrm, ti, dist = bvh.find_nearest(cpt)
    # average a few samples around the nearest point to suppress texel noise
    acc = sample(ti, loc)
    cnt = 1
    for d in dirs:
        l2, _, t2, d2 = bvh.find_nearest(cpt + d * (V * 0.35))
        if l2 is not None:
            acc = acc + sample(t2, l2); cnt += 1
    colors[n] = acc / cnt


# ---------------------------------------------------------------- palette quantization (Oklab k-means)
def srgb_to_lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def oklab(rgb):
    l = srgb_to_lin(np.clip(rgb, 0, 1))
    M1 = np.array([[0.4122214708, 0.5363325363, 0.0514459929],
                   [0.2119034982, 0.6806995451, 0.1073969566],
                   [0.0883024619, 0.2817188376, 0.6299787005]])
    lms = np.cbrt(l @ M1.T)
    M2 = np.array([[0.2104542553, 0.7936177850, -0.0040720468],
                   [1.9779984951, -2.4285922050, 0.4505937099],
                   [0.0259040371, 0.7827717662, -0.8086757660]])
    return lms @ M2.T


def hex_rgb(h):
    h = int(h, 16) if isinstance(h, str) else h
    return np.array([(h >> 16) & 255, (h >> 8) & 255, h & 255]) / 255.0


lab = oklab(colors)
snap = cfg.get('palette')  # optional curated palette: every voxel snaps to its nearest entry
if snap:
    pal_rgb = np.array([hex_rgb(h) for h in snap])
    pal_lab = oklab(pal_rgb)
    labels = np.argmin(((lab[:, None, :] - pal_lab[None]) ** 2).sum(-1), axis=1)
    centers_rgb = pal_rgb
    if cfg.get('palette_display'):  # classify against measured colors, output concept colors
        centers_rgb = np.array([hex_rgb(h) for h in cfg['palette_display']])
else:
    K = int(cfg.get('k', 6))
    rng = np.random.default_rng(7)
    cent = [lab[rng.integers(len(lab))]]
    for _ in range(1, K):
        d2 = np.min(((lab[:, None, :] - np.array(cent)[None]) ** 2).sum(-1), axis=1)
        cent.append(lab[rng.choice(len(lab), p=d2 / d2.sum())])
    cent = np.array(cent)
    for _ in range(40):
        labels = np.argmin(((lab[:, None, :] - cent[None]) ** 2).sum(-1), axis=1)
        new = np.array([lab[labels == c].mean(0) if (labels == c).any() else cent[c] for c in range(K)])
        if np.allclose(new, cent):
            break
        cent = new
    centers_rgb = np.array([np.median(colors[labels == c], axis=0) if (labels == c).any() else [0, 0, 0]
                            for c in range(K)])
    sat = float(cfg.get('saturate', 1.15))
    lum = centers_rgb.mean(1, keepdims=True)
    centers_rgb = np.clip(lum + (centers_rgb - lum) * sat, 0, 1)

label_grid = -np.ones(filled.shape, dtype=np.int64)
for n, p in enumerate(exp_idx):
    label_grid[p] = labels[n]

# optional despeckle: a voxel takes the strict majority color of its exposed neighbours
for _ in range(int(cfg.get('smooth', 0))):
    new = label_grid.copy()
    for p in exp_idx:
        votes = {}
        for di in (-1, 0, 1):
            for dj in (-1, 0, 1):
                for dk in (-1, 0, 1):
                    q = (p[0] + di, p[1] + dj, p[2] + dk)
                    if all(0 <= q[a] < filled.shape[a] for a in range(3)) and label_grid[q] >= 0:
                        votes[label_grid[q]] = votes.get(label_grid[q], 0) + 1
        best = max(votes, key=votes.get)
        if best != label_grid[p] and votes[best] >= int(cfg.get('smooth_votes', 6)) and \
                votes.get(label_grid[p], 0) <= 2:
            new[p] = best
    label_grid = new

# interior voxels inherit any colour (never visible unless a part rotates): nearest exposed label
if (filled & (label_grid < 0)).any():
    for p in zip(*np.nonzero(filled & (label_grid < 0))):
        loc, nrm, ti, dist = bvh.find_nearest(center(*p))
        lab1 = oklab(sample(ti, loc)[None])
        if snap:
            label_grid[p] = int(np.argmin(((lab1 - pal_lab) ** 2).sum(-1)))
        else:
            label_grid[p] = int(np.argmin(((lab1 - cent) ** 2).sum(-1)))

if cfg.get('open_colors'):
    oc = [int(np.argmin(((oklab(hex_rgb(h)[None]) - (pal_lab if snap else cent)) ** 2).sum(-1))) for h in cfg['open_colors']]
    ylo = cfg.get('open_y_min', 0)
    for p in list(zip(*np.nonzero(filled))):
        if label_grid[p] in oc and center(*p).y >= ylo:
            filled[p] = False; label_grid[p] = -1
    pad = np.pad(filled, 1)
    exposed = filled & ~(pad[2:, 1:-1, 1:-1] & pad[:-2, 1:-1, 1:-1] & pad[1:-1, 2:, 1:-1] &
                         pad[1:-1, :-2, 1:-1] & pad[1:-1, 1:-1, 2:] & pad[1:-1, 1:-1, :-2])
    for p in zip(*np.nonzero(filled & (label_grid < 0))):
        loc, nrm, ti, dist = bvh.find_nearest(center(*p))
        lab1 = oklab(sample(ti, loc)[None])
        label_grid[p] = int(np.argmin(((lab1 - (pal_lab if snap else cent)) ** 2).sum(-1)))

# ---------------------------------------------------------------- region recolor rules
_ii, _jj, _kk = np.meshgrid(np.arange(filled.shape[0]), np.arange(filled.shape[1]), np.arange(filled.shape[2]), indexing='ij')
_h = (np.nonzero(filled.any(axis=(0, 2)))[0].max() + 1) * V
_CX = x0 + (_ii + .5) * V; _CY = y0 + (_jj + .5) * V; _CZ = z0 + (_kk + .5) * V
centers_rgb = np.array(centers_rgb, dtype=np.float64)
for rc in cfg.get('recolor', []):
    m = filled & (label_grid >= 0)
    m &= (_CY >= rc.get('y_min', -1) * _h) & (_CY <= rc.get('y_max', 9) * _h)
    m &= (np.abs(_CX) >= rc.get('ax_min', 0)) & (np.abs(_CX) <= rc.get('ax_max', 99))
    m &= (_CZ >= rc.get('z_min', -99)) & (_CZ <= rc.get('z_max', 99))
    lum = centers_rgb.mean(1)
    ok = (lum >= rc.get('lum_min', -1)) & (lum <= rc.get('lum_max', 9))
    m &= ok[np.maximum(label_grid, 0)]
    centers_rgb = np.vstack([centers_rgb, hex_rgb(rc['to'])[None]])
    label_grid[m] = len(centers_rgb) - 1

ms = cfg.get('masonry')
if ms:
    bw, bh = ms['block']
    stones = [hex_rgb(h) for h in ms['colors']]
    base_n = len(centers_rgb)
    centers_rgb = np.vstack([centers_rgb] + [c[None] for c in stones] + [hex_rgb(ms['mortar'])[None], hex_rgb(ms['top'])[None]])
    mortar_l, top_l = base_n + len(stones), base_n + len(stones) + 1
    topj = np.nonzero(filled.any(axis=(0, 2)))[0].max()
    for (i, j, k) in zip(*np.nonzero(filled)):
        if j == topj:
            label_grid[i, j, k] = top_l; continue
        row = j // bh
        u = i + k + (row % 2) * (bw // 2)
        if j % bh == 0 or u % bw == 0:
            label_grid[i, j, k] = mortar_l
        else:
            label_grid[i, j, k] = base_n + (hash((row, u // bw)) % len(stones))

# ---------------------------------------------------------------- parts / rig pivots
part = np.zeros(filled.shape, dtype=np.int64)  # 0 = body
part_names = ['body']
pivots = {'body': np.zeros(3)}
ii, jj, kk = np.meshgrid(np.arange(nx), np.arange(ny), np.arange(nz), indexing='ij')
CX = x0 + (ii + .5) * V; CY = y0 + (jj + .5) * V; CZ = z0 + (kk + .5) * V
height = (np.nonzero(filled.any(axis=(0, 2)))[0].max() + 1) * V
lum_grid = np.full(filled.shape, 9.0)
for p in exp_idx:
    lum_grid[p] = centers_rgb[label_grid[p]].mean()


def add_part(name, mask, pivot):
    pid = len(part_names)
    part_names.append(name)
    part[mask & filled & (part == 0)] = pid
    pivots[name] = np.array(pivot, dtype=np.float64)


for rule in cfg.get('parts', []):
    t = rule['type']
    if t == 'wings':
        xm = rule['x_min'] * 1.0
        ylo, yhi = rule.get('y_min', 0) * height, rule.get('y_max', 1) * height
        zlo, zhi = rule.get('z_min', -9), rule.get('z_max', 9)
        for side, nm in ((-1, 'leftWing'), (1, 'rightWing')):
            m = filled & (CX * side > xm) & (CY >= ylo) & (CY <= yhi) & (CZ >= zlo) & (CZ <= zhi)
            if rule.get('max_lum') is not None:
                m &= (lum_grid <= rule['max_lum']) | ~exposed
            if not m.any():
                continue
            py = rule.get('pivot_y', None)
            py = py * height if py is not None else CY[m].max() - V
            add_part(nm, m, (side * xm, py, CZ[m].mean()))
    elif t == 'legs':
        yt = rule['y_max'] * height
        m = filled & (CY < yt)
        zmid = rule.get('z_split', CZ[m].mean() if m.any() else 0)
        for nm, sx, sz in (('leg_front_left', -1, -1), ('leg_front_right', 1, -1),
                           ('leg_back_left', -1, 1), ('leg_back_right', 1, 1)):
            mm = m & (CX * sx > 0) & ((CZ - zmid) * sz > 0)
            if mm.any():
                add_part(nm, mm, (CX[mm].mean(), yt, CZ[mm].mean()))
    elif t == 'wheels':
        if 'boxes' in rule:
            for n, b in enumerate(rule['boxes']):
                b = [b[0] * SQ[0], b[1] * SQ[1], b[2] * SQ[2], b[3] * SQ[0], b[4] * SQ[1], b[5] * SQ[2]]
                m = filled & (CX >= b[0]) & (CX <= b[3]) & (CY >= b[1]) & (CY <= b[4]) & (CZ >= b[2]) & (CZ <= b[5])
                add_part('wheel_%d' % n, m, ((b[0] + b[3]) / 2, (b[1] + b[4]) / 2, (b[2] + b[5]) / 2))
            continue
        yt = rule['y_max'] * height
        cand = filled & exposed & (CY < yt) & (lum_grid <= rule.get('max_lum', 0.25))
        comps = [c for c in components(cand) if len(c) >= rule.get('min_voxels', 6)]
        for c in comps:
            a = np.array(c); lo, hi = a.min(0), a.max(0)
            print('WHEELCAND', len(c), [round(float(v), 3) for v in origin + lo * V], [round(float(v), 3) for v in origin + (hi + 1) * V])
        wheels = []
        for comp in comps:
            a = np.array(comp)
            lo, hi = a.min(0), a.max(0)
            wheels.append((lo, hi))
        wheels.sort(key=lambda w: (w[0][0], w[0][2]))
        for n, (lo, hi) in enumerate(wheels):
            box = np.zeros(filled.shape, dtype=bool)
            pad_xy = rule.get('hub_pad', 0)
            box[max(lo[0] - pad_xy, 0):hi[0] + 1 + pad_xy, max(lo[1], 0):hi[1] + 1,
                lo[2]:hi[2] + 1] = True
            ctr = origin + (np.array(lo) + np.array(hi) + 1) / 2 * V
            add_part('wheel_%d' % n, box, ctr)

# ---------------------------------------------------------------- greedy meshing per part
def greedy(mask2d):
    """mask2d: int array (-1 empty). returns list of (u0,w0,du,dw,label)."""
    m = mask2d.copy(); H, W = m.shape; out = []
    for u in range(H):
        w = 0
        while w < W:
            lbl = m[u, w]
            if lbl < 0:
                w += 1; continue
            dw = 1
            while w + dw < W and m[u, w + dw] == lbl:
                dw += 1
            du = 1
            while u + du < H and (m[u + du, w:w + dw] == lbl).all():
                du += 1
            m[u:u + du, w:w + dw] = -1
            out.append((u, w, du, dw, lbl))
            w += dw
    return out


meshes = {}
padded_part = np.pad(np.where(filled, part, -1), 1, constant_values=-1)
for pid, pname in enumerate(part_names):
    quads = []
    mine = filled & (part == pid)
    if not mine.any():
        continue
    for a in range(3):
        u_ax, w_ax = (a + 1) % 3, (a + 2) % 3
        for sgn in (1, -1):
            shift = [0, 0, 0]; shift[a] = sgn
            sl = tuple(slice(1 + shift[d], 1 + shift[d] + filled.shape[d]) for d in range(3))
            neighbour = padded_part[sl]
            face = mine & (neighbour != pid)
            lbls = np.where(face, label_grid, -1)
            for layer in range(filled.shape[a]):
                plane = np.take(lbls, layer, axis=a)
                # np.take drops axis a: remaining axes are in ascending order; map to (u,w)
                rem = [d for d in range(3) if d != a]
                if rem != [u_ax, w_ax]:
                    plane = plane.T
                if (plane < 0).all():
                    continue
                coord_a = origin[a] + (layer + (1 if sgn > 0 else 0)) * V
                for (u0, w0, du, dw, lbl) in greedy(plane):
                    cs = []
                    for (uu, ww) in ((u0, w0), (u0 + du, w0), (u0 + du, w0 + dw), (u0, w0 + dw)):
                        p = [0.0, 0.0, 0.0]
                        p[a] = coord_a
                        p[u_ax] = origin[u_ax] + uu * V
                        p[w_ax] = origin[w_ax] + ww * V
                        cs.append(p)
                    if sgn < 0:
                        cs.reverse()
                    quads.append((cs, int(lbl)))
    meshes[pname] = quads

# ---------------------------------------------------------------- build Blender scene
for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for m in list(bpy.data.meshes):
    bpy.data.meshes.remove(m)
for m in list(bpy.data.materials):
    bpy.data.materials.remove(m)
for im in list(bpy.data.images):
    bpy.data.images.remove(im)

used_labels = sorted({l for q in meshes.values() for _, l in q})
mat_names = cfg.get('material_names', {})
metal = cfg.get('metallic', 0.0)
rough = cfg.get('roughness', 0.85)
materials = {}
palette_report = []
for l in used_labels:
    rgb = centers_rgb[l]
    hx = '%02X%02X%02X' % tuple(int(round(c * 255)) for c in rgb)
    mat = bpy.data.materials.new(mat_names.get(hx, '%s_%s' % (NAME, hx)))
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get('Principled BSDF')
    lin = srgb_to_lin(rgb)
    bsdf.inputs['Base Color'].default_value = (lin[0], lin[1], lin[2], 1)
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Metallic'].default_value = metal
    mat.diffuse_color = (lin[0], lin[1], lin[2], 1)
    materials[l] = mat
    palette_report.append(hx)


def to_blender(p):
    return (p[0], -p[2], p[1])


objects = {}
tri_total = 0
for pname, quads in meshes.items():
    pv = pivots[pname]
    vmap, vlist, faces, fmat = {}, [], [], []
    for cs, l in quads:
        f = []
        for p in cs:
            q = tuple(round((p[d] - pv[d]) / V * 2) for d in range(3))
            if q not in vmap:
                vmap[q] = len(vlist)
                vlist.append(to_blender([p[d] - pv[d] for d in range(3)]))
            f.append(vmap[q])
        faces.append(f); fmat.append(used_labels.index(l))
    me = bpy.data.meshes.new(pname)
    me.from_pydata(vlist, [], faces)
    for l in used_labels:
        me.materials.append(materials[l])
    for poly, mi in zip(me.polygons, fmat):
        poly.material_index = mi
        poly.use_smooth = False
    me.update()
    ob = bpy.data.objects.new(pname, me)
    ob.location = to_blender(pv)
    bpy.context.scene.collection.objects.link(ob)
    objects[pname] = ob
    tri_total += 2 * len(faces)

# ---------------------------------------------------------------- preview render (rest + posed)
scene = bpy.context.scene
scene.render.engine = 'BLENDER_WORKBENCH'
scene.view_settings.view_transform = 'Standard'
scene.display.shading.light = 'STUDIO'
scene.display.shading.color_type = 'MATERIAL'
scene.display.shading.show_shadows = True
scene.render.resolution_x = 512
scene.render.resolution_y = 512
scene.render.film_transparent = False
world = bpy.data.worlds.new('w'); scene.world = world
world.color = (0.55, 0.72, 0.8)
size = float(max(mx[0] - mn[0], mx[1] - mn[1], mx[2] - mn[2]))
target = bpy.data.objects.new('target', None)
target.location = to_blender((0, (mx[1]) * 0.45, 0))
scene.collection.objects.link(target)
cam_d = bpy.data.cameras.new('cam'); cam_d.type = 'ORTHO'; cam_d.ortho_scale = size * 1.5
cam = bpy.data.objects.new('cam', cam_d)
off = np.array(cfg.get('view', (7.5, 11.5, 11.0)), dtype=np.float64)
off = off / np.linalg.norm(off) * 20
cam.location = to_blender(off + np.array([0, mx[1] * 0.45, 0]))
con = cam.constraints.new('TRACK_TO'); con.target = target
con.track_axis = 'TRACK_NEGATIVE_Z'; con.up_axis = 'UP_Y'
scene.collection.objects.link(cam); scene.camera = cam

shots = []
scene.render.filepath = PREVIEW.replace('.png', '_rest.png'); bpy.ops.render.render(write_still=True)
shots.append(scene.render.filepath)
for pname, ob in objects.items():
    if pname == 'leftWing':
        ob.rotation_euler = (0, 0.65, 0)  # game: z -0.65 (tip up/out) -> blender Y +0.65
    elif pname == 'rightWing':
        ob.rotation_euler = (0, -0.65, 0)
    elif pname.startswith('leg_front'):
        ob.rotation_euler = (0.5, 0, 0)
    elif pname.startswith('leg_back'):
        ob.rotation_euler = (-0.5, 0, 0)
    elif pname.startswith('wheel'):
        ob.rotation_euler = (0, 0.4, 0)
front = np.array(cfg.get('front_view', (-7.0, 6.0, -9.0)), dtype=np.float64)
front = front / np.linalg.norm(front) * 20
cam.location = to_blender(front + np.array([0, mx[1] * 0.45, 0]))
scene.render.filepath = PREVIEW.replace('.png', '_pose.png'); bpy.ops.render.render(write_still=True)
shots.append(scene.render.filepath)


# ---------------------------------------------------------------- export in game frame (Y up)
# Remap every part so its mesh data and pivot are authored directly in Y-up game space; no
# orientation conversion, so each part's local axes match the game's (wing flap = local Z).
from mathutils import Matrix
to_game = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))  # blender (x,y,z) -> (x,z,-y)
for ob in [o for o in bpy.data.objects if o.type != 'MESH']:
    bpy.data.objects.remove(ob, do_unlink=True)
for pname, ob in objects.items():
    ob.rotation_euler = (0, 0, 0)
    ob.data.transform(to_game)
    ob.location = tuple(float(x) for x in pivots[pname])
bpy.context.view_layer.update()
bpy.ops.object.select_all(action='DESELECT')
bpy.ops.wm.usd_export(filepath=OUT, selected_objects_only=False, export_materials=True,
                      export_textures_mode='KEEP', export_uvmaps=False, export_normals=True,
                      generate_preview_surface=True, convert_orientation=False,
                      triangulate_meshes=True, quad_method='BEAUTY', export_lights=False,
                      export_cameras=False, export_animation=False, root_prim_path='/root',
                      author_blender_name=False, export_custom_properties=False,
                      convert_world_material=False, export_mesh_colors=False)

report = {
    'name': NAME, 'source_tris': src_tri_count, 'tris': tri_total, 'voxel': V,
    'grid': [nx, ny, nz], 'size': [float(mx[0] - mn[0]), float(mx[1] - mn[1]), float(mx[2] - mn[2])],
    'palette': palette_report, 'parts': {k: [round(float(x), 4) for x in pivots[k]] for k in meshes},
    'shots': shots,
}
json.dump(report, open(REPORT, 'w'), indent=1)
print('REPORT', json.dumps(report))
