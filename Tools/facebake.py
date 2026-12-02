"""Blender batch script: textured Meshy GLB -> same geometry, per-face solid-color materials, rigged USDZ.

Keeps Meshy's low-poly topology (no voxel resampling) so detail from the concept survives.
Usage: Blender -b --factory-startup --python facebake.py -- in.glb out.usdz cfg.json report.json
Shares import/orient/normalize code and config keys (yaw, fit, palette, palette_display, recolor,
material_names, metallic, roughness, parts) with voxelize.py.
"""
import sys, os, json, math
import numpy as np

_here = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(_here, 'voxelize.py')).read()
_argv = sys.argv[sys.argv.index('--') + 1:]
GLB, OUT, CFG, REPORT = _argv
# voxelize.py expects 5 args; reuse its import + normalize stage only.
sys.argv = sys.argv[:sys.argv.index('--') + 1] + [GLB, OUT, CFG, '/dev/null', REPORT]
_head = _src.split('# ---------------------------------------------------------------- voxelize')[0]
import re
def _def(name):
    m = re.search(r'^def %s\(.*?(?=^\S)' % name, _src, re.S | re.M)
    return m.group(0)
exec(_head + '\n' + ''.join(_def(n) for n in ('sample', 'srgb_to_lin', 'oklab', 'hex_rgb')))

import bpy
from mathutils import Vector

# ---------------------------------------------------------------- per-face color
# Each source triangle gets one solid color. Triangles whose texture spans several palette
# colors are split (midpoint subdivision, up to 'subdiv' levels) so color edges stay tight.
W7 = np.array([(1 / 3, 1 / 3, 1 / 3), (.7, .15, .15), (.15, .7, .15), (.15, .15, .7),
               (.45, .45, .1), (.1, .45, .45), (.45, .1, .45)])


def tri_samples(ti, a, b, c):
    return np.array([sample(ti, Vector(a * w[0] + b * w[1] + c * w[2])) for w in W7])


if cfg.get('palette'):
    lab_p = oklab(np.array([hex_rgb(h) for h in cfg['palette']]))
    out_rgb = np.array([hex_rgb(h) for h in cfg.get('palette_display', cfg['palette'])])
else:  # k-means over triangle samples
    k = int(cfg.get('k', 6))
    allc = np.concatenate([tri_samples(ti, *(P[t] for t in T[ti])) for ti in range(len(T))])
    lab = oklab(allc)
    rng = np.random.default_rng(0)
    lab_p = lab[rng.choice(len(lab), k, replace=False)]
    for _ in range(30):
        lb = np.argmin(((lab[:, None] - lab_p[None]) ** 2).sum(-1), axis=1)
        lab_p = np.array([lab[lb == i].mean(0) if (lb == i).any() else lab_p[i] for i in range(k)])
    out_rgb = np.array([np.median(allc[lb == i], axis=0) if (lb == i).any() else [0, 0, 0] for i in range(k)])
    print('KMEANS', ['%02X%02X%02X' % tuple(int(round(x * 255)) for x in c) for c in out_rgb],
          [int((lb == i).sum()) for i in range(k)])


def classify(rgb):
    return np.argmin(((oklab(rgb)[:, None] - lab_p[None]) ** 2).sum(-1), axis=1)


MAXD = int(cfg.get('subdiv', 2))
# Colors that look alike (e.g. two blacks) do not justify a split.
_dl = oklab(np.array(out_rgb, dtype=np.float64))
GROUP = np.array([int(np.argmax(np.linalg.norm(_dl[:i + 1] - _dl[i], axis=1) < cfg.get('split_tol', 0.12)))
                  for i in range(len(_dl))])
newP, newT, labels = [], [], []


def emit(ti, a, b, c, depth):
    lb = classify(tri_samples(ti, a, b, c))
    vals, cnt = np.unique(lb, return_counts=True)
    gv, gc = np.unique(GROUP[lb], return_counts=True)
    if len(gv) == 1 or depth >= MAXD or gc.max() >= 6:
        base = len(newP); newP.extend([a, b, c]); newT.append((base, base + 1, base + 2))
        labels.append(int(vals[cnt.argmax()]))
        return
    ab, bc, ca = (a + b) / 2, (b + c) / 2, (c + a) / 2
    for q in ((a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca)):
        emit(ti, *q, depth + 1)


def clip_y(tri, y, ax=1):
    """Split a triangle along the plane (axis ax) = y; returns 1-3 triangles."""
    side = [p[ax] >= y for p in tri]
    if all(side) or not any(side):
        return [tri]
    lone = [i for i in range(3) if side.count(side[i]) == 1][0]
    a, b, c = tri[lone], tri[(lone + 1) % 3], tri[(lone + 2) % 3]
    ab = a + (b - a) * (y - a[ax]) / (b[ax] - a[ax])
    ac = a + (c - a) * (y - a[ax]) / (c[ax] - a[ax])
    return [(a, ab, ac), (ab, b, c), (ab, c, ac)]


H0 = P[np.unique(T), 1].max()
for ti in range(len(T)):
    pieces = [tuple(P[t].copy() for t in T[ti])]
    for f in cfg.get('y_cuts', []):  # straight color edges (stripes) at these fractions of height
        pieces = [q for tri in pieces for q in clip_y(tri, f * H0)]
    for ax_name, at in cfg.get('cuts', []):  # same, along x or z planes in model units
        pieces = [q for tri in pieces for q in clip_y(tri, at, 'xyz'.index(ax_name))]
    for tri in pieces:
        emit(ti, *tri, 0)
P = np.array(newP); T = np.array(newT); labels = np.array(labels)
keep = np.unique(T)
out_rgb = [tuple(c) for c in out_rgb]

C = P[T].mean(axis=1)  # triangle centroids
H = P[keep, 1].max()
for rc in cfg.get('recolor', []):
    m = (C[:, 1] >= rc.get('y_min', -1) * H) & (C[:, 1] <= rc.get('y_max', 9) * H)
    m &= (np.abs(C[:, 0]) >= rc.get('ax_min', 0)) & (np.abs(C[:, 0]) <= rc.get('ax_max', 99))
    m &= (C[:, 2] >= rc.get('z_min', -99)) & (C[:, 2] <= rc.get('z_max', 99))
    lum = np.array([np.mean(out_rgb[l]) for l in labels])
    m &= (lum >= rc.get('lum_min', -1)) & (lum <= rc.get('lum_max', 9))
    if 'from' in rc:  # only faces currently showing one of these colors
        src = {tuple(np.round(hex_rgb(h), 3)) for h in rc['from']}
        m &= np.array([tuple(np.round(np.array(out_rgb[l], dtype=np.float64), 3)) in src for l in labels])
    out_rgb.append(tuple(hex_rgb(rc['to'])))
    labels = np.where(m, len(out_rgb) - 1, labels)

if os.environ.get('FB_DEBUG'):  # where each color sits (fractions of height; x, z in units)
    for l in np.unique(labels):
        q = C[labels == l]
        print('COLOR %02X%02X%02X' % tuple(int(round(v * 255)) for v in out_rgb[l]), len(q),
              'y%%', np.round(np.percentile(q[:, 1] / H, [5, 25, 50, 75, 95]), 2),
              'x', np.round(np.percentile(q[:, 0], [5, 50, 95]), 2), 'z', np.round(np.percentile(q[:, 2], [5, 50, 95]), 2))

# merge identical output colors
hexes = ['%02X%02X%02X' % tuple(int(round(x * 255)) for x in out_rgb[l]) for l in labels]

# ---------------------------------------------------------------- parts
part_of = np.array(['body'] * len(T), dtype=object)
pivots = {'body': np.zeros(3)}
_parts = {q['type']: q for q in cfg.get('parts', [])}
w = cfg.get('wings', _parts.get('wings'))
if w:
    xm = w['x_min']
    m = (np.abs(C[:, 0]) >= xm) & (C[:, 1] >= w.get('y_min', -1) * H) & (C[:, 1] <= w.get('y_max', 9) * H)
    for side, sgn in (('leftWing', -1), ('rightWing', 1)):
        sm = m & (np.sign(C[:, 0]) == sgn)
        part_of[sm] = side
        root = sm & (np.abs(C[:, 0]) < xm + 0.15)
        py = w.get('pivot_y', C[root, 1].mean() / H if root.any() else .5) * H
        pz = C[root, 2].mean() if root.any() else 0
        pivots[side] = np.array([sgn * xm, py, pz])
lg = cfg.get('legs', _parts.get('legs'))
if lg:
    m = C[:, 1] <= lg['y_max'] * H
    zs = lg.get('z_split', 0.0)
    for nm, sel in (('leg_front_left', (C[:, 0] < 0) & (C[:, 2] < zs)), ('leg_front_right', (C[:, 0] >= 0) & (C[:, 2] < zs)),
                    ('leg_back_left', (C[:, 0] < 0) & (C[:, 2] >= zs)), ('leg_back_right', (C[:, 0] >= 0) & (C[:, 2] >= zs))):
        sm = m & sel & (part_of == 'body')
        if sm.any():
            part_of[sm] = nm
            pivots[nm] = np.array([C[sm, 0].mean(), lg['y_max'] * H, C[sm, 2].mean()])

wh = _parts.get('wheels')
if wh:  # boxes are authored before 'squash'; scale them into the final frame
    for n, bx in enumerate(wh['boxes']):
        lo = np.array(bx[:3]) * SQ; hi = np.array(bx[3:]) * SQ
        sm = np.all((C >= np.minimum(lo, hi)) & (C <= np.maximum(lo, hi)), axis=1) & (part_of == 'body')
        if wh.get('neutral_only', True):  # tyres/rims only: skip painted bodywork inside the box
            rgb = np.array([hex_rgb(h) for h in hexes])
            sm &= (rgb.max(1) - rgb.min(1)) < 0.15
        if sm.any():
            nm = 'wheel_%d' % n
            part_of[sm] = nm
            vs = P[np.unique(T[sm])]
            pivots[nm] = (vs.min(0) + vs.max(0)) / 2

# ---------------------------------------------------------------- open windows (drop faces of these colors)
if cfg.get('open_colors'):
    oc = set(cfg['open_colors']); ylo = cfg.get('open_y_min', 0) * H
    for i in range(len(T)):
        if hexes[i] in oc and C[i, 1] >= ylo:
            part_of[i] = None

# ---------------------------------------------------------------- build + export (game frame, Y up)
for ob in list(bpy.data.objects):
    bpy.data.objects.remove(ob, do_unlink=True)
for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.images):
    for x in list(coll):
        coll.remove(x)
mat_names = cfg.get('material_names', {})
mats = {}
for hx in sorted(set(hexes)):
    mat = bpy.data.materials.new(mat_names.get(hx, '%s_%s' % (NAME, hx)))
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get('Principled BSDF')
    lin = srgb_to_lin(hex_rgb(hx))
    bsdf.inputs['Base Color'].default_value = (lin[0], lin[1], lin[2], 1)
    bsdf.inputs['Roughness'].default_value = cfg.get('roughness', 0.85)
    bsdf.inputs['Metallic'].default_value = cfg.get('metallic', 0.0)
    mats[hx] = mat

tri_total = 0
for pname, pv in pivots.items():
    sel = np.nonzero(part_of == pname)[0]
    if not len(sel):
        continue
    vmap, vlist, faces, fm = {}, [], [], []
    order = sorted(set(hexes[i] for i in sel))
    for ti in sel:
        f = []
        for vi in T[ti]:
            p = P[vi] - pv
            key = tuple(np.round(p, 5))
            if key not in vmap:
                vmap[key] = len(vlist); vlist.append(tuple(float(x) for x in p))
            f.append(vmap[key])
        if len(set(f)) < 3:
            continue
        faces.append(f); fm.append(order.index(hexes[ti]))
    me = bpy.data.meshes.new(pname)
    me.from_pydata(vlist, [], faces)
    for hx in order:
        me.materials.append(mats[hx])
    for poly, mi in zip(me.polygons, fm):
        poly.material_index = mi; poly.use_smooth = False
    me.update()
    ob = bpy.data.objects.new(pname, me)
    ob.location = tuple(float(x) for x in pv)
    bpy.context.scene.collection.objects.link(ob)
    tri_total += len(faces)

bpy.ops.wm.usd_export(filepath=OUT, selected_objects_only=False, export_materials=True,
                      export_textures_mode='KEEP', export_uvmaps=False, export_normals=True,
                      generate_preview_surface=True, convert_orientation=False,
                      triangulate_meshes=True, quad_method='BEAUTY', export_lights=False,
                      export_cameras=False, export_animation=False, root_prim_path='/root',
                      author_blender_name=False, export_custom_properties=False,
                      convert_world_material=False, export_mesh_colors=False)
mn2, mx2 = P[keep].min(0), P[keep].max(0)
report = {'name': NAME, 'source_tris': src_tri_count, 'tris': tri_total,
          'size': [round(float(x), 3) for x in mx2 - mn2], 'palette': sorted(set(hexes)),
          'parts': {k: [round(float(x), 3) for x in v] for k, v in pivots.items()}}
json.dump(report, open(REPORT, 'w'), indent=1)
print('REPORT', json.dumps(report))
