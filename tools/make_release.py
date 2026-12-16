"""Makes windows.zip and linux.zip for a GitHub release.

The auto-updater downloads the asset of the latest release named windows.zip or
linux.zip and takes SoundSpacePlus.pck from the root of it, so both zips keep every
file at the root, like the official releases. Tag the release with the version in
project.godot (application/config/version), or the game keeps offering the update.

    python tools/make_release.py <release .pck> <windows folder> <linux folder> <output folder>

The folders hold the engine files of an official release (the .exe, .x86_64 and
libraries); their SoundSpacePlus.pck is replaced by a freshly built one.
"""
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def make_zip(target, folder, pck):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(folder.iterdir()):
            if path.is_dir() or path.name == "SoundSpacePlus.pck":
                continue
            info = zipfile.ZipInfo(path.name, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (0o755 if path.suffix in (".x86_64", ".exe") else 0o644) << 16
            archive.writestr(info, path.read_bytes())
        info = zipfile.ZipInfo("SoundSpacePlus.pck", date_time=(2026, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        archive.writestr(info, pck)
    print("wrote", target)


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    release_pck, windows, linux, out = (Path(a) for a in sys.argv[1:])
    if not (windows / "SoundSpacePlus.exe").exists():
        sys.exit(f"{windows} has no SoundSpacePlus.exe")
    if not (linux / "SoundSpacePlus.x86_64").exists():
        sys.exit(f"{linux} has no SoundSpacePlus.x86_64")
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        pck = Path(temp) / "SoundSpacePlus.pck"
        subprocess.run([sys.executable, str(ROOT / "tools" / "build_pck.py"), str(release_pck), str(pck)], check=True)
        data = pck.read_bytes()
    make_zip(out / "windows.zip", windows, data)
    make_zip(out / "linux.zip", linux, data)


if __name__ == "__main__":
    main()
