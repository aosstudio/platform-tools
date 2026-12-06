#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
python=${PYTHON:-python3}
jobs=${BUILD_JOBS:-8}
llvm=${LLVM_ROOT:-/usr}
cache="$root/out/inputs/tool"
case "$HOST_OS:$HOST_ARCH" in
    macos:aarch64|macos:x86_64)
        [[ $(uname -sm) == 'Darwin arm64' ]]
        if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode_$MACOS_XCODE_VERSION.app/Contents/Developer ]]; then
            export DEVELOPER_DIR=/Applications/Xcode_$MACOS_XCODE_VERSION.app/Contents/Developer
        fi
        if [[ $(/usr/bin/xcodebuild -version) != "Xcode $MACOS_XCODE_VERSION"$'\n'"Build version $MACOS_XCODE_BUILD" ]]; then
            printf 'Select Xcode %s (%s) with DEVELOPER_DIR.\n' "$MACOS_XCODE_VERSION" "$MACOS_XCODE_BUILD" >&2
            exit 1
        fi
        unset TOOLCHAINS
        export SDKROOT
        SDKROOT=$(/usr/bin/xcrun --sdk "macosx$MACOS_XCODE_VERSION" --show-sdk-path)
        export CC=/usr/bin/clang CXX=/usr/bin/clang++ BUILD_MAKE=gmake
        ;;
    linux:aarch64|linux:x86_64)
        [[ $(uname -sm) == "Linux $HOST_ARCH" ]]
        case "$HOST_ARCH" in
            x86_64) baseline=-march=x86-64 ;;
            aarch64) baseline=-march=armv8-a ;;
        esac
        case "$HOST_LIBC" in
            gnu)
                cpp_headers="$llvm/lib/llvm-22/include/c++/v1"
                libdir="$llvm/lib/$HOST_TRIPLET"
                llvm_ar='llvm-ar-21'
                ;;
            musl)
                cpp_headers="$llvm/include/c++/v1"
                libdir="$llvm/lib"
                llvm_ar="$llvm/lib/llvm21/bin/llvm-ar"
                ;;
            *) exit 2 ;;
        esac
        test -f "$cpp_headers/vector"
        test -f "$libdir/libc++.a"
        export CC=clang-21 CXX=clang++-21 BUILD_MAKE=make
        ;;
    *) exit 2 ;;
esac
version=$("$python" scripts/inputs.py --version)
name="aosstudio-platform-tools-$version-$HOST_TRIPLET"
umask 022
work=$(mktemp -d "$root/out/build.XXXXXXXX")
trap 'if (( $? == 0 )); then rm -rf -- "$work"; else printf "Build files kept at %s\n" "$work" >&2; fi' EXIT
export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1 TMPDIR="$work/tmp"
SOURCE_DATE_EPOCH=$("$python" scripts/inputs.py --source-epoch)
if [[ $HOST_OS == macos ]]; then
    ARCHIVE_DATE=$(date -ur "$SOURCE_DATE_EPOCH" '+%FT%TZ')
else
    ARCHIVE_DATE=$(date --utc --date="@$SOURCE_DATE_EPOCH" '+%FT%TZ')
fi
export SOURCE_DATE_EPOCH ARCHIVE_DATE
export JAVA_HOME="$work/jdk"
unset JDK_JAVA_OPTIONS JAVA_TOOL_OPTIONS _JAVA_OPTIONS CLASSPATH
source_dir="$work/source"
package="$work/platform-tools"
licenses="$package/licenses"
mkdir -p "$TMPDIR" "$JAVA_HOME" "$source_dir" "$licenses" "$work/generated" \
    "$work/tools" "$root/out/dist"

"$python" scripts/inputs.py --source "$source_dir"
if [[ $HOST_OS == macos ]]; then
    patch -f -F 0 -p1 -d "$source_dir/packages/modules/adb" -i "$root/native/adb-macos-format.patch"
    patch -f -F 0 -p1 -d "$source_dir/system/core/libsparse" -i "$root/native/libsparse-macos-hole.patch"
fi
tar -xzf "$cache/$JDK_ASSET" -C "$JAVA_HOME"
tar -xzf "$cache/$GO_ASSET" -C "$work/tools"
bootstrap="aosstudio-aosp-host-tools-bootstrap-17.0.0_r1-$BUILD_TRIPLET"
generators="aosstudio-aosp-host-tools-generators-17.0.0_r1-$BUILD_TRIPLET"
java_tools="aosstudio-aosp-host-tools-java-17.0.0_r1"
for archive in "$bootstrap" "$generators" "$java_tools"; do
    tar -xzf "$cache/$archive.tar.gz" -C "$work/tools"
done
bootstrap="$work/tools/$bootstrap/bin"
generators="$work/tools/$generators/bin"
java_tools="$work/tools/$java_tools/bin"
protoc="$work/tools/protoc"
install -m 0755 "$cache/$PROTOC_ASSET" "$protoc"
export PATH="$work/tools/go/bin:$JAVA_HOME/bin:$PATH"
export GOCACHE="$work/go-cache" GOPATH="$work/gopath" GOPROXY=off GOTOOLCHAIN=local GOWORK=off GOAMD64=v1 CGO_ENABLED=0
(
    cd "$source_dir/build/soong"
    # The extracted Soong snapshot has no VCS metadata of its own.
    go build -buildvcs=false -trimpath -o "$work/tools/symbol_inject" ./symbol_inject/cmd
)
mkdir "$work/release"
(
    cd "$source_dir"
    "$bootstrap/release-config" --quiet --product sdk --release cp2a --variant userdebug \
        --out_dir "$work/release" --map build/release/release_config_map.textproto
)
bash scripts/resource-flags.sh "$source_dir" "$work" "$generators/aconfig" \
    "$work/release/release_config-sdk-cp2a.varmk"
printf '#define PLATFORM_TOOLS_VERSION "%s"\n' "$version" > "$work/generated/platform_tools_version.h"
bash scripts/deployagent.sh "$source_dir" "$work" "$protoc" "$java_tools/metalava" \
    "$cache/aosstudio-r8-9.5.29-agp.jar"

rust_archives=("rustc-1.93.0-$RUST_HOST_TRIPLET" "cargo-1.93.0-$RUST_HOST_TRIPLET"
    "rust-std-1.93.0-$RUST_HOST_TRIPLET")
if [[ $RUST_TRIPLET != "$RUST_HOST_TRIPLET" ]]; then
    rust_archives+=("rust-std-1.93.0-$RUST_TRIPLET")
fi
for archive in "${rust_archives[@]}"; do
    tar -xJf "$cache/$archive.tar.xz" -C "$work/tools"
    bash "$work/tools/$archive/install.sh" --prefix="$work/tools/rust" --disable-ldconfig >/dev/null
done
export PATH="$work/tools/rust/bin:$PATH"
export CARGO_HOME="$work/cargo" CARGO_TARGET_DIR="$work/cargo-target"
cargo_target=$(printf '%s' "$RUST_TRIPLET" | tr '[:lower:]-' '[:upper:]_')
export "CARGO_TARGET_${cargo_target}_LINKER=$CC"
export RUSTFLAGS="--remap-path-prefix=$work=/build"
if [[ $HOST_OS == macos ]]; then
    # Retain unstripped host proc macros with Xcode 27's strip.
    # https://github.com/rust-lang/rust/issues/157750
    export CARGO_PROFILE_RELEASE_BUILD_OVERRIDE_STRIP=none
    RUSTFLAGS+=' -Clink-arg=-Wl,-S'
fi
if [[ $HOST_ARCH == x86_64 ]]; then
    RUSTFLAGS+=' -C target-cpu=x86-64'
fi
"$python" scripts/crates.py "$work/vendor" "$licenses"
mkdir "$CARGO_HOME"
cat > "$CARGO_HOME/config.toml" <<EOF_CARGO
[source.crates-io]
replace-with = "vendor"

[source.vendor]
directory = "$work/vendor"
EOF_CARGO
mdns="$source_dir/packages/modules/adb/client/adbmdns"
cp -- locks/Cargo.toml locks/Cargo.lock "$mdns/"
cargo_args=(build --frozen --release --jobs "$jobs" --manifest-path "$mdns/Cargo.toml")
if [[ $HOST_OS == macos ]]; then
    cargo_args+=(--target "$RUST_TRIPLET")
    mdns_archive="$CARGO_TARGET_DIR/$RUST_TRIPLET/release/libadbmdns_bridge.a"
else
    mdns_archive="$CARGO_TARGET_DIR/release/libadbmdns_bridge.a"
fi
cargo "${cargo_args[@]}"

native_flags=("-ffile-prefix-map=$work=/build")
if [[ $HOST_OS == macos ]]; then
    tar -xzf "$cache/libpng-1.6.59.tar.gz" -C "$work"
    tar -xzf "$cache/icu4c-78.1-sources.tgz" -C "$work" icu/LICENSE icu/source/common/unicode icu/source/i18n/unicode
    cmake_flags=(
        "-DCMAKE_OSX_ARCHITECTURES=$MACOS_ARCH"
        "-DCMAKE_OSX_SYSROOT=$SDKROOT"
        "-DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET"
        "-DCMAKE_C_FLAGS=${native_flags[*]}"
        "-DCMAKE_CXX_FLAGS=${native_flags[*]}"
        "-DCMAKE_EXE_LINKER_FLAGS=-Wl,-S"
        "-DCMAKE_SHARED_LINKER_FLAGS=-Wl,-S"
        "-DZLIB_LIBRARY=$SDKROOT/usr/lib/libz.tbd"
        "-DZLIB_INCLUDE_DIR=$SDKROOT/usr/include"
        "-DEXPAT_LIBRARY=$SDKROOT/usr/lib/libexpat.tbd"
        "-DEXPAT_INCLUDE_DIR=$SDKROOT/usr/include"
    )
    native_flags+=(-arch "$MACOS_ARCH" -isysroot "$SDKROOT")
else
    mkdir "$work/runtime"
    (
        cd "$work/runtime"
        printf 'CREATE libc++.a\nADDLIB %s/libc++.a\nADDLIB %s/libc++abi.a\nADDLIB %s/libunwind.a\nSAVE\nEND\n' \
            "$libdir" "$libdir" "$libdir" | "$llvm_ar" -M
    )
    native_flags=("$baseline" "${native_flags[@]}")
    if [[ $HOST_LIBC == musl ]]; then
        native_flags+=(-D_LARGEFILE64_SOURCE -DANDROID_HOST_MUSL)
    fi
    cmake_flags=(
        "-DCMAKE_C_FLAGS=${native_flags[*]}"
        "-DCMAKE_CXX_FLAGS=${native_flags[*]} -stdlib=libc++ -nostdinc++ -isystem \"$cpp_headers\""
        "-DCMAKE_EXE_LINKER_FLAGS=-L\"$work/runtime\" -static-libstdc++"
    )
fi
cmake -S native -B "$work/native" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF "-DCMAKE_MAKE_PROGRAM=$bootstrap/ninja" \
    "${cmake_flags[@]}" -DCMAKE_CXX_FLAGS_RELEASE='-O2 -DNDEBUG' "-DADB_MDNS_ARCHIVE=$mdns_archive" \
    "-DAOSP_SOURCE=$source_dir" "-DAOSP_WORK=$work" "-DAOSP_JDK=$JAVA_HOME" "-DAOSP_PROTOC=$protoc"
cmake --build "$work/native" --parallel "$jobs"
cmake --install "$work/native" --prefix "$package"
for tool in adb fastboot; do
    "$work/tools/symbol_inject" -s soong_build_number -from 'SOONG BUILD NUMBER PLACEHOLDER' \
        -v aosstudio-android17-r1 -i "$package/$tool" -o "$work/$tool"
    install -m 0755 "$work/$tool" "$package/$tool"
    if [[ $HOST_OS == macos ]]; then
        codesign --force --sign - --timestamp=none "$package/$tool"
    fi
done
bash scripts/filesystems.sh "$source_dir" "$work" "$package" "$jobs" "${native_flags[@]}"

install -m 0644 "$source_dir/build/soong/licenses/LICENSE" "$licenses/AOSP"
for project in external/{abseil-cpp,avb/libavb,boringssl,boringssl/src,brotli,e2fsprogs,f2fs-tools,fmtlib,libusb,lz4/lib,openscreen,openscreen/third_party/abseil/src,protobuf,sqlite,sqlite/android,sqlite/dist,zstd} \
    frameworks/base/libs/androidfw packages/modules/adb system/{core,incremental_delivery,libbase,libziparchive,logging}; do
    for notice in "$source_dir/$project"/{LICENSE*,NOTICE*,COPYING*,COPYRIGHT*}; do
        [[ -f "$notice" ]] || continue
        install -m 0644 "$notice" "$licenses/${project//\//-}-${notice##*/}"
    done
done
for notice in "$work/tools/rustc-1.93.0-$RUST_HOST_TRIPLET"/*LICENSE*; do
    install -m 0644 "$notice" "$licenses/Rust-${notice##*/}"
done
if [[ $HOST_OS == macos ]]; then
    install -m 0644 "$work/libpng-1.6.59/LICENSE" "$licenses/libpng"
    install -m 0644 "$work/icu/LICENSE" "$licenses/icu"
elif [[ $HOST_LIBC == gnu ]]; then
    for library in libc++-22-dev libc++abi-22-dev libunwind-22-dev; do
        install -m 0644 "$llvm/share/doc/$library/copyright" "$licenses/$library"
    done
    for library in zlib1g-dev libexpat1-dev libpng-dev libicu-dev; do
        install -m 0644 "/usr/share/doc/$library/copyright" "$licenses/$library"
    done
else
    install -m 0644 "$cache"/alpine-*-LICENSE "$licenses/"
fi
printf 'Pkg.UserSrc=false\nPkg.Revision=%s\n' "$version" > "$package/source.properties"
"$python" scripts/package.py "$work" "$work/$name.zip"
mv -- "$work/$name.zip" "$root/out/dist/$name.zip"
printf '%s\n' "$root/out/dist/$name.zip"
