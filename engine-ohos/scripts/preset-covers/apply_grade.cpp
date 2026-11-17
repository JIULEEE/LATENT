// Applies the app's exact grade kernel (grade_kernel.h) to a raw RGBA16 frame
// and writes a JPEG. Input file layout: u32 w, u32 h, u32 stride_px, then
// w*h*stride*4? -> actually stride*height*4 uint16 LE.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "grade_kernel.h"
#define STB_IMAGE_WRITE_IMPLEMENTATION
#include "stb_image_write.h"

static std::vector<double> csv(const char* s) {
    std::vector<double> out;
    const char* p = s;
    while (*p) {
        char* end = nullptr;
        double v = std::strtod(p, &end);
        if (end == p) break;
        out.push_back(v);
        p = end;
        while (*p == ',' || *p == ' ') ++p;
    }
    return out;
}

int main(int argc, char** argv) {
    if (argc < 7) {
        std::fprintf(stderr, "usage: %s in.raw out.jpg gradeCSV lggCSV curvesCSV hslCSV\n", argv[0]);
        return 2;
    }
    std::FILE* f = std::fopen(argv[1], "rb");
    if (!f) { std::perror("open"); return 1; }
    uint32_t w = 0, h = 0, stride = 0;
    if (std::fread(&w, 4, 1, f) != 1 || std::fread(&h, 4, 1, f) != 1 ||
        std::fread(&stride, 4, 1, f) != 1) return 1;
    std::vector<uint16_t> src(size_t(stride) * h * 4);
    if (std::fread(src.data(), 2, src.size(), f) != src.size()) return 1;
    std::fclose(f);
    latent_grade::Grade g;
    std::vector<double> gr = csv(argv[3]);
    std::vector<double> lg = csv(argv[4]);
    std::vector<double> cu = csv(argv[5]);
    std::vector<double> hs = csv(argv[6]);
    if (gr.size() >= 6) {
        g.temperature = gr[0]; g.tint = gr[1]; g.contrast = gr[2];
        g.brightness = gr[3]; g.saturation = gr[4]; g.vibrance = gr[5];
    }
    for (int i = 0; i < 3 && i < int(lg.size()); ++i) g.lift[i] = lg[i];
    for (int i = 0; i < 3 && 3 + i < int(lg.size()); ++i) g.gamma[i] = lg[3 + i];
    for (int i = 0; i < 3 && 6 + i < int(lg.size()); ++i) g.gain[i] = lg[6 + i];
    for (int ch = 0; ch < 4; ++ch)
        for (int i = 0; i < 5 && ch * 5 + i < int(cu.size()); ++i)
            g.curve[ch][i] = cu[ch * 5 + i];
    for (int b = 0; b < 8; ++b)
        for (int k = 0; k < 3 && b * 3 + k < int(hs.size()); ++k)
            g.hsl[b][k] = hs[b * 3 + k];
    latent_grade::normalise(&g);
    std::vector<unsigned char> rgba8(size_t(w) * h * 4);
    latent_grade::rgba16_to_rgba8(src.data(), stride, w, h, g, rgba8.data());
    if (!stbi_write_jpg(argv[2], int(w), int(h), 4, rgba8.data(), 88)) {
        std::fprintf(stderr, "jpeg write failed\n");
        return 1;
    }
    std::printf("%u %u stride=%u grade=%d\n", w, h, stride, int(g.enabled));
    return 0;
}
