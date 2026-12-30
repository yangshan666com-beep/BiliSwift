#!/usr/bin/env python3
"""Create a portable project from a strict allowlist. Never copy a build tree."""
import os
from pathlib import Path
import stat
from tempfile import NamedTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

root = Path(__file__).resolve().parent.parent
archive = root / "BiliSwift-Source.zip"
fixed = [
    "README.md", "project.yml", "Packages/BiliCore/Package.swift",
    "BiliSwift.xcodeproj/project.pbxproj",
    "BiliSwift.xcodeproj/project.xcworkspace/contents.xcworkspacedata",
    "BiliSwift.xcodeproj/xcshareddata/xcschemes/BiliSwift.xcscheme",
    "BiliSwiftApp/BiliSwift.entitlements",
    "BiliSwiftApp/AppIcon.icon/icon.json",
    "BiliSwiftApp/AppIcon.icon/Assets/Aerial.svg",
    "BiliSwiftApp/AppIcon.icon/Assets/Screen.svg",
    "BiliSwiftApp/Assets.xcassets/Contents.json",
    "BiliSwiftApp/Assets.xcassets/AccentColor.colorset/Contents.json",
    "Scripts/build-release.sh", "Scripts/package-source.py",
]
# BiliLevel*.imageset are local-only resources. LevelBadge supports a text fallback.
paths = {root / path for path in fixed}
for base in ("BiliSwiftApp", "Packages/BiliCore/Sources", "Packages/BiliCore/Tests"):
    paths.update((root / base).rglob("*.swift"))
for ext in ("swift", "py", "sh"):
    paths.update((root / "Tests").glob("*." + ext))
with NamedTemporaryFile(dir=root, suffix=".tmp", delete=False) as f:
    dest = Path(f.name)
try:
    with ZipFile(dest, "w", compression=ZIP_DEFLATED, compresslevel=9) as z:
        for file in sorted(paths):
            rel = file.relative_to(root)
            if (file.resolve() != file or not file.is_file()
                    or any(n.startswith(".") or n == "xcuserdata" for n in rel.parts)):
                raise ValueError(f"Refusing unexpected path {rel}")
            payload = file.read_bytes()
            if any(token in payload for token in (
                b"/Us" + b"ers/", b"-----BEGIN " + b"PRIVATE KEY-----", b"-----BEGIN " + b"RSA PRIVATE KEY-----"
            )):
                raise ValueError(f"Check personal paths and credentials in {rel}")
            info = ZipInfo("BiliSwift/" + rel.as_posix(), date_time=(2026, 1, 1, 0, 0, 0))
            info.create_system = 3
            mode = 0o755 if file.suffix in {".py", ".sh"} else 0o644
            info.external_attr = (stat.S_IFREG | mode) << 16
            z.writestr(info, payload, compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(dest) as z:
        if len(z.namelist()) != len(paths) or z.testzip() is not None:
            raise RuntimeError("Archive verification failed")
    os.replace(dest, archive)
    print(f"{archive.name}  {len(paths)} files  {archive.stat().st_size} bytes")
finally:
    if dest.exists():
        dest.unlink()
