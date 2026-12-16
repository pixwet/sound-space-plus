"""Builds the game for Windows and Linux and publishes it as a GitHub release.

    python tools/release.py            make and publish a release
    python tools/release.py --dry-run  only build the zips, without changing git or GitHub

What it does:
 1. Picks the tag from today's date, like the official releases: dec16-2026. A second
    release on the same day gets dec16-2026-a, then -b and so on.
 2. Sets application/config/version in project.godot to that tag and commits it, so the
    auto-updater of the new build doesn't offer the same release again.
 3. Builds SoundSpacePlus.pck on top of the official jun21-2026 release and makes
    windows.zip and linux.zip in build/release/<tag>/. The official engine files are
    downloaded once into build/official/ and checked against their SHA-256.
 4. Pushes the branch and the tag to the remote of application/networking/github_repo,
    creates the release with the commits since the last release as its notes, and
    uploads both zips.

It needs a clean working tree and a GitHub token that can write to the repository: the
GITHUB_TOKEN or GH_TOKEN environment variable, `gh auth token`, or the credentials git
already uses for github.com. The token is never printed.

If publishing stops halfway, run it again on the same day: it picks up the release
commit it made and only does what's left.
"""
import argparse
import datetime
import hashlib
import json
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_pck  # noqa: E402
import make_release  # noqa: E402

ROOT = build_pck.ROOT
OFFICIAL_URL = "https://github.com/Rhythia/sound-space-plus/releases/download/jun21-2026/"
OFFICIAL = {
    "windows": ("windows.zip", "19eab1b552201e988d432147438dd8d3da8141036d52b6618e4e7f2c60826ab1", "SoundSpacePlus.exe"),
    "linux": ("linux.zip", "962d64d688176acb049b747f9cfeb3e2ccede8ffc0bfb1bf34da0f32fbd5b94d", "SoundSpacePlus.x86_64"),
}
OFFICIAL_PCK = "7c1f8ba9945047ac696038eed0fb672631f6cf02f5ab5b9aafbfc62e8211294e"
MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
RELEASE_PREFIX = "Release "


def git(*args, check=True):
    result = subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=True)
    if check and result.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed:\n{(result.stderr + result.stdout).strip()}")
    return result.stdout.strip()


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


# Official engine files

def official_folder(platform):
    """build/official/<platform>, downloaded and checked the first time"""
    name, expected, program = OFFICIAL[platform]
    folder = ROOT / "build" / "official" / platform
    if not (folder / program).exists():
        archive = folder.with_suffix(".zip")
        if not archive.exists() or sha256(archive) != expected:
            print(f"downloading the official {name}")
            archive.parent.mkdir(parents=True, exist_ok=True)
            with urllib.request.urlopen(OFFICIAL_URL + name) as response, open(archive, "wb") as file:
                shutil.copyfileobj(response, file)
        if sha256(archive) != expected:
            archive.unlink()
            sys.exit(f"the downloaded {name} isn't the official one")
        shutil.rmtree(folder, ignore_errors=True)
        with zipfile.ZipFile(archive) as files:
            for info in files.infolist():
                if "/" in info.filename.rstrip("/") or info.filename.startswith(("/", "\\")) or ".." in info.filename:
                    sys.exit(f"unexpected file in {name}: {info.filename}")
            files.extractall(folder)
        archive.unlink()
    if sha256(folder / "SoundSpacePlus.pck") != OFFICIAL_PCK:
        sys.exit(f"{folder / 'SoundSpacePlus.pck'} isn't the official jun21-2026 one. Delete {folder} to download it again.")
    return folder


# Tags and project.godot

def date_tag(today, taken):
    base = f"{MONTHS[today.month - 1]}{today.day}-{today.year}"
    if base not in taken:
        return base
    for letter in "abcdefghijklmnopqrstuvwxyz":
        if f"{base}-{letter}" not in taken:
            return f"{base}-{letter}"
    sys.exit("too many releases today")


def set_version(tag):
    path = ROOT / "project.godot"
    text = path.read_bytes().decode("utf-8")
    new, count = re.subn(r'^config/version=".*"$', f'config/version="{tag}"', text, count=1, flags=re.M)
    if count != 1:
        sys.exit("config/version not found in project.godot")
    path.write_bytes(new.encode("utf-8"))


# GitHub

class GitHub:
    def __init__(self, repo, token):
        self.repo, self.token = repo, token

    def request(self, method, url, data=None, content_type="application/json"):
        if not url.startswith("https://"):
            url = f"https://api.github.com/repos/{self.repo}{url}"
        body = json.dumps(data).encode() if isinstance(data, dict) else data
        request = urllib.request.Request(url, body, method=method, headers={
            "Authorization": f"Bearer {self.token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "sound-space-plus-release-script",
            **({"Content-Type": content_type} if body is not None else {}),
        })
        try:
            with urllib.request.urlopen(request) as response:
                text = response.read()
                return json.loads(text) if text else None
        except urllib.error.HTTPError as error:
            if error.code == 404:
                return None
            sys.exit(f"GitHub answered {error.code} to {method} {url}:\n{error.read().decode(errors='replace')[:500]}")


def find_token():
    import os
    for name in ("GITHUB_TOKEN", "GH_TOKEN"):
        if os.environ.get(name):
            return os.environ[name]
    if shutil.which("gh"):
        result = subprocess.run(["gh", "auth", "token"], capture_output=True, text=True)
        if result.returncode == 0 and result.stdout.strip():
            return result.stdout.strip()
    result = subprocess.run(["git", "credential", "fill"], input="protocol=https\nhost=github.com\n\n",
                            capture_output=True, text=True, env={**os.environ, "GIT_TERMINAL_PROMPT": "0"})
    for line in result.stdout.splitlines():
        if line.startswith("password="):
            return line[len("password="):]
    sys.exit("No GitHub token: set GITHUB_TOKEN, sign in with `gh auth login`, or push to GitHub once with git.")


def find_remote(repo):
    for line in git("remote", "-v").splitlines():
        name, url = line.split()[:2]
        if re.search(rf"github\.com[:/]{re.escape(repo)}(\.git)?/?$", url, re.I):
            return name
    sys.exit(f"No git remote points to {repo}. Add one with:\n  git remote add pixwet https://github.com/{repo}.git")


def release_notes(repo, tag, previous):
    if previous:
        log = git("log", "--no-merges", "--format=%s", f"{previous}..HEAD")
        lines = [f"- {line}" for line in log.splitlines() if not line.startswith(RELEASE_PREFIX)]
        changes = "\n".join(lines) or "- Small fixes"
        intro = f"Changes since {previous}:"
    else:
        changes = f"See [CHANGELOG.md](https://github.com/{repo}/blob/{tag}/CHANGELOG.md) for everything this fork changes."
        intro = "The first release of this fork."
    return (f"{intro}\n\n{changes}\n\n"
            "Download `windows.zip` or `linux.zip`, extract it to a folder of its own and run the game. "
            "Games from an earlier release of this fork update themselves.")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="only build the zips")
    args = parser.parse_args()

    repo = build_pck.project_strings()["application/networking/github_repo"]
    branch = git("rev-parse", "--abbrev-ref", "HEAD")
    if branch == "HEAD":
        sys.exit("Check out a branch first")
    if not args.dry_run and git("status", "--porcelain"):
        sys.exit("Commit or stash your changes first: the release is built from the last commit.")

    # A release commit at HEAD means the last run stopped halfway: finish that one
    head_subject = git("log", "-1", "--format=%s")
    head_tags = git("tag", "--points-at", "HEAD").split()
    version = build_pck.project_strings()["application/config/version"]
    resuming = not args.dry_run and (head_subject.startswith(RELEASE_PREFIX) or version in head_tags)
    remote = None if args.dry_run else find_remote(repo)
    if resuming:
        tag = version if version in head_tags else head_subject[len(RELEASE_PREFIX):]
        print(f"continuing release {tag}")
    else:
        taken = set(git("tag", "--list").split())
        if remote:
            taken |= {line.split("refs/tags/")[-1] for line in git("ls-remote", "--tags", remote).splitlines()}
        tag = date_tag(datetime.date.today(), taken)
        print(f"release {tag} of {repo} from {branch}")

    windows, linux = official_folder("windows"), official_folder("linux")
    out = ROOT / "build" / "release" / tag
    out.mkdir(parents=True, exist_ok=True)
    pck = out / "SoundSpacePlus.pck"
    build_pck.build(windows / "SoundSpacePlus.pck", pck, overrides={"application/config/version": tag}, quiet=True)
    data = pck.read_bytes()
    pck.unlink()
    make_release.make_zip(out / "windows.zip", windows, data)
    make_release.make_zip(out / "linux.zip", linux, data)
    if args.dry_run:
        print(f"dry run: the zips are in {out}, git and GitHub weren't touched")
        return

    github = GitHub(repo, find_token())
    if not github.request("GET", ""):
        sys.exit(f"{repo} doesn't exist on GitHub or the token can't see it")
    previous = (github.request("GET", "/releases/latest") or {}).get("tag_name")
    if previous == tag:
        previous = None

    # The version may already be the tag, like for the first release of the day it was set by hand
    if not resuming and version != tag:
        set_version(tag)
        git("add", "project.godot")
        git("commit", "-q", "-m", RELEASE_PREFIX + tag)
    if tag not in git("tag", "--list", tag).split():
        git("tag", tag)
    commit = git("rev-parse", "HEAD")
    print(f"pushing {branch} and {tag} to {remote}")
    git("push", remote, f"HEAD:refs/heads/{branch}")
    git("push", remote, f"refs/tags/{tag}")

    release = github.request("GET", f"/releases/tags/{tag}")
    if not release:
        release = github.request("POST", "/releases", {
            "tag_name": tag, "target_commitish": commit, "name": tag,
            "body": release_notes(repo, tag, previous), "make_latest": "true",
        })
    existing = {asset["name"] for asset in release.get("assets", [])}
    upload = release["upload_url"].split("{")[0]
    for name in ("windows.zip", "linux.zip"):
        if name in existing:
            continue
        print(f"uploading {name}")
        github.request("POST", f"{upload}?name={name}", (out / name).read_bytes(), "application/zip")
    print(f"done: {release['html_url']}")


if __name__ == "__main__":
    main()
