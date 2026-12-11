# Build Platform Tools

Build natively on Linux x86-64 or ARM64. For glibc, use the matching digest-pinned Debian 13 image from AOSStudio JDK. Install the host tools as root in a clean container. The dependency script installs Clang and LLVM 21 from Debian Backports and Debian's development libraries.

```sh
apt-get update
apt-get install --yes --no-install-recommends ca-certificates curl git make python3 unzip util-linux xxd xz-utils
git submodule update --init
bash scripts/install-debian-deps.sh
make build
make verify
```

For musl, use the matching digest-pinned Alpine 3.24 image from AOSStudio JDK. Initialize the submodule, install dependencies with `sh scripts/install-alpine-deps.sh`, and pass `HOST_LIBC=musl` to the Make targets.

On Debian x86-64 with glibc, `make build` generates the resource flag sources when needed. For any other build host, run `make generate-resource-flags` on Debian x86-64 from the same checkout revision and copy `out/resource-flags.tar` into `out/` before building. All hosts compile the same generated C++ sources using their native toolchain.

## macOS

Build on Apple Silicon with Xcode 27.2 (27B52) and Python 3.13 or newer. Set `DEVELOPER_DIR` if Xcode is installed outside `/Applications/Xcode_27.2.app`.

```sh
brew install cmake make ninja
git submodule update --init
gmake build verify HOST_ARCH=aarch64
gmake build verify HOST_ARCH=x86_64
```

Both packages target macOS 12. They use the ARM64 editions of the locked JDK, Go and Rust compiler to run build-time commands. The Intel package is cross-compiled from Apple Silicon. Verification checks the architecture and deployment target of the Mach-O files, and runs the Intel smoke checks when Rosetta is available.

## Inputs and packaging

The `fetch` target prepares the locked inputs separately. Downloads, source extraction, intermediate builds and ZIP output use the repository's `out/` directory. Set `BUILD_JOBS` to adjust build parallelism. On Linux, set `LLVM_ROOT` to the `usr` directory of separately extracted libc++ 22, libc++abi 22 and libunwind 22 development packages when those packages are installed outside the system prefix.

The input lock records the public source revisions, archive digests, upstream toolchain and published AOSStudio dependencies. The resource flag job uses the Debian x86-64 AOSP Host Tools bootstrap and generators packages. Native builds use the shared Host Tools Java archive for Metalava and the host's Ninja. They generate the Fast Deploy helper with the AOSStudio JDK, the pinned `android.util.Log` API signature, Protobuf and D8 from the published AOSStudio R8 release. A standalone Cargo build compiles ADB's mDNS bridge from the pinned sources and crate lock. Review new Nightly assets before updating their pinned digests. [Input lock](../locks/inputs.json)

Linux builds target the x86-64 or ARMv8-A baseline. Native and Rust builds remap temporary paths. Archive timestamps come from the committer timestamp of the locked Android 17.0.0 r1 manifest. [Manifest commit](https://android.googlesource.com/platform/manifest/+/5bc9a7ce1cd78dd53613bbfd0ebf506e1e4adb0f)

The output is `out/dist/aosstudio-platform-tools-37.0.0-<host-triplet>.zip`. Nightly publishes the ZIP under its original filename. Extract it into an SDK root to put the utilities under `platform-tools/`. The ZIP carries upstream notices. The Linux build links libusb dynamically and locates it next to the tools under `lib64/`. The Linux host provides the matching C library and the GNU C++ runtime used by SQLite's ICU dependency. On macOS, ADB uses the Darwin libusb backend bundled in `lib64/`, and SQLite uses the system ICU library.

The F2FS entry points support Fastboot's `-S` mode through two separate programs in `libexec/`. The GPL formatter writes a filesystem image, then AOSP's `img2simg -s` converts its allocated ranges into Android sparse format. The scripts in this repository and the source locations in the input lock provide the build instructions and exact corresponding upstream source for F2FS, e2fsprogs and libusb.

The package verification starts and stops ADB on a fresh local socket, checks Fastboot's version, formats disposable ext4 and F2FS images, checks sparse F2FS output, exercises SQLite Unicode support and converts ETC1 and HPROF samples.

## GitHub Actions

The manual Build workflow has a checkbox for each ABI. Only `x86_64-linux-gnu` is checked by default. Check `all` to build every ABI. A single Debian x86-64 job generates resource flags for all selected builds. Both macOS builds use `xcode-27`. A successful run on `main` publishes the selected ZIPs to Nightly. [Build workflow](../.github/workflows/build.yml)
