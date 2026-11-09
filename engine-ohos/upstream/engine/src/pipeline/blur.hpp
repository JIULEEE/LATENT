// blur.hpp -- the host half of the separable blurs.
//
// A port of `src/spektrafilm/backends/metal/blur.py`'s dispatch: which of the
// two kernels runs, per channel, and how a Gaussian *mixture* is accumulated.
// The kernels are in `shaders/blur.metal`; nothing here touches a pixel.
//
// The dispatch rule is `utils/fast_gaussian_filter`'s, unchanged, because the
// numba reference is what parity is measured against: sigma <= 0 is identity,
// sigma < 3 is FIR with 'reflect' edges and truncate 3.0, sigma >= 3 is the
// Young & van Vliet IIR -- decided **per channel**, since halation's three
// channels routinely straddle the crossover.
#pragma once
#include <string>
#include <utility>
#include <vector>

#include "image.hpp"
#include "numeric.hpp"
#include "strip.hpp"

namespace spk {

// The carry kernel's `meta[3]` word, mirrored from `spk_iir_df_carry.comp` and
// `blur.metal`. They are flags, not a mode: a strip's forward and backward
// seeds are decided independently, and the top strip of a plan is exactly the
// case where the two answers differ.
enum : uint32_t {
    kCarryProbe = 1u,      // no backward sweep; hand the last forward state out
    kCarryFwdLocal = 2u,   // forward sweep starts at the buffer's own first row
    kCarryBackLocal = 4u,  // backward sweep starts at its own last forward value
};

class Blur {
public:
    Blur(gpu::Gpu* gpu) : gpu_(gpu) {}

    // How a pass treats its accumulator, and the numbers are the kernels'
    // `accumulate` field so that the host and the shader cannot disagree.
    // `kAccWrite` exists for `mixture`'s **first** component: it has nothing to
    // add to, so it writes `weight * G(img)` and never reads the binding.
    static constexpr uint32_t kAccNone = 0;
    static constexpr uint32_t kAccAdd = 1;
    static constexpr uint32_t kAccWrite = 2;

    // Per-channel Gaussian. With `acc` and `weight`, returns
    // `acc + weight * G(img)` with the multiply-add fused into the last pass
    // -- which is what keeps a three-component exponential PSF at three blurs
    // instead of three blurs plus three full-frame adds. With `acc_is_zero`
    // it returns `weight * G(img)` and reads no accumulator: that is the same
    // expression with the addend known to be zero, and it is bit-exact
    // because adding +0.0 moves no value but the sign of a zero.
    bool gaussian(const Image& img, const double sigma[3], Image& out, std::string& error,
                  double truncate = 3.0, const Image* acc = nullptr, const double* weight = nullptr,
                  bool acc_is_zero = false);

    // --- class R, and what it turned out to be -----------------------------
    //
    // The IIR used to transpose the plane so that both passes could be one
    // kernel marching down contiguous memory. It now runs the *same* kernel
    // with an `axis`, and the two transposed copies plus the transpose back --
    // **three planes, all live at once** -- are gone. The arithmetic is
    // untouched: the same instructions in the same order at different
    // addresses.
    //
    // **This is a change to the shipping blur, not to the striped mode.** Every
    // render gets it, mode or no mode, because a recurrence over a plane that
    // is materialised anyway does not need to be cut up. RFC-020 §4.3's "one
    // plane, not two" was always a statement about the pass; reading it as a
    // striping rule is what made a carried-state kernel look necessary. It was
    // written, it compiled, and it had no caller that could exist while the
    // plane is whole -- so it was deleted, and §4.3's banded form waits for the
    // day a plane is not materialised.
    //
    // What that leaves for the striped executor is bookkeeping: such a stage is
    // `Swept` -- whole-plane by design and already minimal -- which is a
    // different fact from "not striped yet", and the one `band_able == false`
    // cannot express.
    //
    // **v0.21.0 (FR-19 S4) cuts the recurrence anyway, and without a carry.**
    // The kernel already seeds its passes from the buffer it is handed -- the
    // forward pass from row 0, the backward pass from the last row -- so a band
    // that is handed warm-up rows above *and* below is a band whose own rows are
    // computed from the same inputs the whole plane would have handed them,
    // out to the warm-up's accuracy. What it costs is rows, not state: see
    // `demand` below. A carried state was designed for this and dropped: it can
    // only fix the *forward* pass (the backward one reads rows that have not
    // been computed), and the measured error is then bit-for-bit the same as
    // warming both ends -- the bottom clamp is the binding one. `iir_band.py`
    // measures both and says so.
    struct SweepReport {
        std::vector<StripSpan> bands;  ///< the rows swept, in the order launched
        uint32_t launches = 0;         ///< kernel launches
    };
    void set_sweep_report(SweepReport* report) { sweep_report_ = report; }

    // `sum_k w_k * G(sigma_k)(img)`, accumulated in the reference's order, so
    // the difference from it is a rounding of the running sum and not a
    // different sum.
    struct Component {
        double weight[3];
        double sigma[3];
    };
    bool mixture(const Image& img, const std::vector<Component>& components, Image& out,
                 std::string& error, double truncate = 3.0);

    // --- the class of a sigma, and what it costs a strip boundary -----------
    //
    // Exposed because a striped executor has to know *before* it runs whether a
    // stage is a neighbourhood stage and how many rows of context it needs.
    // This is the one place the FIR/IIR split is decided -- `gaussian` below
    // reads the same predicate -- and the radius is obtained by asking
    // `gaussian_kernel_1d` for it rather than by repeating `truncate * sigma +
    // 0.5` here, because a second copy of that rounding is exactly how a halo
    // comes out a row short.
    static bool is_fir(double sigma) { return sigma > 0.0 && sigma < kSmallSigmaMax; }

    /// Rows (and columns) a FIR gaussian at this sigma reads. Zero when the
    /// sigma is not a FIR sigma.
    static uint32_t fir_radius(double sigma, double truncate = 3.0);

    /// Rows an IIR gaussian has to be given either side of a band before its own
    /// rows are right -- a **warm-up**, and the one place this number is derived.
    ///
    /// The hot loop here is the recurrence `a_n = B1 a_{n-1} + B2 a_{n-2} +
    /// B3 a_{n-3}` solved from a unit *state*, not from a unit input: two runs
    /// that differ only in their seed differ by exactly the homogeneous solution,
    /// and the input impulse response has the same polynomial times `B`, so
    /// either decays at the same rate -- but the state form is the one whose
    /// magnitude is the error, and reading the input form is how a warm-up comes
    /// out a couple of rows short. Three basis seeds, combined in quadrature at
    /// each step, because the seed mismatch is an arbitrary state and the error
    /// at row `n` is a functional of it.
    ///
    /// **`kIirWarmupEps` is a part in a million of the seed, measured to leave
    /// the plane ~2 orders below that** (the backward pass smooths the forward
    /// one's transient on top of the decay), which is what a 16-bit output needs
    /// after `film_log_and_curves` has multiplied a dark pixel's relative error
    /// by `1/(x ln 10)`.
    ///
    /// **`kIirWarmupMaxRows` is the escape hatch's threshold, and it is a
    /// cost bound, not an accuracy one.** A band copies `2W` context rows to
    /// compute `B` rows, so the stage's work multiplies by `(B + 2W)/B`: at the
    /// 512-row strip floor and `W = 512` that is 3x, and past it warming stops
    /// being a trade and becomes a slower way to sweep. Nothing about the
    /// *result* changes at the cap -- a rejected sigma is swept, which is
    /// exact -- so the number is chosen for the cost curve and can move without
    /// touching a pixel.
    ///
    /// **It also decides which stages are cuttable at export scale, and that is
    /// worth knowing when reading a memory report.** 512 rows covers any sigma
    /// whose state memory is under ~35 px (measured: 14.5 rows per sigma px).
    /// At 45 MP the pitch is 4.4 um/px, so
    /// `film_blurs`' halation bounces (65 um x sqrt(3) = 25.6 px) warm in 380
    /// rows and band, while `film_couplers`' DIR tail (200 um x 2.7684 = 129.6
    /// px) would need ~2000 and stays swept -- that one filter is the whole
    /// 45 MP canvas' peak (3128 MiB in `测试报告` §4), and
    /// warming cannot reach it (`测试报告` §4).
    static constexpr double kIirWarmupEps = 1e-6;
    static constexpr uint32_t kIirWarmupMaxRows = 512;
    static uint32_t iir_warmup(double sigma);

    /// What a blur needs from a strip boundary. `carried` means an active
    /// channel takes the IIR branch and this build cannot cut it: only an IIR
    /// whose warm-up exceeds `kIirWarmupMaxRows` now, since S4 warms the rest.
    ///
    /// `halo` is the total the executor copies (`fir_radius` or `iir_warmup`,
    /// the wider over the channels); `warmup` is the part of it that is
    /// approximate, kept separately so the report can say how many of a stage's
    /// context rows are exact and how many are warm-up.
    ///
    /// **The two composition rules, and they are not the same rule:**
    ///
    ///   * inside a `mixture`, the components are **alternatives** --
    ///     `G1 + G2 + ...` of one input -- so the widest radius covers them all
    ///     and `demand(components)` takes the max;
    ///   * two blurs in **sequence** are `G_b(G_a(x))`, whose output at row `y`
    ///     depends on the input out to `R_a + R_b`, so the caller **adds** the
    ///     two demands' `halo`s.
    ///
    /// `merge` is the first rule; `+` on `halo` is the second. Using `merge`
    /// where the sum belongs is exact in the middle of a band and one or two
    /// rows short at every boundary, which is a 1-LSB difference no plan, no
    /// pass count and no eye sees.
    struct Demand {
        bool carried = false;
        uint32_t halo = 0;
        uint32_t warmup = 0;
    };
    static Demand demand(const double sigma[3], double truncate = 3.0);
    /// The max over a mixture's components: they are alternatives of one input.
    static Demand demand(const std::vector<Component>& components, double truncate = 3.0);
    /// For **alternatives**: the wider halo, and a `carried` on either side.
    /// Not for sequence -- see the note above. (Sequence adds `halo` *and*
    /// `warmup`, for the same reason: `G_b(G_a(x))` reads warm-up rows of `a`.)
    static Demand merge(const Demand& a, const Demand& b);

    // --- class R, carried: the other way to cut a recurrence ----------------
    //
    // S4 warmed the recurrence and S4 was right about the arithmetic: a band
    // handed warm-up rows above *and* below computes its own rows to the
    // warm-up's accuracy, and a forward carry on its own changes nothing
    // because the backward pass reads rows the band never computed. What is
    // left is a sigma whose warm-up does not fit (`Demand::carried`), and the
    // shape that does fit it is **two sweeps**: a top-down sweep that only
    // carries the forward state from strip to strip, and a bottom-up sweep that
    // recomputes each strip's forward pass from the stored state and then runs
    // the backward one from the state the strip *below* left behind.
    //
    // It cannot seed the backward pass from the forward pass it just ran -- the
    // backward pass reads forward values *below* its start row, which is the
    // whole reason a band cannot be self-sufficient -- so the second sweep
    // starts at the bottom strip, where "below" is the plane's own edge and the
    // kernel's own seed is the exact one, and walks up. Each strip then hands
    // its neighbour the one thing it can: the state at its own boundary.
    //
    // **A state is three float-float words per (column, channel)**, six floats,
    // because that is exactly what the recurrence carries; the kernel writes the
    // words the loop held, so a two-strip render is bit-identical to the
    // whole-plane one rather than close to it (`iir_band.py`'s carry case).
    // At 45 MP a boundary is `8192 * 3 * 6 * 4 = 576 KiB` per component, and a
    // six-strip plan with four mixture components holds five boundaries each:
    // `5 * 4 * 576 KiB = 11.25 MiB`, plus one backward state per component.
    // The forward pass is run twice, and that is the price: one extra
    // horizontal pass and one extra forward recurrence per pixel.
    struct Carry {
        uint32_t width = 0;
        uint32_t strips = 0;  ///< strips in the plan; `fwd` holds `strips - 1`
        size_t state_bytes = 0;
        /// `fwd[component * (strips - 1) + k]` is the forward state after strip
        /// `k`'s last row -- the seed strip `k + 1` needs. The last strip's own
        /// state is never stored: nothing below it sweeps.
        std::vector<gpu::BufferRef> fwd;
        /// One backward state per component, reused as the sweep climbs.
        std::vector<gpu::BufferRef> back;
        bool ready = false;
    };

    /// Whether `carry_*` can take this mixture at all: every active channel of
    /// every component must be an IIR whose warm-up is past the cap. A FIR
    /// channel wants halo *rows*, which is the warm-up mechanism this exists
    /// instead of, and mixing the two would spend the saving on the halo.
    static bool carriable(const std::vector<Component>& components);

    /// Allocates the state. `plan.size()` strips, `components.size()` states.
    bool carry_begin(const std::vector<Component>& components, const std::vector<StripSpan>& plan,
                     uint32_t width, Carry& carry, std::string& error);

    /// Sweep 1, one strip: the forward state at its last row, and nothing else.
    /// `row0`/`rows` are the strip's rows *inside* `src`, which may carry halo
    /// rows for the FIR channels of a mixture `carriable` accepted.
    bool carry_probe(const Image& src, const std::vector<Component>& components, uint32_t row0,
                     uint32_t rows, uint32_t strip_index, Carry& carry, std::string& error);

    /// Sweep 2, one strip, bottom-up: `sum_k w_k G_k(src)`, the same expression
    /// `mixture` forms, with the forward pass recomputed from `carry.fwd` and
    /// the backward one seeded by `carry.back`. Only `row0..row0+rows` is
    /// written; halo rows are left alone (and must not be read).
    bool carry_finish(const Image& src, const std::vector<Component>& components, uint32_t row0,
                      uint32_t rows, uint32_t strip_index, Carry& carry, Image& out,
                      std::string& error);
    /// Drops the states. Nothing is deferred -- the buffers are the pool's.
    void carry_end(Carry& carry);

    /// What a stage that carried rather than swept reports: one whole-plane
    /// span, because that is what the executor handed it, and the launch count
    /// it really cost -- two kernels per component per strip per sweep, which
    /// is the only place that number is derivable.
    void note_whole_plane(uint32_t rows, uint32_t launches);

    // The (weight, sigma) list `fast_exponential_filter` is a sum of: a
    // three-Gaussian surrogate for an isotropic 2-D exponential PSF.
    static void exponential_components(const double decay[3], const double weight[3],
                                       std::vector<Component>& out, int n_gaussians = 3);

    // `a * x + b * y` with per-channel scalars.
    bool lincomb(const Image& x, const Image& y, const double a[3], const double b[3],
                 Image& out, std::string& error);

    // A per-channel affine, `x * s + t` -- the exposure gain, the density_min
    // subtraction, the sub-layer division.
    bool affine(const Image& x, const double s[3], const double t[3], Image& out, std::string& error);

private:
    // The per-component coefficient block `iir` and the carried path both need:
    // `yvv_coeffs` split into (hi, lo) pairs, the per-channel active flags and
    // the mixture weight. Factored so the two paths cannot drift.
    struct IirArgs {
        gpu::BufferRef coef, act, wt;
        bool any = false;
    };
    bool iir_args(const double sigmas[3], const bool active[3], const double* weight, IirArgs& args,
                  std::string& error);
    /// One strip of one component: horizontal recurrence into `work`, then the
    /// carried vertical one. `mode` is the kernel's (`0/1` probe, `2/3` finish).
    bool carry_component(const Image& src, Image& work, const Component& comp, uint32_t acc_mode,
                         const Image* acc, uint32_t mode, uint32_t row0, uint32_t rows,
                         const gpu::BufferRef& fwd_in, const gpu::BufferRef& fwd_out,
                         const gpu::BufferRef& back, std::string& error);
    bool fir(const Image& img, const double sigmas[3], double truncate, const bool active[3],
             Image& out, std::string& error, const Image* acc, const double* weight,
             uint32_t acc_mode);
    bool iir(const Image& img, const double sigmas[3], const bool active[3],
             Image& out, std::string& error, const Image* acc, const double* weight,
             uint32_t acc_mode);
    bool alloc_like(const Image& img, Image& out, std::string& error);

    gpu::Gpu* gpu_;
    SweepReport* sweep_report_ = nullptr;
};

}  // namespace spk
