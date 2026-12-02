# usage: Blender -b --factory-startup --python Tools/convert_source.py -- Assets/Source/NAME.glb OUT.usdz
# Plain GLB -> USDZ format conversion. Geometry, UVs and textures untouched; only the scene's
# up axis is rewritten from Blender's Z-up to SceneKit's Y-up.
import bpy, sys
from mathutils import Matrix
src, dst = sys.argv[sys.argv.index('--') + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src)
to_y_up = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
for ob in [o for o in bpy.context.scene.objects if o.parent is None]:
    ob.matrix_world = to_y_up @ ob.matrix_world
bpy.ops.wm.usd_export(filepath=dst, export_materials=True, export_uvmaps=True, export_normals=True,
                      generate_preview_surface=True, convert_orientation=False)
