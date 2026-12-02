# usage: Blender -b --factory-startup --python Tools/import_voxai.py -- Assets/Source/NAME.glb OUT.usdz
# Converts a voxel Agent GLB (boxes in named groups, flat colors) into a game USDZ.
# Tools/Config/voxai.json says, per model:
#   parts  game node name -> group name (exact, else a unique case-insensitive substring).
#          Each part becomes one mesh whose origin is the group's pivot, so it can be turned
#          in the game (wings flap, legs walk, wheels spin).
#   drop   groups to leave out (substring match).
#   two_sided_open  true to draw open (unclosed) pieces from both sides, as the GLB does.
# Every other group is joined into a single "body" mesh. Faces are flat shaded and single sided.
# Coordinates stay those of the GLB (Y up, model facing +Z, resting on y = 0); prints REPORT lines.
import bpy, bmesh, sys, json, os
from mathutils import Matrix, Vector

src, dst = sys.argv[sys.argv.index('--') + 1:][:2]
name = os.path.splitext(os.path.basename(src))[0]
config_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'Config', 'voxai.json')
config = json.load(open(config_path)).get(name, {})

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=src, merge_vertices=True)
for o in bpy.context.scene.objects:
    if o.type == 'MESH' and o.data.users > 1:
        o.data = o.data.copy()  # the GLB reuses one box mesh for many parts

# Some details are flat quads (deck strips, moss, decals) that the GLB shows from both sides.
# Faces here are single sided, so each flat quad is turned to face away from the model's center.
all_meshes = [o for o in bpy.context.scene.objects if o.type == 'MESH']
corners = [o.matrix_world @ Vector(c) for o in all_meshes for c in o.bound_box]
center = sum(corners, Vector()) / len(corners)
flipped = 0
for o in all_meshes:
    world = [o.matrix_world @ v.co for v in o.data.vertices]
    if min(max(v[i] for v in world) - min(v[i] for v in world) for i in range(3)) > 1e-4:
        continue
    normal_matrix = o.matrix_world.inverted().transposed().to_3x3()
    bm = bmesh.new()
    bm.from_mesh(o.data)
    for face in bm.faces:
        if (normal_matrix @ face.normal).dot(o.matrix_world @ face.calc_center_median() - center) < 0:
            face.normal_flip()
            flipped += 1
    bm.to_mesh(o.data)
    bm.free()
# Open shells (reed bundles and bands wrapped round a hull, wheel rim rings) sometimes come with every
# face turned in toward their own center; those faces would be culled from outside, so they are turned
# out. Closed meshes and shells with mixed facing are left as they are.
for o in all_meshes:
    bm = bmesh.new()
    bm.from_mesh(o.data)
    if bm.faces and any(not e.is_manifold for e in bm.edges):
        own_center = sum((v.co for v in bm.verts), Vector()) / len(bm.verts)
        if all(f.normal.dot(f.calc_center_median() - own_center) < -1e-6 for f in bm.faces):
            bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
            flipped += len(bm.faces)
            bm.to_mesh(o.data)
    bm.free()
degenerate = 0
for o in all_meshes:
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bad = [f for f in bm.faces if f.calc_area() < 1e-9]
    degenerate += len(bad)
    bmesh.ops.delete(bm, geom=bad, context='FACES_ONLY')
    bm.to_mesh(o.data)
    bm.free()
print(f'REPORT faces turned outward {flipped}, zero-area faces removed {degenerate}')
scene_root = [o for o in bpy.context.scene.objects if o.parent is None]
if len(scene_root) != 1:
    raise SystemExit(f'expected one root node, found {len(scene_root)}')
groups = list(scene_root[0].children)


def find_group(key):
    exact = [g for g in groups if g.name == key]
    if exact:
        return exact[0]
    hits = [g for g in groups if key.lower() in g.name.lower()]
    if len(hits) != 1:
        raise SystemExit(f'part "{key}" matches {[g.name for g in hits]}')
    return hits[0]


def meshes_under(group):
    return [o for o in [group] + list(group.children_recursive) if o.type == 'MESH']


def join(objects, new_name):
    bpy.ops.object.select_all(action='DESELECT')
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    if len(objects) > 1:
        bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name, ob.data.name = new_name, new_name + 'Mesh'
    return ob


dropped = [g for g in groups if any(d.lower() in g.name.lower() for d in config.get('drop', []))]
parts = {key: find_group(value) for key, value in config.get('parts', {}).items()}
static = [g for g in groups if g not in dropped and g not in parts.values()]

for g in dropped:
    print('REPORT drop', g.name)
    for o in meshes_under(g):
        bpy.data.objects.remove(o, do_unlink=True)

# Blender imports glTF Y-up as Z-up; this maps it back so the USD keeps the GLB's coordinates.
to_y_up = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
built = []
for key, g in parts.items():
    pivot = g.matrix_world.translation.copy()
    ob = join(meshes_under(g), key)
    ob.data.transform(Matrix.Translation(-pivot))
    ob.location = pivot
    built.append(ob)
    print(f'REPORT part {key:16s} <- {g.name}  pivot {tuple(round(c, 2) for c in to_y_up @ pivot)}')
body = join([o for g in static for o in meshes_under(g)], 'body')
built.append(body)

for o in [o for o in bpy.context.scene.objects if o not in built]:
    bpy.data.objects.remove(o, do_unlink=True)
for ob in built:
    location = to_y_up @ ob.location
    ob.data.transform(to_y_up)
    ob.matrix_world = Matrix.Translation(location)
    for poly in ob.data.polygons:
        poly.use_smooth = False
for mat in bpy.data.materials:
    mat.use_backface_culling = True

# Some closed pieces come inside out (every face wound inward: the male bird's crest, body shell and
# wing shells) or with some faces turned in (the combi's tires), so from outside their far side shows
# through and they look like holes. Every closed piece has its faces turned to point out. This runs
# on the built meshes so mirrored groups are judged as they will be drawn.
inside_out = 0
for ob in built:
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.faces.ensure_lookup_table()
    seen = set()
    for start in bm.faces:
        if start in seen:
            continue
        piece, stack = [], [start]
        seen.add(start)
        while stack:
            face = stack.pop()
            piece.append(face)
            for edge in face.edges:
                for other in edge.link_faces:
                    if other not in seen:
                        seen.add(other)
                        stack.append(other)
        if not all(edge.is_manifold for face in piece for edge in face.edges):
            continue
        before = [face.normal.copy() for face in piece]
        bmesh.ops.recalc_face_normals(bm, faces=piece)
        inside_out += sum(1 for face, normal in zip(piece, before) if face.normal.dot(normal) < 0)
    bm.to_mesh(ob.data)
    bm.free()
print(f'REPORT faces of closed pieces turned to point out {inside_out}')

# Open pieces (the reed boat's curled bow, a car's window trim) have no inside to tell which way
# they should face, and the GLB draws them from both sides. In models whose config sets
# "two_sided_open", each gets a back copy of its faces turned the other way, so it shows from both
# sides here too. Closed pieces stay single sided, and other models are left lean.
doubled = 0
for ob in built if config.get('two_sided_open') else []:
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    open_faces = list({face for edge in bm.edges if not edge.is_manifold for face in edge.link_faces})
    # Grow each open edge's faces out to their whole piece.
    seen = set(open_faces)
    stack = list(open_faces)
    while stack:
        face = stack.pop()
        for edge in face.edges:
            for other in edge.link_faces:
                if other not in seen:
                    seen.add(other)
                    stack.append(other)
    if seen:
        copy = bmesh.ops.duplicate(bm, geom=list(seen))
        back = [g for g in copy['geom'] if isinstance(g, bmesh.types.BMFace)]
        bmesh.ops.reverse_faces(bm, faces=back)
        doubled += len(back)
        bm.to_mesh(ob.data)
    bm.free()
print(f'REPORT faces of open pieces given a back side {doubled}')

tris = sum(len(p.vertices) - 2 for ob in built for p in ob.data.polygons)
print(f'REPORT {name}: {len(built)} nodes, {tris} triangles, {len(bpy.data.materials)} materials')
bpy.ops.wm.usd_export(filepath=dst, export_materials=True, export_normals=True, export_uvmaps=False,
                      generate_preview_surface=True, convert_orientation=False, triangulate_meshes=True,
                      selected_objects_only=False)
