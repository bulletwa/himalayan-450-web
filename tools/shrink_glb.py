"""Copy a .glb with its pictures at most 2048 pixels, as JPEG: what a browser should have to fetch. macOS (sips)."""

import json
import pathlib
import struct
import subprocess
import sys
import tempfile

source, target = sys.argv[1], sys.argv[2]
data = pathlib.Path(source).read_bytes()
length = struct.unpack_from("<I", data, 12)[0]
doc = json.loads(data[20:20 + length])
blob = data[20 + length + 8:]

pictures = {}
with tempfile.TemporaryDirectory() as folder:
    for i, image in enumerate(doc.get("images", [])):
        view = doc["bufferViews"][image["bufferView"]]
        start = view.get("byteOffset", 0)
        before = pathlib.Path(folder) / f"{i}.in"
        after = pathlib.Path(folder) / f"{i}.jpg"
        before.write_bytes(blob[start:start + view["byteLength"]])
        subprocess.run(["sips", "-Z", "2048", "-s", "format", "jpeg", "-s", "formatOptions", "90",
                        str(before), "--out", str(after)], check=True, capture_output=True)
        pictures[image["bufferView"]] = after.read_bytes()
        image["mimeType"] = "image/jpeg"

body = bytearray()
for i, view in enumerate(doc["bufferViews"]):
    start = view.get("byteOffset", 0)
    piece = pictures.get(i, blob[start:start + view["byteLength"]])
    body += b"\0" * (-len(body) % 4)
    view["byteOffset"], view["byteLength"] = len(body), len(piece)
    body += piece
body += b"\0" * (-len(body) % 4)
doc["buffers"][0]["byteLength"] = len(body)
head = json.dumps(doc, separators=(",", ":")).encode()
head += b" " * (-len(head) % 4)
out = struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(body))
out += struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(body), b"BIN\0") + body
pathlib.Path(target).write_bytes(out)
