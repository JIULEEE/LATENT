// Keystone / perspective correction, A2 tier: a four-corner warp applied inside
// the geometry resample, so the output frame keeps its size and the black
// corners are removed by `geometry_crop_*` (155-透视与多帧方案.md §3).
//
// The eight parameters are the four corners of the *incoming* frame as they
// sit in the corrected output, normalised to the output frame: the identity is
// tl (0,0), tr (1,0), br (1,1), bl (0,1). The homography below maps an output
// position back to the source, which is the direction the resampler needs.
//
// `keystone_valid` is the shared legality gate (§4): a quad must stay convex
// (otherwise the warp folds and produces a mirror seam) and keep at least a
// quarter of the original area (otherwise the inset crop would degenerate).
// Callers clamp back to the identity instead of refusing the render.
#ifndef SPK_CORE_KEYSTONE_HPP
#define SPK_CORE_KEYSTONE_HPP

#include <cmath>

namespace spk {

struct KeystoneQuad {
    double tl_x = 0.0, tl_y = 0.0;
    double tr_x = 1.0, tr_y = 0.0;
    double br_x = 1.0, br_y = 1.0;
    double bl_x = 0.0, bl_y = 1.0;

    bool is_identity() const {
        return tl_x == 0.0 && tl_y == 0.0 && tr_x == 1.0 && tr_y == 0.0 &&
               br_x == 1.0 && br_y == 1.0 && bl_x == 0.0 && bl_y == 1.0;
    }
};

struct Homography {
    // Row-major, applied to (x, y, 1) and divided by the third component.
    double m[9] = {1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0};
};

// Schema range, checked again here so a hand-built Params cannot slip a quad
// far outside the frame into the warp.
inline bool keystone_coords_in_range(const KeystoneQuad& q) {
    const double v[8] = {q.tl_x, q.tl_y, q.tr_x, q.tr_y, q.br_x, q.br_y, q.bl_x, q.bl_y};
    for (double d : v) {
        if (!(d >= -0.5 && d <= 1.5)) return false;
    }
    return true;
}

// Convex and area >= 25% of the unit square. The corners are taken in the
// clockwise order tl, tr, br, bl, so a convex quad has the same sign at every
// vertex and a positive (y-down) shoelace area.
inline bool keystone_valid(const KeystoneQuad& q) {
    if (!keystone_coords_in_range(q)) return false;
    const double x[4] = {q.tl_x, q.tr_x, q.br_x, q.bl_x};
    const double y[4] = {q.tl_y, q.tr_y, q.br_y, q.bl_y};

    double area2 = 0.0;
    for (int i = 0; i < 4; ++i) {
        const int j = (i + 1) % 4;
        area2 += x[i] * y[j] - x[j] * y[i];
    }
    if (std::fabs(area2) < 0.5) return false;  // area = |area2| / 2 >= 0.25

    const double sign = area2 > 0.0 ? 1.0 : -1.0;
    for (int i = 0; i < 4; ++i) {
        const int j = (i + 1) % 4;
        const int k = (i + 2) % 4;
        const double ex1 = x[j] - x[i], ey1 = y[j] - y[i];
        const double ex2 = x[k] - x[j], ey2 = y[k] - y[j];
        if (sign * (ex1 * ey2 - ex2 * ey1) <= 1e-9) return false;
    }
    return true;
}

// Unit square -> quad. `keystone_valid` guarantees a non-zero denominator; the
// identity fallback is defence in depth for a caller that skipped the gate.
inline Homography unit_square_to_quad(const KeystoneQuad& q) {
    Homography h;
    if (q.is_identity()) return h;
    if (!keystone_valid(q)) return h;

    const double x0 = q.tl_x, y0 = q.tl_y;
    const double x1 = q.tr_x, y1 = q.tr_y;
    const double x2 = q.br_x, y2 = q.br_y;
    const double x3 = q.bl_x, y3 = q.bl_y;

    const double sx = x0 - x1 + x2 - x3;
    const double sy = y0 - y1 + y2 - y3;
    if (std::fabs(sx) < 1e-12 && std::fabs(sy) < 1e-12) {
        // Parallelogram: affine, and the general formula's 0/0 cancels.
        h.m[0] = x1 - x0; h.m[1] = x3 - x0; h.m[2] = x0;
        h.m[3] = y1 - y0; h.m[4] = y3 - y0; h.m[5] = y0;
        h.m[6] = 0.0;     h.m[7] = 0.0;     h.m[8] = 1.0;
        return h;
    }

    const double dx1 = x1 - x2, dy1 = y1 - y2;
    const double dx2 = x3 - x2, dy2 = y3 - y2;
    const double den = dx1 * dy2 - dx2 * dy1;
    if (std::fabs(den) < 1e-12) return h;  // kept for safety; valid() rules it out

    const double g = (sx * dy2 - dx2 * sy) / den;
    const double k = (dx1 * sy - sx * dy1) / den;

    h.m[0] = x1 - x0 + g * x1; h.m[1] = x3 - x0 + k * x3; h.m[2] = x0;
    h.m[3] = y1 - y0 + g * y1; h.m[4] = y3 - y0 + k * y3; h.m[5] = y0;
    h.m[6] = g;                h.m[7] = k;                h.m[8] = 1.0;
    return h;
}

inline Homography mat3_inverse(const Homography& a) {
    const double det = a.m[0] * (a.m[4] * a.m[8] - a.m[5] * a.m[7]) -
                       a.m[1] * (a.m[3] * a.m[8] - a.m[5] * a.m[6]) +
                       a.m[2] * (a.m[3] * a.m[7] - a.m[4] * a.m[6]);
    Homography inv;
    if (std::fabs(det) < 1e-12) return inv;
    const double s = 1.0 / det;
    inv.m[0] = (a.m[4] * a.m[8] - a.m[5] * a.m[7]) * s;
    inv.m[1] = (a.m[2] * a.m[7] - a.m[1] * a.m[8]) * s;
    inv.m[2] = (a.m[1] * a.m[5] - a.m[2] * a.m[4]) * s;
    inv.m[3] = (a.m[5] * a.m[6] - a.m[3] * a.m[8]) * s;
    inv.m[4] = (a.m[0] * a.m[8] - a.m[2] * a.m[6]) * s;
    inv.m[5] = (a.m[2] * a.m[3] - a.m[0] * a.m[5]) * s;
    inv.m[6] = (a.m[3] * a.m[7] - a.m[4] * a.m[6]) * s;
    inv.m[7] = (a.m[1] * a.m[6] - a.m[0] * a.m[7]) * s;
    inv.m[8] = (a.m[0] * a.m[4] - a.m[1] * a.m[3]) * s;
    return inv;
}

// The resampler's direction: output position -> source. The quad says where
// the *source frame's corners land in the corrected output*, so the mapping is
// quad -> unit square, the inverse of `unit_square_to_quad`. With the identity
// quad this is the identity, and a corner dragged inward leaves black outside
// it, which is exactly what `geometry_crop_*` then trims.
inline Homography keystone_homography(const KeystoneQuad& q) {
    if (q.is_identity()) return Homography{};
    if (!keystone_valid(q)) return Homography{};
    return mat3_inverse(unit_square_to_quad(q));
}

inline void keystone_apply(const Homography& h, double x, double y, double& ox, double& oy) {
    const double den = h.m[6] * x + h.m[7] * y + h.m[8];
    const double inv = std::fabs(den) > 1e-12 ? 1.0 / den : 1.0;
    ox = (h.m[0] * x + h.m[1] * y + h.m[2]) * inv;
    oy = (h.m[3] * x + h.m[4] * y + h.m[5]) * inv;
}

// Clamp an illegal quad back to the identity. Returns true when it changed
// anything, which is the caller's cue to emit the warning.
inline bool keystone_sanitize(KeystoneQuad& q) {
    if (q.is_identity() || keystone_valid(q)) return false;
    q = KeystoneQuad{};
    return true;
}

}  // namespace spk

#endif  // SPK_CORE_KEYSTONE_HPP
