"""Archive helpers that scripts/runpod-sync.ps1 runs on the Pod (standard library only).

Windows' own tar.exe (bsdtar 3.8.9) crashes on Japanese file names, so the Windows script sends a ZIP
written by .NET with UTF-8 names, and receives one written here.

    python3.11 pod_transfer.py unpack <archive.zip> <library>
    python3.11 pod_transfer.py pack-lrc <library> <folder name> <archive.zip>

`unpack` refuses absolute paths, drive letters and `..`, so an archive cannot write outside the
library. It keeps each file's time from the archive: the next upload of an unchanged song gets the
same size and time, so LyricLoom's work cache on the Pod is reused. `pack-lrc` stores only `*.lrc`
files (not LyricLoom's `.lrc.bak` copies) with names relative to the library.
"""
from __future__ import annotations

import argparse
import os
import shutil
import sys
import time
import zipfile
from pathlib import Path, PurePosixPath


def _safe_parts(name: str) -> tuple[str, ...]:
    """The path parts of an archive member, or ValueError when it would leave the destination."""
    clean = name.replace("\\", "/")
    parts = PurePosixPath(clean).parts
    if (not parts or clean.startswith("/") or ":" in parts[0]
            or any(p in ("", ".", "..") for p in parts)):
        raise ValueError(f"unsafe path in archive: {name!r}")
    return parts


def unpack(archive: Path, dest: Path) -> int:
    dest.mkdir(parents=True, exist_ok=True)
    dest = dest.resolve()
    count = 0
    with zipfile.ZipFile(archive) as z:
        members = [(info, _safe_parts(info.filename)) for info in z.infolist()]   # check all first
        for info, parts in members:
            target = dest.joinpath(*parts)
            if info.is_dir() or info.filename.endswith(("/", "\\")):
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            part = target.with_name(target.name + ".lyricloom-part")
            with z.open(info) as src, open(part, "wb") as out:
                shutil.copyfileobj(src, out, 1 << 20)
            os.replace(part, target)
            stamp = time.mktime(info.date_time + (0, 0, -1))
            os.utime(target, (stamp, stamp))
            count += 1
    return count


def pack_lrc(library: Path, folder: str, archive: Path) -> int:
    _safe_parts(folder)
    root = library.resolve()
    base = (root / folder).resolve()
    if root not in base.parents:
        raise ValueError(f"{folder!r} is not inside {root}")
    count = 0
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as z:
        if base.is_dir():
            for path in sorted(base.rglob("*.lrc")):
                if path.is_file() and not path.is_symlink():
                    z.write(path, path.relative_to(root).as_posix())
                    count += 1
    return count


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    u = sub.add_parser("unpack")
    u.add_argument("archive", type=Path)
    u.add_argument("dest", type=Path)
    p = sub.add_parser("pack-lrc")
    p.add_argument("library", type=Path)
    p.add_argument("folder")
    p.add_argument("archive", type=Path)
    args = parser.parse_args(argv)
    try:
        if args.command == "unpack":
            print(f"unpacked {unpack(args.archive, args.dest)} files")
        else:
            print(f"packed {pack_lrc(args.library, args.folder, args.archive)} lyrics files")
    except (ValueError, OSError, zipfile.BadZipFile) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
