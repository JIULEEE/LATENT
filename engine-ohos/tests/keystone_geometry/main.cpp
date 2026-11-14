// Host tests for the A2 keystone (four-corner perspective) geometry.
//
// Three things are checked here, all on the CPU:
//   1. the legality gate and the homography itself (`core/keystone.hpp`);
//   2. the warp direction: a corner dragged inward leaves the output outside
//      the source frame, which is what the app's inset crop then trims;
//   3. an end-to-end resample of the same mapping the kernel runs, with a crop,
//      to prove the warp does not change the output size and that a crop taken
//      inside the quad samples only real source pixels.
//
// The byte-exact identity render against the shipped engine lives in
// `e2e_host.py` (it needs the host binary), not here.
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "keystone.hpp"

namespace {

int failures = 0;

void check(bool ok, const char* what, const char* file, int line) {
    if (ok) return;
    std::printf("FAIL %s:%d  %s\n", file, line, what);
    ++failures;
}

#define CHECK(cond) check((cond), #cond, __FILE__, __LINE__)

bool near(double a, double b, double tol = 1e-9) { return std::fabs(a - b) <= tol; }

// --- 1. the gate and the mapping -------------------------------------------

void test_identity() {
    spk::KeystoneQuad q;
    CHECK(q.is_identity());
    CHECK(spk::keystone_valid(q));
    CHECK(!spk::keystone_sanitize(q));

    const spk::Homography h = spk::keystone_homography(q);
    const double expect[9] = {1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0};
    for (int i = 0; i < 9; ++i) CHECK(near(h.m[i], expect[i]));

    double ox = 0.0, oy = 0.0;
    spk::keystone_apply(h, 0.37, 0.81, ox, oy);
    CHECK(near(ox, 0.37));
    CHECK(near(oy, 0.81));
}

// Each corner moved 5% along both axes, inward and outward. The mapping must
// still send that corner to its exact unit-square position, because the quad
// describes where the source frame's corners land in the output.
void test_corners_five_percent() {
    struct Corner {
        const char* name;
        double spk::KeystoneQuad::*x;
        double spk::KeystoneQuad::*y;
        double ux, uy;  // where it must map to
    };
    const Corner corners[4] = {
        {"tl", &spk::KeystoneQuad::tl_x, &spk::KeystoneQuad::tl_y, 0.0, 0.0},
        {"tr", &spk::KeystoneQuad::tr_x, &spk::KeystoneQuad::tr_y, 1.0, 0.0},
        {"br", &spk::KeystoneQuad::br_x, &spk::KeystoneQuad::br_y, 1.0, 1.0},
        {"bl", &spk::KeystoneQuad::bl_x, &spk::KeystoneQuad::bl_y, 0.0, 1.0},
    };
    for (const Corner& c : corners) {
        for (int dir = -1; dir <= 1; dir += 2) {
            spk::KeystoneQuad q;
            q.*c.x = q.*c.x + 0.05 * double(dir);
            q.*c.y = q.*c.y + 0.05 * double(dir);
            CHECK(!q.is_identity());
            CHECK(spk::keystone_valid(q));
            CHECK(!spk::keystone_sanitize(q));
            const spk::Homography h = spk::keystone_homography(q);
            double ox = 0.0, oy = 0.0;
            spk::keystone_apply(h, q.*c.x, q.*c.y, ox, oy);
            if (!near(ox, c.ux, 1e-8) || !near(oy, c.uy, 1e-8)) {
                std::printf("FAIL corner %s dir %d -> (%.12f, %.12f), want (%.1f, %.1f)\n",
                            c.name, dir, ox, oy, c.ux, c.uy);
                ++failures;
            }
        }
    }
}

void test_area_gate() {
    // A convex quad covering 16% of the frame: under the 25% floor.
    spk::KeystoneQuad small;
    small.tr_x = 0.4; small.br_x = 0.4; small.br_y = 0.4; small.bl_y = 0.4;
    CHECK(!spk::keystone_valid(small));
    CHECK(!small.is_identity());
    CHECK(spk::keystone_sanitize(small));
    CHECK(small.is_identity());

    // Exactly 25% is the accepted boundary.
    spk::KeystoneQuad bound;
    bound.tr_x = 0.5; bound.br_x = 0.5; bound.br_y = 0.5; bound.bl_y = 0.5;
    CHECK(spk::keystone_valid(bound));
    CHECK(!spk::keystone_sanitize(bound));
}

void test_convexity_and_range() {
    // Bow-tie: the edges cross, so the quad folds the image.
    spk::KeystoneQuad bow;
    bow.br_x = 0.0; bow.br_y = 1.0;
    bow.bl_x = 1.0; bow.bl_y = 1.0;
    CHECK(!spk::keystone_valid(bow));
    CHECK(spk::keystone_sanitize(bow));
    CHECK(bow.is_identity());

    // Outside the schema range.
    spk::KeystoneQuad far;
    far.tr_x = 1.6;
    CHECK(!spk::keystone_valid(far));
    CHECK(spk::keystone_sanitize(far));
    CHECK(far.is_identity());

    // A degenerate (collapsed) quad has no area at all.
    spk::KeystoneQuad flat;
    flat.tl_y = 0.5; flat.tr_y = 0.5; flat.br_y = 0.5; flat.bl_y = 0.5;
    CHECK(!spk::keystone_valid(flat));
}

void test_warp_direction() {
    // Drag the top-right corner 10% inward: the corrected frame's corner now
    // sits at 0.9, so output positions past 0.9 fall outside the source and
    // must extrapolate past 1 (the inset crop is what removes them).
    spk::KeystoneQuad q;
    q.tr_x = 0.9;
    CHECK(spk::keystone_valid(q));
    const spk::Homography h = spk::keystone_homography(q);

    double ox = 0.0, oy = 0.0;
    spk::keystone_apply(h, 0.9, 0.0, ox, oy);
    CHECK(near(ox, 1.0, 1e-8));
    CHECK(near(oy, 0.0, 1e-8));

    spk::keystone_apply(h, 0.0, 0.0, ox, oy);
    CHECK(near(ox, 0.0, 1e-8));
    CHECK(near(oy, 0.0, 1e-8));

    spk::keystone_apply(h, 1.0, 0.0, ox, oy);
    CHECK(ox > 1.0);  // outside the source frame -> clamped to the edge

    spk::keystone_apply(h, 1.0, 1.0, ox, oy);
    CHECK(near(ox, 1.0, 1e-8));
    CHECK(near(oy, 1.0, 1e-8));
}

// --- 2. end-to-end CPU resample --------------------------------------------

struct Image {
    uint32_t w = 0, h = 0;
    std::vector<uint8_t> rgb;
};

Image make_source(uint32_t w, uint32_t h) {
    Image img;
    img.w = w;
    img.h = h;
    img.rgb.resize(size_t(w) * h * 3);
    for (uint32_t y = 0; y < h; ++y) {
        for (uint32_t x = 0; x < w; ++x) {
            // A gradient with bright corner blocks, so a wrong direction or an
            // off-by-one shows up as a different byte rather than as noise.
            const bool block = (x < w / 4 || x >= 3 * w / 4) && (y < h / 4 || y >= 3 * h / 4);
            uint8_t* p = &img.rgb[(size_t(y) * w + x) * 3];
            p[0] = uint8_t(block ? 250 : 20 + 200.0 * x / double(w));
            p[1] = uint8_t(block ? 40 : 20 + 180.0 * y / double(h));
            p[2] = uint8_t(block ? 10 : 60 + 120.0 * (x + y) / double(w + h));
        }
    }
    return img;
}

// The kernel's mapping, for the turns/flips-free case: output pixel ->
// crop-normalised frame position -> H -> source pixel, edge-clamped bilinear.
Image warp_crop(const Image& src, const spk::KeystoneQuad& q, double crop_x, double crop_y,
                double crop_w, double crop_h, double* min_sx = nullptr,
                double* max_sx = nullptr, double* min_sy = nullptr, double* max_sy = nullptr) {
    const uint32_t ow = uint32_t(std::lround(crop_w * double(src.w)));
    const uint32_t oh = uint32_t(std::lround(crop_h * double(src.h)));
    const bool use_h = !q.is_identity() && spk::keystone_valid(q);
    const spk::Homography h = spk::keystone_homography(q);

    Image out;
    out.w = std::max(ow, 1u);
    out.h = std::max(oh, 1u);
    out.rgb.resize(size_t(out.w) * out.h * 3);

    double lo_x = 1e9, hi_x = -1e9, lo_y = 1e9, hi_y = -1e9;
    for (uint32_t oy = 0; oy < out.h; ++oy) {
        for (uint32_t ox = 0; ox < out.w; ++ox) {
            double fx = (crop_x + crop_w * (double(ox) + 0.5) / double(out.w)) * double(src.w) - 0.5;
            double fy = (crop_y + crop_h * (double(oy) + 0.5) / double(out.h)) * double(src.h) - 0.5;
            if (use_h) {
                double nx = 0.0, ny = 0.0;
                spk::keystone_apply(h, (fx + 0.5) / double(src.w), (fy + 0.5) / double(src.h), nx, ny);
                lo_x = std::min(lo_x, nx); hi_x = std::max(hi_x, nx);
                lo_y = std::min(lo_y, ny); hi_y = std::max(hi_y, ny);
                fx = nx * double(src.w) - 0.5;
                fy = ny * double(src.h) - 0.5;
            }
            uint8_t* p = &out.rgb[(size_t(oy) * out.w + ox) * 3];
            for (int c = 0; c < 3; ++c) {
                // Same edge clamp and bilinear as the shader.
                double x = fx, y = fy;
                if (x < 0.0) x = 0.0;
                if (x > double(src.w) - 1.0) x = double(src.w) - 1.0;
                if (y < 0.0) y = 0.0;
                if (y > double(src.h) - 1.0) y = double(src.h) - 1.0;
                const uint32_t x0 = uint32_t(std::floor(x)), y0 = uint32_t(std::floor(y));
                const uint32_t x1 = std::min<uint32_t>(x0 + 1, src.w - 1);
                const uint32_t y1 = std::min<uint32_t>(y0 + 1, src.h - 1);
                const double tx = x - double(x0), ty = y - double(y0);
                const auto at = [&](uint32_t px, uint32_t py) {
                    return double(src.rgb[(size_t(py) * src.w + px) * 3 + c]);
                };
                const double top = at(x0, y0) * (1.0 - tx) + at(x1, y0) * tx;
                const double bot = at(x0, y1) * (1.0 - tx) + at(x1, y1) * tx;
                p[c] = uint8_t(std::lround(top * (1.0 - ty) + bot * ty));
            }
        }
    }
    if (min_sx) *min_sx = lo_x;
    if (max_sx) *max_sx = hi_x;
    if (min_sy) *min_sy = lo_y;
    if (max_sy) *max_sy = hi_y;
    return out;
}

bool write_ppm(const std::string& path, const Image& img) {
    FILE* f = std::fopen(path.c_str(), "wb");
    if (!f) return false;
    std::fprintf(f, "P6\n%u %u\n255\n", img.w, img.h);
    std::fwrite(img.rgb.data(), 1, img.rgb.size(), f);
    std::fclose(f);
    return true;
}

void test_end_to_end(const std::string& out_dir) {
    const Image src = make_source(160, 120);

    // (a) Identity, full crop: the CPU mirror must be a byte-exact copy. This is
    // the same contract the shader's flag-off path has to keep.
    const Image id = warp_crop(src, spk::KeystoneQuad{}, 0.0, 0.0, 1.0, 1.0);
    CHECK(id.w == src.w && id.h == src.h);
    CHECK(id.rgb == src.rgb);

    // (b) All four corners 5% inward: still a valid quad, output size unchanged.
    spk::KeystoneQuad q;
    q.tl_x = 0.05; q.tl_y = 0.05;
    q.tr_x = 0.95; q.tr_y = 0.05;
    q.br_x = 0.95; q.br_y = 0.95;
    q.bl_x = 0.05; q.bl_y = 0.95;
    CHECK(spk::keystone_valid(q));
    const Image warped = warp_crop(src, q, 0.0, 0.0, 1.0, 1.0);
    CHECK(warped.w == src.w && warped.h == src.h);  // warp never resizes
    CHECK(warped.rgb != src.rgb);                   // but it does warp

    // (c) Warp then crop: crop to the quad's bounding box. Every sampled source
    // position must stay inside the frame, i.e. the crop really removed the
    // region the warp pulled in from outside.
    double lo_x = 0.0, hi_x = 0.0, lo_y = 0.0, hi_y = 0.0;
    const Image inset = warp_crop(src, q, 0.05, 0.05, 0.90, 0.90, &lo_x, &hi_x, &lo_y, &hi_y);
    CHECK(inset.w == uint32_t(std::lround(0.90 * 160.0)));
    CHECK(inset.h == uint32_t(std::lround(0.90 * 120.0)));
    CHECK(inset.w != src.w);
    CHECK(lo_x >= -1e-9 && hi_x <= 1.0 + 1e-9);
    CHECK(lo_y >= -1e-9 && hi_y <= 1.0 + 1e-9);
    std::printf("  inset crop: output %ux%u, sampled source x [%.6f, %.6f] y [%.6f, %.6f]\n",
                inset.w, inset.h, lo_x, hi_x, lo_y, hi_y);

    // (d) A crop that is *outside* the quad must sample past the frame, which
    // is exactly the region the app's inset crop is meant to remove.
    double bad_lo = 0.0, bad_hi = 0.0;
    warp_crop(src, q, 0.0, 0.0, 1.0, 1.0, &bad_lo, &bad_hi);
    CHECK(bad_hi > 1.0);

    if (!out_dir.empty()) {
        write_ppm(out_dir + "/identity.ppm", id);
        write_ppm(out_dir + "/warp_full.ppm", warped);
        write_ppm(out_dir + "/warp_crop.ppm", inset);
        write_ppm(out_dir + "/source.ppm", src);
    }
}

}  // namespace

int main(int argc, char** argv) {
    const std::string out_dir = argc > 1 ? argv[1] : "";
    std::printf("keystone_geometry: gate + homography + CPU end-to-end\n");
    test_identity();
    test_corners_five_percent();
    test_area_gate();
    test_convexity_and_range();
    test_warp_direction();
    test_end_to_end(out_dir);
    if (failures != 0) {
        std::printf("FAILED: %d check(s)\n", failures);
        return 1;
    }
    std::printf("OK: all keystone checks passed\n");
    return 0;
}
