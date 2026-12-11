#!/bin/sh
set -eu

apk add --no-cache bash binutils bsd-compat-headers build-base ca-certificates clang21 cmake \
    coreutils curl expat-dev expat-static grep icu-dev icu-static libc++-dev libc++-static \
    libpng-dev libpng-static linux-headers llvm21 llvm-libunwind-dev llvm-libunwind-static \
    ninja patch pkgconf python3 tar unzip util-linux xz zlib-dev zlib-static
