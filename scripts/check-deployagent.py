"""Check the D8 marker in the Fast Deploy JAR embedded in adb."""

from io import BytesIO
import json
import re
import sys
from zipfile import BadZipFile, ZipFile


def agent_dex(adb: bytes) -> bytes:
    # jar --no-manifest writes a single entry and a 22-byte end record
    # without a comment. adb itself can also contain ZIP signature constants.
    for end in re.finditer(rb"PK\x05\x06.{16}\x00\x00", adb, re.DOTALL):
        try:
            with ZipFile(BytesIO(adb[: end.end()])) as archive:
                if archive.namelist() == ["classes.dex"]:
                    return archive.read("classes.dex")
        except BadZipFile:
            continue
    raise ValueError("Missing or corrupt Fast Deploy JAR in adb")


dex = agent_dex(sys.stdin.buffer.read())
marker = re.search(rb"~~D8(\{[^\x00]+\})\x00", dex)
if not marker:
    sys.exit("Missing D8 marker in the Fast Deploy agent")
info = json.loads(marker[1])
if info.get("compilation-mode") != "release" or info.get("sha-1") == "engineering":
    sys.exit(f"Rebuild adb with a release D8 compiler. Found {info}")
