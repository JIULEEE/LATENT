// Minimal-compute cross-check for the P0.5 report.
//
// When the engine refuses to start (`spk_engine_create` returns NULL, e.g. on the
// emulator's GPU-passthrough Vulkan), this answers whether ANY compute shader can
// run correctly in that environment: one tiny shader that replicates the engine's
// math probe input-for-input (spike/shaders/fma_probe.comp) plus a plain a*b
// product, through a hand-rolled Vulkan create/dispatch/read-back.

#include "min_compute.h"

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "volk.h"
#include "embedded_fma_probe.h"

namespace {

constexpr uint32_t kN = 64;

struct BufH {
    VkBuffer buf = VK_NULL_HANDLE;
    VkDeviceMemory mem = VK_NULL_HANDLE;
    float* host = nullptr;
};

uint32_t find_mem_type(const VkPhysicalDeviceMemoryProperties& mp, uint32_t type_bits,
                       VkMemoryPropertyFlags props) {
    for (uint32_t i = 0; i < mp.memoryTypeCount; ++i) {
        if ((type_bits & (1u << i)) && (mp.memoryTypes[i].propertyFlags & props) == props) {
            return i;
        }
    }
    return UINT32_MAX;
}

}  // namespace

std::string run_min_compute() {
    std::string out;
    out += "\n=== [1b] minimal compute cross-check (embedded fma probe shader) ===\n";

    VkApplicationInfo api{VK_STRUCTURE_TYPE_APPLICATION_INFO};
    api.apiVersion = VK_API_VERSION_1_0;
    VkInstanceCreateInfo ici{VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO};
    ici.pApplicationInfo = &api;
    VkInstance inst = VK_NULL_HANDLE;
    VkResult r = vkCreateInstance(&ici, nullptr, &inst);
    if (r != VK_SUCCESS || !inst) {
        out += "min_compute: vkCreateInstance failed: VkResult " + std::to_string(int(r)) + "\n";
        return out;
    }
    volkLoadInstance(inst);
    uint32_t pd_count = 0;
    vkEnumeratePhysicalDevices(inst, &pd_count, nullptr);
    if (pd_count == 0) { out += "min_compute: no physical devices\n"; return out; }
    std::vector<VkPhysicalDevice> pds(pd_count);
    vkEnumeratePhysicalDevices(inst, &pd_count, pds.data());
    VkPhysicalDevice pd = pds[0];

    uint32_t fam = UINT32_MAX;
    uint32_t fam_count = 0;
    vkGetPhysicalDeviceQueueFamilyProperties(pd, &fam_count, nullptr);
    std::vector<VkQueueFamilyProperties> fams(fam_count);
    vkGetPhysicalDeviceQueueFamilyProperties(pd, &fam_count, fams.data());
    for (uint32_t i = 0; i < fam_count; ++i) {
        if (fams[i].queueFlags & VK_QUEUE_COMPUTE_BIT) { fam = i; break; }
    }
    if (fam == UINT32_MAX) { out += "min_compute: no compute queue family\n"; return out; }

    VkPhysicalDeviceMemoryProperties mp{};
    vkGetPhysicalDeviceMemoryProperties(pd, &mp);

    float prio = 1.0f;
    VkDeviceQueueCreateInfo qc{VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO};
    qc.queueFamilyIndex = fam;
    qc.queueCount = 1;
    qc.pQueuePriorities = &prio;
    VkDeviceCreateInfo dci{VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO};
    dci.queueCreateInfoCount = 1;
    dci.pQueueCreateInfos = &qc;
    VkDevice dev = VK_NULL_HANDLE;
    r = vkCreateDevice(pd, &dci, nullptr, &dev);
    if (r != VK_SUCCESS) {
        out += "min_compute: vkCreateDevice failed: VkResult " + std::to_string(int(r)) + "\n";
        return out;
    }

    // Make the inputs identical to the engine's math probe
    // (src/gpu/vulkan_gpu.cpp, check_math_mode).
    float a[kN], b[kN];
    for (uint32_t i = 0; i < kN; ++i) {
        a[i] = 0.1f + 0.37f * float(i);
        b[i] = a[i] * 0.5f + 1.0f;
    }

    std::vector<BufH> bufs(4);
    auto make_buf = [&](uint32_t idx, const void* src, VkDeviceSize size) -> bool {
        VkBufferCreateInfo bi{VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO};
        bi.size = size;
        bi.usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT;
        bi.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
        BufH& h = bufs[idx];
        if (vkCreateBuffer(dev, &bi, nullptr, &h.buf) != VK_SUCCESS) { return false; }
        VkMemoryRequirements req{};
        vkGetBufferMemoryRequirements(dev, h.buf, &req);
        VkMemoryAllocateInfo ai{VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO};
        ai.allocationSize = req.size;
        ai.memoryTypeIndex =
            find_mem_type(mp, req.memoryTypeBits,
                          VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        if (ai.memoryTypeIndex == UINT32_MAX) { return false; }
        if (vkAllocateMemory(dev, &ai, nullptr, &h.mem) != VK_SUCCESS) { return false; }
        if (vkBindBufferMemory(dev, h.buf, h.mem, 0) != VK_SUCCESS) { return false; }
        void* data = nullptr;
        if (vkMapMemory(dev, h.mem, 0, size, 0, &data) != VK_SUCCESS) { return false; }
        h.host = static_cast<float*>(data);
        std::memset(data, 0xAB, size);
        if (src) { std::memcpy(data, src, size); }
        return true;
    };

    const VkDeviceSize n4 = VkDeviceSize(kN) * 4;
    bool ok = true;
    ok &= make_buf(0, a, n4);
    ok &= make_buf(1, b, n4);
    float zeros[kN] = {0};
    ok &= make_buf(2, zeros, n4);
    ok &= make_buf(3, zeros, n4);
    if (!ok) {
        out += "min_compute: buffer setup failed\n";
        vkDestroyDevice(dev, nullptr);
        vkDestroyInstance(inst, nullptr);
        return out;
    }

    VkShaderModuleCreateInfo smci{VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO};
    smci.codeSize = size_t(k_fma_probe_words) * 4;
    smci.pCode = k_fma_probe_spv;
    VkShaderModule smod = VK_NULL_HANDLE;
    r = vkCreateShaderModule(dev, &smci, nullptr, &smod);
    if (r != VK_SUCCESS) {
        out += "min_compute: vkCreateShaderModule failed: VkResult " + std::to_string(int(r)) + "\n";
        vkDestroyDevice(dev, nullptr);
        vkDestroyInstance(inst, nullptr);
        return out;
    }

    VkDescriptorSetLayoutBinding lbs[4]{};
    for (uint32_t i = 0; i < 4; ++i) {
        lbs[i].binding = i;
        lbs[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        lbs[i].descriptorCount = 1;
        lbs[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    }
    VkDescriptorSetLayoutCreateInfo dlci{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO};
    dlci.bindingCount = 4;
    dlci.pBindings = lbs;
    VkDescriptorSetLayout dlayout = VK_NULL_HANDLE;
    r = vkCreateDescriptorSetLayout(dev, &dlci, nullptr, &dlayout);

    VkPipelineLayoutCreateInfo plci{VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO};
    plci.setLayoutCount = 1;
    plci.pSetLayouts = &dlayout;
    VkPipelineLayout playout = VK_NULL_HANDLE;
    r = vkCreatePipelineLayout(dev, &plci, nullptr, &playout);

    VkPipelineShaderStageCreateInfo stage{VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO};
    stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
    stage.module = smod;
    stage.pName = "main";
    VkComputePipelineCreateInfo pcpi{VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO};
    pcpi.stage = stage;
    pcpi.layout = playout;
    VkPipeline pipe = VK_NULL_HANDLE;
    r = vkCreateComputePipelines(dev, VK_NULL_HANDLE, 1, &pcpi, nullptr, &pipe);
    if (r != VK_SUCCESS) {
        out += "min_compute: vkCreateComputePipelines failed: VkResult " + std::to_string(int(r)) + "\n";
        vkDestroyDevice(dev, nullptr);
        vkDestroyInstance(inst, nullptr);
        return out;
    }

    VkDescriptorPoolSize psz{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 4};
    VkDescriptorPoolCreateInfo dpci{VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO};
    dpci.poolSizeCount = 1;
    dpci.pPoolSizes = &psz;
    dpci.maxSets = 1;
    VkDescriptorPool dpool = VK_NULL_HANDLE;
    r = vkCreateDescriptorPool(dev, &dpci, nullptr, &dpool);
    VkDescriptorSetAllocateInfo dsai{VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO};
    dsai.descriptorPool = dpool;
    dsai.descriptorSetCount = 1;
    dsai.pSetLayouts = &dlayout;
    VkDescriptorSet dset = VK_NULL_HANDLE;
    r = vkAllocateDescriptorSets(dev, &dsai, &dset);

    VkDescriptorBufferInfo dbi[4]{};
    for (uint32_t i = 0; i < 4; ++i) {
        dbi[i].buffer = bufs[i].buf;
        dbi[i].range = n4;
    }
    VkWriteDescriptorSet wds[4]{};
    for (uint32_t i = 0; i < 4; ++i) {
        wds[i].sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
        wds[i].dstSet = dset;
        wds[i].dstBinding = i;
        wds[i].descriptorCount = 1;
        wds[i].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        wds[i].pBufferInfo = &dbi[i];
    }
    vkUpdateDescriptorSets(dev, 4, wds, 0, nullptr);

    VkCommandPoolCreateInfo cpi{VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
    cpi.queueFamilyIndex = fam;
    cpi.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    VkCommandPool cpool = VK_NULL_HANDLE;
    r = vkCreateCommandPool(dev, &cpi, nullptr, &cpool);
    VkCommandBufferAllocateInfo cbai{VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO};
    cbai.commandPool = cpool;
    cbai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    cbai.commandBufferCount = 1;
    VkCommandBuffer cmd = VK_NULL_HANDLE;
    r = vkAllocateCommandBuffers(dev, &cbai, &cmd);

    VkQueue queue = VK_NULL_HANDLE;
    vkGetDeviceQueue(dev, fam, 0, &queue);

    VkCommandBufferBeginInfo cbeg{VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    cbeg.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    r = vkBeginCommandBuffer(cmd, &cbeg);
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, pipe);
    vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, playout, 0, 1, &dset, 0, nullptr);
    vkCmdDispatch(cmd, 1, 1, 1);
    VkMemoryBarrier mb{VK_STRUCTURE_TYPE_MEMORY_BARRIER};
    mb.srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT;
    mb.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0,
                         1, &mb, 0, nullptr, 0, nullptr);
    vkEndCommandBuffer(cmd);
    VkSubmitInfo sinfo{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    sinfo.commandBufferCount = 1;
    sinfo.pCommandBuffers = &cmd;
    r = vkQueueSubmit(queue, 1, &sinfo, VK_NULL_HANDLE);
    out += "min_compute: vkQueueSubmit: VkResult " + std::to_string(int(r)) + "\n";
    r = vkQueueWaitIdle(queue);
    out += "min_compute: vkQueueWaitIdle: VkResult " + std::to_string(int(r)) + "\n";

    // Expected outputs, computed the same way the engine's host code does.
    int prod_bad = 0, exact = 0, zero = 0, other = 0;
    uint32_t first_bad = UINT32_MAX;
    float got_prod0 = 0.0f, want_prod0 = 0.0f, got_res0 = 0.0f, want_res0 = 0.0f;
    for (uint32_t i = 0; i < kN; ++i) {
        const float av = a[i], bv = b[i];
        const float rounded = av * bv;
        const float want_res = float(double(av) * double(bv) - double(rounded));
        const float g_prod = bufs[2].host[i];
        const float g_res = bufs[3].host[i];
        if (g_prod != rounded) ++prod_bad;
        if (g_res == want_res) ++exact;
        else if (g_res == 0.f) ++zero;
        else ++other;
        if (i == 0) { got_prod0 = g_prod; want_prod0 = rounded; got_res0 = g_res; want_res0 = want_res; }
        if (first_bad == UINT32_MAX && (g_prod != rounded || g_res != want_res)) first_bad = i;
    }
    char f0[96];
    std::snprintf(f0, sizeof f0, "prod[0] got=%.9g want=%.9g res[0] got=%.9g want=%.9g",
                  double(got_prod0), double(want_prod0), double(got_res0), double(want_res0));
    out += "min_compute: " + std::string(f0) + "\n";
    out += "min_compute: product bitwise-mismatch lanes: " + std::to_string(prod_bad) + "/64\n";
    out += "min_compute: residual exact=" + std::to_string(exact) +
           " zero=" + std::to_string(zero) + " other=" + std::to_string(other) +
           " first_bad_lane=" +
           (first_bad == UINT32_MAX ? std::string("none") : std::to_string(first_bad)) + "\n";
    // raw bytes of a few lanes, in case the passthrough returned garbage
    char hex[128];
    std::snprintf(hex, sizeof hex, "res[0..3] hex: %08x %08x %08x %08x",
                  *(reinterpret_cast<const uint32_t*>(&bufs[3].host[0])),
                  *(reinterpret_cast<const uint32_t*>(&bufs[3].host[1])),
                  *(reinterpret_cast<const uint32_t*>(&bufs[3].host[2])),
                  *(reinterpret_cast<const uint32_t*>(&bufs[3].host[3])));
    out += "min_compute: " + std::string(hex) + "\n";

    vkDestroyCommandPool(dev, cpool, nullptr);
    vkDestroyDescriptorPool(dev, dpool, nullptr);
    vkDestroyPipeline(dev, pipe, nullptr);
    vkDestroyPipelineLayout(dev, playout, nullptr);
    vkDestroyDescriptorSetLayout(dev, dlayout, nullptr);
    vkDestroyShaderModule(dev, smod, nullptr);
    for (const BufH& h : bufs) {
        vkDestroyBuffer(dev, h.buf, nullptr);
        vkFreeMemory(dev, h.mem, nullptr);
    }
    vkDestroyDevice(dev, nullptr);
    vkDestroyInstance(inst, nullptr);
    return out;
}
