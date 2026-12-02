# usage: Blender -b --factory-startup --python Tools/reduce_mesh.py -- IN.glb OUT.usdz MODE [ARG]
# Low-poly passes for Meshy meshes; the Meshy texture and UVs are kept.
#   collapse TRIS  Decimate (Collapse) down to about TRIS triangles.
#   planar DEG     Decimate (Planar): merge faces within DEG degrees of flat, never across UV seams.
#   voxel DEPTH    Remesh (Blocks) at octree DEPTH, copy UVs back from the original with Data
#                  Transfer (Face Corner Data > UVs, Nearest Face Interpolated), then a 1 degree
#                  planar pass to merge the flat voxel faces.
# Exports Y-up USDZ like convert_source.py and prints REDUCED_TRIS.
import bpy, sys, math
from mathutils import Matrix

args = sys.argv[sys.argv.index('--') + 1:]
src, dst, mode = args[:3]
arg = float(args[3]) if len(args) > 3 else None

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src, merge_vertices=True)
meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
bpy.ops.object.select_all(action='DESELECT')
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
if len(meshes) > 1:
    bpy.ops.object.join()
target = bpy.context.view_layer.objects.active


def tri_count(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def apply(mod):
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.modifier_apply(modifier=mod.name)


def planar(degrees):
    mod = target.modifiers.new('Planar', 'DECIMATE')
    mod.decimate_type = 'DISSOLVE'
    mod.angle_limit = math.radians(degrees)
    mod.delimit = {'UV', 'MATERIAL', 'SEAM'}
    apply(mod)


source_tris = tri_count(target)
if mode == 'collapse':
    mod = target.modifiers.new('Collapse', 'DECIMATE')
    mod.decimate_type = 'COLLAPSE'
    mod.ratio = min(1.0, arg / max(source_tris, 1))
    mod.use_collapse_triangulate = True
    apply(mod)
elif mode == 'planar':
    planar(arg)
elif mode == 'voxel':
    original = target.copy()
    original.data = target.data.copy()
    bpy.context.scene.collection.objects.link(original)
    remesh = target.modifiers.new('Voxels', 'REMESH')
    remesh.mode = 'BLOCKS'
    remesh.octree_depth = int(arg)
    remesh.scale = 0.9
    remesh.use_remove_disconnected = False
    apply(remesh)
    uv_name = original.data.uv_layers.active.name
    while target.data.uv_layers:
        target.data.uv_layers.remove(target.data.uv_layers[0])
    target.data.uv_layers.new(name=uv_name)
    transfer = target.modifiers.new('UVs', 'DATA_TRANSFER')
    transfer.object = original
    transfer.use_loop_data = True
    transfer.data_types_loops = {'UV'}
    transfer.loop_mapping = 'POLYINTERP_NEAREST'
    transfer.layers_uv_select_src = uv_name
    transfer.layers_uv_select_dst = 'NAME'
    apply(transfer)
    bpy.data.objects.remove(original, do_unlink=True)
    planar(1.0)
    for poly in target.data.polygons:
        poly.use_smooth = False
        poly.material_index = 0
else:
    raise SystemExit('unknown mode ' + mode)

print('REDUCED_TRIS', source_tris, '->', tri_count(target))
to_y_up = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
for ob in [o for o in bpy.context.scene.objects if o.parent is None]:
    ob.matrix_world = to_y_up @ ob.matrix_world
bpy.ops.wm.usd_export(filepath=dst, export_materials=True, export_uvmaps=True, export_normals=True,
                      generate_preview_surface=True, convert_orientation=False, triangulate_meshes=True)
