// overscan_host.hpp -- P-03 (RFC-032 §26-§27): the one Apple dependency the
// film renderer has, behind a seam.
//
// `overscan.cpp` decides where everything on the film goes: the gate's shape
// and place, the canvas, the perforations, the edge print's text and numbers,
// the date back, the fog and the leak. All of that is arithmetic in film
// millimetres, and all of it is platform-neutral. Only the last step -- turning
// the drawing ops (`Op`/`Group`, film mm) into a coverage bitmap -- needs a
// text shaper and a rasteriser: CoreText, CoreGraphics and vImage on macOS.
//
// This header is that last step, so a non-Apple backend can compile the layout
// unchanged and supply its own rasteriser.
//
// Stage A (patch 0004, P-03a) is the seam with nothing behind it:
//   * `ovs_rasterise` returns false -- no glyph is drawn, so no mask is
//     dispatched and no `.comp` kernel is needed yet;
//   * `ovs_text_width` returns 0 -- nothing is measured, so a text op's
//     bounding box is the one the layout already computed from `size_mm`;
//   * `ovs_text_ready` returns false -- callers can report "geometry only".
// The geometry, and with it the pixel pitch the whole chain converts
// micrometres with (`Pipeline::overscan_gate_long_mm`), is real.
//
// Stage B (patch 0006, P-03b) moves the bounding box into the backend: a
// non-Apple `ovs_rasterise` now walks the group's ops and computes the same
// canvas-pixel box the Apple path computes, but still draws nothing -- it
// returns false with `w = h = 0`, so no mask is dispatched.
//
// Stage C replaces the definitions in `overscan_host.cpp` with a backend that
// returns true and fills `cov`; nothing in this header or in `overscan.cpp`
// changes for that.
//
// Stage F adds the font seam: `ovs_set_font_dir` names the directory holding
// the substitute TTFs (engine create calls it once), and the backend then
// measures advances from `hmtx` and fills Text ops with real glyph outlines.
// The directory is only remembered here; the font files are read on first use.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>
#include <vector>

namespace spk {

struct OverscanLayout;   // pipeline.hpp

// The imprint drawing ops, in film millimetres (s along, t across, t down).
// P-03: named at `spk` scope rather than inside `overscan.cpp`'s unnamed
// namespace, because the platform rasteriser receives them -- the Apple code in
// `overscan.cpp` and the host seam take the same type. The data is unchanged.
struct Op {
    enum Kind { Text, Poly, Circle } kind = Text;   // Circle: pts = {s, t}, radius = size_mm
    std::string text;
    const char* font = "HelveticaNeue-Bold";
    double size_mm = 1.0;       // font size (em), mm
    double s = 0, t = 0;        // baseline start (Text) in film mm
    double rot_deg = 0;         // about (s, t)
    double tracking_mm = 0;
    double skew = 0;            // horizontal shear (seven-segment slant)
    double hscale = 1.0;        // Text: glyphs widened along the baseline (Kodak's wide numerals)
    // Text: `hscale` widens the glyphs' shapes only -- CoreText places them at
    // their own advances, so widened letters close up on each other. With this
    // set the whole line is scaled, advances and tracking with it, and the
    // string is `hscale` times as long (Kodak 120's extended face).
    bool scale_advances = false;
    std::vector<double> pts;    // Poly: s0,t0,s1,t1,... in film mm
    double gain = 1.0;          // this mark's share of the group's exposure (printing variance)
};

struct Group {
    std::vector<Op> ops;
    double exposure[3] = {0, 0, 0};   // raw exposure at full coverage, per layer
    double blur_mm = 0.0;
};

// Rasterise one group into a canvas-aligned coverage bitmap: `cov` is `w * h`
// floats in [0, 1], row-major, whose top-left corner is canvas pixel
// (`x0`, `y0`). Returns false when the group projects outside the canvas or
// when this backend cannot draw yet (Stage A/B always answer false; Stage B
// still computes the box and leaves it in `x0`/`y0`, with `w = h = 0`).
bool ovs_rasterise(const OverscanLayout& L, const Group& g, std::vector<float>& cov, int& x0,
                   int& y0, int& w, int& h);

// The advance of `text` in film millimetres at `size_mm`, `tracking_mm` between
// glyphs, widened by `hscale`. Stage A answers 0.
double ovs_text_width(const char* font, double size_mm, const std::string& text, double tracking_mm,
                      double hscale);

// ---------------------------------------------------------------------------
// The frame the film is laid out on, and the date back's place on it.
//
// A crop (`io.geometry.crop_*`) is a window onto the picture; it is not a new
// film frame. The gate, the rebate, the perforations and the date back are the
// camera's, and they are laid out on the frame *before* the crop -- the same
// rule that gives `node_geometry` the film's pixel pitch from the pre-crop long
// edge ("grain and halation do not coarsen when a crop is applied"). Laying
// the date back out on the cropped picture made it shrink and travel with the
// crop, and the canvas shrink under it: the owner, 2026-11-07 -- "背印按照逻辑
// 来讲应该是不管怎么裁切位置都是设置的位置，现在会被跟着一起裁切".
// ---------------------------------------------------------------------------

struct FrameDims {
    uint32_t w = 0, h = 0;
};

// The frame to lay the film out on: `source_w`/`source_h` are the picture's
// dims before the crop (0 when the caller does not know them), `frame_w`/
// `frame_h` the picture the pipeline actually carries. Falling back to the
// picture keeps a caller that never ran `node_geometry` working; the identity
// crop and the uncropped render are the same numbers either way.
inline FrameDims ovs_layout_frame(uint32_t frame_w, uint32_t frame_h, uint32_t source_w,
                                 uint32_t source_h) {
    FrameDims f;
    f.w = source_w ? source_w : frame_w;
    f.h = source_h ? source_h : frame_h;
    if (f.w == 0) f.w = 1;
    if (f.h == 0) f.h = 1;
    return f;
}

// The date back's box in film mm: `s0` is the box's left edge, `base` the
// baseline it sits on (the box runs `text_h` above it), and `turned` says the
// film runs down the picture ((s, t) = (h - tf, sf)).
struct DateBox {
    double s0 = 0.0;
    double base = 0.0;
    bool turned = false;
};

// Place the box at the chosen corner of `[frame_s0, frame_s0 + frame_along] x
// [frame_t0, frame_t0 + frame_across]`, inset by (`inset_x`, `inset_y`) and
// kept inside the frame. `lcd` widens the keep-in margin by the slant it needs;
// `text_h` is the box's height (the glyph size), `text_w` its advance.
inline DateBox ovs_date_box(double frame_s0, double frame_t0, double frame_along,
                            double frame_across, bool turned, double text_w, double text_h,
                            double inset_x, double inset_y, bool right, bool bottom, bool lcd) {
    DateBox b;
    b.turned = turned;
    // The slant, and the blur: text wider than the frame starts at its left.
    const double over = (lcd ? text_h * std::tan(8.0 * 3.14159265358979323846 / 180.0) : 0.0) + 0.1;
    const double lo_s = frame_s0 + 0.1;
    b.s0 = std::clamp(right ? frame_s0 + frame_along - inset_x - text_w : frame_s0 + inset_x,
                      lo_s, std::max(lo_s, frame_s0 + frame_along - text_w - over));
    b.base = std::clamp(bottom ? frame_t0 + frame_across - inset_y : frame_t0 + inset_y + text_h,
                        std::min(frame_t0 + text_h + 0.1, frame_t0 + frame_across - 0.1),
                        frame_t0 + frame_across - 0.1);
    return b;
}

// True once this backend can shape and draw text (Stage F). False until a
// font directory with at least one readable font has been set.
bool ovs_text_ready();

// Point the backend at the directory holding the substitute fonts (normally
// `<resources_dir>/fonts`). Returns whether at least one font file is readable;
// idempotent. The files themselves are read lazily on first use, so a create
// that never draws text does not pay the ~900 KB read.
bool ovs_set_font_dir(const char* dir);

}  // namespace spk
