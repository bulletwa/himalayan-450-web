"""Turns Royal Enfield's own web model of the Himalayan 450 into the look of the twin: godot/assets/maker.glb,
one object per part, and maker.json, which says what each one is: the twin's part with the same part number, so
the viewer can move, explode and pick it. Needs cad/model.py to have been run.

    ~/Applications/Blender.app/Contents/MacOS/Blender -b -P tools/maker_model.py

Beside hunter350.glb go anim_top.glb, anim_left.glb and anim_right.glb from the same page.

The source (research/references/re3d/hunter350.glb, despite its name) is the maker's copyrighted file: keep it
and everything made from it private. Delete godot/assets/maker.glb to go back to the twin's own shapes.
Looks only: nothing here touches masses or geometry used by the simulation."""

import json
import math
import re
from collections import Counter
from pathlib import Path

import bpy
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "research" / "references" / "re3d" / "hunter350.glb"
OUT = ROOT / "godot" / "assets" / "maker.glb"
TABLE = OUT.with_suffix(".json")
AXLES = {"rear": (0.0, 0.328), "front": (1.510, 0.345)}  # the twin's: (forward, up) in metres
TYRES = {"front": "Cylinder.004", "rear": "Cylinder.005"}  # their centres are the model's axles

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(SOURCE))
scene = bpy.context.scene
bpy.data.objects.remove(bpy.data.objects["shadowcatcher"])

# A catch-all mesh holds loose pieces from all over the bike: separate them, so each can ride where it sits.
for o in [o for o in scene.objects if o.type == "MESH" and o.name.startswith("K1G_himalayan-450_missing")]:
    if o.data.users > 1:
        o.data = o.data.copy()
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=1e-5)
    bpy.ops.mesh.separate(type="LOOSE")
    bpy.ops.object.mode_set(mode="OBJECT")


def centre(name):
    o = bpy.data.objects[name]
    return sum((o.matrix_world @ Vector(c) for c in o.bound_box), Vector()) / 8


# The model faces -Y. Turn it to face +Y, which the glTF export then makes Godot's forward (-Z).
turn = Matrix.Rotation(math.pi, 4, "Z")
found = {end: turn @ centre(name) for end, name in TYRES.items()}
shift = Vector((0, sum(AXLES[e][0] - found[e].y for e in AXLES) / 2, sum(AXLES[e][1] - found[e].z for e in AXLES) / 2))
for end, (forward, up) in AXLES.items():
    at = found[end] + shift
    print(f"{end} axle: {(at.y - forward) * 1000:+.1f} mm forward, {(at.z - up) * 1000:+.1f} mm up of the twin's")

# --- what each mesh is -------------------------------------------------------------------------
# The twin's instances by part number; positions compared in Godot axes (right, up, back).
twin = {}
for inst in json.loads((OUT.parent / "bike.json").read_text())["instances"]:
    twin.setdefault(inst["sku"], []).append(inst)

# Sub-assemblies of the model that have no matching part number in the list
ROOTS = {"K1G_engine": ("engine", 0), "K1G_tank": ("fuel tank", 0), "K1G_seat": ("seat", 0), "K1G_frame": ("frame", 0),
         "K1G_handle": ("handle bar", 2), "K1G_Exhaust": ("silencer and exhaust pipe", 0), "K1G_exhaust": ("silencer and exhaust pipe", 0),
         "K1G_side-panels": ("side panels", 0), "K1G_stand": ("stand assembly", 0), "K1G_mudguards": ("rear mudguard", 0),
         "K1G_filter": ("cooling system", 0), "K1G_suspensions": ("front suspension", 2), "K1G_extras": ("electrical", 0),
         "K1G_wheels": ("rear wheel", 6)}
LINKAGE = ("shock", "rocker", "link")  # the only motions an outside part takes over from the twin
CASINGS = ("engine", "transmission")


def number(name):
    found = re.match(r"([A-Z]{3}\d{5}|H\d{7}|\d{6,7})", name)
    return found.group(1) if found and found.group(1) in twin else None


def godot(p):
    """A point of the turned model (Blender: right is -x, forward +y) in Godot axes."""
    return Vector((p.x, p.z, -p.y))


def colour(o):
    """The main colour, for the cut face and the information panel."""
    if o.data.materials and o.data.materials[0] and o.data.materials[0].use_nodes:
        shader = o.data.materials[0].node_tree.nodes.get("Principled BSDF")
        if shader and not shader.inputs["Base Color"].is_linked:
            linear = shader.inputs["Base Color"].default_value[:3]
            return [round(12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055, 3) for c in linear]
    return [0.12, 0.12, 0.13]


meshes = [o for o in scene.objects if o.type == "MESH"]
chains = {}
for o in meshes:
    chain, p = [], o
    while p:
        chain.append(p.name)
        p = p.parent
    chains[o] = chain
worlds = {o: Matrix.Translation(shift) @ turn @ o.matrix_world for o in meshes}
for o in meshes:
    o.parent = None
    o.matrix_world = worlds[o]
for o in scene.objects:
    o.select_set(o.type == "MESH")
bpy.context.view_layer.objects.active = meshes[0]
bpy.ops.object.make_single_user(type="SELECTED_OBJECTS", object=True, obdata=True)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

centres, matched = {}, {}
for o in meshes:  # put each object's origin at its middle, so that it explodes and picks like a part
    c = sum((Vector(corner) for corner in o.bound_box), Vector()) / 8
    o.data.transform(Matrix.Translation(-c))
    o.location = c
    centres[o] = c
    sku = next((number(n) for n in chains[o] if number(n)), None)
    if sku:
        nearest = min(twin[sku], key=lambda i: (Vector(i["at"]) - godot(c)).length)
        matched[o] = (sku, nearest)

PART = re.compile(r"^([A-Z]{3}\d{5}|H\d{7}|\d{6,7})(?!\d)")


def under(o):
    return next((v for k, v in ROOTS.items() if chains[o][-1].startswith(k)), None)


def points(o, count):
    v = o.data.vertices
    return [o.location + v[i].co for i in range(0, len(v), max(1, len(v) // count))]


# What a mesh lies against says what it is, when nothing else does (decals, mirrors, loose fittings).
known = []  # (group, body) of each mesh already placed by part number or sub-assembly
for o in meshes:
    if under(o):
        known.append((o, *under(o)))
    elif o in matched:
        known.append((o, matched[o][1]["group"], matched[o][1]["body"]))
surface = [(p, k) for k, (o, _, _) in enumerate(known) for p in points(o, 300)]
tree = KDTree(len(surface))
for i, (p, _) in enumerate(surface):
    tree.insert(p, i)
tree.balance()


def lies_against_cut(o):
    mine = points(o, 100)
    close = 0
    for p in mine:
        _, index, distance = tree.find(p)
        owner = known[surface[index][1]][0]
        close += distance < 0.008 and owner is not o and owner in matched and bool(matched[owner][1].get("cut"))
    return close > 0.6 * len(mine)


def lies_on(o):
    votes = Counter(known[surface[tree.find(p)[1]][1]][1:] for p in points(o, 200))
    return votes.most_common(1)[0][0]


# --- which body each mesh rides on ------------------------------------------------------------
# The model's own names only say so for the two wheels and the fork legs. Everything else at the end of a
# fork leg or swingarm is found by where it is: rings centred on the axle turn with the wheel, the rest
# (calipers, sensors, brackets, guards) moves with the leg or arm that carries the axle.
def extent(o):
    """Lowest and highest (lateral, forward, up) corner, mm."""
    v = [o.location + vert.co for vert in o.data.vertices]
    return (Vector([min(p[i] for p in v) * 1000 for i in range(3)]), Vector([max(p[i] for p in v) * 1000 for i in range(3)]))


def at_axle(low, high, end):
    forward, up = (1000 * value for value in AXLES[end])
    # Rings and discs turn with the wheel; a ring with five lugs is not quite square, hence the slack.
    return abs((low.y + high.y) / 2 - forward) < 30 and abs((low.z + high.z) / 2 - up) < 30 and \
        abs((high.y - low.y) - (high.z - low.z)) < 35 and high.z - low.z > 60


def godot_mm(lateral, forward, up):
    return [round(lateral / 1000, 4), round(up / 1000, 4), round(-forward / 1000, 4)]


sprocket = next(i["at"] for i in twin["RAR00573"] if True) if "RAR00573" in twin else \
    next(i["at"] for rows in twin.values() for i in rows if i["name"].startswith("FD SPROCKET"))
CHAIN = "polySurface15"
BY_PLACE = ("mudguard", "brakes", "abs", "caliper", "lighting")  # systems that keep their name on any body


def place(o, chain, c, group, body, listed):
    """Returns (group, body, motion) from where a mesh is, keeping what is already known."""
    low, high = extents[o]
    root = chain[-1]
    forward, up, lateral = c.y * 1000, c.z * 1000, c.x * 1000
    if o.name == TYRES["front"] or any(k.startswith("RAJ00577") for k in chain):
        return "front wheel", 4, None
    if o.name == TYRES["rear"] or (root.startswith("K1G_wheels") and body != 5):
        return "rear wheel", 6, None
    if any(k.startswith(CHAIN) for k in chain):  # one end stays on the gearbox sprocket, the other on the axle
        return "final drive", 0, {"kind": "chain", "a": godot_mm(lateral, 0, AXLES["rear"][1] * 1000),
                                  "b": [round(lateral / 1000, 4), sprocket[1], sprocket[2]]}
    if any(k.startswith(("RAH00315", "RAH00316")) for k in chain):  # upside down fork: the slider goes with the wheel
        body = 3 if any("PIPE" in k for k in chain) or high.z < 450 else 2
        return "front suspension", body, None
    exhaust = root.startswith(("K1G_Exhaust", "K1G_exhaust"))
    if low.z < 550 and high.z > 750 and high.y > 1200 and high.x - low.x < 250 and low.y > 850:  # front hose or sensor lead
        foot = min((o.location + v.co for v in o.data.vertices), key=lambda p: p.z) * 1000
        head = max((o.location + v.co for v in o.data.vertices), key=lambda p: p.z) * 1000
        return group, 2, {"kind": "hose", "a": godot_mm(lateral, foot.y, foot.z), "b": godot_mm(lateral, head.y, head.z)}
    if low.y < 150 and high.y > 450 and high.z < 750 and high.x - low.x < 120 and high.z - low.z < 300 \
            and not exhaust and body == 0 and min(high.z - low.z, high.x - low.x) < 60:  # rear hose or lead
        return group, 0, {"kind": "rearhose", "a": godot_mm(lateral, low.y, AXLES["rear"][1] * 1000),
                          "b": godot_mm(lateral, high.y, (low.z + high.z) / 2)}
    end = None
    if forward > 1200 and up < 620 and abs(lateral) < 220:
        end, body = "front", 3
    elif forward < 300 and up < 560 and abs(lateral) < 260 and not exhaust:
        end, body = "rear", 5
    if end:
        axle = [1000 * value for value in AXLES[end]]
        bolt = max(high - low) < 35 and math.dist((forward, up), axle) < 80  # bolted to the disc or hub
        if at_axle(low, high, end) or bolt:
            body = 4 if end == "front" else 6
        if not listed and not any(k in group for k in BY_PLACE):
            group = {3: "front suspension", 4: "front wheel", 5: "rear suspension", 6: "rear wheel"}[body]
    elif (body in (4, 6)) or (body == 3 and not (forward > 1000 and up < 900)) or (body == 5 and not (forward < 700 and up < 700)) \
            or (body == 2 and not (forward > 850 and up > 300)):
        body = 0
    return group, body, None


extents = {o: extent(o) for o in meshes}
table = []
for n, o in enumerate(meshes):
    chain, c = chains[o], centres[o]
    root = chain[-1]
    listed = o in matched
    if listed:
        sku, like = matched[o]
    else:  # borrow from the nearest numbered mesh of the same sub-assembly
        sku = re.sub(r"\.\d+$", "", chain[0])
        near = [m for m in matched if chains[m][-1] == root]
        like = dict(matched[min(near, key=lambda m: (centres[m] - c).length)][1]) if near else {}
        kind = under(o) or (None if near else lies_on(o))
        if kind:
            like.update(group=kind[0], body=kind[1], motion=None)
        like.update(name=sku, mass=0, material="", confidence="", loose=False)
    group, body = like.get("group", "frame"), like.get("body", 0)
    if o.name == "m2361":  # the front brake lever: nothing matched it, and it turns with the bars
        body = 2
    if root.startswith("K1G_tank"):
        group = "fuel tank"
    elif root.startswith("K1G_seat"):
        group = "seat"
    group, body, motion = place(o, chain, c, group, body, listed)
    if listed and like.get("motion") and like["motion"]["kind"] in LINKAGE and body == 0:
        motion = like["motion"]
    casing = group in CASINGS or root.startswith("K1G_engine")
    cut = casing or like.get("cut", False) or (not listed and lies_against_cut(o))
    name = like.get("name", sku)
    tyre = o.name in TYRES.values()
    # A part number is the whole of the label a mesh needs; without one, say what it belongs to.
    plain = PART.match(sku)
    if tyre:
        sku, name, listed = "", f"tyre, {group}", False
    elif plain:
        if not listed:
            sku = plain.group(1)
            name = twin[sku][0]["name"] if sku in twin else f"part {sku}, {group}"
    else:
        sku, name = "", f"unnumbered piece, {group}"
    o.name = o.data.name = f"m{n:04d}"
    table.append({"node": o.name, "name": name, "sku": sku, "group": group, "body": body, "motion": motion,
                  "mass": like.get("mass", 0), "material": like.get("material", ""), "confidence": like.get("confidence", ""),
                  "loose": False, "cut": cut, "finish": like.get("finish", "powder"), "colour": colour(o), "listed": listed})

# The model's axles sit a few mm off the twin's: move each wheel so it turns about the twin's axle.
for o, row in zip(meshes, table):
    end = {4: "front", 6: "rear"}.get(row["body"])
    if end:
        forward, up = AXLES[end]
        at = found[end] + shift
        o.location += Vector((0, forward - at.y, up - at.z))
# The model cuts one part into many meshes: join them, so that a part explodes and highlights as one.
parts = {}
for o, row in zip(meshes, table):
    own = next((n for n in chains[o] if number(n)), None)  # the node in the model that carries the part number
    spoke = "SPOKE" in row["name"].upper() or "NIPPLE" in row["name"].upper()
    if row["body"] in (4, 6) and spoke:  # or exploding a wheel throws out a cloud of needles
        key = ("spokes", row["body"], row["sku"])
    elif row["body"] in (4, 6) and not row["sku"] and not row["name"].startswith("tyre") \
            and sorted(o.dimensions)[1] < 0.04:  # spokes and nipples the model leaves unnumbered
        row["name"] = f"spoke or small fitting, {row['group']}"
        key = ("fittings", row["body"])
    else:
        key = (own, row["body"], row["group"], str(row["motion"])) if own else (o.name,)
    parts.setdefault(key, []).append((o, row))
table, parts_of_main = [], []
for pieces in parts.values():
    pieces.sort(key=lambda p: -len(p[0].data.vertices))
    o, row = pieces[0]
    row["cut"] = any(r["cut"] for _, r in pieces)
    if len(pieces) > 1:
        bpy.ops.object.select_all(action="DESELECT")
        for piece, _ in pieces:
            piece.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.join()
        low = Vector([min(v.co[i] for v in o.data.vertices) for i in range(3)])
        high = Vector([max(v.co[i] for v in o.data.vertices) for i in range(3)])
        o.data.transform(Matrix.Translation(-(low + high) / 2))
        o.location += (low + high) / 2
    table.append(row)
    parts_of_main.append((o, row))

# --- the pieces the maker keeps in separate files -----------------------------------------------
# Its page animates these, so they are not in the main file: without them the filler is open, the switches
# have empty sockets and there are no pedals or stands. They share the main file's axes and are taken as they
# first stand. Left out: the how-to's keys, its screen overlay and the second positions of the switches.
# node in the game: (file, meshes in it, part number, name when there is no number, group, body or None for
# the body of what it sits against)
EXTRAS = {
    "x_cap": ("anim_top", ("anim_top_cap", "anim_top_flap", "anim_top_keyhole"), "RAK01906", "", "fuel tank", 0),
    "x_ignition": ("anim_top", ("anim_ignition_key", "anim_top_ignition_keyhole"), "", "ignition key and lock", "electrical", None),
    "x_switch_l": ("anim_top", ("anim_top_neutral", "anim_top_beam", "anim_top_horn", "anim_top_info"), "", "switch buttons, left", "handle bar", 2),
    "x_switch_r": ("anim_top", ("anim_top_start", "anim_top_hazard"), "", "switch buttons, right", "handle bar", 2),
    "x_usb": ("anim_top", ("anim_top_usb",), "RAC00443", "", "electrical", None),
    "x_gear": ("anim_left", ("anim_left_gear_pedal",), "RAE00228", "", "controls", 0),
    "x_brake": ("anim_right", ("anim_right_brake_pedal",), "RAE00331", "", "controls", 0),
    "x_side_stand": ("anim_left", ("anim_left_side_stand",), "RAW00401", "", "stand assembly", 0),
    "x_centre_stand": ("anim_left", ("anim_left_center_stand",), "", "centre stand", "stand assembly", 0),
    "x_panel_l": ("anim_left", ("anim_left_panel", "anim_left_screw"), "RAV01148", "", "side panels", 0),
    "x_panel_r": ("anim_right", ("Plane", "anim_right_screw"), "RAV01147", "", "side panels", 0),
}

near = KDTree(sum(len(points(o, 100)) for o, _ in parts_of_main))
owner = []
for o, row in parts_of_main:
    for p in points(o, 100):
        near.insert(p, len(owner))
        owner.append(row["body"])
near.balance()

found_extra = {}
for stem in ("anim_top", "anim_left", "anim_right"):
    before = set(scene.objects)
    bpy.ops.import_scene.gltf(filepath=str(SOURCE.with_name(stem + ".glb")))
    new = set(scene.objects) - before
    bpy.context.view_layer.update()
    placed = {o: Matrix.Translation(shift) @ turn @ o.matrix_world for o in new if o.type == "MESH"}
    for node, (file, names, *_) in EXTRAS.items():
        if file != stem:
            continue
        pieces = []
        for name in names:  # Blender adds .001 to a name already taken
            matches = [o for o in placed if re.sub(r"\.\d+$", "", o.name) == name]
            assert len(matches) == 1, f"{stem}: {name}: {len(matches)} meshes"
            pieces.append(matches[0])
        found_extra[node] = (pieces, [placed[o] for o in pieces])

for node, (pieces, worlds) in found_extra.items():
    _, _, sku, label, group, body = EXTRAS[node]
    bpy.ops.object.select_all(action="DESELECT")
    for o, world in zip(pieces, worlds):
        o.parent = None
        o.animation_data_clear()
        o.data = o.data.copy()
        o.matrix_world = world
        o.select_set(True)
    o = pieces[0]
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    if len(pieces) > 1:
        bpy.ops.object.join()
    low = Vector([min(v.co[i] for v in o.data.vertices) for i in range(3)])
    high = Vector([max(v.co[i] for v in o.data.vertices) for i in range(3)])
    o.data.transform(Matrix.Translation(-(low + high) / 2))
    o.location = (low + high) / 2
    o.name = o.data.name = node
    for m in o.data.materials:
        if m.name.startswith("solid_fd6f57"):  # really red; the viewer greys other "solid_" colours as export marks
            m.name = "red_button"
    like = twin[sku][0] if sku else {}
    if body is None:
        body = owner[near.find(o.location)[1]]
    table.append({"node": node, "name": like.get("name", label), "sku": sku, "group": group, "body": body, "motion": None,
                  "mass": like.get("mass", 0), "material": like.get("material", ""), "confidence": like.get("confidence", ""),
                  "loose": False, "cut": False, "finish": like.get("finish", "powder"), "colour": colour(o), "listed": bool(sku)})

kept = {row["node"] for row in table}
for o in [o for o in scene.objects if o.type != "MESH" or o.name not in kept]:
    bpy.data.objects.remove(o)

OUT.parent.mkdir(exist_ok=True)
bpy.ops.export_scene.gltf(filepath=str(OUT), export_format="GLB", use_selection=False, export_apply=False,
                          export_draco_mesh_compression_enable=False, export_animations=False)
TABLE.write_text(json.dumps(table, separators=(",", ":")))
moving = {b: sum(r["body"] == b for r in table) for b in sorted({r["body"] for r in table})}
print(f"wrote {OUT.name} ({OUT.stat().st_size / 1e6:.0f} MB) and {TABLE.name}: {len(table)} parts from {len(meshes)} meshes, "
      f"{sum(r['listed'] for r in table)} by part number, parts per body {moving}, "
      f"moving with a link {[(r['motion']['kind'], r['sku']) for r in table if r['motion']]}")
