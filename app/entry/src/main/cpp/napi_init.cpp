// NAPI module registry for LATENT (`liblatent.so`).
// Domain implementations live in napi_engine.cpp, napi_input.cpp,
// napi_session.cpp, napi_export.cpp, and shared state in napi_state.cpp.
//
// All entry points return strings (JSON) instead of throwing across the NAPI
// boundary (except `encodeJpeg444` and `takeFrame` which return ArrayBuffers).
// Every call is synchronous and is made from a taskpool worker, so a long live
// render never blocks the UI thread.
#include <napi/native_api.h>

#include "napi_state.h"

namespace {

using namespace latent_napi;

napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"engineInit", nullptr, EngineInit, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"engineStatus", nullptr, EngineStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openSession", nullptr, OpenSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        // M6 / FR-20：16bit TIFF 输入（自写解码 + 不经 8bit 中间态）
        {"probeImage", nullptr, ProbeImage, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prepare", nullptr, PrepareImage, nullptr, nullptr, nullptr, napi_default, nullptr},
        // FR-20b / M7：RAW 输入（LibRaw 0.22.2，独立 libraw.so）
        {"probeRaw", nullptr, ProbeRaw, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prepareRaw", nullptr, PrepareRaw, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"openSessionLinear", nullptr, OpenSessionLinear, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"inspectPrepared", nullptr, InspectPrepared, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"releasePrepared", nullptr, ReleasePrepared, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"setParams", nullptr, SetParams, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"render", nullptr, RenderSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        // FR-104/105：调色快路径（16bit 帧重跑调色，不进引擎）
        {"regrade", nullptr, Regrade, nullptr, nullptr, nullptr, napi_default, nullptr},
        // mock 预览用：8bit 就地调色（展开 <<8，中性逐字节不变）
        {"gradeRgba8", nullptr, GradeRgba8, nullptr, nullptr, nullptr, napi_default, nullptr},
        // v0.54.0 / B1 + B2：渲染期真进度与取消（都不拿 g_mu）
        {"renderProgress", nullptr, RenderProgress, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelRender", nullptr, CancelRender, nullptr, nullptr, nullptr, napi_default, nullptr},
        // v0.54.1 / B3：live 帧零拷贝回传（配合 render 的第 9 个参数 inMemory）
        {"takeFrame", nullptr, TakeFrame, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"closeSession", nullptr, CloseSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        // v0.49.2 / P-C：离场显式归还空闲显存池（保留池策略的配套）
        {"trimPool", nullptr, TrimPool, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"solve", nullptr, SolveSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sceneLatitude", nullptr, SceneLatitude, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"renderDI", nullptr, RenderDI, nullptr, nullptr, nullptr, napi_default, nullptr},
        // G7：线性 DNG（16bit、未压缩、LinearRaw）
        {"exportDng", nullptr, ExportDng, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"encodeJpeg444", nullptr, EncodeJpeg444, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"exportCube", nullptr, ExportCube, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"memoryReport", nullptr, MemoryReport, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"engineCapabilities", nullptr, EngineCapabilities, nullptr, nullptr, nullptr, napi_default,
         nullptr},
        {"exportLog", nullptr, ExportLog, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof desc / sizeof desc[0], desc);
    return exports;
}

}  // namespace

static napi_module latentModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "latent",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterLatentModule(void) {
    napi_module_register(&latentModule);
}
