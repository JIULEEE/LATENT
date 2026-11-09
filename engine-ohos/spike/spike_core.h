// Shared probe core: runs ONE stage of the P0.5 measurement and returns its
// report as text. Used by both the standalone `spk_spike` CLI and the
// HarmonyOS HAP harness (which cannot rely on stdout reaching hdc).
#pragma once

#include <string>

// `resources` is the engine resources directory (expects spektrafilm_constants.bin,
// profiles/, vulkan/*.spv).
// `log_path` may be null/empty; when set, every line is appended and flushed
// immediately so a killed process keeps everything printed so far.
// `stage`: 0 = base matrix, 1 = 12 MP, 2 = 24 MP, 3 = 45 MP, 4 = rerun base,
// 5 = live LUT paper swap, 6 = continuous drag, 7 = live film swap.
std::string run_spike(const char* resources, const char* log_path, int stage);
