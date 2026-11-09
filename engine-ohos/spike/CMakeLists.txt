add_library(spk_spike_core STATIC
    ${CMAKE_CURRENT_SOURCE_DIR}/spike_core.cpp
    ${CMAKE_CURRENT_SOURCE_DIR}/min_compute.cpp)
target_include_directories(spk_spike_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_link_libraries(spk_spike_core PUBLIC spektralab_engine)

# The probe calls the engine's own `windows_unported_error` and
# `windows_unported_delta_error` (stage 8, stage 10), so it has to be compiled
# with the same porting switches as the engine it links against. They are cache
# variables of the engine subproject, so the two cannot drift.
target_include_directories(spk_spike_core PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/../upstream/engine/include"
    "${CMAKE_CURRENT_SOURCE_DIR}/../upstream/engine/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/../upstream/engine/src/core")
if(SPK_ENABLE_PORTED_FEATURES AND NOT APPLE)
    target_compile_definitions(spk_spike_core PRIVATE SPK_ENABLE_PORTED_FEATURES=1
                                                        SPK_ENABLE_PORTED_OVERSCAN=1)
endif()

add_executable(spk_spike ${CMAKE_CURRENT_SOURCE_DIR}/spike_main.cpp)
target_link_libraries(spk_spike PRIVATE spk_spike_core)
