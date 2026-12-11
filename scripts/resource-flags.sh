#!/bin/bash
set -euo pipefail
shopt -s nullglob
root=$(cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
if [[ $(uname -sm) != 'Linux x86_64' ]] || ! getconf GNU_LIBC_VERSION >/dev/null; then
    printf 'Generate out/resource-flags.tar on Debian x86-64. See docs/build.md.\n' >&2
    exit 1
fi

export LC_ALL=C TZ=UTC
umask 022
work=$(mktemp -d "$root/out/resource-flags.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
source_dir="$work/source"
python=${PYTHON:-python3}
epoch=$("$python" scripts/inputs.py --source-epoch)
release="$work/release"
mkdir -p "$release" "$work/generated"
"$python" scripts/inputs.py --resource-flags --source "$source_dir"

bootstrap=aosstudio-aosp-host-tools-bootstrap-17.0.0_r1-x86_64-linux-gnu
generators=aosstudio-aosp-host-tools-generators-17.0.0_r1-x86_64-linux-gnu
for archive in "$bootstrap" "$generators"; do
    tar -xzf "$root/out/inputs/tool/$archive.tar.gz" -C "$work"
done
(
    cd "$source_dir"
    "$work/$bootstrap/bin/release-config" --quiet --product sdk --release cp2a --variant userdebug \
        --out_dir "$release" --map build/release/release_config_map.textproto
)
aconfig="$work/$generators/bin/aconfig"
release_flags="$release/release_config-sdk-cp2a.varmk"
prefix=aconfig_value_set-platform_build_release-
sets=$(sed -n 's/^RELEASE_ACONFIG_VALUE_SETS :=\$= //p' "$release_flags")
args=()
for item in $sets; do
    release=${item#"$prefix"}
    files=("$source_dir"/build/release/aconfig/"$release"/android.content.res/*.textproto)
    for file in "${files[@]+"${files[@]}"}"; do
        printf 'value %s\n' "$file"
        args+=(--values "$file")
    done
done
test "${#args[@]}" -gt 0
"$aconfig" create-cache --package android.content.res --container system \
    --declarations "$source_dir/frameworks/base/core/java/android/content/res/flags.aconfig" \
    --cache "$work/android-content-res.pb" --default-permission READ_ONLY --allow-read-write false \
    --force-read-only false \
    --mainline-beta-namespace-config "$source_dir/build/make/tools/aconfig/aconfig/config/mainline_beta_namespaces.json" \
    "${args[@]}"
"$aconfig" create-cpp-lib --mode force-read-only --cache "$work/android-content-res.pb" --out "$work/generated"
tar --create --format=gnu --sort=name --owner=0 --group=0 --numeric-owner \
    --mtime="@$epoch" -C "$work" --file="$work/resource-flags.tar" generated
mv -- "$work/resource-flags.tar" "$root/out/resource-flags.tar"
