"""Builds SoundSpacePlus.pck without the Godot editor.

Takes the .pck of a release and replaces the scripts and text scenes that changed
in this repository since the commit that release was made from. Works because the
game's engine can run plain .gd and .tscn files. Assets that need importing
(new images, sounds, translations) can't be updated this way, and of project.godot
only the settings in PROJECT_STRINGS are copied: the version and the GitHub
repository the auto-updater looks for releases in.

    python tools/build_pck.py <release .pck> <output .pck> [release commit]
"""
import hashlib
import re
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RELEASE_COMMIT = "c0d6df1"
ALIGN = 16
PROJECT_STRINGS = ["application/config/version", "application/networking/github_repo"]
VARIANT_STRING = 4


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


def project_strings():
    """The PROJECT_STRINGS values in project.godot"""
    values, section = {}, ""
    for line in (ROOT / "project.godot").read_text(encoding="utf-8").splitlines():
        if line.startswith("["):
            section = line.strip("[]")
            continue
        match = re.fullmatch(r'([\w/.]+)="(.*)"', line)
        if match and f"{section}/{match[1]}" in PROJECT_STRINGS:
            values[f"{section}/{match[1]}"] = match[2]
    return values


def string_variant(text):
    raw = text.encode()
    return struct.pack("<II", VARIANT_STRING, len(raw)) + raw + b"\0" * (-len(raw) % 4)


def patch_project(binary, values):
    """Sets string settings in project.binary, the compiled project.godot"""
    if binary[:4] != b"ECFG":
        sys.exit("project.binary is not in the expected format")
    count, = struct.unpack_from("<I", binary, 4)
    position, entries = 8, []
    for _ in range(count):
        length, = struct.unpack_from("<I", binary, position)
        key = binary[position + 4:position + 4 + length]
        position += 4 + length
        size, = struct.unpack_from("<I", binary, position)
        value = binary[position + 4:position + 4 + size]
        position += 4 + size
        name = key.decode()
        if name in values:
            value = string_variant(values.pop(name))
            print("setting ", name, "=", value[8:].rstrip(b"\0").decode())
        entries.append(struct.pack("<I", len(key)) + key + struct.pack("<I", len(value)) + value)
    if values:
        sys.exit(f"not in project.binary: {', '.join(values)}")
    return binary[:4] + struct.pack("<I", count) + b"".join(entries)


def changed_files(commit):
    def git(*args):
        return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, text=True).stdout.splitlines()
    return sorted(set(git("diff", "--name-only", commit) + git("ls-files", "--others", "--exclude-standard")))


def build(release_pck, output, commit=RELEASE_COMMIT, overrides=None, quiet=False):
    """overrides: PROJECT_STRINGS values to use instead of the ones in project.godot"""
    header, files = read_pck(Path(release_pck))
    for name in changed_files(commit):
        source, target = ROOT / name, "res://" + name
        if source.suffix not in (".gd", ".tscn", ".tres"):
            if not quiet: print("skipped ", name)
            continue
        # Compiled scripts are reached through a .remap, which has to go as well
        for old in (target, target + ".remap", target + "c"):
            files.pop(old, None)
        if source.exists():
            files[target] = source.read_bytes()
        if not quiet: print("replaced" if source.exists() else "removed ", name)
    values = {**project_strings(), **(overrides or {})}
    files["res://project.binary"] = patch_project(files["res://project.binary"], values)
    write_pck(Path(output), header, files)


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    build(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else RELEASE_COMMIT)


if __name__ == "__main__":
    main()
