# Builds the OHOS-ported SpektraLab engine (upstream/engine) and the spike probe for HarmonyOS.
# Configure with toolchain-ohos.cmake via scripts/build-engine.sh.
cmake_minimum_required(VERSION 3.20)
project(spektralab_ohos LANGUAGES C CXX)

add_subdirectory(upstream/engine)
add_subdirectory(spike)
