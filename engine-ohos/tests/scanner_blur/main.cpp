// scanner_blur：`scanner_lens_blur` 的分辨率缩放（engine src/pipeline/scanner_blur.hpp）。
// 断言：1600 长边下 sigma == 原值（画布观感不变）；任意长边下 sigma/长边 恒等；
// 0 值 / 未给帧（long_edge=0）退回旧语义；并读 pipeline.cpp 源码确认节点确实走这个函数。
#include "scanner_blur.hpp"
#include <cmath>
#include <cstdio>
#include <fstream>
#include <sstream>
#include <string>

static int g_pass = 0, g_fail = 0;
static void check(bool ok, const char* what) {
    if (ok) { ++g_pass; std::printf("  ok   %s\n", what); }
    else    { ++g_fail; std::printf("  FAIL %s\n", what); }
}
static bool near(double a, double b) { return std::fabs(a - b) < 1e-12; }

int main(int argc, char** argv) {
    using spk::scanner_blur_sigma_px;
    std::printf("value  edge  old_px  old_frac   new_px  new_frac\n");
    const double values[] = {0.4, 2.0, 8.0};
    const unsigned edges[] = {800, 1600, 3400, 4640, 6000};
    for (double v : values)
        for (unsigned e : edges) {
            const double n = scanner_blur_sigma_px(v, e);
            std::printf("%5.1f %5u  %6.3f  %.5f%%  %7.3f  %.5f%%\n", v, e, v, 100.0 * v / e, n, 100.0 * n / e);
        }
    check(near(scanner_blur_sigma_px(2.0, 1600), 2.0), "1600 长边：sigma 与旧版相同（画布不变）");
    check(near(scanner_blur_sigma_px(8.0, 1600), 8.0), "1600 长边：8 px 上限不变");
    check(near(scanner_blur_sigma_px(2.0, 3400), 4.25), "3400 长边：2 px -> 4.25 px（x2.125）");
    check(near(scanner_blur_sigma_px(2.0, 800), 1.0), "800 长边（配方/市场预览）：2 px -> 1 px");
    bool frac = true;
    for (double v : values)
        for (unsigned e : edges)
            frac = frac && near(scanner_blur_sigma_px(v, e) / e, v / 1600.0);
    check(frac, "任意长边：sigma/长边 == value/1600（所见即所得）");
    check(scanner_blur_sigma_px(0.0, 3400) == 0.0, "0 -> 0（节点关）");
    check(scanner_blur_sigma_px(-1.0, 3400) == 0.0, "负值 -> 0");
    check(near(scanner_blur_sigma_px(2.0, 0), 2.0), "未给帧（long_edge=0）退回原值");

    if (argc > 1) {
        std::ifstream in(argv[1], std::ios::binary);
        std::stringstream ss; ss << in.rdbuf();
        const std::string src = ss.str();
        check(src.find("#include \"scanner_blur.hpp\"") != std::string::npos, "pipeline.cpp include scanner_blur.hpp");
        check(src.find("return scanner_blur_sigma_px(params_.scanner.lens_blur, source_long_edge_);") != std::string::npos,
              "Pipeline::scanner_blur_sigma 走 scanner_blur_sigma_px");
        check(src.find("const double sigma_px = scanner_blur_sigma();") != std::string::npos,
              "node_scanner_blur 读 scanner_blur_sigma()");
        check(src.find("fill3(sigma, scanner_blur_sigma());") != std::string::npos,
              "print_scan_finish_demand 读同一个 sigma（halo 与节点一致）");
    }
    std::printf("%d passed, %d failed\n", g_pass, g_fail);
    return g_fail == 0 ? 0 : 1;
}
