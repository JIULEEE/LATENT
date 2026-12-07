# Native side of the LATENT M1 app. One shared library, `liblatent.so`,
# contains both the NAPI bridge and the statically linked SpektraLab engine.
cmake_minimum_required(VERSION 3.5)
project(latent)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# .../app/entry/src/main/cpp -> repo root (5 levels up), engine lives in engine-ohos/
get_filename_component(REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)
set(LATENT_ROOT "${REPO_ROOT}/engine-ohos")
get_filename_component(ENGINE_ROOT "${LATENT_ROOT}/upstream/engine" ABSOLUTE)
if(OHOS_ARCH STREQUAL "x86_64")
    set(ENGINE_ABI "x86_64")
else()
    set(ENGINE_ABI "arm64")
endif()
set(ENGINE_LIB_DIR "${LATENT_ROOT}/build-verify/${ENGINE_ABI}/engine")

# Allow overriding the NDK path; fall back to the default DevEco install.
set(SPIKE_NDK "$ENV{OHOS_NDK}")
if(NOT SPIKE_NDK AND DEFINED ENV{DEVECO_SDK_HOME})
    set(SPIKE_NDK "$ENV{DEVECO_SDK_HOME}/default/openharmony/native")
endif()
file(TO_CMAKE_PATH "${SPIKE_NDK}" SPIKE_NDK)
if(NOT EXISTS "${SPIKE_NDK}/sysroot/usr/include/vulkan/vulkan.h")
    message(FATAL_ERROR
        "Invalid OHOS_NDK: '${SPIKE_NDK}'. Set OHOS_NDK or DEVECO_SDK_HOME.")
endif()

set(CMAKE_POSITION_INDEPENDENT_CODE ON)

foreach(lib spektralab_engine spektralab_core spk_volk)
    if(NOT EXISTS "${ENGINE_LIB_DIR}/lib${lib}.a")
        message(FATAL_ERROR
            "缺少预编译引擎静态库: ${ENGINE_LIB_DIR}/lib${lib}.a\n"
            "请先运行 engine-ohos/scripts/build-engine.sh --abi arm64")
    endif()
    add_library(${lib} STATIC IMPORTED)
    set_target_properties(${lib} PROPERTIES
        IMPORTED_LOCATION "${ENGINE_LIB_DIR}/lib${lib}.a")
endforeach()

# ---------------------------------------------------------------------------
# FR-20b / M7：RAW 解码用 LibRaw 0.22.2（LGPL-2.1，见 设计文档）。
#
# 为什么是**独立的 libraw.so** 而不是编进 liblatent.so：LGPL-2.1 §6 要求用户能用自己
# 改过的 LibRaw 替换本库。静态链进来就替换不了；独立 .so 还让升级 LibRaw 时只换一个
# 文件。third_party/libraw 里的源码逐字保存（含 LICENSE.LGPL / COPYRIGHT），未做任何
# 修改，任何替换版都能与它交叉验证。
#
# 为什么 NODEPS：NDK sysroot 里没有 jpeglib.h / lcms2.h / jasper，LibRaw 的 USE_JPEG /
# USE_LCMS / USE_JASPER 一个都开不了，NODEPS 让 configure 不去探测它们；zlib 单独打开
# （sysroot 自带 libz.so），否则 DNG 的 Deflate 压缩解不了。有损 DNG（iPhone ProRAW，
# compression=34892）因此解不了——raw_source.cpp 在 probe 阶段就明确拒绝并给文案。
#
# 为什么不加 -fopenmp：OpenMP 只由 LIBRAW_USE_OPENMP 打开，ndk 里没有 libomp，一开就
# 链接失败；LibRaw 的 OpenMP 只在 debayer 的并行循环上，收益远小于两套 ABI 的构建风险。
#
# 为什么不加 -fvisibility=hidden：LGPL 的可替换性靠「有人能拿这个 .so 换掉」，导出符号
# 反而让替换者和验收（llvm-strings 回读 HAP 里的 .so）都能确认版本与能力。
set(LIBRAW_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/third_party/libraw")
file(GLOB_RECURSE LIBRAW_SOURCES CONFIGURE_DEPENDS "${LIBRAW_ROOT}/src/*.cpp")
# `*_ph.cpp` 是 LibRaw 的「占位实现」（empty_ph.cpp 等），与真实现同名同类，
# 一起编必然 multiple definition。
foreach(_src IN LISTS LIBRAW_SOURCES)
    if(_src MATCHES "_ph\\.cpp$")
        list(REMOVE_ITEM LIBRAW_SOURCES "${_src}")
    endif()
endforeach()
list(LENGTH LIBRAW_SOURCES _libraw_count)
if(_libraw_count LESS 40)
    message(FATAL_ERROR "LibRaw 源码不完整（只找到 ${_libraw_count} 个 .cpp，应为 70+）：${LIBRAW_ROOT}")
endif()

add_library(raw SHARED ${LIBRAW_SOURCES})
target_include_directories(raw PUBLIC "${LIBRAW_ROOT}")
target_compile_definitions(raw PRIVATE
    LIBRAW_NODLL
    NODEPS
    USE_ZLIB
    # -std=c++11 是严格 ANSI 模式：M_PI / M_SQRT1_2 在 decoders_dcraw.cpp 里要它才可见
    _GNU_SOURCE
)
set_target_properties(raw PROPERTIES
    CXX_STANDARD 11
    CXX_STANDARD_REQUIRED ON
    POSITION_INDEPENDENT_CODE ON
)
# LibRaw 源码自身有大量 -Wsign-compare/-Wunused 级别告警，逐条改是不现实的，
# 编译告警在这里没有信号，屏蔽掉才能看见我们自己代码的告警。
target_compile_options(raw PRIVATE -w)
# v0.54.0 性能审计 1.1：hvigor 的 debug 模式（build-hap.sh 默认）给这两个库 -O0 -g，
# 日常真机/模拟器验收全在 -O0 上跑：调色核、sRGB 转换、TIFF 解码、LibRaw AHD、4:4:4 JPEG 都慢数倍。
# 引擎静态库本来就是 -O3（build-verify/arm64/CMakeCache.txt）。这里对两个库固定 -O3，
# 放在目标级 PRIVATE 选项里，排在 CMAKE_CXX_FLAGS_<CONFIG> 之后，后出现的 -O 生效。
# 保留 -g 不影响速度（调试符号不进代码段，HAP 打包时 strip）。
# 不加 -ffast-math：调色锚点 A1/A6 要求与历史输出逐字节一致，重排浮点会破坏它。
target_compile_options(raw PRIVATE -O3)
target_link_libraries(raw PRIVATE
    # NDK sysroot 有 libz.so（jpeg_writer 用同一份），没有 libm.so（math 在 libc.so 里）
    libz.so
)

add_library(latent SHARED
    napi_init.cpp
    napi_state.cpp
    napi_engine.cpp
    napi_input.cpp
    napi_session.cpp
    napi_export.cpp
    # M6 / FR-20：16bit TIFF 解码器（自写，宿主机单测共用同一份源码）
    tiff16_reader.cpp
    # v0.33.0：导出 JPEG 自己编码，才能保证 4:4:4（系统 ImagePacker 只会 4:2:0）
    jpeg_writer.cpp
    # FR-20b / M7：LibRaw 封装（probe / decode / 合成 CFA 测试入口）
    raw_source.cpp
)

target_compile_options(latent PRIVATE -O3)

target_include_directories(latent PRIVATE
    "${ENGINE_ROOT}/include"
    "${ENGINE_ROOT}/src"
    # stb（引擎 third_party 里与 host/stb_impl.cpp 同一份），导出 4:4:4 JPEG 只用 write 半边
    "${ENGINE_ROOT}/third_party/stb"
    "${SPIKE_NDK}/sysroot/usr/include"
)

target_link_libraries(latent PUBLIC
    spektralab_engine
    spektralab_core
    spk_volk
    # FR-20b：RAW 解码器（独立 .so，LGPL 合规要求，见上面的注释）
    raw
    libace_napi.z.so
    libhilog_ndk.z.so
    # TIFF 的 Deflate 压缩走 zlib（NDK sysroot 自带 libz.so）；没有它 Decode 会明确失败
    libz.so
    dl
)
