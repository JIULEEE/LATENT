// Off-path adapters for upstream effects that still depend on Apple services.
// Mac build.sh globs pipeline/*.cpp, so the whole translation unit is guarded.
#ifndef __APPLE__
#include "pipeline.hpp"
#include "windows_unported.hpp"

namespace spk {

// P-03a: with SPK_ENABLE_PORTED_OVERSCAN the real implementations live in
// overscan.cpp (compiled for this backend too). Without it, the upstream
// placeholders stay exactly as they were -- including the two that look like
// refusals but are not: `overscan_gate_long_mm` and `overscan_frame` decide the
// chain's pixel pitch and the session's cached layout, so they must come from
// the real layout, never from a zero.
#if !defined(SPK_ENABLE_PORTED_OVERSCAN)
bool Pipeline::overscan_wanted() const { return params_.film_render.overscan.active; }

double Pipeline::overscan_gate_long_mm() const { return params_.camera.film_format_mm; }

void Pipeline::overscan_frame(uint32_t& frame_w, uint32_t& frame_h) const {
    frame_w = frame_h = 0;
}

bool Pipeline::set_overscan_frame(uint32_t, uint32_t, std::string& error) {
    if (!overscan_wanted()) return true;
    error = windows_unported_error(false, false, false, true, false);
    return false;
}

// Main added spk_overscan_geometry after the Windows port's root (61bfc49);
// the clean textual merge left this undefined and the non-Apple engine did
// not link. Overscan is refused here, so there is never a layout to report.
std::string Pipeline::overscan_geometry_json() const { return "{\"valid\":false}"; }

bool Pipeline::node_overscan(const Image& in, Image& out, std::string& error) {
    if (params_.film_render.overscan.active) {
        error = windows_unported_error(false, false, false, true, false);
        return false;
    }
    // P-03e: the date back is not an overscan feature -- `placement = "frame"`
    // draws on the bare frame -- but its renderer *is* `node_overscan`'s date
    // path in overscan.cpp, and this build does not compile that file. So it is
    // refused here in its own words, and never silently skipped.
    if (params_.film_render.date_imprint.active) {
        error = "date imprint needs the ported overscan renderer "
                "(SPK_ENABLE_PORTED_OVERSCAN): its date path lives in overscan.cpp";
        return false;
    }
    out = in;
    return true;
}

bool Pipeline::node_overscan_film_present(const Image& in, Image& out, std::string& error) {
    return node_overscan(in, out, error);
}

bool Pipeline::node_overscan_light(const Image& in, Image& out, std::string& error) {
    return node_overscan(in, out, error);
}
#endif  // !SPK_ENABLE_PORTED_OVERSCAN

// P-02: with SPK_ENABLE_PORTED_FEATURES the real implementation lives in
// contrast_mask.cpp (compiled for this backend too). Without it, the upstream
// refusal stays exactly as it was.
#if !defined(SPK_ENABLE_PORTED_FEATURES)
bool Pipeline::contrast_mask_wanted() const { return params_.print_render.contrast_mask.active; }

void Pipeline::release_contrast_mask() {
    mask_on_ = false;
    mask_coef_ = gpu::BufferRef{};
    band_row0_ = 0;
}

bool Pipeline::prepare_contrast_mask(const Image&, std::string& error, std::vector<float>* delta) {
    release_contrast_mask();
    if (delta) delta->clear();
    if (!contrast_mask_wanted()) return true;
    error = windows_unported_error(false, false, true, false, false);
    return false;
}

bool Pipeline::contrast_mask_field(const Image& cmy, std::vector<float>& delta, uint32_t& gw,
                                   uint32_t& gh, std::string& error) {
    gw = gh = 0;
    return prepare_contrast_mask(cmy, error, &delta);
}

bool Pipeline::node_contrast_mask_epilogue(const Image&, Image&, std::string& error) {
    error = windows_unported_error(false, false, true, false, false);
    return false;
}
#endif  // !SPK_ENABLE_PORTED_FEATURES

}  // namespace spk
#endif  // !__APPLE__
