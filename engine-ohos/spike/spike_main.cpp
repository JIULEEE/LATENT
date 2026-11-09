// P0.5 spike CLI: prints one stage of run_spike() on stdout. Used for
// desktop/emulator-shell runs; the HarmonyOS HAP harness uses the same core
// through NAPI.
//
// usage: spk_spike <resources> <log-path|-> <stage 0..7>

#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "spike_core.h"

int main(int argc, char** argv) {
    const char* resources = argc > 1 ? argv[1] : "resources";
    const char* log_path = argc > 2 && std::strcmp(argv[2], "-") != 0 ? argv[2] : nullptr;
    const int stage = argc > 3 ? std::atoi(argv[3]) : 0;
    const std::string report = run_spike(resources, log_path, stage);
    std::fwrite(report.data(), 1, report.size(), stdout);
    return 0;
}
