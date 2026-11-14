// 做什么：G7「线性 DNG」写盘器的宿主单测（不需要设备、不需要 OHOS NDK）。
//   ① 用一组确定性的 rgba16 合成帧分别写：真线性 DNG、码值容器 DNG、同帧 16bit TIFF；
//   ② 校验流式写的边界（条带数、最后一根短条带、非紧密 stride）；
//   ③ 断言失败路径返回**明确错误文本**（空缓冲 / 0 尺寸 / stride 小于宽 / 打不开文件）。
// 真正的 tag 与逐像素校验在 check_dng.py 里（独立解析器，不复用 C++ 写盘代码）。
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "dng_writer.h"
#include "di_writer.h"

namespace {

int g_fail = 0;

void check(bool ok, const std::string& what, const std::string& detail = "") {
    std::printf("%s CXX %s%s%s\n", ok ? "PASS" : "FAIL", what.c_str(),
                detail.empty() ? "" : " -> ", detail.c_str());
    if (!ok) ++g_fail;
}

bool expect_fail(std::string* err, const std::string& what) {
    check(err != nullptr && !err->empty(), what, err != nullptr ? *err : "<no error>");
    return err != nullptr && !err->empty();
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 2) {
        std::printf("usage: dng_writer_test <out-dir>\n");
        return 2;
    }
    const std::string dir = argv[1];
    const bool large = argc > 2 && std::string(argv[2]) == "--large";

    // 非 2 的幂、非 64 倍数，且 stride > width：同时压「短条带」与「行尾 padding」。
    const uint32_t w = large ? 6000u : 37u;
    const uint32_t h = large ? 4000u : 133u;  // 小图：4 根条带 + 1 根短条带
    const uint32_t stride = large ? 6000u : 41u;
    std::vector<uint16_t> frame(size_t(stride) * h * 4u, 0u);
    for (uint32_t y = 0; y < h; ++y) {
        for (uint32_t x = 0; x < stride; ++x) {
            uint16_t* px = &frame[(size_t(y) * stride + x) * 4u];
            if (x >= w) {
                px[0] = px[1] = px[2] = 60000;  // padding：写盘器必须忽略
                px[3] = 65535;
                continue;
            }
            const uint32_t n = y * w + x;
            px[0] = uint16_t((n * 977u) & 0xFFFFu);
            px[1] = uint16_t((n * 1223u + 17u) & 0xFFFFu);
            px[2] = uint16_t((n * 2039u + 401u) & 0xFFFFu);
            px[3] = 65535;
        }
    }

    latent_di::Meta meta;
    meta.make = "HUAWEI";
    meta.model = "HUAWEI Pura 80 Pro+";
    meta.software = "LATENT dng_writer_test";
    meta.description = "胶片: 测试片 × 相纸: 测试纸 · 画幅: 35mm";
    meta.date_time = "2026:11:09 17:00:00";

    latent_dng::Options lin;
    lin.decode_cineon = true;
    lin.rows_per_strip = 64;
    uint64_t bytes = 0;
    double mean_code[3] = {0.0, 0.0, 0.0};
    std::string error;
    std::string log_line;
    const bool ok = latent_dng::write_dng16(frame.data(), w, h, int32_t(stride),
                                            dir + (large ? "/large24mp.dng" : "/linear.dng"),
                                            &bytes, mean_code, &meta, lin, &error, &log_line);
    check(ok, "write linear DNG", error);
    if (ok) {
        std::printf("FILE linear.dng %llu\n", static_cast<unsigned long long>(bytes));
        std::printf("LOG %s\n", log_line.c_str());
    }

    latent_dng::Options code;
    code.decode_cineon = false;
    code.rows_per_strip = 64;
    std::string code_log;
    const bool ok_code = latent_dng::write_dng16(frame.data(), w, h, int32_t(stride),
                                                 dir + "/code.dng", &bytes, mean_code, &meta, code,
                                                 &error, &code_log);
    check(ok_code, "write code-domain DNG (container mode)", error);

    // 同帧 16bit TIFF（线性 DI 语义），给 Python 做逐像素对照。
    uint64_t tiff_bytes = 0;
    double tiff_mean[3] = {0.0, 0.0, 0.0};
    const bool ok_tiff = latent_di::write_tiff16(frame.data(), w, h, stride, dir + "/ref.tiff",
                                                 &tiff_bytes, tiff_mean, &meta,
                                                 latent_di::Tagging::kLinearDi);
    check(ok_tiff, "write reference 16bit TIFF");
    if (ok_tiff) {
        std::printf("FILE ref.tiff %llu\n", static_cast<unsigned long long>(tiff_bytes));
    }

    // 失败路径：每一条都必须有可读错误，不能静默 false。
    latent_dng::Options def;
    std::string e1;
    check(!latent_dng::write_dng16(nullptr, w, h, int32_t(stride), dir + "/x.dng", &bytes,
                                   mean_code, nullptr, def, &e1, nullptr),
          "null buffer rejected");
    expect_fail(&e1, "null buffer error text");
    std::string e2;
    check(!latent_dng::write_dng16(frame.data(), 0, h, int32_t(stride), dir + "/x.dng", &bytes,
                                   mean_code, nullptr, def, &e2, nullptr),
          "zero width rejected");
    expect_fail(&e2, "zero width error text");
    std::string e3;
    check(!latent_dng::write_dng16(frame.data(), w, h, int32_t(w - 1), dir + "/x.dng", &bytes,
                                   mean_code, nullptr, def, &e3, nullptr),
          "stride smaller than width rejected");
    expect_fail(&e3, "bad stride error text");
    std::string e4;
    check(!latent_dng::write_dng16(frame.data(), w, h, int32_t(stride),
                                   dir + "/no-such-dir/x.dng", &bytes, mean_code, nullptr, def,
                                   &e4, nullptr),
          "unwritable path rejected");
    expect_fail(&e4, "unwritable path error text");

    std::printf("RESULT %s\n", g_fail == 0 ? "PASS" : "FAIL");
    return g_fail == 0 ? 0 : 1;
}
