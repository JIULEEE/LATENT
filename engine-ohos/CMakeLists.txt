# Builds the unmodified upstream engine plus the P0.5 spike probe for HarmonyOS.
# Configure with toolchain-ohos.cmake (see build-ohos.sh).
cmake_minimum_required(VERSION 3.20)
project(spektralab_ohos LANGUAGES C CXX)

add_subdirectory(upstream/engine)
add_subdirectory(spike)
