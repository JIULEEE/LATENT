# CMake toolchain for cross-compiling the SpektraLab engine to HarmonyOS NEXT.
#
# The DevEco NDK ships clang wrappers (aarch64-unknown-linux-ohos-clang++) but
# their shell scripts do not quote "$SOURCE", so they break on the default
# install path ("D:/Software/DevEco Studio/..."). We therefore call clang.exe
# directly and pass the target triple ourselves.
#
# Usage:
#   cmake -S upstream/engine -B build/arm64 \
#         -DCMAKE_TOOLCHAIN_FILE=toolchain-ohos.cmake \
#         -DOHOS_ARCH=aarch64 ...
#
# OHOS_ARCH: aarch64 (default) | x86_64 (emulator)

set(CMAKE_SYSTEM_NAME OHOS)
set(CMAKE_SYSTEM_VERSION 1)

if(NOT DEFINED OHOS_ARCH)
    set(OHOS_ARCH "aarch64" CACHE STRING "Target architecture: aarch64 or x86_64")
endif()

if(NOT DEFINED OHOS_NDK)
    set(OHOS_NDK "D:/Software/DevEco Studio/sdk/default/openharmony/native"
        CACHE PATH "HarmonyOS native SDK (NDK) root")
endif()

if(OHOS_ARCH STREQUAL "x86_64")
    set(CMAKE_SYSTEM_PROCESSOR x86_64)
    set(_spk_triple "x86_64-linux-ohos")
else()
    set(CMAKE_SYSTEM_PROCESSOR aarch64)
    set(_spk_triple "aarch64-linux-ohos")
endif()

set(CMAKE_C_COMPILER   "${OHOS_NDK}/llvm/bin/clang.exe")
set(CMAKE_CXX_COMPILER "${OHOS_NDK}/llvm/bin/clang++.exe")
set(CMAKE_C_COMPILER_TARGET   "${_spk_triple}")
set(CMAKE_CXX_COMPILER_TARGET "${_spk_triple}")

set(CMAKE_SYSROOT "${OHOS_NDK}/sysroot")
set(CMAKE_C_FLAGS_INIT   "-D__MUSL__")
set(CMAKE_CXX_FLAGS_INIT "-D__MUSL__")

set(CMAKE_FIND_ROOT_PATH "${OHOS_NDK}/sysroot")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Do not let CMake try to run target binaries while configuring.
set(CMAKE_CROSSCOMPILING_EMULATOR "")

# The Vulkan loader is dlopen()ed by volk; nothing to link for it.
set(CMAKE_DL_LIBS "dl")
