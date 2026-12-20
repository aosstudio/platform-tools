#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
python=${PYTHON:-python3}
version=$("$python" scripts/inputs.py --version)
work=$(mktemp -d "$root/out/verify.XXXXXXXX")
bin="$work/platform-tools"
exe=
export LC_ALL=C TZ=UTC HOME="$work/home" ANDROID_USER_HOME="$work/home"
export ADB_SERVER_SOCKET="localfilesystem:$work/adb.sock" ADB_MDNS=0 ADB_USB=0 ADB_EMU=0
unset ANDROID_ADB_SERVER_ADDRESS ANDROID_ADB_SERVER_PORT ADB_VENDOR_KEYS ADB_LOCAL_TRANSPORT_MAX_PORT
mkdir -p "$HOME"
if [[ $HOST_OS == windows ]]; then
    exe=.exe
    export USERPROFILE="$HOME"
    port=$("$python" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')
    export ADB_SERVER_SOCKET="tcp:localhost:$port"
fi
run_adb() {
    "$python" -c '
import subprocess
import sys

try:
    result = subprocess.run(sys.argv[2:], timeout=int(sys.argv[1]))
except subprocess.TimeoutExpired as error:
    raise SystemExit(str(error)) from None
raise SystemExit(result.returncode)
' "$1" "$bin/adb$exe" "${@:2}"
}
trap 'if [[ $HOST_OS == windows || -S "$work/adb.sock" ]]; then run_adb 10 kill-server >/dev/null 2>&1 || true; fi; rm -rf -- "$work"' EXIT
unzip -q "out/dist/aosstudio-platform-tools-$version-$HOST_TRIPLET.zip" -d "$work"
if [[ $HOST_OS == windows ]]; then
    case "$HOST_ARCH" in
        x86_64) machine=AMD64 ;;
        aarch64) machine=ARM64 ;;
        *) exit 2 ;;
    esac
    for binary in "$bin"/{adb,fastboot,mke2fs,sqlite3,etc1tool,hprof-conv,make_f2fs,make_f2fs_casefold,libexec/{img2simg,make_f2fs,make_f2fs_casefold}}.exe \
        "$bin"/{AdbWinApi,AdbWinUsbApi,libusb-1.0}.dll; do
        "${LLVM_ROOT:-/usr}/bin/llvm-readobj" --file-headers "$binary" | grep -F "Machine: IMAGE_FILE_MACHINE_$machine "
    done
elif [[ $HOST_OS == macos ]]; then
    bash "$root/build-common/scripts/check-macho.sh" "$MACOS_ARCH" "$MACOSX_DEPLOYMENT_TARGET" \
        "$bin"/{adb,fastboot,mke2fs,sqlite3,etc1tool,hprof-conv,libexec/{img2simg,make_f2fs,make_f2fs_casefold},lib64/libusb-1.0.0.dylib}
elif [[ $HOST_ARCH == x86_64 ]]; then
    bash "$root/build-common/scripts/check-x86-64-baseline.sh" "$bin"
else
    for command in adb fastboot mke2fs sqlite3 etc1tool hprof-conv libexec/{img2simg,make_f2fs,make_f2fs_casefold}; do
        readelf --file-header "$bin/$command" | grep -E 'Machine:[[:space:]]+AArch64$' >/dev/null
    done
fi
grep -Fx "Pkg.Revision=$version" "$bin/source.properties"
"$python" scripts/check-deployagent.py < "$bin/adb$exe"
test -s "$bin/licenses/AOSP"
test -s "$bin/licenses/external-f2fs-tools-COPYING"
test -s "$bin/licenses/external-libusb-COPYING"
for command in adb fastboot make_f2fs make_f2fs_casefold mke2fs sqlite3 etc1tool hprof-conv; do
    test -x "$bin/$command$exe"
done
if [[ $HOST_OS == macos && $MACOS_ARCH == x86_64 && $(uname -m) == arm64 ]] &&
        ! arch -x86_64 /usr/bin/true 2>/dev/null; then
    printf '%s\n' 'Verified x86-64 Mach-O files. Runtime checks require an Intel Mac or Rosetta.'
    exit 0
fi

"$bin/adb$exe" version | grep -F "Version $version-aosstudio-android17-r1"
"$bin/fastboot$exe" --version | grep -F "fastboot version $version-aosstudio-android17-r1"
run_adb 15 start-server
run_adb 10 server-status | grep -F "version: \"$version\""
run_adb 10 devices > "$work/devices.txt"
grep -Fx 'List of devices attached' "$work/devices.txt"
run_adb 10 kill-server

dd if=/dev/null of="$work/ext4.img" bs=1048576 seek=32 count=0 2>/dev/null
MKE2FS_CONFIG="$bin/mke2fs.conf" "$bin/mke2fs$exe" -F -t ext4 "$work/ext4.img"
if [[ $HOST_OS == macos || $HOST_OS == windows ]]; then
    test "$(od -An -j1080 -N2 -tx1 "$work/ext4.img" | tr -d ' \n')" = 53ef
else
    test "$(blkid -p -s TYPE -o value "$work/ext4.img")" = ext4
fi
for format in make_f2fs make_f2fs_casefold; do
    dd if=/dev/null of="$work/$format.img" bs=1048576 seek=128 count=0 2>/dev/null
    "$bin/$format$exe" -t 0 "$work/$format.img" > "$work/$format.log"
    grep -F 'format successful' "$work/$format.log"
    if [[ $HOST_OS == macos || $HOST_OS == windows ]]; then
        test "$(od -An -j1024 -N4 -tx1 "$work/$format.img" | tr -d ' \n')" = 1020f5f2
    else
        test "$(blkid -p -s TYPE -o value "$work/$format.img")" = f2fs
    fi
done
grep -F 'with casefolding' "$work/make_f2fs_casefold.log"
touch "$work/f2fs.sparse"
"$bin/make_f2fs$exe" -S 134217728 -g android "$work/f2fs.sparse" > "$work/f2fs.sparse.log"
test "$(od -An -N4 -tx1 "$work/f2fs.sparse" | tr -d ' \n')" = 3aff26ed
# The first raw chunk contains the F2FS superblock, 1024 bytes into the image.
test "$(od -An -j1064 -N4 -tx1 "$work/f2fs.sparse" | tr -d ' \n')" = 1020f5f2

"$bin/sqlite3$exe" ':memory:' 'SELECT upper(char(233));' | grep -Fx É
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR4nGOQqDgARwzEcQAX0hUB99fHIwAAAABJRU5ErkJggg==' |
    base64 -d > "$work/input.png"
"$bin/etc1tool$exe" "$work/input.png" -o "$work/encoded.pkm"
"$bin/etc1tool$exe" "$work/encoded.pkm" --decode -o "$work/decoded.png"
test "$(od -An -j16 -N8 -tx1 "$work/decoded.png" | tr -d ' \n')" = 0000000400000004

printf 'JAVA PROFILE 1.0.3\0\0\0\0\x04\0\0\0\0\0\0\0\0' > "$work/sample.hprof"
printf 'JAVA PROFILE 1.0.2\0\0\0\0\x04\0\0\0\0\0\0\0\0' > "$work/expected.hprof"
"$bin/hprof-conv$exe" "$work/sample.hprof" "$work/converted.hprof"
cmp "$work/expected.hprof" "$work/converted.hprof"
printf 'Platform Tools %s package verified\n' "$version"
