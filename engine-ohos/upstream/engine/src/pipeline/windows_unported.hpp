// Explicit boundaries for effects added upstream after the first Windows port.
// Included only by Windows call sites; macOS retains its upstream behavior.
//
// P-01 (SpektraLab-oh): two of the five are no longer boundaries. Scene latitude
// mapping (`src/pipeline/scene_latitude.cpp`, compiled on every backend) and the
// digital intermediate (the `spk_di_normalise` kernel, in the Vulkan table)
// were complete and merely walled off here, so `SPK_ENABLE_PORTED_FEATURES`
// lifts their refusals. P-02 adds the virtual contrast mask
// (`src/pipeline/contrast_mask.cpp`, plus the `spk_mask_reduce` and
// `spk_mask_epilogue` kernels) to that list. P-03a adds overscan's film
// renderer (`src/pipeline/overscan.cpp`, with its text rasteriser behind
// `overscan_host.hpp`) -- geometry only, the four Vulkan kernels are P-03b-d.
// It comes from CMake (`option(... ON)`); without it the file behaves exactly
// as upstream does, which is what a merge should see.
//
// P-03e (SpektraLab-oh): the date back is no longer a boundary either, but it
// is not unconditional. `node_overscan` in `src/pipeline/overscan.cpp` already
// carries a date-only path (`date_only`, an identity layout over the bare
// frame), so `placement = "frame"` with the `lcd` or `dots` face draws with the
// edge print switched off. What that path cannot do is the film *around* the
// gate: the rebate placement, the `data` face and `data_text` are placed in the
// inter-frame gap and need the overscan canvas, and the date-only layout always
// assumes 135. Those are refused by `date_imprint_dependency_error` below with
// their own message, never silently moved into the frame.
#pragma once
#include "params.hpp"

namespace spk {

inline const char* windows_unported_error(bool di, bool latitude, bool mask,
                                         bool overscan, bool date) {
#ifdef SPK_ENABLE_PORTED_FEATURES
    // Ported: accepted rather than refused. The parameters stay so every call
    // site above the switch keeps its shape, and the two refusals below keep
    // their order and their text.
    (void)di;
    (void)latitude;
    (void)mask;
#else
    if (di) return "digital intermediate is not implemented by the Windows Vulkan backend yet";
    if (latitude) return "scene latitude mapping is not implemented by the Windows Vulkan backend yet";
    if (mask) return "contrast mask is not implemented by the Windows Vulkan backend yet";
#endif
#ifdef SPK_ENABLE_PORTED_OVERSCAN
    // P-03a: overscan.cpp is compiled for this backend, so the layout is real
    // and the request is accepted. Its canvas kernel is stage B; a render that
    // reaches the disclosure fails in `dispatch`, not here.
    (void)overscan;
#else
    if (overscan) return "overscan is not implemented by the Windows Vulkan backend yet";
#endif
    // P-03e: the renderer exists (it is `node_overscan`'s date-only path), so
    // this is accepted on every backend that compiles `overscan.cpp`. Its
    // remaining dependencies are refused separately, by
    // `date_imprint_dependency_error` below.
    (void)date;
    return nullptr;
}

// The date back draws through `node_overscan`, which has a date-only path
// (`overscan.cpp:2230`, `date_only`: identity layout, bare frame, no canvas).
// Three requests still need the overscan canvas around the gate, and with the
// edge print switched off the renderer would drop them silently -- `rebate`
// falls through to the in-frame branch (`overscan.cpp:2120`), `data`/`data_text`
// are gated on `L.valid`, and a 120 format returns before drawing anything.
// So they are named here instead.
inline const char* date_imprint_dependency_error(const Params& p) {
    const DateImprintParams& d = p.film_render.date_imprint;
    if (!d.active || p.film_render.overscan.active) return nullptr;
    if (d.placement == "rebate")
        return "date_imprint: placement 'rebate' requires overscan";
    if (d.style == "data" || !d.data_text.empty())
        return "date_imprint: the data line requires overscan";
    const std::string& format = p.film_render.overscan.format;
    if (format != "135" && format != "135_half")
        return "date_imprint: a 120 format requires overscan (the date-only path "
               "lays out 135 and 135_half)";
    return nullptr;
}

inline const char* windows_unported_error(const Params& p) {
    if (const char* refusal = windows_unported_error(
            p.io.digital_intermediate, p.camera.scene_latitude.active,
            p.print_render.contrast_mask.active, p.film_render.overscan.active,
            p.film_render.date_imprint.active))
        return refusal;
    return date_imprint_dependency_error(p);
}

// Validate an already schema-checked delta before it mutates the session.
// A valid Windows session cannot already have any of these flags enabled.
// With `SPK_ENABLE_PORTED_FEATURES` three of the five are accepted (P-01, P-02)
// and with `SPK_ENABLE_PORTED_OVERSCAN` a fourth is (P-03a), so this only
// refuses date imprint -- and since P-03e not even that: the date's own
// dependencies are checked against the full params in `build()`, because a
// delta carries no session state to judge them against.
inline const char* windows_unported_delta_error(const Json& delta) {
    return windows_unported_error(delta.at("digital_intermediate").as_bool(),
                                  delta.at("scene_latitude_active").as_bool(),
                                  delta.at("contrast_mask_active").as_bool(),
                                  delta.at("overscan_active").as_bool(),
                                  delta.at("date_imprint_active").as_bool());
}

}  // namespace spk
