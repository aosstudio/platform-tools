PYTHON ?= python3
BUILD_JOBS ?= 8
LLVM_ROOT ?= /usr
HOST_OS ?= $(if $(filter Windows_NT,$(OS)),windows,$(if $(filter Darwin,$(shell uname -s)),macos,linux))
HOST_ARCH ?= $(if $(filter ARM64,$(PROCESSOR_ARCHITECTURE) $(PROCESSOR_ARCHITEW6432)),aarch64,$(subst arm64,aarch64,$(shell uname -m)))
HOST_LIBC ?= gnu

ifeq ($(HOST_OS),macos)
HOST_TRIPLET := $(HOST_ARCH)-macos
BUILD_TRIPLET := aarch64-macos
RUST_TRIPLET := $(HOST_ARCH)-apple-darwin
RUST_HOST_TRIPLET := aarch64-apple-darwin
GO_ASSET := go1.25.4.darwin-arm64.tar.gz
PROTOC_ASSET := protoc-4.33.5-osx-aarch_64.exe
MACOS_ARCH := $(subst aarch64,arm64,$(HOST_ARCH))
MACOS_XCODE_VERSION := 27.2
MACOS_XCODE_BUILD := 27B52
MACOSX_DEPLOYMENT_TARGET := 12.0
BUILD_LOCK := lockf -k out/build.lock
VERIFY_LOCK := $(BUILD_LOCK)
export MACOS_ARCH MACOS_XCODE_VERSION MACOS_XCODE_BUILD MACOSX_DEPLOYMENT_TARGET
else ifeq ($(HOST_OS),windows)
HOST_TRIPLET := $(HOST_ARCH)-windows
BUILD_TRIPLET := $(HOST_TRIPLET)
RUST_TRIPLET := $(HOST_ARCH)-pc-windows-gnullvm
RUST_HOST_TRIPLET := $(RUST_TRIPLET)
GO_ARCH := $(if $(filter aarch64,$(HOST_ARCH)),arm64,amd64)
GO_ASSET := go1.25.4.windows-$(GO_ARCH).zip
PROTOC_ASSET := protoc-4.33.5-windows-x86_64.exe
BUILD_LOCK := flock out/build.lock
VERIFY_LOCK := flock --shared out/build.lock
else
HOST_TRIPLET := $(HOST_ARCH)-linux-$(HOST_LIBC)
BUILD_TRIPLET := $(HOST_TRIPLET)
RUST_TRIPLET := $(HOST_ARCH)-unknown-linux-$(HOST_LIBC)
RUST_HOST_TRIPLET := $(RUST_TRIPLET)
GO_ARCH := $(if $(filter aarch64,$(HOST_ARCH)),arm64,amd64)
PROTOC_ARCH := $(if $(filter aarch64,$(HOST_ARCH)),aarch_64,$(HOST_ARCH))
GO_ASSET := go1.25.4.linux-$(GO_ARCH).tar.gz
PROTOC_ASSET := protoc-4.33.5-linux-$(PROTOC_ARCH).exe
BUILD_LOCK := flock out/build.lock
VERIFY_LOCK := flock --shared out/build.lock
endif

JDK_ASSET := aosstudio-jdk-21.0.13.1-2-$(BUILD_TRIPLET).tar.gz
BUILD_COMMON_PYTHON := $(abspath build-common/python)
export PYTHON BUILD_JOBS LLVM_ROOT HOST_OS HOST_ARCH HOST_LIBC HOST_TRIPLET
export GO_ASSET JDK_ASSET PROTOC_ASSET RUST_TRIPLET RUST_HOST_TRIPLET
export PYTHONPATH := $(BUILD_COMMON_PYTHON)$(if $(PYTHONPATH),:$(PYTHONPATH))
export PYTHONDONTWRITEBYTECODE := 1

.PHONY: check fetch generate-resource-flags build verify package-name

check: check-scripts
	$(PYTHON) -m json.tool locks/inputs.json >/dev/null

package-name:
	@printf 'aosstudio-platform-tools-%s-%s.zip\n' "$$($(PYTHON) scripts/inputs.py --version)" '$(HOST_TRIPLET)'

fetch:
	mkdir -p out
	$(BUILD_LOCK) $(PYTHON) scripts/inputs.py
ifeq ($(HOST_TRIPLET),x86_64-linux-gnu)
	$(BUILD_LOCK) $(PYTHON) scripts/inputs.py --resource-flags
endif

generate-resource-flags: out/resource-flags.tar

ifneq ($(HOST_OS),windows)
out/resource-flags.tar: locks/inputs.json scripts/inputs.py scripts/resource-flags.sh
	mkdir -p out
	$(BUILD_LOCK) bash scripts/resource-flags.sh
endif

build: out/resource-flags.tar
	mkdir -p out
	$(BUILD_LOCK) bash scripts/build.sh

verify:
	$(VERIFY_LOCK) bash scripts/verify.sh

check-scripts: export MYPYPATH := $(BUILD_COMMON_PYTHON)$(if $(MYPYPATH),:$(MYPYPATH))
include build-common/mk/check.mk
