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
keep = np.unique(T)
cols = []
for ti in range(len(T)):
    a, b, c = (P[t] for t in T[ti])
    samples = []
    for w in ((1 / 3, 1 / 3, 1 / 3), (.6, .2, .2), (.2, .6, .2), (.2, .2, .6)):
        loc = Vector(a * w[0] + b * w[1] + c * w[2])
        samples.append(sample(ti, loc))
    samples = np.array(samples)
    cols.append(np.median(samples, axis=0))
cols = np.array(cols)
lab = oklab(cols)

if cfg.get('palette'):
    pal = np.array([hex_rgb(h) for h in cfg['palette']])
    lab_p = oklab(pal)
    labels = np.argmin(((lab[:, None] - lab_p[None]) ** 2).sum(-1), axis=1)
    out_rgb = np.array([hex_rgb(h) for h in cfg.get('palette_display', cfg['palette'])])
else:  # k-means
    k = int(cfg.get('k', 6))
    rng = np.random.default_rng(0)
    cent = lab[rng.choice(len(lab), k, replace=False)]
    for _ in range(30):
        labels = np.argmin(((lab[:, None] - cent[None]) ** 2).sum(-1), axis=1)
        cent = np.array([lab[labels == i].mean(0) if (labels == i).any() else cent[i] for i in range(k)])
    out_rgb = np.array([np.median(cols[labels == i], axis=0) if (labels == i).any() else [0, 0, 0] for i in range(k)])
    print('KMEANS', ['%02X%02X%02X' % tuple(int(round(x * 255)) for x in c) for c in out_rgb],
          [int((labels == i).sum()) for i in range(k)])
out_rgb = [tuple(c) for c in out_rgb]

C = P[T].mean(axis=1)  # triangle centroids
H = P[keep, 1].max()
for rc in cfg.get('recolor', []):
    m = (C[:, 1] >= rc.get('y_min', -1) * H) & (C[:, 1] <= rc.get('y_max', 9) * H)
    m &= (np.abs(C[:, 0]) >= rc.get('ax_min', 0)) & (np.abs(C[:, 0]) <= rc.get('ax_max', 99))
    m &= (C[:, 2] >= rc.get('z_min', -99)) & (C[:, 2] <= rc.get('z_max', 99))
    lum = np.array([np.mean(out_rgb[l]) for l in labels])
    m &= (lum >= rc.get('lum_min', -1)) & (lum <= rc.get('lum_max', 9))
    out_rgb.append(tuple(hex_rgb(rc['to'])))
    labels = np.where(m, len(out_rgb) - 1, labels)

# merge identical output colors
hexes = ['%02X%02X%02X' % tuple(int(round(x * 255)) for x in out_rgb[l]) for l in labels]

# ---------------------------------------------------------------- parts
part_of = np.array(['body'] * len(T), dtype=object)
pivots = {'body': np.zeros(3)}
w = cfg.get('wings')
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
lg = cfg.get('legs')
if lg:
    m = C[:, 1] <= lg['y_max'] * H
    zs = lg.get('z_split', 0.0)
    for nm, sel in (('leg_front_left', (C[:, 0] < 0) & (C[:, 2] < zs)), ('leg_front_right', (C[:, 0] >= 0) & (C[:, 2] < zs)),
                    ('leg_back_left', (C[:, 0] < 0) & (C[:, 2] >= zs)), ('leg_back_right', (C[:, 0] >= 0) & (C[:, 2] >= zs))):
        sm = m & sel & (part_of == 'body')
        if sm.any():
            part_of[sm] = nm
            pivots[nm] = np.array([C[sm, 0].mean(), lg['y_max'] * H, C[sm, 2].mean()])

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
