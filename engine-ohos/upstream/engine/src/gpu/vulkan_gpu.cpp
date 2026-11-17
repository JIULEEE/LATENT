// vulkan_gpu.cpp -- synchronous Vulkan compute with explicit host transfers.
//
// Compute planes remain device-local; independent reusable host buffers stage
// uploads and readbacks. Every submission completes before returning, so no
// pooled or staging buffer can be reused while the device still reads it.
// Command batching and native texture export are subsequent steps.
//
// Built everywhere but Apple (Windows and Linux). The Vulkan loader is not
// linked: volk (engine/third_party/volk) opens libvulkan.so.1 / vulkan-1.dll
// at run time, so the binary needs no SDK import library and a machine with
// no Vulkan driver gets an error message rather than a loader failure.
#ifndef __APPLE__
#include "gpu.hpp"
#include "file_path.hpp"

#include "volk.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace spk::gpu {

struct Buffer {
    VkBuffer handle = VK_NULL_HANDLE;
    VkDeviceMemory memory = VK_NULL_HANDLE;
    void* mapped = nullptr;
    size_t bytes = 0;
    VkDeviceSize allocation_bytes = 0;
    uint32_t memory_type = UINT32_MAX;
    VkMemoryPropertyFlags memory_flags = 0;
    int refs = 1;
    bool persistent = false;
};

namespace {

constexpr uint32_t kWorkgroup = 256;

std::string vk_error(const char* operation, VkResult result) {
    return std::string(operation) + " failed (VkResult " + std::to_string(int(result)) + ")";
}

struct KernelSpec { const char* name; uint32_t bindings; uint32_t workgroup; };
constexpr KernelSpec kKernels[] = {
    {"spk_math_probe", 2, 1},
    {"spk_take_rgb", 3, kWorkgroup},
    {"spk_matmul3", 4, kWorkgroup},
    {"spk_stride_sample", 3, kWorkgroup},
    {"spk_affine3", 5, kWorkgroup},
    {"spk_tc_b", 5, kWorkgroup},
    {"spk_lut2d_cubic", 5, kWorkgroup},
    {"spk_sep_fir_acc", 6, kWorkgroup},
    {"spk_iir_df_acc", 7, kWorkgroup},
    // v0.22.0 / M7 S5: the same recurrence with the state carried across a
    // strip boundary (`blur.cpp`'s `carry_probe`/`carry_finish`).
    {"spk_iir_df_carry", 10, kWorkgroup},
    {"spk_lincomb3", 6, kWorkgroup},
    {"spk_log10_guarded", 4, kWorkgroup},
    {"spk_curves", 6, kWorkgroup},
    {"spk_couplers_correction", 7, kWorkgroup},
    {"spk_spectral_epilogue", 7, kWorkgroup},
    {"spk_print_exposure", 4, kWorkgroup},
    {"spk_cam16ucs_compress", 7, kWorkgroup},
    {"spk_cctf_encode_matrix", 4, kWorkgroup},
    {"spk_to_rgba16", 3, kWorkgroup},
    {"spk_grain_layers", 8, kWorkgroup},
    {"spk_grain_layer_one", 8, kWorkgroup},
    {"spk_grain_simple", 5, kWorkgroup},
    {"spk_lognormal_field", 3, kWorkgroup},
    {"spk_rng_probe", 4, kWorkgroup},
    {"spk_mul", 4, kWorkgroup},
    {"spk_glare_add", 5, kWorkgroup},
    {"spk_reduce_max", 3, kWorkgroup},
    {"spk_boost", 4, kWorkgroup},
    {"spk_bw_correct", 4, kWorkgroup},
    {"spk_edr", 5, kWorkgroup},
    {"spk_cctf_decode", 3, kWorkgroup},
    {"spk_zoom_bilinear_mirror", 3, kWorkgroup},
    {"spk_geometry_resample_df", 4, kWorkgroup},
    {"spk_lut3d_trilinear", 6, kWorkgroup},
    {"spk_di_normalise", 5, kWorkgroup},
    // P-02: RFC-024's contrast mask. Binding counts match the dispatch in
    // contrast_mask.cpp and the layout(binding=...) in the .comp sources;
    // local_size_x is 256, so the workgroup must be kWorkgroup.
    {"spk_mask_reduce", 7, kWorkgroup},
    {"spk_mask_epilogue", 8, kWorkgroup},
    {"spk_overscan_canvas", 4, kWorkgroup},
    {"spk_overscan_add_mask", 4, kWorkgroup},
    // M7 Stage D: the perforations' light path. Same 4-binding layout as the
    // canvas kernel (arg buffer, P, n, out) and the same 256-wide workgroup.
    {"spk_overscan_film_present", 4, kWorkgroup},
    {"spk_overscan_light", 4, kWorkgroup},
    // `node_headroom` (pipeline.cpp:982). Same 4-binding layout as spk_boost
    // (x, p, n, out); ported 2026-11-04 because CineStill 800T -- the only
    // `"antihalation": "no"` film -- could not render at all without it.
    {"spk_highlight_headroom", 4, kWorkgroup},
    // RFC-023's Scene Latitude (`pipeline/scene_latitude.cpp:65`). Same
    // 4-binding layout (in, p, n, out) and the same 256-wide workgroup; the
    // 19-float `p` is uploaded as a plain buffer, so there is no push constant.
    {"spk_scene_latitude", 4, kWorkgroup},
    // FR-16 local adjustment (`pipeline/pipeline.cpp`, `node_local_adjust`):
    // one masked exposure gain on the linear RGB plane. 4-binding layout as
    // spk_boost (in, p, n, out); p is 9 floats, n counts pixels.
    {"spk_local_mask_apply", 4, kWorkgroup},
    // RFC-028's Digital Intermediate, last of its three passes
    // (`pipeline/pipeline.cpp:1677`, `node_digital_intermediate`). Same
    // 4-binding layout as spk_boost (in, p, n, out); the 42-float `p` is a
    // plain buffer, so there is no push constant. Ported in v0.17.0 / M5: the
    // kernel existed in Metal only, so every DI export on Vulkan died with
    // "Vulkan kernel not ported: spk_di_encode".
    {"spk_di_encode", 4, kWorkgroup},
};

const KernelSpec* find_kernel(const char* name) {
    if (!name) return nullptr;
    for (const auto& spec : kKernels) if (std::strcmp(spec.name, name) == 0) return &spec;
    return nullptr;
}

struct ComputePipeline {
    VkDescriptorSetLayout descriptors = VK_NULL_HANDLE;
    VkPipelineLayout layout = VK_NULL_HANDLE;
    VkPipeline pipeline = VK_NULL_HANDLE;
};

class VulkanGpu final : public Gpu {
public:
    explicit VulkanGpu(std::string shader_dir) : shader_dir_(std::move(shader_dir)) {
        const char* timing = std::getenv("SPEKTRAFILM_TRANSFER_TIMINGS");
        transfer_timings_ = timing && *timing && std::strcmp(timing, "0") != 0;
        // v0.47.7: one submission per frame is the default. The old
        // submit-and-wait-per-operation path stays available as a fallback for
        // any kernel that turns out to depend on completion before returning.
        const char* sync = std::getenv("SPEKTRAFILM_SYNC_DISPATCH");
        sync_dispatch_ = sync && *sync && std::strcmp(sync, "0") != 0;
    }

    ~VulkanGpu() override {
        if (device_) {
            vkDeviceWaitIdle(device_);
            destroy_buffer(&upload_staging_);
            destroy_buffer(&read_staging_);
            for (Buffer& b : upload_staging_ring_) destroy_buffer(&b);
            for (Buffer* b : pending_destroy_) { destroy_buffer(b); delete b; }
            pending_destroy_.clear();
            release_frame_resources();
            for (Buffer* b : buffers_) { destroy_buffer(b); delete b; }
            for (const auto& [name, p] : pipelines_) {
                (void)name;
                if (p.pipeline) vkDestroyPipeline(device_, p.pipeline, nullptr);
                if (p.layout) vkDestroyPipelineLayout(device_, p.layout, nullptr);
                if (p.descriptors) vkDestroyDescriptorSetLayout(device_, p.descriptors, nullptr);
            }
            if (command_pool_) vkDestroyCommandPool(device_, command_pool_, nullptr);
            vkDestroyDevice(device_, nullptr);
        }
        if (instance_) vkDestroyInstance(instance_, nullptr);
    }

    bool initialize(std::string& error) {
        // volkInitialize is idempotent; it only resolves the loader's entry.
        VkResult loader = volkInitialize();
        if (loader != VK_SUCCESS) {
            error = "no Vulkan loader found (libvulkan.so.1 / vulkan-1.dll); install a GPU driver "
                    "with Vulkan support, or Mesa's lavapipe for a CPU fallback";
            return false;
        }
        VkApplicationInfo app{};
        app.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
        app.pApplicationName = "SpektraLab headless";
        app.apiVersion = VK_API_VERSION_1_0;
        VkInstanceCreateInfo create{};
        create.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
        create.pApplicationInfo = &app;
        VkResult result = vkCreateInstance(&create, nullptr, &instance_);
        if (result != VK_SUCCESS) { error = vk_error("vkCreateInstance", result); return false; }
        // Instance-level loading only: every device function then goes through
        // the loader's trampolines, which dispatch on the handle. That keeps
        // two engines (two VkDevices) in one process correct, which
        // volkLoadDevice's process-global table would not.
        volkLoadInstance(instance_);

        uint32_t count = 0;
        result = vkEnumeratePhysicalDevices(instance_, &count, nullptr);
        if (result != VK_SUCCESS || count == 0) {
            error = result == VK_SUCCESS ? "no Vulkan physical device" :
                                           vk_error("vkEnumeratePhysicalDevices", result);
            return false;
        }
        std::vector<VkPhysicalDevice> devices(count);
        result = vkEnumeratePhysicalDevices(instance_, &count, devices.data());
        if (result != VK_SUCCESS) { error = vk_error("vkEnumeratePhysicalDevices", result); return false; }

        // SPEKTRAFILM_VULKAN_DEVICE=<index> pins one physical device (the
        // host's --device flag sets it); otherwise a discrete GPU wins.
        int forced = -1;
        if (const char* pick = std::getenv("SPEKTRAFILM_VULKAN_DEVICE"); pick && *pick) {
            char* end = nullptr;
            const long v = std::strtol(pick, &end, 10);
            if (end == pick || *end || v < 0 || v >= long(devices.size())) {
                error = std::string("SPEKTRAFILM_VULKAN_DEVICE=") + pick + " is not a device index (0.." +
                        std::to_string(devices.size() - 1) + ")";
                return false;
            }
            forced = int(v);
        }
        int best_score = -1;
        for (size_t index = 0; index < devices.size(); ++index) {
            if (forced >= 0 && int(index) != forced) continue;
            VkPhysicalDevice candidate = devices[index];
            uint32_t families_count = 0;
            vkGetPhysicalDeviceQueueFamilyProperties(candidate, &families_count, nullptr);
            std::vector<VkQueueFamilyProperties> families(families_count);
            vkGetPhysicalDeviceQueueFamilyProperties(candidate, &families_count, families.data());
            VkPhysicalDeviceProperties properties{};
            vkGetPhysicalDeviceProperties(candidate, &properties);
            for (uint32_t i = 0; i < families_count; ++i) {
                if (!(families[i].queueFlags & VK_QUEUE_COMPUTE_BIT) || !families[i].queueCount) continue;
                const int score = properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU ? 2 : 1;
                if (score > best_score) {
                    best_score = score;
                    physical_ = candidate;
                    queue_family_ = i;
                    properties_ = properties;
                }
                break;
            }
        }
        if (!physical_) { error = "no Vulkan compute queue"; return false; }
        storage_range_limit_ = properties_.limits.maxStorageBufferRange;
        if (properties_.limits.maxComputeWorkGroupInvocations < kWorkgroup ||
            properties_.limits.maxComputeWorkGroupSize[0] < kWorkgroup ||
            properties_.limits.maxPerStageDescriptorStorageBuffers < 8 ||
            properties_.limits.maxDescriptorSetStorageBuffers < 8) {
            error = "Vulkan device limits are below the current shader layout";
            return false;
        }
        vkGetPhysicalDeviceMemoryProperties(physical_, &memory_properties_);

        const float priority = 1.0f;
        VkDeviceQueueCreateInfo queue_create{};
        queue_create.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
        queue_create.queueFamilyIndex = queue_family_;
        queue_create.queueCount = 1;
        queue_create.pQueuePriorities = &priority;
        VkDeviceCreateInfo device_create{};
        device_create.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
        device_create.queueCreateInfoCount = 1;
        device_create.pQueueCreateInfos = &queue_create;
        result = vkCreateDevice(physical_, &device_create, nullptr, &device_);
        if (result != VK_SUCCESS) { error = vk_error("vkCreateDevice", result); return false; }
        vkGetDeviceQueue(device_, queue_family_, 0, &queue_);

        VkCommandPoolCreateInfo pool_create{};
        pool_create.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
        pool_create.queueFamilyIndex = queue_family_;
        pool_create.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        result = vkCreateCommandPool(device_, &pool_create, nullptr, &command_pool_);
        if (result != VK_SUCCESS) { error = vk_error("vkCreateCommandPool", result); return false; }
        return true;
    }

    std::string device_name() const override { return properties_.deviceName; }

    bool check_math_mode(std::string& detail) override {
        constexpr size_t n = 64;
        // v0.56.x diagnostic build: the probe writes four floats per lane
        // (see spk_math_probe.comp). Slot 0 is the gate and the ONLY slot
        // the accept/reject decision below reads -- that decision is
        // unchanged from before the diagnostic slots existed. Slots 1..3
        // only add evidence to the detail string, to tell an honest
        // two-rounding device (a Dekker-exemptible lavapipe-like case) from
        // one that folds fma() away or ignores `precise` (untrustable).
        constexpr size_t kProbeSlots = 4;
        float input[2 * n];
        for (size_t i = 0; i < n; ++i) {
            input[2 * i] = 0.1f + 0.37f * float(i);
            input[2 * i + 1] = input[2 * i] * 0.5f + 1.0f;
        }
        std::string error;
        BufferRef src = upload(input, sizeof input, error);
        BufferRef dst = alloc(n * kProbeSlots * sizeof(float), error);
        if (!src || !dst ||
            !dispatch("spk_math_probe", {Arg::buf(src), Arg::buf(dst)}, n, error)) {
            detail = "Vulkan math probe failed: " + error;
            return false;
        }
        float got[kProbeSlots * n];
        if (!read(dst.get(), 0, got, sizeof got, error)) {
            detail = "Vulkan math probe readback failed: " + error;
            return false;
        }
        // Three acceptable outcomes, and nothing in between:
        //   fused    -- every residual is the exact one (NVIDIA, AMD, Intel and
        //               every GPU the Windows port was accepted on);
        //   unfused on a CPU device -- every residual is exactly 0 and the
        //               device is a CPU implementation. Mesa's lavapipe lowers
        //               fma() to a multiply and an add even under `precise`
        //               (measured 2026-10-05, llvmpipe LLVM 20, Mesa 25.2).
        //               One rounding per fma different from a fused device --
        //               far inside the 3e-5 render bar.
        //   unfused on a GPU device -- every residual is exactly 0 *and* the
        //               diagnostic slots prove the two-rounding is honest:
        //               the Dekker split (slot 1) matches the exact residual
        //               on every informative lane, nothing contracted (slot 2
        //               all zero), and fma(a,b,0) equals the plain product on
        //               every lane (slot 3). The Maleoon 935 cloud report of
        //               v0.56.1 (62/62 Dekker, contracted 0/64, fma0 64/64)
        //               is the device this branch was added for. Acceptance
        //               is by measured behaviour only -- never by vendorID or
        //               deviceName -- and never for OTHER/VIRTUAL_GPU.
        // Anything else (some residuals right, some wrong; zeroes on a GPU
        // without that evidence) still refuses to start, as it always did.
        // Every acceptance is reported in `capabilities.backend.math_mode`,
        // never silently.
        size_t exact = 0, zero = 0;
        // Diagnostic tallies. dekker: slot 1 (plain-mul/add Dekker low word)
        // against the exact binary64 residual; lanes whose product is exact
        // (want == 0) carry no information, same skip as slot 0. By Dekker's
        // theorem a device that rounds * and + correctly returns that exact
        // residual bit-for-bit (verified lane-by-lane against the input set
        // below before shipping). contracted: slot 2 (two separately marked
        // `precise` products minus each other) non-zero means the two a*b
        // evaluations were rewritten differently. fma0: slot 3
        // (precise fma(a,b,0)) must equal the plain rounded product.
        size_t dekker_ok = 0, dekker_n = 0, contracted = 0, fma0_ok = 0;
        long first_bad_i = -1;
        int first_bad_slot = 0;
        float first_bad_got = 0.0f, first_bad_want = 0.0f;
        auto note_bad = [&](size_t i, int slot, float g, float w) {
            if (first_bad_i < 0) {
                first_bad_i = long(i); first_bad_slot = slot;
                first_bad_got = g; first_bad_want = w;
            }
        };
        for (size_t i = 0; i < n; ++i) {
            // These bounded, positive binary32 inputs have an exact binary64
            // product (at most 48 significant bits). Subtracting its binary32
            // rounding is exact by Sterbenz's lemma. This is the exact FMA
            // residual for this probe, not a general-purpose FMA replacement.
            // Some MinGW/MSVCRT fmaf implementations give an incorrect answer
            // here; neither their result nor a tolerance is a valid GPU gate.
            static_assert(std::numeric_limits<float>::digits == 24);
            static_assert(std::numeric_limits<double>::digits >= 48);
            const float a = input[2 * i], b = input[2 * i + 1];
            const float rounded = a * b;
            const float want = float(double(a) * double(b) - double(rounded));
            if (want == 0.0f) {
                // The product is exact, so slots 0/1 are 0 by construction;
                // slots 2/3 still say something about the device.
                if (got[kProbeSlots * i + 2] != 0.0f) {
                    ++contracted;
                    note_bad(i, 2, got[kProbeSlots * i + 2], 0.0f);
                }
                if (got[kProbeSlots * i + 3] == rounded) ++fma0_ok;
                else note_bad(i, 3, got[kProbeSlots * i + 3], rounded);
                continue;   // slot 0 carries no information either way
            }
            ++dekker_n;
            if (got[kProbeSlots * i + 1] == want) ++dekker_ok;
            else note_bad(i, 1, got[kProbeSlots * i + 1], want);
            if (got[kProbeSlots * i + 2] != 0.0f) {
                ++contracted;
                note_bad(i, 2, got[kProbeSlots * i + 2], 0.0f);
            }
            if (got[kProbeSlots * i + 3] == rounded) ++fma0_ok;
            else note_bad(i, 3, got[kProbeSlots * i + 3], rounded);
            if (got[kProbeSlots * i] == want) ++exact;
            else if (got[kProbeSlots * i] == 0.0f) ++zero;
            else {
                char got_want[96];
                std::snprintf(got_want, sizeof got_want, " (got %.9g, want %.9g)", double(got[kProbeSlots * i]), double(want));
                detail = "Vulkan math probe differs from exact product residual at index " + std::to_string(i) + got_want;
                return false;
            }
        }
        // Single-line, ASCII diagnostic suffix. The napi error channel has a
        // 512-byte truncation history, so every part is only appended while
        // the running total (plus a reserve for later appends) stays below
        // 508; counters beat the first_bad exemplar for the budget.
        auto append_diag = [&](std::string& d, size_t reserve) {
            const char* type = properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU ? "INTEGRATED_GPU"
                             : properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU ? "DISCRETE_GPU"
                             : properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU ? "VIRTUAL_GPU"
                             : properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU ? "CPU" : "OTHER";
            char name[64];
            std::snprintf(name, sizeof name, "%.*s", 63, properties_.deviceName);
            for (char* p = name; *p; ++p)
                if (*p < 0x20 || *p >= 0x7F || *p == '"') *p = ' ';
            char head[224];
            std::snprintf(head, sizeof head,
                          " device=\"%s\" type=%s vendor=0x%x driver=0x%08x api=%u.%u.%u",
                          name, type, unsigned(properties_.vendorID), unsigned(properties_.driverVersion),
                          unsigned(VK_VERSION_MAJOR(properties_.apiVersion)),
                          unsigned(VK_VERSION_MINOR(properties_.apiVersion)),
                          unsigned(VK_VERSION_PATCH(properties_.apiVersion)));
            char counts[192];
            std::snprintf(counts, sizeof counts,
                          " | dekker_ok=%zu/%zu, contracted=%zu/%zu, fma0_ok=%zu/%zu",
                          dekker_ok, dekker_n, contracted, n, fma0_ok, n);
            char bad[112];
            if (first_bad_i >= 0)
                std::snprintf(bad, sizeof bad, ", first_bad[%ld]=%.6g want=%.6g slot%d",
                              first_bad_i, double(first_bad_got), double(first_bad_want), first_bad_slot);
            else
                std::snprintf(bad, sizeof bad, ", first_bad=none");
            for (const char* part : {head, counts, bad}) {
                if (d.size() + std::strlen(part) + reserve < 508) d += part;
            }
        };
        if (exact && !zero) {
            fused_fma_ = 1;
            detail = "Vulkan probe passed (precise product + fused fma; full shader parity pending)";
            append_diag(detail, 0);
            return true;
        }
        if (zero && !exact && properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU) {
            // The double-float kernels then take an exact Dekker product
            // instead of fma (specialization constant 0; see two_prod in
            // spk_iir_df_acc.comp): without it the IIR blur's low word is lost
            // and the recursion amplifies it -- 0.4 % on a 257-px constant row.
            fused_fma_ = 0;
            detail = "Vulkan probe passed on a CPU device with unfused fma (double-float kernels use an "
                     "exact Dekker product; full shader parity pending)";
            append_diag(detail, 112);   // reserve for probe_cpu_storage_range's tail
            probe_cpu_storage_range(detail);
            return true;
        }
        if (zero && !exact &&
            (properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU ||
             properties_.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU) &&
            dekker_n > 0 && dekker_ok == dekker_n && contracted == 0 && fma0_ok == n) {
            // A GPU that lowers fma() to a multiply and an add under
            // `precise`, like lavapipe on a CPU device. The three measured
            // conditions above are the whole justification: correct-rounded
            // * and + give the exact Dekker residual bit-for-bit on every
            // lane (dekker_ok == dekker_n, with dekker_n > 0 so an
            // all-uninformative lane set can never satisfy this), no
            // contraction between two identically-marked `precise` products
            // (contracted == 0), and fma(a,b,0) equals the plain rounded
            // product everywhere (fma0_ok == n). A device that merely folds
            // fma(a,b,-(a*b)) to a literal zero fails slot 1 and/or slot 3
            // and still refuses to start. The double-float kernels then take
            // the same exact Dekker product the CPU path uses (specialization
            // constant 0; see two_prod in spk_iir_df_acc.comp); the detail
            // keeps the word "unfused" for the same reason the CPU branch's
            // does -- the host smoke test keys off it -- and this is a GPU,
            // so the CPU-only storage-range probe is not run.
            fused_fma_ = 0;
            detail = "Vulkan probe passed on a GPU device with honest unfused two-rounding fma (Dekker "
                     "split verified lane-by-lane; double-float kernels use the exact Dekker product; "
                     "full shader parity pending)";
            append_diag(detail, 0);
            return true;
        }
        if (!exact && !zero) {
            detail = "Vulkan math probe produced no informative residuals";
            append_diag(detail, 0);
            return false;
        }
        detail = zero && exact ? "Vulkan math probe: fma is fused for some lanes and not others"
                               : "Vulkan math probe: fma is not fused on a GPU device (fast or contracted math?)";
        append_diag(detail, 0);
        return false;
    }

    // lavapipe advertises maxStorageBufferRange = 128 MiB, which refuses any
    // frame above ~11 MP (a 3-channel float plane of 4284 x 2844 is 146 MB),
    // and the CPU device is the fallback for a machine with no GPU at all.
    // llvmpipe addresses an SSBO with 32-bit offsets, so on a CPU device only
    // the range is *measured* rather than trusted: a dispatch over a buffer
    // 16 MiB past the advertised limit must read and write distinct values on
    // both sides of it. Only then is the limit raised to 4 GiB - 4, and the
    // math_mode string says so. Any GPU keeps its advertised limit, and
    // SPEKTRAFILM_VULKAN_STRICT_LIMITS=1 keeps it here too.
    void probe_cpu_storage_range(std::string& detail) {
        if (const char* strict = std::getenv("SPEKTRAFILM_VULKAN_STRICT_LIMITS"); strict && *strict == '1') return;
        const VkDeviceSize advertised = properties_.limits.maxStorageBufferRange;
        if (advertised >= 0xFFFFFFF0ull) return;
        // spk_take_rgb over n RGBA pixels: it reads 16n bytes and writes 12n,
        // both past the advertised range, with one thread per pixel (n stays
        // under the 65535-workgroup dispatch limit).
        const size_t n = size_t(advertised / 12) + (size_t(1) << 20);
        if ((n + 255) / 256 > properties_.limits.maxComputeWorkGroupCount[0]) return;
        std::vector<float> input(n * 4);
        auto pattern = [](size_t i) { return float(uint32_t(i * 2654435761u) >> 8); };
        for (size_t i = 0; i < input.size(); ++i) input[i] = pattern(i);
        std::string error;
        bool ok = false;
        {
            BufferRef in = upload(input.data(), input.size() * 4, error);
            BufferRef out = alloc(n * 12, error);
            const uint32_t meta[2] = {uint32_t(n), 4u};
            if (in && out) {
                storage_range_limit_ = VkDeviceSize(n) * 16;   // this one dispatch only
                const bool ran = dispatch("spk_take_rgb", {Arg::buf(in), Arg::inline_bytes(meta, 2), Arg::buf(out)},
                                          n, error);
                storage_range_limit_ = advertised;
                std::vector<float> got(n * 3);
                if (ran && read(out.get(), 0, got.data(), n * 12, error)) {
                    ok = true;
                    for (size_t i = 0; ok && i < n; ++i)
                        for (size_t c = 0; c < 3; ++c)
                            if (got[3 * i + c] != pattern(4 * i + c)) { ok = false; break; }
                }
            }
        }
        // The probe's buffers would otherwise sit in the pool and be handed,
        // at their full size, to the next small allocation.
        trim_pool(0);
        if (!ok) return;
        storage_range_limit_ = 0xFFFFFFFCull;
        detail += "; storage buffers past the advertised " + std::to_string(advertised >> 20) +
                  " MiB maxStorageBufferRange verified by probe on this CPU device";
    }

    void begin_frame() override {
        {
            std::lock_guard<std::mutex> lock(dispatch_mutex_);
            if (recording_) {
                // A previous frame left work recorded (only possible on an
                // error path); finish it before the counters are reused.
                std::string ignored;
                commit_frame("Vulkan frame boundary", ignored);
            }
            submits_ = 0;
            waits_ = 0;
            upload_staging_next_ = 0;
        }
        std::lock_guard<std::mutex> lock(buffers_mutex_);
        frame_high_water_ = 0;
        persistent_high_water_ = 0;
    }
    void end_frame() override {
        {
            std::lock_guard<std::mutex> lock(dispatch_mutex_);
            if (recording_) {
                std::string ignored;
                commit_frame("Vulkan frame flush", ignored);
            }
            // One line per frame: the number that used to be 113.
            std::fprintf(stderr, "[gpu] submits=%u waits=%u\n", submits_, waits_);
            release_frame_resources();
        }
    }

    BufferRef alloc(size_t bytes, std::string& error) override { return allocate(bytes, false, error); }
    BufferRef alloc_zeroed(size_t bytes, std::string& error) override {
        if (bytes % 4) { error = "Vulkan zero-fill size must be 4-byte aligned"; return {}; }
        BufferRef out = alloc(bytes, error);
        if (!out) return {};
        std::lock_guard<std::mutex> lock(dispatch_mutex_);
        const auto start = diagnostic_start();
        if (!record([&](VkCommandBuffer command) {
                device_barrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
                vkCmdFillBuffer(command, out.get()->handle, 0, VkDeviceSize(bytes), 0);
                transfer_written(command);
            }, "Vulkan zero fill", error)) return {};
        if (!maybe_sync("Vulkan zero fill", error)) return {};
        transfer_timing("fill", bytes, start);
        return out;
    }
    BufferRef upload(const void* data, size_t bytes, std::string& error) override {
        return upload_bytes(data, bytes, false, error);
    }
    BufferRef upload_f32(const double* data, size_t count, std::string& error) override {
        return upload_narrowed(data, count, false, error);
    }
    BufferRef upload_u32(const uint32_t* data, size_t count, std::string& error) override {
        if (count > std::numeric_limits<size_t>::max() / sizeof(uint32_t)) {
            error = "Vulkan upload count overflows byte size"; return {};
        }
        return upload(data, count * sizeof(uint32_t), error);
    }

    BufferRef alloc_persistent(size_t bytes, std::string& error) override {
        return allocate(bytes, true, error);
    }
    BufferRef upload_persistent(const void* data, size_t bytes, std::string& error) override {
        return upload_bytes(data, bytes, true, error);
    }
    BufferRef upload_persistent_f32(const double* data, size_t count, std::string& error) override {
        return upload_narrowed(data, count, true, error);
    }
    BufferRef upload_persistent_u32(const uint32_t* data, size_t count, std::string& error) override {
        if (count > std::numeric_limits<size_t>::max() / sizeof(uint32_t)) {
            error = "Vulkan upload count overflows byte size"; return {};
        }
        return upload_persistent(data, count * sizeof(uint32_t), error);
    }
    // File-backed host pages are a Metal-specific optimisation. This first
    // Vulkan path preserves ownership with ordinary persistent buffers.
    BufferRef alloc_file_backed(size_t bytes, std::string& error) override {
        return alloc_persistent(bytes, error);
    }
    BufferRef upload_file_backed(const void* data, size_t bytes, std::string& error) override {
        return upload_persistent(data, bytes, error);
    }
    BufferRef borrow(void*, size_t, std::string& error) override {
        error = "Vulkan device-buffer input is not implemented; use spk_open with host pixels";
        return {};
    }

    void retain(Buffer* b) override {
        std::lock_guard<std::mutex> lock(buffers_mutex_);
        if (b) ++b->refs;
    }
    void release(Buffer* b) override {
        if (!b) return;
        std::lock_guard<std::mutex> lock(buffers_mutex_);
        if (b->refs <= 0) { ++audit_.over_releases; return; }
        if (--b->refs == 0 && b->persistent) {
            buffers_.erase(std::remove(buffers_.begin(), buffers_.end(), b), buffers_.end());
            if (recording_) {
                // A recorded command buffer may still name this buffer; keep it
                // alive until the frame's submission has completed.
                pending_destroy_.push_back(b);
            } else {
                destroy_buffer(b);
                delete b;
            }
        }
    }
    void* contents(Buffer* b) override { return b ? b->mapped : nullptr; }
    size_t size_bytes(Buffer* b) const override { return b ? b->bytes : 0; }

    bool copy(Buffer* dst, size_t dst_offset, Buffer* src, size_t src_offset,
              size_t bytes, std::string& error) override {
        if (!validate_copy(dst, dst_offset, src, src_offset, bytes, error)) return false;
        if (!bytes || (dst == src && dst_offset == src_offset)) return true;
        std::lock_guard<std::mutex> lock(dispatch_mutex_);
        const auto start = diagnostic_start();
        if (!record([&](VkCommandBuffer command) {
                device_barrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                               VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT);
                VkBufferCopy range{VkDeviceSize(src_offset), VkDeviceSize(dst_offset), VkDeviceSize(bytes)};
                vkCmdCopyBuffer(command, src->handle, dst->handle, 1, &range);
                transfer_written(command);
            }, "Vulkan device copy", error)) return false;
        if (!maybe_sync("Vulkan device copy", error)) return false;
        transfer_timing("copy", bytes, start);
        return true;
    }

    bool read(Buffer* src, size_t src_offset, void* dst, size_t bytes,
              std::string& error) override {
        if (!validate_read(src, src_offset, dst, bytes, error)) return false;
        if (!bytes) return true;
        std::lock_guard<std::mutex> lock(dispatch_mutex_);
        const auto start = diagnostic_start();
        if (!ensure_staging(read_staging_, bytes, true, error)) return false;
        // The copy is recorded into the frame's command buffer and the whole
        // frame is submitted once, so a read costs a single wait instead of a
        // commit plus a separate readback submission.
        if (!record([&](VkCommandBuffer command) {
                device_barrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                               VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT);
                VkBufferCopy range{VkDeviceSize(src_offset), 0, VkDeviceSize(bytes)};
                vkCmdCopyBuffer(command, src->handle, read_staging_.handle, 1, &range);
                VkBufferMemoryBarrier barrier{};
                barrier.sType = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER;
                barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
                barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
                barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
                barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
                barrier.buffer = read_staging_.handle;
                barrier.offset = 0;
                barrier.size = VkDeviceSize(bytes);
                vkCmdPipelineBarrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                                     VK_PIPELINE_STAGE_HOST_BIT, 0, 0, nullptr, 1, &barrier, 0, nullptr);
            }, "Vulkan host readback", error) ||
            !commit_frame("Vulkan host readback", error) ||
            !mapped_range(read_staging_, bytes, false, error)) return false;
        std::memcpy(dst, read_staging_.mapped, bytes);
        transfer_timing("read", bytes, start);
        return true;
    }

    bool dispatch(const char* kernel, const std::vector<Arg>& args,
                  size_t n_threads, std::string& error) override {
        if (n_threads == 0) return true;
        // The specialization the double-float kernels are built with depends
        // on whether this device fuses fma; learn it before the first one.
        if (fused_fma_ < 0 && kernel && std::strcmp(kernel, "spk_math_probe") != 0) {
            std::string detail;
            if (!check_math_mode(detail)) fused_fma_ = 1;
        }
        const KernelSpec* spec = find_kernel(kernel);
        if (!spec) { error = std::string("Vulkan kernel not ported: ") + (kernel ? kernel : "(null)"); return false; }
        if (args.size() != spec->bindings) {
            error = std::string(kernel) + ": wrong argument count";
            return false;
        }
        // One workgroup row while it fits (bit-identical to a plain 1D
        // dispatch); past maxComputeWorkGroupCount[0] -- 65535 on lavapipe and
        // Intel, the spec minimum, i.e. 16.7 M threads, less than a 24 MP
        // frame -- the groups fold into rows, and every kernel recovers the 1D
        // index with spk_global_index(). The surplus threads of the last row
        // fail the same bounds check the last partial workgroup always did.
        const size_t groups = (n_threads + spec->workgroup - 1) / spec->workgroup;
        const size_t max_x = properties_.limits.maxComputeWorkGroupCount[0];
        const size_t groups_x = std::min(groups, max_x);
        const size_t groups_y = (groups + groups_x - 1) / groups_x;
        if (groups_y > properties_.limits.maxComputeWorkGroupCount[1]) {
            error = "Vulkan dispatch exceeds maxComputeWorkGroupCount";
            return false;
        }
        // Inline uploads submit transfers too. Resolve them before taking the
        // non-recursive queue/command-pool lock; their BufferRefs stay live
        // through completion of the dispatch below.
        std::vector<BufferRef> inline_buffers;
        std::vector<VkDescriptorBufferInfo> infos(args.size());
        for (size_t i = 0; i < args.size(); ++i) {
            Buffer* b = args[i].buffer;
            if (!b && args[i].bytes && args[i].size) {
                inline_buffers.push_back(upload(args[i].bytes, args[i].size, error));
                if (!inline_buffers.back()) return false;
                b = inline_buffers.back().get();
            }
            if (!b) { error = std::string(kernel) + ": empty argument " + std::to_string(i); return false; }
            if (b->bytes > storage_range_limit_) {
                error = std::string(kernel) + ": buffer exceeds maxStorageBufferRange";
                return false;
            }
            infos[i] = {b->handle, 0, VkDeviceSize(b->bytes)};
        }

        std::lock_guard<std::mutex> lock(dispatch_mutex_);
        ComputePipeline* pipeline = get_pipeline(*spec, error);
        if (!pipeline) return false;

        // Descriptor sets come from the frame's pool and live until
        // `end_frame`; the pool is not created and destroyed per dispatch.
        VkDescriptorSet set = VK_NULL_HANDLE;
        if (!frame_descriptor_set(pipeline->descriptors, spec->bindings, set, error)) return false;
        std::vector<VkWriteDescriptorSet> writes(args.size());
        for (uint32_t i = 0; i < args.size(); ++i) {
            writes[i] = {};
            writes[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
            writes[i].dstSet = set;
            writes[i].dstBinding = i;
            writes[i].descriptorCount = 1;
            writes[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            writes[i].pBufferInfo = &infos[i];
        }
        vkUpdateDescriptorSets(device_, uint32_t(writes.size()), writes.data(), 0, nullptr);

        // The barrier is the same one the per-dispatch submission recorded:
        // ALL_COMMANDS -> COMPUTE_SHADER with both shader accesses. Recording
        // it between consecutive dispatches in one command buffer reproduces
        // the visibility of "wait for the previous dispatch" without the wait.
        if (!record([&](VkCommandBuffer command) {
                device_barrier(command, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                               VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT);
                vkCmdBindPipeline(command, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline->pipeline);
                vkCmdBindDescriptorSets(command, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline->layout,
                                        0, 1, &set, 0, nullptr);
                vkCmdDispatch(command, uint32_t(groups_x), uint32_t(groups_y), 1);
            }, "Vulkan compute dispatch", error)) return false;
        return maybe_sync("Vulkan compute dispatch", error);
    }

    bool flush(std::string& error) override {
        std::lock_guard<std::mutex> lock(dispatch_mutex_);
        if (sync_dispatch_) return commit_frame("Vulkan flush", error);
        // Coalesced flush: the pipeline calls `flush` after every node for
        // reference-evaluation parity (34 times a frame), not because the host
        // reads the result. Ordering the recorded work is all that is needed;
        // the single submission happens at the next host read or at
        // `end_frame`. In-order execution plus this full barrier is the same
        // visibility the old per-dispatch wait provided.
        if (!recording_) return true;
        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
        barrier.dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
        vkCmdPipelineBarrier(command_, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT,
                             VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &barrier, 0, nullptr, 0, nullptr);
        return true;
    }
    void* texture(Buffer* buffer, uint32_t width, uint32_t height,
                  uint32_t row_stride_px, std::string& error) override {
        if (!buffer || width == 0 || height == 0 || row_stride_px < width ||
            size_t(row_stride_px) * height * 4u * sizeof(uint16_t) != buffer->bytes) {
            error = "invalid Vulkan result buffer";
            return nullptr;
        }
        // A headless result is a separate CPU-owned RGBA16 copy. It remains
        // valid after the engine and VkDevice are destroyed, just as a Metal
        // texture keeps its own result alive after the render's buffers go.
        void* pixels = std::malloc(buffer->bytes);
        if (!pixels) { error = "cannot allocate Vulkan result pixels"; return nullptr; }
        if (!read(buffer, 0, pixels, buffer->bytes, error)) {
            std::free(pixels);
            return nullptr;
        }
        return pixels;
    }
    void release_texture(void* pixels) override { std::free(pixels); }
    uint32_t texture_row_alignment_px() const override { return 1; }
    uint32_t max_texture_dimension_2d() const override {
        return properties_.limits.maxImageDimension2D;
    }

    PoolStats pool_stats() const override {
        std::lock_guard<std::mutex> lock(buffers_mutex_);
        PoolStats out;
        out.audit = audit_;
        out.frame_high_water_bytes = frame_high_water_;
        out.persistent_high_water_bytes = persistent_high_water_;
        out.peak_bytes = frame_high_water_ + persistent_high_water_;
        for (const Buffer* b : buffers_) {
            if (b->persistent) {
                out.persistent_bytes += b->bytes;
                ++out.persistent_buffers;
            } else {
                out.total_bytes += b->bytes;
                ++out.buffers;
                if (b->refs) { out.live_bytes += b->bytes; ++out.live_buffers; }
                else { out.free_bytes += b->bytes; ++out.free_buffers; }
            }
        }
        return out;
    }
    size_t trim_pool(size_t keep_bytes) override {
        {
            std::lock_guard<std::mutex> dispatch_lock(dispatch_mutex_);
            if (recording_) {
                std::string ignored;
                commit_frame("Vulkan trim", ignored);
            }
        }
        std::lock_guard<std::mutex> lock(buffers_mutex_);
        size_t total = 0, freed = 0;
        for (const Buffer* b : buffers_) if (!b->persistent) total += b->bytes;
        std::vector<Buffer*> free;
        for (Buffer* b : buffers_) if (!b->persistent && b->refs == 0) free.push_back(b);
        std::sort(free.begin(), free.end(), [](Buffer* a, Buffer* b) { return a->bytes > b->bytes; });
        for (Buffer* b : free) {
            if (total <= keep_bytes) break;
            total -= b->bytes;
            freed += b->bytes;
            buffers_.erase(std::remove(buffers_.begin(), buffers_.end(), b), buffers_.end());
            destroy_buffer(b);
            delete b;
        }
        return freed;
    }
    bool take_critical_pressure() override { return false; }

private:
    using Clock = std::chrono::steady_clock;

    Clock::time_point diagnostic_start() const {
        return transfer_timings_ ? Clock::now() : Clock::time_point{};
    }

    void transfer_timing(const char* operation, size_t bytes, Clock::time_point start) const {
        if (!transfer_timings_) return;
        const double ms = std::chrono::duration<double, std::milli>(Clock::now() - start).count();
        // Staging is owned by this backend, outside the existing compute-pool
        // ledger. Record its actual allocations separately rather than making
        // that public ledger silently double-count host and device storage.
        std::fprintf(stderr,
            "{\"vulkan_transfer\":\"%s\",\"bytes\":%zu,\"elapsed_ms\":%.6f,"
            "\"upload_staging_bytes\":%llu,\"read_staging_bytes\":%llu}\n",
            operation, bytes, ms,
            static_cast<unsigned long long>(upload_staging_bytes()),
            static_cast<unsigned long long>(read_staging_.allocation_bytes));
    }

    size_t upload_staging_bytes() const {
        size_t total = 0;
        for (const Buffer& b : upload_staging_ring_) total += b.allocation_bytes;
        return total;
    }

    // --- frame-scoped command recording (v0.47.7) -------------------------

    bool begin_recording(std::string& error) {
        if (recording_) return true;
        VkCommandBufferAllocateInfo allocate_info{};
        allocate_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
        allocate_info.commandPool = command_pool_;
        allocate_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        allocate_info.commandBufferCount = 1;
        VkResult result = vkAllocateCommandBuffers(device_, &allocate_info, &command_);
        if (result != VK_SUCCESS) { error = vk_error("vkAllocateCommandBuffers", result); return false; }
        VkCommandBufferBeginInfo begin{};
        begin.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
        begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
        result = vkBeginCommandBuffer(command_, &begin);
        if (result != VK_SUCCESS) {
            vkFreeCommandBuffers(device_, command_pool_, 1, &command_);
            command_ = VK_NULL_HANDLE;
            error = vk_error("vkBeginCommandBuffer", result);
            return false;
        }
        recording_ = true;
        return true;
    }

    template <typename Record>
    bool record(Record&& record_fn, const char*, std::string& error) {
        if (!begin_recording(error)) return false;
        record_fn(command_);
        return true;
    }

    // Ends and submits the open command buffer, then waits. This is the one
    // place the queue is drained; everything else only records.
    bool commit_frame(const char* operation, std::string& error) {
        if (!recording_) return true;
        VkCommandBuffer command = command_;
        command_ = VK_NULL_HANDLE;
        recording_ = false;
        VkResult result = vkEndCommandBuffer(command);
        if (result == VK_SUCCESS) {
            VkSubmitInfo submit{};
            submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
            submit.commandBufferCount = 1;
            submit.pCommandBuffers = &command;
            result = vkQueueSubmit(queue_, 1, &submit, VK_NULL_HANDLE);
            if (result == VK_SUCCESS) {
                ++submits_;
                result = vkQueueWaitIdle(queue_);
                if (result == VK_SUCCESS) ++waits_;
            }
        }
        vkFreeCommandBuffers(device_, command_pool_, 1, &command);
        // The wait (or a failed submit, which leaves nothing in flight) makes
        // deferred persistent buffers safe to destroy.
        destroy_pending();
        if (result != VK_SUCCESS) { error = vk_error(operation, result); return false; }
        return true;
    }

    bool maybe_sync(const char* operation, std::string& error) {
        if (!sync_dispatch_) return true;
        return commit_frame(operation, error);
    }

    void destroy_pending() {
        for (Buffer* b : pending_destroy_) { destroy_buffer(b); delete b; }
        pending_destroy_.clear();
    }

    void release_frame_resources() {
        if (command_ != VK_NULL_HANDLE) {
            vkFreeCommandBuffers(device_, command_pool_, 1, &command_);
            command_ = VK_NULL_HANDLE;
        }
        recording_ = false;
        if (descriptor_pool_ != VK_NULL_HANDLE) {
            descriptor_pools_.push_back(descriptor_pool_);
            descriptor_pool_ = VK_NULL_HANDLE;
        }
        for (VkDescriptorPool pool : descriptor_pools_) vkDestroyDescriptorPool(device_, pool, nullptr);
        descriptor_pools_.clear();
        descriptor_sets_used_ = 0;
        upload_staging_next_ = 0;
    }

    bool frame_descriptor_set(VkDescriptorSetLayout layout, uint32_t bindings,
                              VkDescriptorSet& set, std::string& error) {
        constexpr uint32_t kMaxSets = 64;
        constexpr uint32_t kMaxBindings = 8;
        if (descriptor_pool_ == VK_NULL_HANDLE || descriptor_sets_used_ >= kMaxSets) {
            VkDescriptorPoolSize pool_size{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
                                           kMaxSets * kMaxBindings};
            VkDescriptorPoolCreateInfo pool_create{};
            pool_create.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
            pool_create.maxSets = kMaxSets;
            pool_create.poolSizeCount = 1;
            pool_create.pPoolSizes = &pool_size;
            VkDescriptorPool pool = VK_NULL_HANDLE;
            VkResult result = vkCreateDescriptorPool(device_, &pool_create, nullptr, &pool);
            if (result != VK_SUCCESS) { error = vk_error("vkCreateDescriptorPool", result); return false; }
            if (descriptor_pool_ != VK_NULL_HANDLE) descriptor_pools_.push_back(descriptor_pool_);
            descriptor_pool_ = pool;
            descriptor_sets_used_ = 0;
        }
        (void)bindings;
        VkDescriptorSetAllocateInfo set_alloc{};
        set_alloc.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
        set_alloc.descriptorPool = descriptor_pool_;
        set_alloc.descriptorSetCount = 1;
        set_alloc.pSetLayouts = &layout;
        VkResult result = vkAllocateDescriptorSets(device_, &set_alloc, &set);
        if (result != VK_SUCCESS) { error = vk_error("vkAllocateDescriptorSets", result); return false; }
        ++descriptor_sets_used_;
        return true;
    }

    bool acquire_upload_staging(size_t bytes, size_t& index, std::string& error) {
        while (upload_staging_next_ < upload_staging_ring_.size()) {
            Buffer& candidate = upload_staging_ring_[upload_staging_next_];
            if (candidate.handle && candidate.bytes >= bytes) {
                index = upload_staging_next_++;
                return true;
            }
            Buffer replacement;
            replacement.bytes = bytes;
            if (!create_buffer(replacement, error, true, false)) return false;
            destroy_buffer(&candidate);
            candidate = replacement;
            index = upload_staging_next_++;
            return true;
        }
        upload_staging_ring_.emplace_back();
        Buffer& added = upload_staging_ring_.back();
        added.bytes = bytes;
        if (!create_buffer(added, error, true, false)) {
            upload_staging_ring_.pop_back();
            return false;
        }
        index = upload_staging_next_++;
        return true;
    }

    // Caller holds dispatch_mutex_: one queue and command pool, and synchronous
    // completion before any staging allocation or pooled buffer can be reused.
    template <typename Record>
    bool submit_sync(Record&& record, const char* operation, std::string& error) {
        VkCommandBufferAllocateInfo allocate_info{};
        allocate_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
        allocate_info.commandPool = command_pool_;
        allocate_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        allocate_info.commandBufferCount = 1;
        VkCommandBuffer command = VK_NULL_HANDLE;
        VkResult result = vkAllocateCommandBuffers(device_, &allocate_info, &command);
        if (result == VK_SUCCESS) {
            VkCommandBufferBeginInfo begin{};
            begin.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
            begin.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
            result = vkBeginCommandBuffer(command, &begin);
            if (result == VK_SUCCESS) {
                record(command);
                result = vkEndCommandBuffer(command);
            }
            if (result == VK_SUCCESS) {
                VkSubmitInfo submit{};
                submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
                submit.commandBufferCount = 1;
                submit.pCommandBuffers = &command;
                result = vkQueueSubmit(queue_, 1, &submit, VK_NULL_HANDLE);
                if (result == VK_SUCCESS) result = vkQueueWaitIdle(queue_);
            }
            vkFreeCommandBuffers(device_, command_pool_, 1, &command);
        }
        if (result != VK_SUCCESS) { error = vk_error(operation, result); return false; }
        ++submits_;
        ++waits_;
        return true;
    }

    static void device_barrier(VkCommandBuffer command, VkPipelineStageFlags destination_stage,
                               VkAccessFlags destination_access) {
        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
        barrier.dstAccessMask = destination_access;
        vkCmdPipelineBarrier(command, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, destination_stage,
                             0, 1, &barrier, 0, nullptr, 0, nullptr);
    }

    static void transfer_written(VkCommandBuffer command) {
        VkMemoryBarrier barrier{};
        barrier.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
        barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
        barrier.dstAccessMask = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
        vkCmdPipelineBarrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT,
                             VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, 0, 1, &barrier, 0, nullptr, 0, nullptr);
    }

    bool ensure_staging(Buffer& staging, size_t bytes, bool readback, std::string& error) {
        if (staging.handle && staging.bytes >= bytes) return true;
        Buffer replacement;
        replacement.bytes = bytes;
        if (!create_buffer(replacement, error, true, readback)) return false;
        destroy_buffer(&staging);
        staging = replacement;
        return true;
    }

    bool mapped_range(const Buffer& staging, size_t bytes, bool flush, std::string& error) {
        if (staging.memory_flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) return true;
        // The entire allocation is mapped at offset zero. Extend the range to
        // nonCoherentAtomSize, or to the allocation end (the allowed exception
        // to the size multiple). This also covers allocations shorter than one
        // atom without flushing or invalidating unmapped memory.
        const VkDeviceSize atom = properties_.limits.nonCoherentAtomSize;
        VkDeviceSize size = VkDeviceSize(bytes);
        const VkDeviceSize remainder = size % atom;
        if (remainder) size += std::min(atom - remainder, staging.allocation_bytes - size);
        VkMappedMemoryRange range{};
        range.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE;
        range.memory = staging.memory;
        range.offset = 0;
        range.size = size;
        const VkResult result = flush ? vkFlushMappedMemoryRanges(device_, 1, &range)
                                      : vkInvalidateMappedMemoryRanges(device_, 1, &range);
        if (result != VK_SUCCESS) {
            error = vk_error(flush ? "vkFlushMappedMemoryRanges" : "vkInvalidateMappedMemoryRanges", result);
            return false;
        }
        return true;
    }

    BufferRef upload_bytes(const void* data, size_t bytes, bool persistent, std::string& error) {
        if (!data) { error = "Vulkan upload data is null"; return {}; }
        return upload_data(data, nullptr, bytes, persistent, error);
    }

    BufferRef upload_narrowed(const double* data, size_t count, bool persistent, std::string& error) {
        if (!data) { error = "Vulkan f32 upload data is null"; return {}; }
        if (count > std::numeric_limits<size_t>::max() / sizeof(float)) {
            error = "Vulkan upload count overflows byte size"; return {};
        }
        return upload_data(nullptr, data, count * sizeof(float), persistent, error);
    }

    BufferRef upload_data(const void* raw, const double* narrow, size_t bytes,
                          bool persistent, std::string& error) {
        if (bytes % 4) { error = "Vulkan upload size must be 4-byte aligned"; return {}; }
        const auto start = diagnostic_start();
        BufferRef out = allocate(bytes, persistent, error);
        if (!out) return {};
        std::lock_guard<std::mutex> lock(dispatch_mutex_);
        // One staging buffer per upload within a frame: the previous upload's
        // copy may still be in flight on the queue, and overwriting its source
        // would race. The ring is reused across frames.
        size_t staging_index = 0;
        if (!acquire_upload_staging(bytes, staging_index, error)) return {};
        Buffer& staging = upload_staging_ring_[staging_index];
        if (narrow) {
            float* dst = static_cast<float*>(staging.mapped);
            for (size_t i = 0; i < bytes / sizeof(float); ++i) dst[i] = float(narrow[i]);
        } else {
            std::memcpy(staging.mapped, raw, bytes);
        }
        if (!mapped_range(staging, bytes, true, error)) return {};
        if (!record([&](VkCommandBuffer command) {
                device_barrier(command, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_ACCESS_TRANSFER_WRITE_BIT);
                VkBufferMemoryBarrier host{};
                host.sType = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER;
                host.srcAccessMask = VK_ACCESS_HOST_WRITE_BIT;
                host.dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
                host.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
                host.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
                host.buffer = staging.handle;
                host.offset = 0;
                host.size = VkDeviceSize(bytes);
                vkCmdPipelineBarrier(command, VK_PIPELINE_STAGE_HOST_BIT,
                                     VK_PIPELINE_STAGE_TRANSFER_BIT, 0, 0, nullptr, 1, &host, 0, nullptr);
                VkBufferCopy range{0, 0, VkDeviceSize(bytes)};
                vkCmdCopyBuffer(command, staging.handle, out.get()->handle, 1, &range);
                transfer_written(command);
            }, "Vulkan upload", error)) return {};
        if (!maybe_sync("Vulkan upload", error)) return {};
        transfer_timing("upload", bytes, start);
        return out;
    }

    BufferRef allocate(size_t bytes, bool persistent, std::string& error) {
        if (bytes == 0 || bytes > std::numeric_limits<VkDeviceSize>::max()) {
            error = "invalid Vulkan buffer size";
            return {};
        }
        std::lock_guard<std::mutex> lock(buffers_mutex_);
        if (!persistent) {
            // Task S6: within the request's size class, not "the smallest that
            // fits" -- see `size_class_of` in gpu.hpp for why a strip render's
            // 50 MiB scratch must not take `film_blurs`' 132 MiB band plane.
            Buffer* best = nullptr;
            for (Buffer* b : buffers_)
                if (!b->persistent && b->refs == 0 && size_class_serves(bytes, b->bytes) &&
                    (!best || b->bytes < best->bytes)) best = b;
            if (best) {
                best->refs = 1;
                ++audit_.reuses;
                audit_.reuse_bytes_requested += bytes;
                audit_.reuse_bytes_taken += best->bytes;
                if (best->bytes > bytes) {
                    ++audit_.reuse_amplified;
                    audit_.reuse_amplification_bytes += best->bytes - bytes;
                }
                // Checked against the arithmetic, not against the helper that
                // chose the buffer (see `PoolAudit::size_class_violations`).
                if (!within_amplification_bound(bytes, best->bytes)) ++audit_.size_class_violations;
                if (best->bytes > audit_.reuse_max_taken) {
                    audit_.reuse_max_taken = best->bytes;
                    audit_.reuse_max_taken_for_request = bytes;
                }
                update_high_water();
                return BufferRef(this, best);
            }
        }
        auto b = std::make_unique<Buffer>();
        b->bytes = bytes;
        b->persistent = persistent;
        if (!create_buffer(*b, error)) return {};
        Buffer* raw = b.release();
        buffers_.push_back(raw);
        if (persistent) ++audit_.persistent_allocations;
        else ++audit_.allocations;
        update_high_water();
        return BufferRef(this, raw);
    }

    void update_high_water() {
        size_t live = 0;
        size_t persistent = 0;
        for (const Buffer* b : buffers_) {
            if (!b->persistent) { if (b->refs) live += b->bytes; }
            else persistent += b->bytes;
        }
        frame_high_water_ = std::max(frame_high_water_, live);
        persistent_high_water_ = std::max(persistent_high_water_, persistent);
    }

    bool create_buffer(Buffer& b, std::string& error, bool staging = false, bool readback = false) {
        VkBufferCreateInfo create{};
        create.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
        create.size = VkDeviceSize(b.bytes);
        create.usage = staging ? (readback ? VK_BUFFER_USAGE_TRANSFER_DST_BIT : VK_BUFFER_USAGE_TRANSFER_SRC_BIT)
                               : (VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT |
                                  VK_BUFFER_USAGE_TRANSFER_DST_BIT);
        create.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        VkResult result = vkCreateBuffer(device_, &create, nullptr, &b.handle);
        if (result != VK_SUCCESS) { error = vk_error("vkCreateBuffer", result); return false; }
        VkMemoryRequirements requirements{};
        vkGetBufferMemoryRequirements(device_, b.handle, &requirements);
        uint32_t memory_index = UINT32_MAX;
        int best_score = -1;
        for (uint32_t i = 0; i < memory_properties_.memoryTypeCount; ++i) {
            const auto flags = memory_properties_.memoryTypes[i].propertyFlags;
            const auto required = staging ? VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT : VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT;
            if (!(requirements.memoryTypeBits & (1u << i)) || !(flags & required)) continue;
            // Compute planes stay on the device. Staging is chosen separately:
            // CPU readback needs cached host memory, not a CPU mapping of VRAM.
            int score = 0;
            if (staging) {
                if (readback && (flags & VK_MEMORY_PROPERTY_HOST_CACHED_BIT)) score += 8;
                if (flags & VK_MEMORY_PROPERTY_HOST_COHERENT_BIT) score += 4;
                if (!(flags & VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)) score += 2;
            } else if (!(flags & VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT)) {
                score += 1;
            }
            if (score > best_score) {
                memory_index = i;
                best_score = score;
            }
        }
        if (memory_index == UINT32_MAX) {
            error = staging ? "no host-visible Vulkan staging memory type" : "no device-local Vulkan compute memory type";
            destroy_buffer(&b);
            return false;
        }
        VkMemoryAllocateInfo allocate_info{};
        allocate_info.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
        allocate_info.allocationSize = requirements.size;
        allocate_info.memoryTypeIndex = memory_index;
        b.memory_type = memory_index;
        b.memory_flags = memory_properties_.memoryTypes[memory_index].propertyFlags;
        b.allocation_bytes = requirements.size;
        result = vkAllocateMemory(device_, &allocate_info, nullptr, &b.memory);
        if (result == VK_SUCCESS) result = vkBindBufferMemory(device_, b.handle, b.memory, 0);
        if (result == VK_SUCCESS && staging)
            result = vkMapMemory(device_, b.memory, 0, VK_WHOLE_SIZE, 0, &b.mapped);
        if (result != VK_SUCCESS) {
            error = vk_error("Vulkan buffer memory", result);
            destroy_buffer(&b);
            return false;
        }
        if (transfer_timings_) {
            std::fprintf(stderr,
                "{\"vulkan_allocation\":\"%s\",\"bytes\":%zu,\"allocation_bytes\":%llu,"
                "\"memory_type\":%u,\"memory_flags\":%u,\"heap\":%u}\n",
                staging ? (readback ? "read_staging" : "upload_staging") : "compute",
                b.bytes, static_cast<unsigned long long>(b.allocation_bytes), b.memory_type,
                uint32_t(b.memory_flags), memory_properties_.memoryTypes[memory_index].heapIndex);
        }
        return true;
    }

    void destroy_buffer(Buffer* b) {
        if (b->mapped) vkUnmapMemory(device_, b->memory);
        if (b->handle) vkDestroyBuffer(device_, b->handle, nullptr);
        if (b->memory) vkFreeMemory(device_, b->memory, nullptr);
        b->mapped = nullptr;
        b->handle = VK_NULL_HANDLE;
        b->memory = VK_NULL_HANDLE;
        b->allocation_bytes = 0;
        b->memory_type = UINT32_MAX;
        b->memory_flags = 0;
    }

    ComputePipeline* get_pipeline(const KernelSpec& spec, std::string& error) {
        auto found = pipelines_.find(spec.name);
        if (found != pipelines_.end()) return &found->second;
        const std::string path = shader_dir_ + "/" + spec.name + ".spv";
        std::ifstream in(file_path(path), std::ios::binary | std::ios::ate);
        if (!in) { error = "cannot open Vulkan shader " + path; return nullptr; }
        const std::streamsize size = in.tellg();
        if (size <= 0 || size % 4) { error = "invalid SPIR-V file " + path; return nullptr; }
        std::vector<uint32_t> code(size_t(size) / 4);
        in.seekg(0);
        if (!in.read(reinterpret_cast<char*>(code.data()), size)) {
            error = "cannot read Vulkan shader " + path;
            return nullptr;
        }
        VkShaderModuleCreateInfo shader_create{};
        shader_create.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
        shader_create.codeSize = size_t(size);
        shader_create.pCode = code.data();
        VkShaderModule shader = VK_NULL_HANDLE;
        VkResult result = vkCreateShaderModule(device_, &shader_create, nullptr, &shader);
        if (result != VK_SUCCESS) { error = vk_error("vkCreateShaderModule", result); return nullptr; }

        ComputePipeline p;
        std::vector<VkDescriptorSetLayoutBinding> bindings(spec.bindings);
        for (uint32_t i = 0; i < spec.bindings; ++i) {
            bindings[i].binding = i;
            bindings[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
            bindings[i].descriptorCount = 1;
            bindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
        }
        VkDescriptorSetLayoutCreateInfo desc_create{};
        desc_create.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
        desc_create.bindingCount = spec.bindings;
        desc_create.pBindings = bindings.data();
        result = vkCreateDescriptorSetLayout(device_, &desc_create, nullptr, &p.descriptors);
        if (result == VK_SUCCESS) {
            VkPipelineLayoutCreateInfo layout_create{};
            layout_create.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
            layout_create.setLayoutCount = 1;
            layout_create.pSetLayouts = &p.descriptors;
            result = vkCreatePipelineLayout(device_, &layout_create, nullptr, &p.layout);
        }
        if (result == VK_SUCCESS) {
            VkPipelineShaderStageCreateInfo stage{};
            stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
            stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
            stage.module = shader;
            stage.pName = "main";
            // constant_id 0: SPK_FUSED_FMA. Kernels that do not declare it
            // ignore the entry (Vulkan spec, VkSpecializationMapEntry).
            const VkBool32 fused = fused_fma_ != 0;
            const VkSpecializationMapEntry entry{0, 0, sizeof(VkBool32)};
            VkSpecializationInfo special{1, &entry, sizeof fused, &fused};
            stage.pSpecializationInfo = &special;
            VkComputePipelineCreateInfo pipeline_create{};
            pipeline_create.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
            pipeline_create.stage = stage;
            pipeline_create.layout = p.layout;
            result = vkCreateComputePipelines(device_, VK_NULL_HANDLE, 1, &pipeline_create,
                                              nullptr, &p.pipeline);
        }
        vkDestroyShaderModule(device_, shader, nullptr);
        if (result != VK_SUCCESS) {
            error = vk_error("Vulkan compute pipeline", result);
            if (p.pipeline) vkDestroyPipeline(device_, p.pipeline, nullptr);
            if (p.layout) vkDestroyPipelineLayout(device_, p.layout, nullptr);
            if (p.descriptors) vkDestroyDescriptorSetLayout(device_, p.descriptors, nullptr);
            return nullptr;
        }
        return &pipelines_.emplace(spec.name, p).first->second;
    }

    std::string shader_dir_;
    VkInstance instance_ = VK_NULL_HANDLE;
    VkPhysicalDevice physical_ = VK_NULL_HANDLE;
    VkPhysicalDeviceProperties properties_{};
    // maxStorageBufferRange, unless probe_cpu_storage_range measured more.
    VkDeviceSize storage_range_limit_ = 0;
    // -1 not yet probed, 1 fused fma, 0 unfused (accepted on a CPU device, or
    // on an INTEGRATED/DISCRETE GPU only with the measured Dekker/contract/
    // fma0 evidence; see check_math_mode).
    int fused_fma_ = -1;
    VkPhysicalDeviceMemoryProperties memory_properties_{};
    VkDevice device_ = VK_NULL_HANDLE;
    VkQueue queue_ = VK_NULL_HANDLE;
    uint32_t queue_family_ = 0;
    VkCommandPool command_pool_ = VK_NULL_HANDLE;
    std::unordered_map<std::string, ComputePipeline> pipelines_;
    mutable std::mutex buffers_mutex_;
    std::mutex dispatch_mutex_;
    Buffer upload_staging_;
    Buffer read_staging_;
    // Frame-scoped batching: one command buffer, one descriptor pool and a
    // ring of upload staging buffers per frame.
    VkCommandBuffer command_ = VK_NULL_HANDLE;
    bool recording_ = false;
    bool sync_dispatch_ = false;
    VkDescriptorPool descriptor_pool_ = VK_NULL_HANDLE;
    std::vector<VkDescriptorPool> descriptor_pools_;
    uint32_t descriptor_sets_used_ = 0;
    std::vector<Buffer> upload_staging_ring_;
    size_t upload_staging_next_ = 0;
    std::vector<Buffer*> pending_destroy_;
    uint32_t submits_ = 0;
    uint32_t waits_ = 0;
    bool transfer_timings_ = false;
    std::vector<Buffer*> buffers_;
    PoolAudit audit_;
    size_t frame_high_water_ = 0;
    // Kept by `update_high_water` (task S5): a frame-scoped persistent buffer is
    // memory the frame is using, and the pool's high-water cannot see it.
    size_t persistent_high_water_ = 0;
};

}  // namespace

Gpu* Gpu::create_vulkan(const std::string& shader_dir, std::string& error) {
    auto gpu = std::make_unique<VulkanGpu>(shader_dir);
    if (!gpu->initialize(error)) return nullptr;
    return gpu.release();
}

void Gpu::release_texture_static(void* pixels) { std::free(pixels); }

}  // namespace spk::gpu
#endif  // !__APPLE__
