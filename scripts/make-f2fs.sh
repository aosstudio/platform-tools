#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")" && pwd)
formatter="$root/libexec/${0##*/}"
if (( $# == 0 )); then
    exec "$formatter"
fi
original=("$@")
options=()
operands=()
size=
sparse=0
extra_device=0
while (( $# )); do
    case $1 in
        --) shift; operands+=("$@"); break ;;
        --h|--he|--hel|--help) options+=(--help); shift; continue ;;
        --*) exec "$formatter" "${original[@]}" ;;
        -?*) ;;
        *) operands+=("$1"); shift; continue ;;
    esac

    # Parse one option token and allow the next token to be its argument.
    token=("$1")
    shift
    if (( $# )); then
        token+=("$1")
    fi
    OPTIND=1
    while getopts ':qa:b:c:C:d:e:E:g:hHil:mo:O:rR:s:S:z:t:T:U:Vfw:Z:' flag "${token[@]}"; do
        case $flag in
            S) sparse=1; size=$OPTARG ;;
            c) extra_device=1; options+=(-c "$OPTARG") ;;
            [abCdeEgloORsztTUwZ]) options+=("-$flag" "$OPTARG") ;;
            :|\?) exec "$formatter" "${original[@]}" ;;
            *) options+=("-$flag") ;;
        esac
        if (( OPTIND > 1 )); then
            break
        fi
    done
    if (( OPTIND == 3 )); then
        shift
    fi
done
set -- "${operands[@]+"${operands[@]}"}"
if [[ $sparse == 0 ]]; then
    exec "$formatter" "${original[@]}"
fi
if [[ $# -ne 1 || $extra_device == 1 || ! $size =~ ^[0-9]+$ ]]; then
    printf '%s\n' 'Sparse F2FS formatting requires a size in bytes and one output file.' >&2
    exit 2
fi
output=$1
if [[ -e $output && ! -f $output ]]; then
    printf '%s\n' 'Sparse F2FS output must be a regular file.' >&2
    exit 2
fi
work=$(mktemp -d -- "$(dirname -- "$output")/.f2fs.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
dd if=/dev/null of="$work/raw.img" bs=1 seek="$size" count=0 2>/dev/null
"$formatter" "${options[@]+"${options[@]}"}" -t 0 "$work/raw.img"
"$root/libexec/img2simg" -s "$work/raw.img" "$work/sparse.img"
cat -- "$work/sparse.img" > "$output"
