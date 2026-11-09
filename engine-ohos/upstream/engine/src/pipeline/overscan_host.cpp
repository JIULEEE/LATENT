// overscan_host.cpp -- P-03: the non-Apple side of the host seam.
//
// Stage A compiled the layout and refused to draw. Stage B (P-03b) added the
// bounding box. Stage C (P-03c) added the coverage rasteriser: an even-odd
// scanline fill whose extent along x is integrated in closed form, an analytic
// disc for a circle, and the same separable Gaussian the Apple branch runs
// through vImage. Stage F adds text: `stb_truetype` reads the substitute fonts'
// `hmtx` for advances and their `glyf` outlines for the shapes, the outlines
// are flattened and handed to the same even-odd fill (a glyph's contours are
// filled together, so its counters are holes, not overdraw).
//
// The box is deliberately the same arithmetic as `overscan.cpp:886-925` (the
// Apple branch of `rasterise`), including the pad of 3 px + 3 sigma, so the two
// backends agree on where a group lands.
#if !defined(__APPLE__)
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <mutex>
#include <string>
#include <vector>

// The vendored header is at engine/third_party/stb; this file is at
// engine/src/pipeline. STB_TRUETYPE_IMPLEMENTATION is defined here and nowhere
// else in the tree (checked with grep), so this is the one TU that emits it.
#define STB_TRUETYPE_IMPLEMENTATION
#include "../../third_party/stb/stb_truetype.h"

#include "pipeline.hpp"
#include "overscan_host.hpp"

namespace spk {
namespace {

constexpr double kPi = 3.14159265358979323846;

// ---- Stage F: the substitute fonts ----------------------------------------
// The upstream faces are macOS system fonts. The shipped substitutes are the
// metric-compatible URW base35 faces in `engine-ohos/third_party/fonts/`
// (README there records the hmtx-vs-afm check: 95 printable ASCII characters,
// advance identical, 0-9 = 556/1000 em, space = 278/1000 em). No per-glyph
// scaling table is needed -- the advance is read straight from `hmtx`.
struct FontSlot {
    const char* file;
    std::vector<unsigned char> data;
    stbtt_fontinfo info{};
    bool tried = false;
    bool ok = false;
};

constexpr int kFontCount = 5;
FontSlot g_fonts[kFontCount] = {
    {"NimbusSans-Regular.ttf"},
    {"NimbusSans-Bold.ttf"},
    {"NimbusSansNarrow-Regular.ttf"},
    {"NimbusMonoPS-Regular.ttf"},
    {"NimbusMonoPS-Bold.ttf"},
};

// Guards the registry and the lazy reads. Every text entry point takes it; the
// poly/circle raster path never does.
std::mutex g_font_mutex;
std::string g_font_dir;
bool g_fonts_ready = false;
bool g_unknown_font_logged = false;

// Upstream name -> slot. The layout passes a fixed handful of names; an
// unknown one is a typo or an upstream change, so it falls back to Nimbus Sans
// Regular and is logged once (not once per op).
int font_slot_for(const char* name) {
    if (!name) return 0;
    const std::string n(name);
    if (n == "HelveticaNeue") return 0;
    if (n == "HelveticaNeue-Bold") return 1;
    if (n == "HelveticaNeue-Medium") return 0;
    if (n == "Menlo-Bold") return 4;
    if (n == "ArialNarrow") return 2;
    if (!g_unknown_font_logged) {
        g_unknown_font_logged = true;
        std::fprintf(stderr, "overscan: unknown font \"%s\"; using NimbusSans-Regular\n", name);
    }
    return 0;
}

bool read_file(const std::string& path, std::vector<unsigned char>& out) {
    std::FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    if (std::fseek(f, 0, SEEK_END) != 0) {
        std::fclose(f);
        return false;
    }
    const long n = std::ftell(f);
    if (n <= 0 || std::fseek(f, 0, SEEK_SET) != 0) {
        std::fclose(f);
        return false;
    }
    out.resize(size_t(n));
    const size_t got = std::fread(out.data(), 1, out.size(), f);
    std::fclose(f);
    if (got != out.size()) {
        out.clear();
        return false;
    }
    return true;
}

// Caller holds g_font_mutex. Reads the file on first use only.
bool load_slot(int slot) {
    FontSlot& f = g_fonts[slot];
    if (f.tried) return f.ok;
    f.tried = true;
    if (!g_fonts_ready) return false;
    if (!read_file(g_font_dir + "/" + f.file, f.data)) return false;
    const int off = stbtt_GetFontOffsetForIndex(f.data.data(), 0);
    if (off < 0 || !stbtt_InitFont(&f.info, f.data.data(), off)) {
        f.data.clear();
        return false;
    }
    f.ok = true;
    return true;
}

// Caller holds g_font_mutex.
const stbtt_fontinfo* font_info(int slot) {
    return load_slot(slot) ? &g_fonts[slot].info : nullptr;
}

// stb_truetype exposes unitsPerEm only through this scale
// (`stb_truetype.h:2664-2670`): ScaleForMappingEmToPixels(1) == 1/upm.
double units_per_em(const stbtt_fontinfo& info) {
    const float s = stbtt_ScaleForMappingEmToPixels(&info, 1.0f);
    return s > 0.0f ? 1.0 / double(s) : 1000.0;
}

// UTF-8 -> code points. A malformed sequence becomes U+FFFD and advances one
// byte, so a truncated string still measures and never reads past the end.
void decode_utf8(const std::string& s, std::vector<int>& out) {
    out.clear();
    out.reserve(s.size());
    size_t i = 0;
    while (i < s.size()) {
        const unsigned char c = static_cast<unsigned char>(s[i]);
        int cp = 0xFFFD;
        size_t n = 1;
        if (c < 0x80) {
            cp = c;
        } else if ((c & 0xE0) == 0xC0 && i + 1 < s.size() &&
                   (static_cast<unsigned char>(s[i + 1]) & 0xC0) == 0x80) {
            cp = ((c & 0x1F) << 6) | (static_cast<unsigned char>(s[i + 1]) & 0x3F);
            n = 2;
        } else if ((c & 0xF0) == 0xE0 && i + 2 < s.size() &&
                   (static_cast<unsigned char>(s[i + 1]) & 0xC0) == 0x80 &&
                   (static_cast<unsigned char>(s[i + 2]) & 0xC0) == 0x80) {
            cp = ((c & 0x0F) << 12) | ((static_cast<unsigned char>(s[i + 1]) & 0x3F) << 6) |
                 (static_cast<unsigned char>(s[i + 2]) & 0x3F);
            n = 3;
        } else if ((c & 0xF8) == 0xF0 && i + 3 < s.size() &&
                   (static_cast<unsigned char>(s[i + 1]) & 0xC0) == 0x80 &&
                   (static_cast<unsigned char>(s[i + 2]) & 0xC0) == 0x80 &&
                   (static_cast<unsigned char>(s[i + 3]) & 0xC0) == 0x80) {
            cp = ((c & 0x07) << 18) | ((static_cast<unsigned char>(s[i + 1]) & 0x3F) << 12) |
                 ((static_cast<unsigned char>(s[i + 2]) & 0x3F) << 6) |
                 (static_cast<unsigned char>(s[i + 3]) & 0x3F);
            n = 4;
        }
        out.push_back(cp);
        i += n;
    }
}

// Inverse of the canvas -> film map the kernels use (`overscan.cpp:866`):
// (u, v) = A^-1 ((s, t) - (cs, ct)) + (cu, cv), then mm -> canvas px.
void film_to_canvas_px(const OverscanLayout& L, double s, double t, double& x, double& y) {
    const double a = L.A[0], b = L.A[1], c = L.A[2], d = L.A[3];
    const double det = a * d - b * c;
    const double ds = s - L.cs, dt = t - L.ct;
    const double u = (d * ds - b * dt) / det + L.cu, v = (-c * ds + a * dt) / det + L.cv;
    x = u / L.px;
    y = v / L.px;
}

// Sub-scanlines per pixel row. The fill is analytic along x, so the only
// quantisation left is in y, and the midpoint rule is exact for a span whose
// integrand is linear in y. That fails in one place only: a row that holds a
// polygon vertex, where a span starts or stops inside the row (a horizontal
// edge, a spike). Those rows get the fine ladder; every other row stays at the
// 8 the plan calls for. Measured worst-case error against a 64x64 supersampled
// reference: see 设计文档
constexpr int kSubY = 8;
constexpr int kSubYVertex = 64;

// cov += `v` * the length of [xa, xb] inside pixel i, for every pixel the span
// touches. `row` is the window's first pixel; the window is [x0, x0 + w). The
// partial cells at the two ends are the antialiasing: the overlap is computed
// in closed form, never sampled. The middle is a plain `+= v`, so the inner
// loop the edge strip spends its time in stays a single float add per pixel.
void add_span(float* row, int x0, int w, double xa, double xb, float v) {
    if (!(xb > xa)) return;
    const double lo = double(x0) - 1.0, hi = double(x0 + w) + 1.0;
    if (xb <= lo || xa >= hi) return;
    xa = std::max(xa, lo);
    xb = std::min(xb, hi);
    const int first = std::max(x0, int(std::floor(xa)));
    const int last = std::min(x0 + w - 1, int(std::ceil(xb)) - 1);
    if (last < first) return;
    row[first - x0] += float(double(v) * (std::min(xb, double(first) + 1.0) - xa));
    for (int i = first + 1; i < last; ++i) row[i - x0] += v;
    if (last > first) row[last - x0] += float(double(v) * (xb - std::max(xa, double(last))));
}

// Even-odd scanline fill of one or more closed contours. `px` holds the
// canvas-px vertices as (x, y) pairs; `counts[c]` is the vertex count of
// contour c. Crossings are gathered across *all* contours before they are
// sorted and paired, which is what makes a glyph's counters (the hole in an
// "O", the two in a "B") subtract instead of overdraw: even-odd over the
// glyph's whole outline, exactly like CGContextEOFillPath. Edges are tested
// half-open, so a vertex shared by two edges is counted once and a horizontal
// edge is skipped.
void fill_contours(const std::vector<double>& px, const std::vector<int>& counts, float gain,
                   float* base, int x0, int y0, int w, int h) {
    int n = 0;
    for (int c : counts) n += c;
    if (n < 3) return;

    // One edge list for all contours; a contour's last vertex joins its first.
    std::vector<int> ea, eb;
    ea.reserve(size_t(n));
    eb.reserve(size_t(n));
    {
        int first = 0;
        for (int c : counts) {
            if (c <= 0) continue;
            for (int k = 0; k < c; ++k) {
                ea.push_back(first + k);
                eb.push_back(first + (k + 1) % c);
            }
            first += c;
        }
    }
    if (ea.empty()) return;

    double ymin = px[1], ymax = px[1];
    for (int i = 1; i < n; ++i) {
        ymin = std::min(ymin, px[2 * i + 1]);
        ymax = std::max(ymax, px[2 * i + 1]);
    }
    const int row_first = std::max(y0, int(std::floor(std::max(ymin, -1e7))));
    const int row_last = std::min(y0 + h - 1, int(std::ceil(std::min(ymax, 1e7))) - 1);
    if (row_last < row_first) return;

    // Rows that hold a vertex: only those can put a kink inside a row.
    std::vector<uint8_t> vertex_row(size_t(row_last - row_first + 1), 0);
    for (int i = 0; i < n; ++i) {
        const int r = int(std::floor(px[2 * i + 1]));
        if (r >= row_first && r <= row_last) vertex_row[size_t(r - row_first)] = 1;
    }

    std::vector<double> xs, prev;
    xs.reserve(ea.size());
    prev.reserve(ea.size());
    for (int r = row_first; r <= row_last; ++r) {
        const int nsub = vertex_row[size_t(r - row_first)] ? kSubYVertex : kSubY;
        const float step = gain / float(nsub);
        float* row = base + size_t(r - y0) * size_t(w);
        // A span that does not move between sub-scanlines (a vertical edge, an
        // axis-aligned rectangle -- the imprint's common case) is written once
        // with the accumulated weight instead of once per subline.
        int repeat = 0;
        for (int k = 0; k < nsub; ++k) {
            const double ys = double(r) + (double(k) + 0.5) / double(nsub);
            xs.clear();
            for (size_t e = 0; e < ea.size(); ++e) {
                const int i = ea[e], j = eb[e];
                const double ya = px[2 * i + 1], yb = px[2 * j + 1];
                if ((ya <= ys && ys < yb) || (yb <= ys && ys < ya)) {
                    const double xa = px[2 * i], xb = px[2 * j];
                    xs.push_back(xa + (ys - ya) * (xb - xa) / (yb - ya));
                }
            }
            std::sort(xs.begin(), xs.end());
            if (repeat > 0 && xs == prev) {
                ++repeat;
                continue;
            }
            if (repeat > 0)
                for (size_t q = 0; q + 1 < prev.size(); q += 2)
                    add_span(row, x0, w, prev[q], prev[q + 1], step * float(repeat));
            prev = xs;
            repeat = 1;
        }
        if (repeat > 0)
            for (size_t q = 0; q + 1 < prev.size(); q += 2)
                add_span(row, x0, w, prev[q], prev[q + 1], step * float(repeat));
    }
}

// The single-polygon call the Poly ops use: one contour, same fill.
void fill_poly(const std::vector<double>& px, int n, float gain, float* base, int x0, int y0,
               int w, int h) {
    fill_contours(px, std::vector<int>{n}, gain, base, x0, y0, w, h);
}

// Stage F: shape one Text op into the coverage bitmap.
//
// Coordinates, from `overscan.cpp:940-953`: user space is film millimetres
// with t *down*, and the text matrix is `Scale(hscale, -1)` -- the -1 is the
// "glyphs are up" flip. So a TrueType point (fx, fy) (font units, y up) lands
// at film t = baseline_t - fy * size/upm, not +. `op.scale_advances` scales the
// whole line (advances and tracking too, `overscan.cpp:950`); otherwise only
// the glyph shapes are widened along the baseline (`:951`) and the pen keeps
// the font's own advances.
//
// A glyph's contours are flattened here (16 segments per quadratic/cubic) and
// filled together by `fill_contours`, so its counters are holes. Each glyph is
// a separate fill call: glyphs do not overlap in a line, and their coverage
// adds like the other ops do.
struct GlyphContours {
    std::vector<double> px;
    std::vector<int> counts;
};

void rasterise_text(const OverscanLayout& L, const Op& op, float gain, float* base, int x0,
                    int y0, int w, int h) {
    if (op.text.empty() || !(op.size_mm > 0.0)) return;
    std::lock_guard<std::mutex> guard(g_font_mutex);
    const stbtt_fontinfo* info = font_info(font_slot_for(op.font));
    if (!info) return;

    const double upm = units_per_em(*info);
    const double scale = op.size_mm / upm;
    const double r = op.rot_deg * kPi / 180.0;
    const double cr = std::cos(r), sr = std::sin(r);
    // `hscale` widens the run exactly once, the way the Apple path does it:
    // either on the CTM (`scale_advances`) or in the text matrix, never both.
    // So both the pen and the outline's x carry the same factor.

    std::vector<int> cps;
    decode_utf8(op.text, cps);
    int space_adv = 0, space_lsb = 0;
    stbtt_GetCodepointHMetrics(info, ' ', &space_adv, &space_lsb);

    GlyphContours gc;
    double pen = 0.0;   // mm along the baseline, in advance space
    for (int cp : cps) {
        const int gid = stbtt_FindGlyphIndex(info, cp);
        int adv = space_adv, lsb = space_lsb;
        if (gid != 0) stbtt_GetGlyphHMetrics(info, gid, &adv, &lsb);
        const double adv_mm = double(adv) / upm * op.size_mm;

        if (gid != 0) {
            stbtt_vertex* verts = nullptr;
            const int nv = stbtt_GetGlyphShape(info, gid, &verts);
            int cur = 0;
            double cxp = 0.0, cyp = 0.0;
            auto emit = [&](double fx, double fy) {
                const double lx = (pen + fx * scale) * op.hscale;
                const double ly = -fy * scale;   // t is down, glyphs are up
                double X, Y;
                film_to_canvas_px(L, op.s + lx * cr - ly * sr, op.t + lx * sr + ly * cr, X, Y);
                gc.px.push_back(X);
                gc.px.push_back(Y);
            };
            for (int k = 0; k < nv; ++k) {
                const stbtt_vertex& v = verts[k];
                if (v.type == STBTT_vmove) {
                    if (cur > 0) gc.counts.push_back(cur);
                    emit(v.x, v.y);
                    cur = 1;
                    cxp = v.x;
                    cyp = v.y;
                } else if (v.type == STBTT_vline) {
                    emit(v.x, v.y);
                    ++cur;
                    cxp = v.x;
                    cyp = v.y;
                } else if (v.type == STBTT_vcurve) {
                    for (int seg = 1; seg <= 16; ++seg) {
                        const double t = double(seg) / 16.0, u = 1.0 - t;
                        emit(u * u * cxp + 2.0 * u * t * v.cx + t * t * v.x,
                             u * u * cyp + 2.0 * u * t * v.cy + t * t * v.y);
                    }
                    cur += 16;
                    cxp = v.x;
                    cyp = v.y;
                } else if (v.type == STBTT_vcubic) {
                    for (int seg = 1; seg <= 16; ++seg) {
                        const double t = double(seg) / 16.0, u = 1.0 - t;
                        emit(u * u * u * cxp + 3.0 * u * u * t * v.cx +
                                 3.0 * u * t * t * v.cx1 + t * t * t * v.x,
                             u * u * u * cyp + 3.0 * u * u * t * v.cy +
                                 3.0 * u * t * t * v.cy1 + t * t * t * v.y);
                    }
                    cur += 16;
                    cxp = v.x;
                    cyp = v.y;
                }
            }
            if (cur > 0) gc.counts.push_back(cur);
            if (verts) stbtt_FreeShape(info, verts);
        }
        pen += (adv_mm + op.tracking_mm) * op.hscale;
    }
    if (!gc.px.empty()) fill_contours(gc.px, gc.counts, gain, base, x0, y0, w, h);
}

// Antiderivative of sqrt(r^2 - u^2) over u, for the disc's chord length.
double circle_seg(double u, double r) {
    const double q = std::max(0.0, r * r - u * u);
    const double t = std::clamp(u / r, -1.0, 1.0);
    return 0.5 * (u * std::sqrt(q) + r * r * std::asin(t));
}

// Exact coverage of the unit pixel at (px0, py0) by the disc (cx, cy, r): the
// chord length is integrated along y in closed form, split at the heights where
// the chord leaves the pixel's x range. No sampling anywhere.
double disc_pixel_area(double cx, double cy, double r, double px0, double py0) {
    if (!(r > 0.0)) return 0.0;
    const double xl = px0, xr = px0 + 1.0, yb = py0, yt = py0 + 1.0;
    const double r2 = r * r;
    const double nx = std::clamp(cx, xl, xr), ny = std::clamp(cy, yb, yt);
    if ((nx - cx) * (nx - cx) + (ny - cy) * (ny - cy) >= r2) return 0.0;
    double far = 0.0;
    for (double x : {xl, xr})
        for (double y : {yb, yt}) far = std::max(far, (x - cx) * (x - cx) + (y - cy) * (y - cy));
    if (far <= r2) return 1.0;

    double bp[8];
    int nb = 0;
    bp[nb++] = yb;
    bp[nb++] = yt;
    if (cy - r > yb && cy - r < yt) bp[nb++] = cy - r;
    if (cy + r > yb && cy + r < yt) bp[nb++] = cy + r;
    for (double x : {xl, xr}) {
        const double dx = x - cx;
        if (std::fabs(dx) < r) {
            const double h = std::sqrt(r2 - dx * dx);
            if (cy - h > yb && cy - h < yt) bp[nb++] = cy - h;
            if (cy + h > yb && cy + h < yt) bp[nb++] = cy + h;
        }
    }
    // nb <= 8; a plain insertion sort keeps the array provably in bounds.
    for (int i = 1; i < nb; ++i) {
        const double v = bp[i];
        int j = i - 1;
        while (j >= 0 && bp[j] > v) {
            bp[j + 1] = bp[j];
            --j;
        }
        bp[j + 1] = v;
    }
    double area = 0.0;
    for (int i = 0; i + 1 < nb; ++i) {
        const double a = bp[i], b = bp[i + 1];
        if (!(b > a)) continue;
        const double u = 0.5 * (a + b) - cy;
        const double hw = std::sqrt(std::max(0.0, r2 - u * u));
        const double l = std::max(xl, cx - hw), rr = std::min(xr, cx + hw);
        if (!(rr > l)) continue;
        const bool left_out = (cx - hw) <= xl, right_out = (cx + hw) >= xr;
        const double seg = circle_seg(b - cy, r) - circle_seg(a - cy, r);
        if (left_out && right_out) area += b - a;
        else if (left_out) area += (cx - xl) * (b - a) + seg;
        else if (right_out) area += (xr - cx) * (b - a) + seg;
        else area += 2.0 * seg;
    }
    return std::clamp(area, 0.0, 1.0);
}

// Analytic disc: the canvas map is a rigid rotation plus a uniform scale, so a
// circle stays a circle and `r` in px is `size_mm / px` on both axes.
void fill_circle(double cx, double cy, double r, float gain, float* base, int x0, int y0, int w,
                 int h) {
    if (!(r > 0.0)) return;
    const double lim = 1e7;
    cx = std::clamp(cx, -lim, lim);
    cy = std::clamp(cy, -lim, lim);
    r = std::min(r, lim);
    const int c0 = std::max(x0, int(std::floor(cx - r - 1.0)));
    const int c1 = std::min(x0 + w - 1, int(std::ceil(cx + r + 1.0)));
    const int r0 = std::max(y0, int(std::floor(cy - r - 1.0)));
    const int r1 = std::min(y0 + h - 1, int(std::ceil(cy + r + 1.0)));
    for (int yy = r0; yy <= r1; ++yy) {
        float* row = base + size_t(yy - y0) * size_t(w);
        for (int xx = c0; xx <= c1; ++xx) {
            const double c = disc_pixel_area(cx, cy, r, double(xx), double(yy));
            if (c > 0.0) row[xx - x0] += float(c) * gain;
        }
    }
}

// Separable Gaussian with the Apple branch's parameters: sigma = blur_mm / px,
// radius ceil(3 sigma), normalised exp(-0.5 i^2 / sigma^2), edges extended
// (index clamp), horizontal pass then vertical -- the same order and the same
// kernel as `overscan.cpp:960-990`.
void blur_extend(std::vector<float>& cov, int w, int h, double sigma) {
    const int rad = int(std::ceil(3.0 * sigma));
    if (rad <= 0 || w <= 0 || h <= 0) return;
    std::vector<float> k(size_t(2 * rad + 1));
    double sum = 0.0;
    for (int i = -rad; i <= rad; ++i) {
        const double v = std::exp(-0.5 * double(i) * double(i) / (sigma * sigma));
        k[size_t(i + rad)] = float(v);
        sum += v;
    }
    for (float& v : k) v = float(double(v) / sum);
    std::vector<float> tmp(cov.size());
    for (int y = 0; y < h; ++y) {
        const float* src = cov.data() + size_t(y) * size_t(w);
        float* dst = tmp.data() + size_t(y) * size_t(w);
        std::fill(dst, dst + w, 0.0f);
        for (int i = -rad; i <= rad; ++i) {
            const float kv = k[size_t(i + rad)];
            const int lo = std::max(0, -i), hi = std::min(w, w - i);
            for (int x = lo; x < hi; ++x) dst[x] += kv * src[x + i];
            for (int x = 0; x < lo; ++x) dst[x] += kv * src[0];
            for (int x = hi; x < w; ++x) dst[x] += kv * src[w - 1];
        }
    }
    for (int y = 0; y < h; ++y) {
        float* dst = cov.data() + size_t(y) * size_t(w);
        std::fill(dst, dst + w, 0.0f);
        for (int i = -rad; i <= rad; ++i) {
            const float kv = k[size_t(i + rad)];
            const float* src = tmp.data() + size_t(std::clamp(y + i, 0, h - 1)) * size_t(w);
            for (int x = 0; x < w; ++x) dst[x] += kv * src[x];
        }
    }
}

}  // namespace

bool ovs_rasterise(const OverscanLayout& L, const Group& g, std::vector<float>& cov, int& x0,
                   int& y0, int& w, int& h) {
    cov.clear();
    x0 = y0 = w = h = 0;
    // `L.valid` is deliberately not required. It means "there is a film edge to
    // describe", and the date alone has none: `node_overscan` hands that case an
    // identity layout over the frame (px, canvas_w/h, A, cu/cv, cs/ct all set)
    // with `valid` left false. The Apple path's `rasterise()` never reads it
    // either, so gating on it here made the host draw nothing -- 0 px, not a
    // wrong corner. Everything this function actually needs is checked below.
    if (L.px <= 0.0 || L.canvas_w == 0 || L.canvas_h == 0 || g.ops.empty()) return false;

    // Bounding box in canvas px from each op's film-space extent (generous for
    // text: the layout does not know the advance of a face it never shaped).
    double xmin = 1e30, ymin = 1e30, xmax = -1e30, ymax = -1e30;
    auto grow = [&](double s, double t) {
        double x, y;
        film_to_canvas_px(L, s, t, x, y);
        xmin = std::min(xmin, x); ymin = std::min(ymin, y); xmax = std::max(xmax, x); ymax = std::max(ymax, y);
    };
    for (const Op& op : g.ops) {
        if (op.kind == Op::Poly) {
            for (size_t k = 0; k + 1 < op.pts.size(); k += 2) grow(op.pts[k], op.pts[k + 1]);
        } else if (op.kind == Op::Circle) {
            grow(op.pts[0] - op.size_mm, op.pts[1] - op.size_mm);
            grow(op.pts[0] + op.size_mm, op.pts[1] + op.size_mm);
        } else {
            // Stage F knows the real advance; before that (no font dir) keep
            // the generous per-character estimate the layout was built with.
            double len = ovs_text_width(op.font, op.size_mm, op.text, op.tracking_mm, op.hscale) +
                         op.size_mm;
            if (!(len > op.size_mm))
                len = (0.75 * op.size_mm * op.hscale +
                       op.tracking_mm * (op.scale_advances ? op.hscale : 1.0)) *
                          double(op.text.size()) + op.size_mm;
            const double r = op.rot_deg * kPi / 180.0;
            const double ex = std::cos(r), ey = std::sin(r);
            for (double a : {-0.3 * op.size_mm, len})
                for (double b : {-1.1 * op.size_mm, 0.4 * op.size_mm})
                    grow(op.s + a * ex - b * ey, op.t + a * ey + b * ex);
        }
    }
    const double pad = 3.0 + 3.0 * g.blur_mm / L.px;
    x0 = std::max(0, int(std::floor(xmin - pad)));
    y0 = std::max(0, int(std::floor(ymin - pad)));
    const int x1 = std::min(int(L.canvas_w), int(std::ceil(xmax + pad)));
    const int y1 = std::min(int(L.canvas_h), int(std::ceil(ymax + pad)));
    if (x1 - x0 <= 0 || y1 - y0 <= 0) { x0 = y0 = 0; return false; }

    w = x1 - x0;
    h = y1 - y0;
    cov.assign(size_t(w) * size_t(h), 0.0f);

    for (const Op& op : g.ops) {
        const float gain = std::clamp(float(op.gain), 0.0f, 1.0f);
        if (gain <= 0.0f) continue;
        if (op.kind == Op::Text) {
            rasterise_text(L, op, gain, cov.data(), x0, y0, w, h);
            continue;
        }
        if (op.kind == Op::Poly) {
            const size_t n = op.pts.size() / 2;
            std::vector<double> px(2 * n);
            for (size_t k = 0; k < n; ++k)
                film_to_canvas_px(L, op.pts[2 * k], op.pts[2 * k + 1], px[2 * k], px[2 * k + 1]);
            fill_poly(px, int(n), gain, cov.data(), x0, y0, w, h);
        } else if (op.pts.size() >= 2) {
            double cx, cy;
            film_to_canvas_px(L, op.pts[0], op.pts[1], cx, cy);
            fill_circle(cx, cy, op.size_mm / L.px, gain, cov.data(), x0, y0, w, h);
        }
    }

    // The CG path draws into an 8-bit grey bitmap, so coverage saturates there;
    // clamp before the blur for the same reason (and so the mask kernel never
    // sees a value above 1).
    for (float& v : cov) v = std::clamp(v, 0.0f, 1.0f);

    const double sigma = g.blur_mm / L.px;
    if (sigma > 0.3) blur_extend(cov, w, h, sigma);
    return true;
}

bool ovs_set_font_dir(const char* dir) {
    std::lock_guard<std::mutex> guard(g_font_mutex);
    if (!dir || !*dir) {
        g_font_dir.clear();
        g_fonts_ready = false;
        for (FontSlot& f : g_fonts) {
            f.data.clear();
            f.data.shrink_to_fit();
            f.tried = f.ok = false;
        }
        return false;
    }
    const std::string d(dir);
    if (g_fonts_ready && d == g_font_dir) return true;   // idempotent
    for (FontSlot& f : g_fonts) {
        f.data.clear();
        f.data.shrink_to_fit();
        f.tried = f.ok = false;
    }
    g_font_dir = d;
    g_unknown_font_logged = false;
    // Cheap check only: at least one font must be openable. The data is read
    // on the first text op, not here.
    bool any = false;
    for (const FontSlot& f : g_fonts) {
        std::FILE* fp = std::fopen((d + "/" + f.file).c_str(), "rb");
        if (fp) {
            any = true;
            std::fclose(fp);
        }
    }
    g_fonts_ready = any;
    if (!any) std::fprintf(stderr, "overscan: no font files under %s; text stays off\n", d.c_str());
    return any;
}

double ovs_text_width(const char* font, double size_mm, const std::string& text,
                      double tracking_mm, double hscale) {
    if (text.empty() || !(size_mm > 0.0)) return 0.0;
    std::lock_guard<std::mutex> guard(g_font_mutex);
    const stbtt_fontinfo* info = font_info(font_slot_for(font));
    if (!info) return 0.0;
    const double upm = units_per_em(*info);
    std::vector<int> cps;
    decode_utf8(text, cps);
    int space_adv = 0, space_lsb = 0;
    stbtt_GetCodepointHMetrics(info, ' ', &space_adv, &space_lsb);
    double sum = 0.0;
    for (int cp : cps) {
        int adv = space_adv, lsb = space_lsb;
        const int gid = stbtt_FindGlyphIndex(info, cp);
        if (gid != 0) stbtt_GetGlyphHMetrics(info, gid, &adv, &lsb);
        sum += double(adv) / upm * size_mm;
    }
    return (sum + tracking_mm * double(cps.size())) * hscale;
}

bool ovs_text_ready() {
    std::lock_guard<std::mutex> guard(g_font_mutex);
    return g_fonts_ready;
}

}  // namespace spk
#endif
