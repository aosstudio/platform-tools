#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
python=${PYTHON:-python3}
jobs=${BUILD_JOBS:-8}
llvm=${LLVM_ROOT:-/usr}
cache="$root/out/inputs/tool"
exe=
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
    windows:aarch64|windows:x86_64)
        exe=.exe
        export PATH="$llvm/bin:$PATH"
        export CC CXX AR RANLIB BUILD_MAKE=make WINDOWS_ICU_REPO=clang64
        CC=$(command -v clang.exe)
        CXX=$(command -v clang++.exe)
        AR=$(command -v llvm-ar.exe)
        RANLIB=$(command -v llvm-ranlib.exe)
        [[ $("$CC" -dumpmachine) == "$HOST_ARCH"-w64-windows-gnu ]]
        if [[ $HOST_ARCH == aarch64 ]]; then
            WINDOWS_ICU_REPO=clangarm64
        fi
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
elif [[ $HOST_OS == windows ]]; then
    usb="$source_dir/development/host/windows/usb"
    find "$usb/api" "$usb/winusb" \( -name '*.h' -o -name '*.cpp' \) -exec sed -i 's/\r$//' {} +
    patch -f -F 0 -p1 -d "$usb" -i "$root/native/adb-windows-usb.patch"
    patch -f -F 0 -p1 -d "$source_dir/packages/modules/adb" -i "$root/native/adb-windows-stat.patch"
    patch -f -F 0 -p1 -d "$source_dir/packages/modules/adb" -i "$root/native/adb-windows-mingw.patch"
    patch -f -F 0 -p1 -d "$source_dir/external/e2fsprogs" -i "$root/native/e2fsprogs-windows-buffered-io.patch"
fi
tar -xzf "$cache/$JDK_ASSET" -C "$JAVA_HOME"
if [[ $HOST_OS == windows ]]; then
    unzip -q "$cache/$GO_ASSET" -d "$work/tools"
else
    tar -xzf "$cache/$GO_ASSET" -C "$work/tools"
fi
java_tools="aosstudio-aosp-host-tools-java-17.0.0_r1"
tar -xzf "$cache/$java_tools.tar.gz" -C "$work/tools"
java_tools="$work/tools/$java_tools/bin"
protoc="$work/tools/protoc$exe"
install -m 0755 "$cache/$PROTOC_ASSET" "$protoc"
export PATH="$work/tools/go/bin:$JAVA_HOME/bin:$PATH"
export GOCACHE="$work/go-cache" GOPATH="$work/gopath" GOPROXY=off GOTOOLCHAIN=local GOWORK=off GOAMD64=v1 CGO_ENABLED=0
(
    cd "$source_dir/build/soong"
    # The extracted Soong snapshot has no VCS metadata of its own.
    go build -buildvcs=false -trimpath -o "$work/tools/symbol_inject$exe" ./symbol_inject/cmd
)
tar -xf "$root/out/resource-flags.tar" -C "$work"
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
    if [[ $HOST_OS == windows ]]; then
        for component in "$work/tools/$archive"/{rustc,cargo,rust-std-"$RUST_TRIPLET"}; do
            [[ -d $component ]] || continue
            mkdir -p "$work/tools/rust"
            cp -a "$component/." "$work/tools/rust/"
        done
    else
        bash "$work/tools/$archive/install.sh" --prefix="$work/tools/rust" --disable-ldconfig >/dev/null
    fi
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
vendor="$work/vendor"
if [[ $HOST_OS == windows ]]; then
    vendor=$(cygpath -am "$vendor")
fi
cat > "$CARGO_HOME/config.toml" <<EOF_CARGO
[source.crates-io]
replace-with = "vendor"

[source.vendor]
directory = "$vendor"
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
cmake_source=$source_dir
cmake_work=$work
cmake_jdk=$JAVA_HOME
cmake_protoc=$protoc
cmake_mdns=$mdns_archive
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
elif [[ $HOST_OS == windows ]]; then
    bash scripts/windows-deps.sh "$work" "$cache" "$licenses" "$jobs"
    cmake_source=$(cygpath -am "$source_dir")
    cmake_work=$(cygpath -am "$work")
    cmake_jdk=$(cygpath -am "$JAVA_HOME")
    cmake_protoc=$(cygpath -am "$protoc")
    cmake_mdns=$(cygpath -am "$mdns_archive")
    deps="$cmake_work/deps"
    icu="$cmake_work/$WINDOWS_ICU_REPO"
    # C++ headers contribute the compiler installation path to DWARF.
    windows_llvm=$(cygpath -am "$llvm")
    native_flags=("-ffile-prefix-map=$cmake_work=/build")
    windows_debug_flags="-fdebug-prefix-map=\"$windows_llvm=/toolchain\""
    cmake_flags=(
        "-DCMAKE_C_COMPILER:FILEPATH=$(cygpath -am "$CC")"
        "-DCMAKE_CXX_COMPILER:FILEPATH=$(cygpath -am "$CXX")"
        "-DCMAKE_OBJECT_PATH_MAX=180"
        "-DCMAKE_C_FLAGS=${native_flags[*]} $windows_debug_flags"
        "-DCMAKE_CXX_FLAGS=${native_flags[*]} $windows_debug_flags"
        "-DCMAKE_PREFIX_PATH=$deps;$icu"
        "-DZLIB_LIBRARY=$deps/lib/libzs.a"
        "-DZLIB_INCLUDE_DIR=$deps/include"
        "-DICU_INCLUDE_DIR=$icu/include"
        "-DICU_I18N_LIBRARY_RELEASE=$icu/lib/libicuin.a"
        "-DICU_UC_LIBRARY_RELEASE=$icu/lib/libicuuc.a"
        "-DICU_DATA_LIBRARY_RELEASE=$icu/lib/libicudt.a"
    )
    bash scripts/filesystems.sh "$source_dir" "$work" "$package" "$jobs" "${native_flags[@]}"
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
        "-DCMAKE_EXE_LINKER_FLAGS=-L\"$work/runtime\" -static-libstdc++ -static-libgcc"
    )
fi
cmake -S native -B "$work/native" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF \
    "${cmake_flags[@]}" -DCMAKE_CXX_FLAGS_RELEASE='-O2 -DNDEBUG' "-DADB_MDNS_ARCHIVE=$cmake_mdns" \
    "-DAOSP_SOURCE=$cmake_source" "-DAOSP_WORK=$cmake_work" "-DAOSP_JDK=$cmake_jdk" "-DAOSP_PROTOC=$cmake_protoc"
cmake --build "$work/native" --parallel "$jobs"
cmake --install "$work/native" --prefix "$package"
if [[ $HOST_OS == windows ]]; then
    go build -buildvcs=false -trimpath -o "$package/make_f2fs.exe" native/make-f2fs.go
    install -m 0755 "$package/make_f2fs.exe" "$package/make_f2fs_casefold.exe"
fi
for tool in "adb$exe" "fastboot$exe"; do
    "$work/tools/symbol_inject$exe" -s soong_build_number -from 'SOONG BUILD NUMBER PLACEHOLDER' \
        -v aosstudio-android17-r1 -i "$package/$tool" -o "$work/$tool"
    install -m 0755 "$work/$tool" "$package/$tool"
    if [[ $HOST_OS == macos ]]; then
        codesign --force --sign - --timestamp=none "$package/$tool"
    fi
done
if [[ $HOST_OS != windows ]]; then
    bash scripts/filesystems.sh "$source_dir" "$work" "$package" "$jobs" "${native_flags[@]}"
fi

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
elif [[ $HOST_OS == windows ]]; then
    install -m 0644 "$source_dir/development/host/windows/usb/NOTICE" "$licenses/adb-windows-usb"
    install -m 0644 "$work/tools/go/LICENSE" "$licenses/Go-LICENSE"
    install -m 0644 "$work/tools/go/PATENTS" "$licenses/Go-PATENTS"
    llvm_root=$(cd -- "$(dirname -- "$CC")/.." && pwd)
    install -m 0644 "$llvm_root/LICENSE.TXT" "$licenses/llvm-mingw"
elif [[ $HOST_LIBC == gnu ]]; then
    install -m 0644 /usr/share/common-licenses/GPL-3 "$licenses/"
    for library in libc++-22-dev libc++abi-22-dev libunwind-22-dev; do
        install -m 0644 "$llvm/share/doc/$library/copyright" "$licenses/$library"
    done
    for library in libgcc-s1 zlib1g-dev libexpat1-dev libpng-dev libicu-dev; do
        install -m 0644 "/usr/share/doc/$library/copyright" "$licenses/$library"
    done
else
    install -m 0644 "$cache"/alpine-*-LICENSE "$licenses/"
fi
printf 'Pkg.UserSrc=false\nPkg.Revision=%s\n' "$version" > "$package/source.properties"
"$python" scripts/package.py "$work" "$work/$name.zip"
mv -- "$work/$name.zip" "$root/out/dist/$name.zip"
printf '%s\n' "$root/out/dist/$name.zip"
