"""Create an SDK-layout ZIP with normalized per-entry timestamps."""

from datetime import UTC, datetime
import os
from pathlib import Path
from shutil import copyfileobj
import stat
import sys
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


def main() -> None:
    work, output = map(Path, sys.argv[1:])
    date = datetime.fromtimestamp(int(os.environ["SOURCE_DATE_EPOCH"]), UTC)
    timestamp = (date.year, date.month, date.day, date.hour, date.minute, date.second)
    with ZipFile(output, "w", compression=ZIP_DEFLATED, compresslevel=9) as archive:
        for path in sorted((work / "platform-tools").rglob("*")):
            if not path.is_file():
                continue
            info = ZipInfo(path.relative_to(work).as_posix(), timestamp)
            info.compress_type = ZIP_DEFLATED
            info.compress_level = 9
            info.create_system = 3
            mode = path.stat().st_mode
            if os.name == "nt":
                permissions = 0o755 if path.suffix in {".exe", ".dll"} else 0o644
                mode = stat.S_IFREG | permissions
            info.external_attr = mode << 16
            with path.open("rb") as source, archive.open(info, "w") as member:
                copyfileobj(source, member)


if __name__ == "__main__":
    main()
