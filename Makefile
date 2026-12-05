PYTHON ?= python3
BUILD_JOBS ?= 8
LLVM_ROOT ?= /usr
HOST_ARCH ?= $(shell uname -m)
HOST_LIBC ?= gnu
HOST_TRIPLET := $(HOST_ARCH)-linux-$(HOST_LIBC)
RUST_TRIPLET := $(HOST_ARCH)-unknown-linux-$(HOST_LIBC)
GO_ARCH := $(if $(filter aarch64,$(HOST_ARCH)),arm64,amd64)
PROTOC_ARCH := $(if $(filter aarch64,$(HOST_ARCH)),aarch_64,$(HOST_ARCH))
GO_ASSET := go1.25.4.linux-$(GO_ARCH).tar.gz
PROTOC_ASSET := protoc-4.33.5-linux-$(PROTOC_ARCH).exe
JDK_ASSET := aosstudio-jdk-21.0.13.1-2-$(HOST_TRIPLET).tar.gz
BUILD_COMMON_PYTHON := $(abspath build-common/python)
export PYTHON BUILD_JOBS LLVM_ROOT HOST_ARCH HOST_LIBC HOST_TRIPLET
export GO_ASSET JDK_ASSET PROTOC_ASSET RUST_TRIPLET
export PYTHONPATH := $(BUILD_COMMON_PYTHON)$(if $(PYTHONPATH),:$(PYTHONPATH))
export PYTHONDONTWRITEBYTECODE := 1

.PHONY: check fetch build verify package-name

check: check-scripts
	$(PYTHON) -m json.tool locks/inputs.json >/dev/null

package-name:
	@printf 'aosstudio-platform-tools-%s-%s.zip\n' "$$($(PYTHON) scripts/inputs.py --version)" '$(HOST_TRIPLET)'

fetch:
	mkdir -p out
	flock out/build.lock $(PYTHON) scripts/inputs.py

build:
	mkdir -p out
	flock out/build.lock bash scripts/build.sh

verify:
	flock --shared out/build.lock bash scripts/verify.sh

check-scripts: export MYPYPATH := $(BUILD_COMMON_PYTHON)$(if $(MYPYPATH),:$(MYPYPATH))
include build-common/mk/check.mk
