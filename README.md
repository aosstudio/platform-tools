# AOSStudio Platform Tools

AOSStudio Platform Tools provides source-built device and filesystem utilities, including ADB and Fastboot. It installs as the SDK's `platform-tools` package.

## Build targets

- `x86_64-linux-gnu` (glibc 2.38 or later)
- `x86_64-linux-musl`
- `aarch64-linux-gnu` (glibc 2.38 or later)
- `aarch64-linux-musl`
- `aarch64-macos`
- `x86_64-macos`
- `x86_64-windows`
- `aarch64-windows`

The macOS packages support macOS 12 or later. The Windows build targets Windows 10 or later. See the [build guide](docs/build.md) for prerequisites and commands.

The terms in [LICENSE](LICENSE) cover the project build scripts, workflows, and documentation. Upstream tools and dependencies retain their respective licenses and notices.
