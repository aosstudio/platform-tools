cmake_minimum_required(VERSION 3.22)
project(aosstudio_platform_tools LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
include(sources.cmake)

find_package(Threads REQUIRED)
if(APPLE)
    find_package(ZLIB REQUIRED)
    find_package(EXPAT REQUIRED)
    find_library(CORE_FOUNDATION CoreFoundation REQUIRED)
    find_library(IO_KIT IOKit REQUIRED)
    find_library(SECURITY Security REQUIRED)
    find_library(ICU_CORE icucore REQUIRED)
    set(PNG_SHARED OFF)
    set(PNG_FRAMEWORK OFF)
    set(PNG_TESTS OFF)
    set(PNG_TOOLS OFF)
    add_subdirectory("${AOSP_WORK}/libpng-1.6.59" libpng-build EXCLUDE_FROM_ALL)
    add_library(PNG::PNG ALIAS png_static)
    set(jni_platform darwin)
    set(dead_strip -Wl,-dead_strip)
    set(adb_rpath "@loader_path/lib64")
else()
    set(ZLIB_USE_STATIC_LIBS ON)
    set(CMAKE_FIND_LIBRARY_SUFFIXES .a)
    find_package(ZLIB REQUIRED)
    find_package(PNG REQUIRED)
    find_package(EXPAT REQUIRED)
    find_package(ICU REQUIRED COMPONENTS i18n uc data)
    unset(CMAKE_FIND_LIBRARY_SUFFIXES)
    if(WIN32)
        set(jni_platform win32)
        add_compile_definitions(NOMINMAX _POSIX_THREAD_SAFE_FUNCTIONS)
        add_link_options(-static -Wl,--no-insert-timestamp)
    else()
        set(jni_platform linux)
        set(dead_strip -Wl,--gc-sections)
        set(adb_rpath "$ORIGIN/lib64")
    endif()
endif()

set(framework "${AOSP_SOURCE}/frameworks/base")
set(system "${AOSP_SOURCE}/system")
set(external "${AOSP_SOURCE}/external")
set(soong "${AOSP_SOURCE}/build/soong")
set(incremental "${system}/incremental_delivery/incfs")
set(adb_source "${AOSP_SOURCE}/packages/modules/adb")
set(openscreen "${external}/openscreen")
set(libusb "${external}/libusb")
set(lz4 "${external}/lz4/lib")
set(ssl_source "${external}/boringssl/src")
set(generated "${AOSP_WORK}/generated")

include_directories(
    "${system}/libbase/include"
    "${system}/logging/liblog/include"
    "${system}/core/libutils/include"
    "${system}/core/libutils/binder/include"
    "${system}/core/libcutils/include"
    "${system}/core/libprocessgroup/include"
    "${system}/core/libsystem/include"
    "${system}/libziparchive/include"
    "${system}/libziparchive/incfs_support/include"
    "${incremental}/util/include"
    "${framework}/libs/androidfw/include"
    "${framework}/libs/androidfw/include_pathutils"
    "${framework}/cmds/idmap2/libidmap2_policies/include"
    "${soong}/cc/libbuildversion/include"
    "${external}/fmtlib/include"
    "${external}/googletest/googletest/include"
    "${AOSP_SOURCE}/frameworks/native/include"
    "${AOSP_JDK}/include" "${AOSP_JDK}/include/${jni_platform}"
    "${generated}" "${generated}/include"
)
add_compile_options(-ffunction-sections -fdata-sections)

add_library(android_host STATIC
    ${ANDROID_BASE} ${ANDROID_LOG} ${ANDROID_UTILS} ${ANDROID_UTILS_BINDER}
    ${ANDROID_CUTILS} ${ANDROID_ZIP}
    "${incremental}/util/map_ptr.cpp"
    "${soong}/cc/libbuildversion/libbuildversion.cpp"
)
target_compile_definitions(android_host PRIVATE
    _FILE_OFFSET_BITS=64 _GNU_SOURCE FMT_HEADER_ONLY STATIC_ANDROIDFW_FOR_TOOLS
    INCFS_SUPPORT_DISABLED=1 ZLIB_CONST LIBLOG_LOG_TAG=1006 SNET_EVENT_LOG_TAG=1397638484
    ANDROID_DEBUGGABLE=0
)
target_link_libraries(android_host PUBLIC Threads::Threads ZLIB::ZLIB)
if(WIN32)
    target_compile_options(android_host PRIVATE -mno-ms-bitfields)
    target_link_libraries(android_host PUBLIC ws2_32)
endif()

file(GLOB resource_flags CONFIGURE_DEPENDS "${generated}/*.cc")
add_library(androidfw STATIC ${ANDROIDFW} ${resource_flags})
target_compile_definitions(androidfw PRIVATE FMT_HEADER_ONLY STATIC_ANDROIDFW_FOR_TOOLS ZLIB_CONST)
target_compile_options(androidfw PRIVATE
    "SHELL:-include cstdint" "SHELL:-include cstring" "SHELL:-include variant"
    -fno-exceptions -fno-rtti -Wno-deprecated-declarations
)
target_link_libraries(androidfw PUBLIC android_host PNG::PNG EXPAT::EXPAT)

set(ABSL_BUILD_TESTING OFF)
set(ABSL_PROPAGATE_CXX_STD ON)
set(ABSL_USE_GOOGLETEST_HEAD OFF)
add_subdirectory("${external}/abseil-cpp" absl-build EXCLUDE_FROM_ALL)
set(protobuf_BUILD_TESTS OFF)
set(protobuf_BUILD_EXAMPLES OFF)
set(protobuf_BUILD_LIBUPB OFF)
set(protobuf_BUILD_PROTOC_BINARIES OFF)
set(protobuf_LOCAL_DEPENDENCIES_ONLY ON)
set(protobuf_INSTALL OFF)
set(protobuf_WITH_ZLIB OFF)
add_subdirectory("${external}/protobuf" protobuf-build EXCLUDE_FROM_ALL)

if(WIN32 AND CMAKE_SYSTEM_PROCESSOR MATCHES "^(AMD64|x86_64)$")
    set(OPENSSL_NO_ASM TRUE)
endif()
add_subdirectory("${ssl_source}" boringssl-build EXCLUDE_FROM_ALL)
foreach(target IN ITEMS crypto ssl fipsmodule)
    target_compile_options(${target} PRIVATE -Wno-unused-command-line-argument)
endforeach()
add_executable(host_protoc IMPORTED)
set_target_properties(host_protoc PROPERTIES IMPORTED_LOCATION "${AOSP_PROTOC}")
add_library(adb_mdns_rust STATIC IMPORTED)
set_target_properties(adb_mdns_rust PROPERTIES
    IMPORTED_LOCATION "${ADB_MDNS_ARCHIVE}")

add_library(adb_openscreen STATIC ${OPENSCREEN_SOURCES} ${OPENSCREEN_ABSEIL_SOURCES})
target_include_directories(adb_openscreen PRIVATE "${openscreen}" "${openscreen}/third_party/abseil/src")
target_compile_options(adb_openscreen PRIVATE -fno-strict-aliasing -fno-exceptions)
target_compile_definitions(adb_openscreen PRIVATE _DEBUG)
if(APPLE)
    target_compile_definitions(adb_openscreen PRIVATE __APPLE_USE_RFC_3542)
endif()

if(WIN32)
    set(libusb_platform
        events_windows.c threads_windows.c windows_common.c windows_usbdk.c windows_winusb.c
    )
    set(libusb_headers "${libusb}/windows")
elseif(APPLE)
    set(libusb_platform events_posix.c darwin_usb.c threads_posix.c)
    set(libusb_headers "${libusb}/darwin")
else()
    set(libusb_platform events_posix.c linux_usbfs.c threads_posix.c linux_netlink.c)
    set(libusb_headers "${libusb}/linux")
endif()
list(TRANSFORM libusb_platform PREPEND "${libusb}/libusb/os/")
add_library(adb_usb SHARED
    "${libusb}/libusb/core.c"
    "${libusb}/libusb/descriptor.c"
    "${libusb}/libusb/hotplug.c"
    "${libusb}/libusb/io.c"
    "${libusb}/libusb/sync.c"
    "${libusb}/libusb/strerror.c"
    ${libusb_platform}
)
set_target_properties(adb_usb PROPERTIES OUTPUT_NAME usb-1.0 SOVERSION 0)
target_include_directories(adb_usb PRIVATE "${libusb_headers}" "${libusb}/libusb" "${libusb}/libusb/os")
target_include_directories(adb_usb PUBLIC "${libusb}/include")
target_compile_definitions(adb_usb PRIVATE ENABLE_LOGGING=1)
target_link_libraries(adb_usb PRIVATE Threads::Threads)
if(WIN32)
    target_compile_options(adb_usb PRIVATE -UNOMINMAX)
    target_sources(adb_usb PRIVATE "${libusb}/libusb/libusb-1.0.def")
    set_target_properties(adb_usb PROPERTIES PREFIX "" OUTPUT_NAME libusb-1.0)
    set(win_usb "${AOSP_SOURCE}/development/host/windows/usb")
    add_library(AdbWinApi SHARED
        "${win_usb}/api/AdbWinApi.cpp"
        "${win_usb}/api/AdbWinApi.def"
        "${win_usb}/api/adb_api.cpp"
        "${win_usb}/api/adb_endpoint_object.cpp"
        "${win_usb}/api/adb_helper_routines.cpp"
        "${win_usb}/api/adb_interface.cpp"
        "${win_usb}/api/adb_interface_enum.cpp"
        "${win_usb}/api/adb_io_completion.cpp"
        "${win_usb}/api/adb_legacy_endpoint_object.cpp"
        "${win_usb}/api/adb_legacy_interface.cpp"
        "${win_usb}/api/adb_legacy_io_completion.cpp"
        "${win_usb}/api/adb_object_handle.cpp"
    )
    target_include_directories(AdbWinApi INTERFACE "${win_usb}/api")
    target_compile_definitions(AdbWinApi PRIVATE ADBWIN_EXPORTS)
    target_link_libraries(AdbWinApi PRIVATE setupapi)
    add_library(AdbWinUsbApi SHARED
        "${win_usb}/winusb/AdbWinUsbApi.cpp"
        "${win_usb}/winusb/AdbWinUsbApi.def"
        "${win_usb}/winusb/adb_winusb_endpoint_object.cpp"
        "${win_usb}/winusb/adb_winusb_interface.cpp"
        "${win_usb}/winusb/adb_winusb_io_completion.cpp"
    )
    target_compile_definitions(AdbWinUsbApi PRIVATE ADBWINUSB_EXPORTS)
    target_link_libraries(AdbWinUsbApi PRIVATE AdbWinApi winusb)
    foreach(target IN ITEMS AdbWinApi AdbWinUsbApi)
        set_target_properties(${target} PROPERTIES PREFIX "" CXX_STANDARD 17)
        target_compile_options(${target} PRIVATE -fms-extensions)
        target_compile_definitions(${target} PRIVATE UNICODE _UNICODE _WIN32_WINNT=0x0600)
    endforeach()
endif()
if(APPLE)
    set_target_properties(adb_usb PROPERTIES
        INSTALL_NAME_DIR "@rpath"
        BUILD_WITH_INSTALL_NAME_DIR TRUE
        LIBRARY_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/lib64"
    )
    target_link_libraries(adb_usb PRIVATE "${CORE_FOUNDATION}" "${IO_KIT}" "${SECURITY}" objc)
endif()

file(GLOB brotli CONFIGURE_DEPENDS
    "${external}/brotli/c/common/*.c" "${external}/brotli/c/dec/*.c" "${external}/brotli/c/enc/*.c")
add_library(adb_brotli STATIC ${brotli})
target_include_directories(adb_brotli PUBLIC "${external}/brotli/c/include")
file(GLOB zstd CONFIGURE_DEPENDS "${external}/zstd/lib/*/*.c")
add_library(adb_zstd STATIC ${zstd})
target_include_directories(adb_zstd PUBLIC "${external}/zstd/lib" PRIVATE "${external}/zstd/lib/common")
target_compile_definitions(adb_zstd PRIVATE ZSTD_DISABLE_ASM ZSTD_HAVE_WEAK_SYMBOLS=0 ZSTD_TRACE=0)
add_library(adb_lz4 STATIC "${lz4}/lz4.c" "${lz4}/lz4hc.c" "${lz4}/lz4frame.c" "${lz4}/xxhash.c")
target_include_directories(adb_lz4 PUBLIC "${lz4}")

set(proto_out "${CMAKE_CURRENT_BINARY_DIR}/adb-protos")
file(MAKE_DIRECTORY "${proto_out}")
foreach(proto IN ITEMS adb_host adb_known_hosts app_processes key_type pairing fastdeploy/proto/ApkEntry)
    set(proto_root "${adb_source}/proto")
    if(proto MATCHES "^fastdeploy/")
        set(proto_root "${adb_source}")
    endif()
    set(proto_format "")
    if(proto MATCHES "^(key_type|pairing|fastdeploy/)")
        set(proto_format "lite:")
    endif()
    add_custom_command(
        OUTPUT "${proto_out}/${proto}.pb.cc" "${proto_out}/${proto}.pb.h"
        COMMAND host_protoc "--proto_path=${proto_root}" "--cpp_out=${proto_format}${proto_out}"
            "${proto_root}/${proto}.proto"
        DEPENDS "${proto_root}/${proto}.proto"
        VERBATIM
    )
    list(APPEND proto_sources "${proto_out}/${proto}.pb.cc")
endforeach()
add_library(adb_protos STATIC ${proto_sources})
target_include_directories(adb_protos PUBLIC "${proto_out}")
target_link_libraries(adb_protos PUBLIC protobuf::libprotobuf)
add_executable(adb ${ADB_SOURCES}
    "${system}/core/diagnose_usb/diagnose_usb.cpp"
    "${system}/core/libcrypto_utils/android_pubkey.cpp")
target_include_directories(adb PRIVATE
    "${adb_source}"
    "${adb_source}/crypto/include"
    "${adb_source}/pairing_auth/include"
    "${adb_source}/pairing_connection/include"
    "${adb_source}/tls/include"
    "${openscreen}"
    "${system}/core/diagnose_usb/include"
    "${system}/core/libcrypto_utils/include"
)
target_compile_definitions(adb PRIVATE
    ADB_HOST=1 ANDROID_BASE_UNIQUE_FD_DISABLE_IMPLICIT_CONVERSION=1
    _FILE_OFFSET_BITS=64 _GNU_SOURCE FMT_HEADER_ONLY STATIC_ANDROIDFW_FOR_TOOLS
    INCFS_SUPPORT_DISABLED=1 ZLIB_CONST LIBLOG_LOG_TAG=1006 SNET_EVENT_LOG_TAG=1397638484
    ANDROID_DEBUGGABLE=0
)
target_compile_options(adb PRIVATE -fno-exceptions)
target_link_options(adb PRIVATE ${dead_strip})
target_link_libraries(adb PRIVATE
    adb_protos adb_openscreen adb_mdns_rust adb_usb adb_brotli adb_zstd adb_lz4
    androidfw ssl crypto Threads::Threads ${CMAKE_DL_LIBS}
)
if(WIN32)
    target_compile_definitions(adb PRIVATE
        UNICODE _UNICODE _POSIX_SOURCE WIN32_LEAN_AND_MEAN WINVER=0x0A00 _WIN32_WINNT=0x0A00
    )
    target_link_options(adb PRIVATE -municode)
    target_link_libraries(adb PRIVATE AdbWinApi bcrypt dbghelp gdi32 iphlpapi ntdll userenv wlanapi)
else()
    target_link_libraries(adb PRIVATE m resolv)
endif()
set_target_properties(adb PROPERTIES
    BUILD_RPATH_USE_ORIGIN TRUE
    INSTALL_RPATH "${adb_rpath}"
)
if(APPLE)
    # Set the relative runpath before the linker computes the Mach-O UUID.
    set_target_properties(adb PROPERTIES BUILD_WITH_INSTALL_RPATH TRUE)
    target_compile_definitions(adb PRIVATE __APPLE_USE_RFC_3542)
    target_link_libraries(adb PRIVATE "${CORE_FOUNDATION}" "${IO_KIT}" "${SECURITY}" objc)
endif()

set(sparse_root "${system}/core/libsparse")
add_library(sparse STATIC
    "${sparse_root}/backed_block.cpp"
    "${sparse_root}/output_file.cpp"
    "${sparse_root}/sparse.cpp"
    "${sparse_root}/sparse_crc32.cpp"
    "${sparse_root}/sparse_err.cpp"
    "${sparse_root}/sparse_read.cpp"
)
target_include_directories(sparse PUBLIC "${sparse_root}/include")
target_link_libraries(sparse PUBLIC android_host)
add_executable(img2simg "${sparse_root}/img2simg.cpp")
target_link_libraries(img2simg PRIVATE sparse)
add_executable(fastboot ${FASTBOOT_SOURCES})
target_include_directories(fastboot PRIVATE
    "${system}/core/fastboot"
    "${system}/core/diagnose_usb/include"
    "${system}/core/libcrypto_utils/include"
    "${system}/fs/fs_mgr/liblp/include"
    "${system}/fs/fs_mgr/libstorage_literals"
    "${system}/extras/ext4_utils/include"
    "${system}/tools/mkbootimg/include"
    "${system}/tools/mkbootimg/include/bootimg"
    "${external}/avb"
)
target_compile_definitions(fastboot PRIVATE _FILE_OFFSET_BITS=64 _GNU_SOURCE FMT_HEADER_ONLY ZLIB_CONST)
foreach(source IN LISTS FASTBOOT_SOURCES)
    if(source MATCHES "/system/core/fastboot/")
        set_property(SOURCE "${source}" APPEND PROPERTY COMPILE_DEFINITIONS
            ANDROID_BASE_UNIQUE_FD_DISABLE_IMPLICIT_CONVERSION)
    endif()
endforeach()
target_compile_options(fastboot PRIVATE -fno-strict-aliasing)
target_link_options(fastboot PRIVATE ${dead_strip})
target_link_libraries(fastboot PRIVATE sparse adb_lz4 crypto ${CMAKE_DL_LIBS})
if(APPLE)
    target_link_libraries(fastboot PRIVATE "${CORE_FOUNDATION}" "${IO_KIT}")
elseif(WIN32)
    target_compile_definitions(fastboot PRIVATE WIN32_LEAN_AND_MEAN WINVER=0x0A00 _WIN32_WINNT=0x0A00)
    target_link_libraries(fastboot PRIVATE AdbWinApi)
endif()

add_executable(etc1tool
    "${AOSP_SOURCE}/development/tools/etc1tool/etc1tool.cpp"
    "${AOSP_SOURCE}/frameworks/native/opengl/libs/ETC1/etc1.cpp"
)
target_include_directories(etc1tool PRIVATE "${AOSP_SOURCE}/frameworks/native/opengl/include")
target_link_libraries(etc1tool PRIVATE PNG::PNG EXPAT::EXPAT ZLIB::ZLIB)
add_executable(hprof-conv "${AOSP_SOURCE}/dalvik/tools/hprof-conv/HprofConv.c")

set(sqlite_dist "${external}/sqlite/dist/sqlite-autoconf-3500600")
set(sqlite_android "${external}/sqlite/android")
file(STRINGS "${CMAKE_CURRENT_LIST_DIR}/sqlite-flags.txt" sqlite_flags)
if(APPLE OR WIN32)
    list(REMOVE_ITEM sqlite_flags "-DHAVE_POSIX_FALLOCATE=1")
endif()
add_executable(sqlite3
    "${sqlite_dist}/sqlite3.c" "${sqlite_dist}/shell.c"
    "${sqlite_android}/PhoneNumberUtils.cpp"
    "${sqlite_android}/OldPhoneNumberUtils.cpp"
    "${sqlite_android}/sqlite3_android.cpp"
)
set_source_files_properties("${sqlite_dist}/shell.c" PROPERTIES COMPILE_DEFINITIONS NO_ANDROID_FUNCS=1)
set_source_files_properties("${sqlite_dist}/sqlite3.c" PROPERTIES
    COMPILE_OPTIONS -Wno-error=incompatible-pointer-types-discards-qualifiers)
target_compile_options(sqlite3 PRIVATE ${sqlite_flags} -Qunused-arguments)
target_compile_definitions(sqlite3 PRIVATE SQLITE_ENABLE_ICU)
target_include_directories(sqlite3 PRIVATE "${sqlite_dist}" "${sqlite_android}")
if(APPLE)
    target_compile_definitions(sqlite3 PRIVATE U_DISABLE_RENAMING=1)
    target_include_directories(sqlite3 PRIVATE
        "${AOSP_WORK}/icu/source/common" "${AOSP_WORK}/icu/source/i18n")
    target_link_libraries(sqlite3 PRIVATE android_host "${ICU_CORE}" m)
elseif(WIN32)
    target_compile_definitions(sqlite3 PRIVATE U_STATIC_IMPLEMENTATION)
    target_link_libraries(sqlite3 PRIVATE android_host ICU::i18n ICU::uc ICU::data)
else()
    target_link_libraries(sqlite3 PRIVATE android_host ICU::i18n ICU::uc ICU::data "-Wl,-l:libstdc++.a" dl m)
endif()
install(TARGETS adb fastboot etc1tool hprof-conv sqlite3 RUNTIME DESTINATION .)
install(TARGETS img2simg RUNTIME DESTINATION libexec)
if(WIN32)
    set(f2fs "${external}/f2fs-tools")
    set(e2fs "${external}/e2fsprogs")
    file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/f2fs-config/android_config.h"
        "#include \"${f2fs}/include/android_config.h\"\n#undef HAVE_SPARSE_SPARSE_H\n")
    add_library(f2fs_host STATIC
        "${f2fs}/lib/libf2fs.c"
        "${f2fs}/lib/libf2fs_zoned.c"
        "${f2fs}/lib/nls_utf8.c"
        "${f2fs}/mkfs/f2fs_format.c"
        "${f2fs}/mkfs/f2fs_format_utils.c"
    )
    target_include_directories(f2fs_host PUBLIC
        "${CMAKE_CURRENT_BINARY_DIR}/f2fs-config"
        "${f2fs}/include" "${f2fs}/fsck" "${f2fs}/mkfs"
        "${e2fs}/include/mingw" "${e2fs}/lib"
    )
    target_compile_definitions(f2fs_host PUBLIC
        ANDROID_WINDOWS_HOST WITH_ANDROID _FILE_OFFSET_BITS=64
        F2FS_MAJOR_VERSION=1 F2FS_MINOR_VERSION=16
        F2FS_TOOLS_DATE="2023-04-11" F2FS_TOOLS_VERSION="1.16.0"
    )
    target_compile_definitions(f2fs_host PRIVATE WITH_BLKDISCARD)
    target_link_libraries(f2fs_host PUBLIC "${AOSP_WORK}/e2fs/lib/libuuid.a" ws2_32)
    foreach(variant IN ITEMS make_f2fs make_f2fs_casefold)
        add_executable(${variant} "${f2fs}/lib/libf2fs_io.c" "${f2fs}/mkfs/f2fs_format_main.c")
        target_link_libraries(${variant} PRIVATE f2fs_host)
    endforeach()
    target_compile_definitions(make_f2fs_casefold PRIVATE CONF_CASEFOLD CONF_PROJID)
    install(TARGETS make_f2fs make_f2fs_casefold RUNTIME DESTINATION libexec)
    install(TARGETS adb_usb AdbWinApi AdbWinUsbApi RUNTIME DESTINATION .)
else()
    install(TARGETS adb_usb LIBRARY DESTINATION lib64 NAMELINK_SKIP)
endif()
