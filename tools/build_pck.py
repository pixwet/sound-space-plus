"""Builds SoundSpacePlus.pck without the Godot editor.

Takes the .pck of a release and replaces the scripts and text scenes that changed
in this repository since the commit that release was made from. Works because the
game's engine can run plain .gd and .tscn files. Assets that need importing
(new images, sounds, translations) and project.godot can't be updated this way.

    python tools/build_pck.py <release .pck> <output .pck> [release commit]
"""
import hashlib
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASE_COMMIT = "c0d6df1"
ALIGN = 16


def read_pck(path):
    data = path.read_bytes()
    if data[:4] != b"GDPC" or struct.unpack_from("<I", data, 4)[0] != 1:
        sys.exit(f"{path} is not a Godot 3 .pck")
    position = 84
    count, = struct.unpack_from("<I", data, position)
    position += 4
    files = {}
    for _ in range(count):
        length, = struct.unpack_from("<I", data, position)
        position += 4
        name = data[position:position + length].rstrip(b"\0").decode()
        position += length
        offset, size = struct.unpack_from("<QQ", data, position)
        position += 32
        files[name] = data[offset:offset + size]
    return data[:84], files


def write_pck(path, header, files):
    names = {name: name.encode() for name in files}
    names = {name: raw + b"\0" * (-len(raw) % 4) for name, raw in names.items()}
    start = 88 + sum(4 + len(raw) + 32 for raw in names.values())
    table, body, offset = [], [], start
    for name, content in sorted(files.items()):
        pad = -offset % ALIGN
        body.append(b"\0" * pad)
        offset += pad
        table.append(struct.pack("<I", len(names[name])) + names[name]
                     + struct.pack("<QQ", offset, len(content)) + hashlib.md5(content).digest())
        body.append(content)
        offset += len(content)
    path.write_bytes(header + struct.pack("<I", len(files)) + b"".join(table) + b"".join(body))


def changed_files(commit):
    def git(*args):
        return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True).stdout.splitlines()
    return sorted(set(git("diff", "--name-only", commit) + git("ls-files", "--others", "--exclude-standard")))


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    header, files = read_pck(Path(sys.argv[1]))
    for name in changed_files(sys.argv[3] if len(sys.argv) == 4 else RELEASE_COMMIT):
        source, target = ROOT / name, "res://" + name
        if source.suffix not in (".gd", ".tscn", ".tres"):
            print("skipped ", name)
            continue
        # Compiled scripts are reached through a .remap, which has to go as well
        for old in (target, target + ".remap", target + "c"):
            files.pop(old, None)
        if source.exists():
            files[target] = source.read_bytes()
        print("replaced" if source.exists() else "removed ", name)
    write_pck(Path(sys.argv[2]), header, files)


if __name__ == "__main__":
    main()
