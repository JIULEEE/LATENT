// Host-side checks for ovs_rasterise: accuracy against an exact analytic
// polygon reference, determinism, edge monotonicity, and a timing run at the
// full-res edge-strip size. Not part of the shipped tree.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdarg>
#include <cstring>
#include <cstdlib>
#include <ctime>
#include <vector>

#include "pipeline.hpp"
#include "overscan_host.hpp"

namespace {

struct P2 {
    double x, y;
};

spk::OverscanLayout make_layout(uint32_t cw, uint32_t ch, double mm_per_px) {
    spk::OverscanLayout L;
    L.valid = true;
    L.format = "135";
    L.px = mm_per_px;
    L.canvas_w = cw;
    L.canvas_h = ch;
    L.A[0] = 1.0; L.A[1] = 0.0; L.A[2] = 0.0; L.A[3] = 1.0;
    L.cs = 0.0; L.ct = 0.0;
    L.cu = 0.5 * double(cw) * mm_per_px;
    L.cv = 0.5 * double(ch) * mm_per_px;
    return L;
}

// canvas px -> film mm, for the identity-rotation layout above.
double fs(const spk::OverscanLayout& L, double x) { return x * L.px - L.cu; }
double ft(const spk::OverscanLayout& L, double y) { return y * L.px - L.cv; }

// Dump a coverage raster as a full-range 8-bit PGM, so a build can be
// fingerprinted (sha256) and two builds compared byte for byte.
void dump_pgm(const char* path, const std::vector<float>& cov, int w, int h) {
    std::FILE* f = std::fopen(path, "wb");
    if (!f) return;
    std::fprintf(f, "P5\n%d %d\n255\n", w, h);
    for (int i = 0; i < w * h; ++i) {
        const double v = std::clamp(double(cov[size_t(i)]), 0.0, 1.0);
        std::fputc(int(std::lround(v * 255.0)), f);
    }
    std::fclose(f);
}

spk::Group poly_group(const spk::OverscanLayout& L, const std::vector<P2>& poly, double gain,
                      double blur_mm = 0.0) {
    spk::Group g;
    g.blur_mm = blur_mm;
    spk::Op op;
    op.kind = spk::Op::Poly;
    op.gain = gain;
    for (const P2& p : poly) {
        op.pts.push_back(fs(L, p.x));
        op.pts.push_back(ft(L, p.y));
    }
    g.ops.push_back(op);
    return g;
}

spk::Group circle_group(const spk::OverscanLayout& L, double cx, double cy, double r_px, double gain) {
    spk::Group g;
    spk::Op op;
    op.kind = spk::Op::Circle;
    op.gain = gain;
    op.pts.push_back(fs(L, cx));
    op.pts.push_back(ft(L, cy));
    op.size_mm = r_px * L.px;
    g.ops.push_back(op);
    return g;
}

// Exact coverage of the unit pixel at (x0, y0) by a simple polygon:
// Sutherland-Hodgman clip against the pixel square, then the shoelace area.
double poly_pixel_area(const std::vector<P2>& poly, double x0, double y0) {
    std::vector<P2> a = poly, b;
    for (int k = 0; k < 4; ++k) {
        b.clear();
        auto inside = [&](const P2& v) {
            switch (k) {
                case 0: return v.x >= x0;
                case 1: return v.x <= x0 + 1.0;
                case 2: return v.y >= y0;
                default: return v.y <= y0 + 1.0;
            }
        };
        auto cut = [&](const P2& u, const P2& v) {
            if (k < 2) {
                const double X = (k == 0) ? x0 : x0 + 1.0;
                const double t = (X - u.x) / (v.x - u.x);
                return P2{X, u.y + t * (v.y - u.y)};
            }
            const double Y = (k == 2) ? y0 : y0 + 1.0;
            const double t = (Y - u.y) / (v.y - u.y);
            return P2{u.x + t * (v.x - u.x), Y};
        };
        for (size_t i = 0; i < a.size(); ++i) {
            const P2 p = a[i], q = a[(i + 1) % a.size()];
            const bool ip = inside(p), iq = inside(q);
            if (ip) b.push_back(p);
            if (ip != iq) b.push_back(cut(p, q));
        }
        a.swap(b);
        if (a.empty()) return 0.0;
    }
    double s = 0.0;
    for (size_t i = 0; i < a.size(); ++i) {
        const P2 p = a[i], q = a[(i + 1) % a.size()];
        s += p.x * q.y - q.x * p.y;
    }
    return std::fabs(s) * 0.5;
}

double circle_pixel_area(double cx, double cy, double r, double x0, double y0, int n) {
    int hit = 0;
    for (int j = 0; j < n; ++j)
        for (int i = 0; i < n; ++i) {
            const double dx = x0 + (double(i) + 0.5) / n - cx;
            const double dy = y0 + (double(j) + 0.5) / n - cy;
            if (dx * dx + dy * dy <= r * r) ++hit;
        }
    return double(hit) / double(n * n);
}

double ms_since(clock_t a) { return 1000.0 * double(clock() - a) / double(CLOCKS_PER_SEC); }

int g_fail = 0;
void check(const char* name, bool ok, const char* fmt = "", ...) {
    std::printf("  %s %-56s ", ok ? "ok  " : "FAIL", name);
    va_list ap;
    va_start(ap, fmt);
    std::vprintf(fmt, ap);
    va_end(ap);
    std::printf("\n");
    if (!ok) ++g_fail;
}

}  // namespace

int main() {
    const double px = 36.25 / 1200.0;
    const spk::OverscanLayout L = make_layout(1200, 800, px);

    // Fonts are loaded lazily; `ovs_set_font_dir` only records the directory.
    // Run from tmp/ovs_test, so the in-tree copies are two levels up.
    const char* env_dir = std::getenv("OVS_FONT_DIR");
    const char* font_dir = env_dir && *env_dir ? env_dir : "../../engine-ohos/third_party/fonts";

    // ---- 1. the plain case: one rect over the middle, centre == gain --------
    std::printf("1. rect, gain 0.75, no blur\n");
    {
        std::vector<P2> rect = {{100.5, 50.25}, {1100.5, 50.25}, {1100.5, 750.25}, {100.5, 750.25}};
        spk::Group g = poly_group(L, rect, 0.75);
        std::vector<float> cov;
        int x0 = 0, y0 = 0, w = 0, h = 0;
        const bool ok = spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
        check("returns true", ok);
        check("w, h > 0", w > 0 && h > 0, "w=%g h=%g", double(w), double(h));
        check("x0, y0 inside canvas", x0 >= 0 && y0 >= 0 && x0 + w <= 1200 && y0 + h <= 800,
              "x0=%g y0=%g", double(x0), double(y0));
        check("cov.size() == w*h", cov.size() == size_t(w) * size_t(h));
        const float centre = cov[size_t(400 - y0) * size_t(w) + size_t(600 - x0)];
        check("centre == gain +-0.02", std::fabs(centre - 0.75f) <= 0.02f, "centre=%g", double(centre));
        const float c00 = cov[0], c10 = cov[size_t(w) - 1], c01 = cov[size_t(h - 1) * size_t(w)],
                    c11 = cov[size_t(h - 1) * size_t(w) + size_t(w) - 1];
        check("four corners == 0", c00 == 0.0f && c10 == 0.0f && c01 == 0.0f && c11 == 0.0f,
              "corners=%g %g %g %g", double(c00), double(c10), double(c01), double(c11));
        double mean = 0.0, mx = 0.0;
        for (float v : cov) { mean += v; mx = std::max(mx, double(v)); }
        mean /= double(cov.size());
        std::printf("     bbox=(%d,%d) %dx%d  mean=%.4f  max=%.4f\n", x0, y0, w, h, mean, mx);

        std::vector<float> cov2;
        int a0 = 0, b0 = 0, w2 = 0, h2 = 0;
        spk::ovs_rasterise(L, g, cov2, a0, b0, w2, h2);
        check("second run byte-identical", cov.size() == cov2.size() && a0 == x0 && b0 == y0 &&
                                             w2 == w && h2 == h &&
                                             std::memcmp(cov.data(), cov2.data(), cov.size() * sizeof(float)) == 0);
    }

    // ---- 2. accuracy vs the exact analytic polygon coverage ---------------
    std::printf("2. polygon coverage vs exact area (no blur)\n");
    {
        struct Shape {
            const char* name;
            std::vector<P2> poly;
        };
        std::vector<Shape> shapes;
        shapes.push_back({"axis-aligned rect, sub-pixel offset",
                          {{100.3, 60.7}, {180.6, 60.7}, {180.6, 140.2}, {100.3, 140.2}}});
        shapes.push_back({"45 deg triangle", {{100.0, 100.0}, {180.0, 100.0}, {180.0, 180.0}}});
        {
            const double a = 30.0 * 3.14159265358979323846 / 180.0;
            std::vector<P2> r;
            for (P2 c : {P2{-30, -20}, P2{30, -20}, P2{30, 20}, P2{-30, 20}})
                r.push_back({140.0 + c.x * std::cos(a) - c.y * std::sin(a),
                             120.0 + c.x * std::sin(a) + c.y * std::cos(a)});
            shapes.push_back({"rotated rect (30 deg)", r});
        }
        shapes.push_back({"thin diagonal strip, 0.35 px wide",
                          {{110.0, 100.0}, {190.0, 180.0}, {190.0, 180.35}, {110.0, 100.35}}});
        shapes.push_back({"horizontal base on a pixel boundary",
                          {{120.0, 100.0}, {200.0, 100.0}, {160.0, 160.0}}});
        shapes.push_back({"spike: 1.5 px wide, 40 px tall",
                          {{150.0, 100.0}, {151.5, 100.0}, {151.0, 140.0}}});

        for (const Shape& s : shapes) {
            spk::Group g = poly_group(L, s.poly, 1.0);
            std::vector<float> cov;
            int x0 = 0, y0 = 0, w = 0, h = 0;
            const bool rok = spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
            std::printf("     [dbg] %s ok=%d x0=%d y0=%d w=%d h=%d size=%zu\n", s.name, int(rok),
                        x0, y0, w, h, cov.size());
            double xmin = 1e9, xmax = -1e9, ymin = 1e9, ymax = -1e9;
            for (const P2& p : s.poly) {
                xmin = std::min(xmin, p.x); xmax = std::max(xmax, p.x);
                ymin = std::min(ymin, p.y); ymax = std::max(ymax, p.y);
            }
            double worst = 0.0, sum = 0.0;
            int n = 0;
            for (int y = int(std::floor(ymin)) - 1; y <= int(std::ceil(ymax)) + 1; ++y)
                for (int x = int(std::floor(xmin)) - 1; x <= int(std::ceil(xmax)) + 1; ++x) {
                    if (x < x0 || y < y0 || x >= x0 + w || y >= y0 + h) continue;
                    const double ref = poly_pixel_area(s.poly, double(x), double(y));
                    const double got = double(cov[size_t(y - y0) * size_t(w) + size_t(x - x0)]);
                    worst = std::max(worst, std::fabs(got - ref));
                    sum += std::fabs(got - ref);
                    ++n;
                }
            check(s.name, worst <= 2.0 / 255.0, "max=%.2f/255 mean=%.2f/255",
                  worst * 255.0, (sum / double(n)) * 255.0);
        }
    }

    // ---- 3. circle accuracy -------------------------------------------------
    std::printf("3. circle coverage vs 256x256 supersampled reference\n");
    {
        for (double r : {10.3, 3.7, 0.8}) {
            const double cx = 150.2, cy = 150.7;
            spk::Group g = circle_group(L, cx, cy, r, 1.0);
            std::vector<float> cov;
            int x0 = 0, y0 = 0, w = 0, h = 0;
            spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
            double worst = 0.0;
            for (int y = int(cy - r) - 1; y <= int(cy + r) + 1; ++y)
                for (int x = int(cx - r) - 1; x <= int(cx + r) + 1; ++x) {
                    const double ref = circle_pixel_area(cx, cy, r, double(x), double(y), 256);
                    const double got = double(cov[size_t(y - y0) * size_t(w) + size_t(x - x0)]);
                    worst = std::max(worst, std::fabs(got - ref));
                }
            char name[64];
            std::snprintf(name, sizeof name, "circle r=%.1f px", r);
            check(name, worst <= 3.0 / 255.0, "max=%.2f/255", worst * 255.0);
        }
    }

    // ---- 4. edge profile is monotone across one pixel ----------------------
    std::printf("4. vertical edge profile\n");
    {
        std::vector<P2> rect = {{150.35, 100.0}, {200.0, 100.0}, {200.0, 200.0}, {150.35, 200.0}};
        spk::Group g = poly_group(L, rect, 1.0);
        std::vector<float> cov;
        int x0 = 0, y0 = 0, w = 0, h = 0;
        spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
        bool mono = true;
        double prev = -1.0;
        for (int x = std::max(146, x0); x <= 154; ++x) {
            const double v = double(cov[size_t(150 - y0) * size_t(w) + size_t(x - x0)]);
            if (v < prev - 1e-6) mono = false;
            prev = v;
        }
        check("monotone non-decreasing over the edge", mono);
        const double e = double(cov[size_t(150 - y0) * size_t(w) + size_t(150 - x0)]);
        check("edge pixel == 0.65 +-0.01", std::fabs(e - 0.65) <= 0.01, "got=%g", e);
    }

    // ---- 5. text: metrics and glyph raster (Stage F) -----------------------
    std::printf("5. text op\n");
    {
        // Before any directory is set the seam reports not-ready and measures
        // nothing. This is the Stage A contract, kept as a guard.
        check("text_ready == 0 before set_font_dir", !spk::ovs_text_ready());

        // Point the seam at the in-tree fonts. Width and raster both need it.
        const bool loaded = spk::ovs_set_font_dir(font_dir);
        check("set_font_dir loads a font", loaded, "dir=%s", font_dir);
        check("text_ready == 1 after set_font_dir", spk::ovs_text_ready());

        // "KODAK 400TX" at 1 mm with 0.04 mm tracking, from the Helvetica AFM
        // advances (1/1000 em): K=667 O=778 D=722 A=667 K=667 space=278
        // 4=556 0=556 0=556 T=611 X=667. Sum = 6725/1000 = 6.725 mm, plus
        // 11 * 0.04 = 0.44 mm tracking => 7.165 mm.
        const double expect = 7.165;
        const double tw = spk::ovs_text_width("HelveticaNeue", 1.0, "KODAK 400TX", 0.04, 1.0);
        check("HelveticaNeue width == AFM 7.165 mm (<=0.5%)",
              std::fabs(tw - expect) <= 0.005 * expect, "got=%.6f want=%.6f", tw, expect);

        // Monospace self-check: ten digits are ten advances, to the last bit.
        const double one = spk::ovs_text_width("Menlo-Bold", 1.0, "0", 0.0, 1.0);
        const double ten = spk::ovs_text_width("Menlo-Bold", 1.0, "0123456789", 0.0, 1.0);
        check("Menlo digits == 10 * advance", ten == 10.0 * one, "one=%.9f ten=%.9f", one, ten);

        auto text_group = [&](const char* text, double size_mm, double gain) {
            spk::Group g;
            spk::Op op;
            op.kind = spk::Op::Text;
            op.text = text;
            op.font = "HelveticaNeue-Bold";
            op.size_mm = size_mm;
            op.gain = gain;
            op.s = fs(L, 600.0);
            op.t = ft(L, 400.0);
            g.ops.push_back(op);
            return g;
        };

        spk::Group g = text_group("KODAK 400TX", 1.0, 1.0);
        std::vector<float> cov;
        int x0 = 0, y0 = 0, cw = 0, ch = 0;
        const bool ok = spk::ovs_rasterise(L, g, cov, x0, y0, cw, ch);
        double mx = 0.0;
        for (float v : cov) mx = std::max(mx, double(v));
        check("glyphs rasterise (0 < max cov <= gain)",
              ok && cw > 0 && ch > 0 && mx > 0.0 && mx <= 1.0 + 1e-6, "max=%g w=%d h=%d", mx, cw, ch);

        // Determinism: the same group twice must produce identical bytes.
        std::vector<float> cov2;
        int x1 = 0, y1 = 0, w1 = 0, h1 = 0;
        spk::ovs_rasterise(L, text_group("KODAK 400TX", 1.0, 1.0), cov2, x1, y1, w1, h1);
        check("deterministic (memcmp)",
              x0 == x1 && y0 == y1 && cw == w1 && ch == h1 && cov.size() == cov2.size() &&
                  std::memcmp(cov.data(), cov2.data(), cov.size() * sizeof(float)) == 0);

        // An empty string keeps the box (the layout still asks for one) and
        // writes nothing; it must not crash on an empty outline list.
        std::vector<float> cov0;
        int x2 = 0, y2 = 0, w2 = 0, h2 = 0;
        const bool ok0 = spk::ovs_rasterise(L, text_group("", 1.0, 1.0), cov0, x2, y2, w2, h2);
        double mx0 = 0.0;
        for (float v : cov0) mx0 = std::max(mx0, double(v));
        check("empty text: box kept, coverage empty", ok0 && w2 > 0 && h2 > 0 && mx0 == 0.0,
              "w=%d h=%d max=%g", w2, h2, mx0);
    }

    // ---- 6. blur: sigma > 0.3 runs, sigma <= 0.3 does not -----------------
    std::printf("6. gaussian\n");
    {
        std::vector<P2> rect = {{300.0, 300.0}, {900.0, 300.0}, {900.0, 500.0}, {300.0, 500.0}};
        spk::Group gb = poly_group(L, rect, 1.0, 0.5 * px);   // sigma = 0.5 px
        std::vector<float> cov;
        int x0 = 0, y0 = 0, w = 0, h = 0;
        spk::ovs_rasterise(L, gb, cov, x0, y0, w, h);
        const double outside = double(cov[size_t(300 - 1 - y0) * size_t(w) + size_t(600 - x0)]);
        const double centre = double(cov[size_t(400 - y0) * size_t(w) + size_t(600 - x0)]);
        check("blur leaks past the edge", outside > 0.0 && outside < 0.2, "outside=%g", outside);
        check("centre stays saturated", std::fabs(centre - 1.0) < 0.02, "centre=%g", centre);
        spk::Group gn = poly_group(L, rect, 1.0, 0.2 * px);   // sigma = 0.2 px: no blur
        std::vector<float> covn;
        spk::ovs_rasterise(L, gn, covn, x0, y0, w, h);
        check("sigma <= 0.3 leaves a hard edge",
              covn[size_t(300 - 1 - y0) * size_t(w) + size_t(600 - x0)] == 0.0f);
    }

    // ---- 7. timing at the full-res edge strip -----------------------------
    std::printf("7. timing: 8189x512 strip, blur sigma 0.5\n");
    {
        const spk::OverscanLayout S = make_layout(8189, 512, px);
        std::vector<P2> strip = {{0.0, 20.0}, {8189.0, 20.0}, {8189.0, 492.0}, {0.0, 492.0}};
        spk::Group g = poly_group(S, strip, 1.0, 0.5 * px);
        std::vector<float> cov;
        int x0 = 0, y0 = 0, w = 0, h = 0;
        double ms = 1e9;
        for (int it = 0; it < 3; ++it) {
            const clock_t t0 = clock();
            spk::ovs_rasterise(S, g, cov, x0, y0, w, h);
            ms = std::min(ms, ms_since(t0));
        }
        std::printf("     %dx%d  %.1f ms (best of 3, incl. blur)  (%.2f Mpx/s)\n", w, h, ms,
                    double(w) * double(h) / 1e6 / (ms / 1000.0));
        {
            spk::Group g0 = poly_group(S, strip, 1.0, 0.0);
            double ms0 = 1e9;
            for (int it = 0; it < 3; ++it) {
                const clock_t t0 = clock();
                spk::ovs_rasterise(S, g0, cov, x0, y0, w, h);
                ms0 = std::min(ms0, ms_since(t0));
            }
            std::printf("     fill only (no blur)                       %.1f ms (best of 3)\n", ms0);
        }

        // A gate-shaped poly (the real edge print is a rounded rect outline).
        std::vector<P2> gate = {{600.0, 40.0}, {7600.0, 40.0}, {7600.0, 470.0}, {600.0, 470.0}};
        spk::Group g2 = poly_group(S, gate, 1.0, 0.5 * px);
        const clock_t t1 = clock();
        spk::ovs_rasterise(S, g2, cov, x0, y0, w, h);
        std::printf("     gate rect  %dx%d  %.1f ms\n", w, h, ms_since(t1));
    }

    // ---- 8. identity layout with `valid == false`: the date-only path ------
    // `node_overscan` draws the date alone on an identity layout over the frame
    // and leaves `valid` false -- there is no film edge to describe -- while
    // filling in px / canvas_w / canvas_h / A / cu / cv. Gating the rasteriser
    // on `valid` made the host draw nothing here (0 px), which is what
    // `overscan_checks.py` reported as "the date lands lower right -- 0 px".
    std::printf("8. identity layout, valid == false (date alone)\n");
    {
        const bool loaded = spk::ovs_set_font_dir(font_dir);
        check("fonts load for the identity case", loaded || spk::ovs_text_ready(), "dir=%s", font_dir);
        spk::OverscanLayout I = make_layout(1200, 800, px);
        I.valid = false;           // what the date-only branch leaves behind
        I.cu = 0.0; I.cv = 0.0;    // film mm measured from the frame's own corner
        spk::Group g;
        spk::Op op;
        op.kind = spk::Op::Text;
        op.text = "26 9 28";
        op.font = "HelveticaNeue-Bold";
        op.size_mm = 1.3;
        op.gain = 1.0;
        op.s = 29.0;               // near the frame's right edge (36.25 mm wide)
        op.t = 21.0;               // and its lower edge (24.17 mm tall)
        g.ops.push_back(op);
        std::vector<float> cov;
        int x0 = 0, y0 = 0, w = 0, h = 0;
        const bool ok = spk::ovs_rasterise(I, g, cov, x0, y0, w, h);
        check("valid == false still rasterises", ok && w > 0 && h > 0, "ok=%d w=%d h=%d", int(ok), w, h);
        double ink = 0.0, mx = 0.0, wx = 0.0, wy = 0.0;
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) {
                const double v = double(cov[size_t(y) * size_t(w) + size_t(x)]);
                ink += v;
                mx = std::max(mx, v);
                wx += v * double(x + x0);
                wy += v * double(y + y0);
            }
        const double cx = ink > 0.0 ? wx / ink : 0.0, cy = ink > 0.0 ? wy / ink : 0.0;
        check("the date has ink", ink > 0.0 && mx > 0.5, "ink=%.1f max=%g", ink, mx);
        check("it lands lower right of the frame", cx > 0.6 * 1200.0 && cy > 0.7 * 800.0,
              "centroid=(%.0f, %.0f)", cx, cy);
    }

    // ---- 9. crop + date back: the imprint is the frame's, not the crop's ---
    // `node_overscan` lays the gate out on the picture *before* `io.geometry`
    // cropped it (`ovs_layout_frame`) and stretches the crop back over it, so
    // the date back's place is a function of the final frame and the insets
    // alone. The owner's matrix: four corners x four crops. Every crop column
    // must give the same frame box, the same date box and the same ink; the
    // ink's distance from the frame edge *and* from the canvas edge (the final
    // output, rebate included) must not move with the crop. A layout on the
    // cropped picture fails the canvas column, because the rebate grows as the
    // gate shrinks.
    std::printf("9. crop does not move the date back (4 corners x 4 crops)\n");
    {
        static const char* kDumpDir = "engine-ohos/build-verify/host-tests";
        const double cpx = 36.0 / 1200.0;                 // a 36 mm gate at the frame's long edge
        const uint32_t src_w = 1200, src_h = 800;         // the picture before the crop
        const double margin_mm = 1.4, film_w_mm = 35.0;   // 135 strip canvas
        const char* corners[4] = {"tr", "tl", "br", "bl"};
        struct Crop {
            const char* name;
            double w, h, x, y;   // io.geometry.crop_*
        } crops[4] = {
            {"identity", 1.0, 1.0, 0.0, 0.0},
            {"center 50%", 0.5, 0.5, 0.25, 0.25},
            {"top-left 30%", 0.3, 0.3, 0.0, 0.0},
            {"9:16", 0.3, 0.5333, 0.35, 0.2333},
        };
        const std::string text = "26 9 28";
        const double text_h = 1.3;
        const double text_w = spk::ovs_text_width("HelveticaNeue-Bold", text_h, text, 0.0, 1.0);
        check("the date back has a width to place", text_w > 1.0, "w=%.3f mm", text_w);
        struct Gaps {
            double frame_h = 0, frame_v = 0, canvas_h = 0, canvas_v = 0;
        } ref[4];
        for (int ci = 0; ci < 4; ++ci) {
            const Crop& crop = crops[ci];
            // The picture `node_geometry` hands on, and the frame it is laid out on.
            const uint32_t cw = std::max(1u, uint32_t(std::lround(crop.w * double(src_w))));
            const uint32_t ch = std::max(1u, uint32_t(std::lround(crop.h * double(src_h))));
            const spk::FrameDims fd = spk::ovs_layout_frame(cw, ch, src_w, src_h);
            const double gate_w = fd.w * cpx, gate_h = fd.h * cpx;
            const double canvas_w = gate_w + 2.0 * margin_mm;   // strip: a margin a side
            const double canvas_h = film_w_mm;                  // and the film's width
            const double gate_s0 = margin_mm, gate_t0 = 0.5 * (canvas_h - gate_h);
            const uint32_t cw_px = uint32_t(std::lround(canvas_w / cpx));
            const uint32_t ch_px = uint32_t(std::lround(canvas_h / cpx));
            spk::OverscanLayout L = make_layout(cw_px, ch_px, cpx);
            L.cu = 0.0;   // film mm measured from the canvas' own corner
            L.cv = 0.0;
            L.gate_s0 = gate_s0;
            L.gate_t0 = gate_t0;
            L.gate_along = gate_w;
            L.gate_across = gate_h;
            const double fx0 = gate_s0 / cpx, fx1 = (gate_s0 + gate_w) / cpx;
            const double fy0 = gate_t0 / cpx, fy1 = (gate_t0 + gate_h) / cpx;
            for (int k = 0; k < 4; ++k) {
                const std::string corner = corners[k];
                const bool right = corner == "tr" || corner == "br";
                const bool bottom = corner == "br" || corner == "bl";
                const spk::DateBox b = spk::ovs_date_box(gate_s0, gate_t0, gate_w, gate_h, false,
                                                         text_w, text_h, 3.0, 2.4, right, bottom, true);
                spk::Group g;
                spk::Op op;
                op.kind = spk::Op::Text;
                op.text = text;
                op.font = "HelveticaNeue-Bold";
                op.size_mm = text_h;
                op.s = b.s0;
                op.t = b.base;
                g.ops.push_back(op);
                std::vector<float> cov;
                int x0 = 0, y0 = 0, w = 0, h = 0;
                const bool ok = spk::ovs_rasterise(L, g, cov, x0, y0, w, h);
                double ix0 = 1e9, iy0 = 1e9, ix1 = -1e9, iy1 = -1e9, ink = 0.0;
                for (int y = 0; y < h; ++y)
                    for (int x = 0; x < w; ++x) {
                        const double v = double(cov[size_t(y) * size_t(w) + size_t(x)]);
                        if (v <= 0.02) continue;
                        ink += v;
                        ix0 = std::min(ix0, double(x + x0));
                        ix1 = std::max(ix1, double(x + x0) + 1.0);
                        iy0 = std::min(iy0, double(y + y0));
                        iy1 = std::max(iy1, double(y + y0) + 1.0);
                    }
                Gaps gi;
                gi.frame_h = right ? fx1 - ix1 : ix0 - fx0;
                gi.frame_v = bottom ? fy1 - iy1 : iy0 - fy0;
                gi.canvas_h = right ? double(cw_px) - ix1 : ix0;
                gi.canvas_v = bottom ? double(ch_px) - iy1 : iy0;
                std::printf("     %-12s %s  frame=[%.0f,%.0f,%.0f,%.0f] ink=[%.0f,%.0f,%.0f,%.0f]"
                            "  gap frame %.1f/%.1f canvas %.1f/%.1f\n",
                            crop.name, corner.c_str(), fx0, fy0, fx1, fy1, ix0, iy0, ix1, iy1,
                            gi.frame_h, gi.frame_v, gi.canvas_h, gi.canvas_v);
                char tag[96];
                std::snprintf(tag, sizeof tag, "%s %s: ink inside the frame", crop.name, corner.c_str());
                check(tag, ok && ink > 0.0 && ix0 >= fx0 - 2.0 && ix1 <= fx1 + 2.0 &&
                               iy0 >= fy0 - 2.0 && iy1 <= fy1 + 2.0,
                      "ink=%.0f", ink);
                if (ci == 0) {
                    ref[k] = gi;
                    // The same box, computed the old way -- the expression that
                    // used to sit inline in `imprint_groups` -- so sha256 of the
                    // two rasters can prove a crop-free render did not move.
                    const double over = text_h * std::tan(8.0 * 3.14159265358979323846 / 180.0) + 0.1;
                    const double old_s0 = std::clamp(right ? gate_s0 + gate_w - 3.0 - text_w : gate_s0 + 3.0,
                                                     gate_s0 + 0.1,
                                                     std::max(gate_s0 + 0.1, gate_s0 + gate_w - text_w - over));
                    const double old_base = std::clamp(bottom ? gate_t0 + gate_h - 2.4 : gate_t0 + 2.4 + text_h,
                                                       std::min(gate_t0 + text_h + 0.1, gate_t0 + gate_h - 0.1),
                                                       gate_t0 + gate_h - 0.1);
                    spk::Group og;
                    spk::Op oo;
                    oo.kind = spk::Op::Text;
                    oo.text = text;
                    oo.font = "HelveticaNeue-Bold";
                    oo.size_mm = text_h;
                    oo.s = old_s0;
                    oo.t = old_base;
                    og.ops.push_back(oo);
                    std::vector<float> ocov;
                    int ox = 0, oy = 0, ow = 0, oh = 0;
                    spk::ovs_rasterise(L, og, ocov, ox, oy, ow, oh);
                    char before[256], after[256];
                    std::snprintf(before, sizeof before, "%s/date_before_%s.pgm", kDumpDir, corner.c_str());
                    std::snprintf(after, sizeof after, "%s/date_after_%s.pgm", kDumpDir, corner.c_str());
                    dump_pgm(before, ocov, ow, oh);
                    dump_pgm(after, cov, w, h);
                    char tag2[96];
                    std::snprintf(tag2, sizeof tag2, "%s identity: old and new rasters match", corner.c_str());
                    check(tag2, ow == w && oh == h && ox == x0 && oy == y0 &&
                                    ocov.size() == cov.size() && std::memcmp(ocov.data(), cov.data(),
                                                                             cov.size() * sizeof(float)) == 0,
                          "%dx%d vs %dx%d", ox, oy, x0, y0);
                    continue;
                }
                const bool same = std::fabs(gi.frame_h - ref[k].frame_h) <= 2.0 &&
                                  std::fabs(gi.frame_v - ref[k].frame_v) <= 2.0 &&
                                  std::fabs(gi.canvas_h - ref[k].canvas_h) <= 2.0 &&
                                  std::fabs(gi.canvas_v - ref[k].canvas_v) <= 2.0;
                std::snprintf(tag, sizeof tag, "%s %s: gaps hold (crop is the frame's)", crop.name, corner.c_str());
                check(tag, same, "d frame %.2f/%.2f canvas %.2f/%.2f",
                      gi.frame_h - ref[k].frame_h, gi.frame_v - ref[k].frame_v,
                      gi.canvas_h - ref[k].canvas_h, gi.canvas_v - ref[k].canvas_v);
            }
        }
    }

    // ---- 10. the box is still the old arithmetic, to the bit --------------
    // A render with no crop must stay byte-identical, and the date back's place
    // is the only thing this refactor moved. `ovs_date_box` was lifted out of
    // `imprint_groups` verbatim; this recomputes the original expression and
    // demands the same doubles for both styles and all four corners.
    std::printf("10. the lifted date box is the old expression, bit for bit\n");
    {
        struct Case { double fs, ft, fw, fh; bool lcd; } cases[2] = {
            {0.0, 0.0, 36.25, 24.17, true},
            {0.0, 0.0, 36.25, 24.17, false},
        };
        const char* corners[4] = {"tr", "tl", "br", "bl"};
        for (const Case& c : cases)
            for (int k = 0; k < 4; ++k) {
                const std::string corner = corners[k];
                const bool right = corner == "tr" || corner == "br";
                const bool bottom = corner == "br" || corner == "bl";
                const double h = c.lcd ? 1.3 : 0.95;
                const double w = 4.337;
                const double over = (c.lcd ? h * std::tan(8.0 * 3.14159265358979323846 / 180.0) : 0.0) + 0.1;
                const double old_s0 = std::clamp(right ? c.fs + c.fw - 3.0 - w : c.fs + 3.0,
                                                 c.fs + 0.1, std::max(c.fs + 0.1, c.fs + c.fw - w - over));
                const double old_base = std::clamp(bottom ? c.ft + c.fh - 2.4 : c.ft + 2.4 + h,
                                                   std::min(c.ft + h + 0.1, c.ft + c.fh - 0.1),
                                                   c.ft + c.fh - 0.1);
                const spk::DateBox b = spk::ovs_date_box(c.fs, c.ft, c.fw, c.fh, false, w, h, 3.0, 2.4,
                                                         right, bottom, c.lcd);
                char tag[96];
                std::snprintf(tag, sizeof tag, "%s %s: s0/base unchanged", c.lcd ? "lcd" : "dots",
                              corner.c_str());
                check(tag, b.s0 == old_s0 && b.base == old_base, "s0=%.17g base=%.17g", b.s0, b.base);
            }
    }

    std::printf("\n%s (%d failures)\n", g_fail == 0 ? "ALL OK" : "FAILURES", g_fail);
    return g_fail == 0 ? 0 : 1;
}
