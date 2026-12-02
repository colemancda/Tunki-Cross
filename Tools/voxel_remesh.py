# usage: Blender -b --factory-startup --python Tools/voxel_remesh.py -- IN.glb OUT.usdz OCTREE_DEPTH
# Snaps a Meshy mesh onto a strict voxel grid with Blender's Remesh (Blocks) modifier, then copies
# the original UVs back with a Data Transfer modifier (Face Corner Data > UVs, Nearest Face
# Interpolated) so the Meshy texture still applies. Exports Y-up USDZ like convert_source.py.
import bpy, sys
from mathutils import Matrix

src, dst, depth = sys.argv[sys.argv.index('--') + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)

meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
bpy.ops.object.select_all(action='DESELECT')
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
if len(meshes) > 1:
    bpy.ops.object.join()
target = bpy.context.view_layer.objects.active

# Keep an untouched copy as the UV source.
original = target.copy()
original.data = target.data.copy()
bpy.context.scene.collection.objects.link(original)

remesh = target.modifiers.new('Voxels', 'REMESH')
remesh.mode = 'BLOCKS'
remesh.octree_depth = int(depth)
remesh.scale = 0.9
remesh.use_remove_disconnected = False  # keep thin parts such as legs, wings and beaks
bpy.ops.object.modifier_apply(modifier=remesh.name)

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
bpy.ops.object.modifier_apply(modifier=transfer.name)

bpy.data.objects.remove(original, do_unlink=True)
for poly in target.data.polygons:
    poly.use_smooth = False
    poly.material_index = 0

tris = sum(len(p.vertices) - 2 for p in target.data.polygons)
print('VOXEL_TRIS', tris)

to_y_up = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
for ob in [o for o in bpy.context.scene.objects if o.parent is None]:
    ob.matrix_world = to_y_up @ ob.matrix_world
bpy.ops.wm.usd_export(filepath=dst, export_materials=True, export_uvmaps=True, export_normals=True,
                      generate_preview_surface=True, convert_orientation=False, triangulate_meshes=True)
