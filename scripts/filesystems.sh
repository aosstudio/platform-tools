#!/usr/bin/env bash
set -euo pipefail

source_dir=$1
work=$2
package=$3
jobs=$4
shift 4
scripts=$(cd -- "$(dirname -- "$0")" && pwd)
e2fs="$work/e2fs"
mkdir "$e2fs" "$work/f2fs"
exe=
if [[ $HOST_OS == windows ]]; then
    exe=.exe
fi
(
    cd "$e2fs"
    configure_args=()
    if [[ $HOST_OS == macos ]]; then
        export LDFLAGS="-arch $MACOS_ARCH -Wl,-S"
        if [[ $HOST_ARCH == x86_64 ]]; then
            configure_args=(--build=aarch64-apple-darwin --host=x86_64-apple-darwin)
        fi
    elif [[ $HOST_OS == windows ]]; then
        # Fastboot supplies the packaged config through MKE2FS_CONFIG.
        # Keep the upstream standalone fallback independent of the MSYS site defaults.
        export CONFIG_SITE=/dev/null
        configure_args=("--build=$("$source_dir/external/e2fsprogs/config/config.guess")"
            "--host=$HOST_ARCH-w64-mingw32" --sysconfdir=/etc)
        export LDFLAGS="-static -Wl,--no-insert-timestamp"
    fi
    CFLAGS="-O2 $*" "$source_dir/external/e2fsprogs/configure" "${configure_args[@]+"${configure_args[@]}"}" \
        --enable-libblkid --enable-libuuid --disable-nls --disable-uuidd \
        --disable-e2initrd-helper --disable-defrag --disable-fuse2fs
    if [[ $HOST_OS == windows ]]; then
        "$BUILD_MAKE" -j"$jobs" subs
        for library in et uuid blkid e2p ext2fs support; do
            "$BUILD_MAKE" -j"$jobs" -C "lib/$library"
        done
    else
        "$BUILD_MAKE" -j"$jobs" libs
    fi
    "$BUILD_MAKE" -j"$jobs" -C misc mke2fs
)
install -m 0755 "$e2fs/misc/mke2fs$exe" "$package/mke2fs$exe"
install -m 0644 "$source_dir/system/extras/ext4_utils/mke2fs.conf" "$package/mke2fs.conf"
if [[ $HOST_OS == windows ]]; then
    exit 0
fi

f2fs="$source_dir/external/f2fs-tools"
cd "$work/f2fs"
printf '#include "%s"\n#undef HAVE_SPARSE_SPARSE_H\n' "$f2fs/include/android_config.h" > android_config.h
common=("$@" -O2 -D_GNU_SOURCE -D_FILE_OFFSET_BITS=64 -DWITH_ANDROID
    -DF2FS_MAJOR_VERSION=1 -DF2FS_MINOR_VERSION=16
    -DF2FS_TOOLS_DATE='"2023-04-11"' -DF2FS_TOOLS_VERSION='"1.16.0"'
    -I"$work/f2fs" -I"$f2fs/include" -I"$f2fs/fsck" -I"$f2fs/mkfs" -I"$e2fs/lib"
    -I"$source_dir/external/e2fsprogs/lib")
for file in lib/libf2fs.c lib/libf2fs_zoned.c lib/nls_utf8.c mkfs/f2fs_format.c mkfs/f2fs_format_utils.c; do
    "$CC" "${common[@]}" -DWITH_BLKDISCARD -c "$f2fs/$file" -o "${file##*/}.o"
done
"$CC" "${common[@]}" -c "$f2fs/lib/libf2fs_io.c" -o libf2fs_io.c.o
for variant in make_f2fs make_f2fs_casefold; do
    variant_flags=()
    if [[ $variant == make_f2fs_casefold ]]; then
        variant_flags=(-DCONF_CASEFOLD -DCONF_PROJID)
    fi
    "$CC" "${common[@]}" "${variant_flags[@]+"${variant_flags[@]}"}" -c "$f2fs/mkfs/f2fs_format_main.c" -o "$variant-main.o"
    if [[ $HOST_OS == macos ]]; then
        "$CC" -arch "$MACOS_ARCH" -Wl,-S ./*.c.o "$variant-main.o" "$e2fs/lib/libuuid.a" -o "$package/libexec/$variant"
    else
        "$CC" ./*.c.o "$variant-main.o" "$e2fs/lib/libuuid.a" -o "$package/libexec/$variant"
    fi
    install -m 0755 "$scripts/make-f2fs.sh" "$package/$variant"
done
