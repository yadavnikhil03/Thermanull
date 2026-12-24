#!/usr/bin/env python3
"""Validate the module and build dist/thermanull-<version>.zip (reproducible, any OS)."""
import hashlib
import json
import pathlib
import re
import subprocess
import sys
import zipfile

REPO = pathlib.Path(__file__).resolve().parent.parent
CONTENT = [
    "LICENSE", "META-INF", "action.sh", "bin", "customize.sh", "module.prop", "overlays",
    "post-fs-data.sh", "sepolicy.rule", "service.sh", "uninstall.sh", "webroot",
]


def version_code(tag):
    match = re.fullmatch(r"v(\d+)\.(\d{1,2})\.(\d{1,2})", tag)
    if not match:
        sys.exit(f"module.prop version '{tag}' is not vX.Y.Z")
    major, minor, patch = map(int, match.groups())
    return major * 10000 + minor * 100 + patch


def main():
    text = (REPO / "module.prop").read_text(encoding="utf-8")
    prop = dict(line.split("=", 1) for line in text.splitlines() if "=" in line)
    tag = prop["version"]
    if int(prop["versionCode"]) != version_code(tag):
        sys.exit(f"versionCode must be {version_code(tag)} for {tag}")
    if f"\n## {tag}\n" not in (REPO / "CHANGELOG.md").read_text(encoding="utf-8"):
        sys.exit(f"CHANGELOG.md has no '## {tag}' section")
    if json.loads((REPO / "update.json").read_text(encoding="utf-8"))["versionCode"] > version_code(tag):
        sys.exit("update.json is newer than module.prop")
    subprocess.run([sys.executable, str(REPO / "tools" / "gen_atmc.py"), "--check"], check=True)

    files = []
    for item in CONTENT:
        path = REPO / item
        if not path.exists():
            sys.exit(f"missing {item}")
        files += sorted(p for p in path.rglob("*") if p.is_file()) if path.is_dir() else [path]

    out = REPO / "dist" / f"thermanull-{tag}.zip"
    out.parent.mkdir(exist_ok=True)
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for path in files:
            data = path.read_bytes()
            if b"\r" in data:
                sys.exit(f"{path.relative_to(REPO)} has CR line endings")
            info = zipfile.ZipInfo(path.relative_to(REPO).as_posix(), (2020, 1, 1, 0, 0, 0))
            info.create_system = 3
            executable = path.suffix == ".sh" or path.name == "update-binary"
            info.external_attr = (0o100755 if executable else 0o100644) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            zf.writestr(info, data)
    digest = hashlib.sha256(out.read_bytes()).hexdigest()
    pathlib.Path(f"{out}.sha256").write_text(f"{digest}  {out.name}\n", encoding="utf-8", newline="\n")
    print(f"{out.relative_to(REPO)}  {len(files)} files  sha256={digest}")


if __name__ == "__main__":
    main()
