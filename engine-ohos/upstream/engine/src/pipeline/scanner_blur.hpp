#pragma once
// `scanner_lens_blur`'s unit, in one place so the host test reads the same
// arithmetic the node does (engine-ohos/tests/scanner_blur).
//
// The wire value is **pixels at a 1600 px long edge** -- the live tier's
// default (`io.preview_long_edge`), i.e. the canvas the user tunes it on. A
// render at any other long edge gets the same *fraction of the frame*:
// sigma = value * long_edge / 1600. Before v0.55.0 it was raw pixels at every
// tier, so a 3400 px export was ~2.1x sharper than the canvas it came from.
#include <cstdint>

namespace spk {

constexpr double kScannerBlurRefEdge = 1600.0;

// `long_edge` 0 is a pipeline that was never given a frame: the raw value,
// which is what it always was, so the node count and the demand still agree.
inline double scanner_blur_sigma_px(double value, uint32_t long_edge) {
    if (!(value > 0.0)) return 0.0;
    if (long_edge == 0) return value;
    return value * double(long_edge) / kScannerBlurRefEdge;
}

}  // namespace spk
