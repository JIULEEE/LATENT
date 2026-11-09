"""R9 压测的共用环境：定位引擎根、加载宿主构建、生成夹具、量像素。

为什么有这一层：四个压测脚本（尺寸/参数/泄漏/取消）必须用**同一个**二进制、
同一组资源、同一张夹具，否则「第 5 次与第 30 次」这类纵向比较会被环境差异污染。
这里只做三件事——解析 `SPK_ENGINE_ROOT`、把 `upstream/engine/tests/spk_ctypes.py`
的 ctypes 绑定指到宿主 DLL、给出确定性夹具与摘要函数——不含任何断言。

`SPK_ENGINE_ROOT` 可以是仓库根（其下有 `engine-ohos/`），也可以直接是
`engine-ohos/`；缺省按本文件位置推回 `engine-ohos/`。库与资源仍可被
`SPK_ENGINE_LIBRARY` / `SPK_ENGINE_RESOURCES` 单独覆盖。

宿主构建目录的优先级与 `scripts/env.sh` 一致：先 `build/host-gpu`（CMake/Ninja
的 host 构建），再 `upstream/engine/build`（build.sh 的旧布局）。
"""
from __future__ import annotations

import ctypes
import hashlib
import os
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
DEFAULT_ENGINE_ROOT = HERE.parents[1]          # <repo>/engine-ohos

LIB_NAMES = ("spektrafilm_engine.dll", "libspektrafilm_engine.so",
             "libspektrafilm_engine.dylib")
LIB_DIRS = ("build/host-gpu/upstream/engine", "upstream/engine/build", "build/host-tests")
RESOURCE_DIRS = ("build/host-gpu/upstream/engine/resources", "upstream/engine/resources")


class HarnessError(RuntimeError):
    """环境不成立（缺库/缺资源）——这是 FAIL，不是 SKIP。"""


def engine_root() -> Path:
    raw = os.environ.get("SPK_ENGINE_ROOT")
    if not raw:
        return DEFAULT_ENGINE_ROOT
    p = Path(raw).expanduser().resolve()
    # 传仓库根也行：认得它下面的 engine-ohos/。
    if (p / "engine-ohos" / "upstream" / "engine").is_dir():
        return p / "engine-ohos"
    return p


def find_library(root: Path) -> Path:
    explicit = os.environ.get("SPK_ENGINE_LIBRARY")
    if explicit:
        p = Path(explicit).expanduser().resolve()
        if not p.is_file():
            raise HarnessError(f"SPK_ENGINE_LIBRARY 指向的文件不存在: {p}")
        return p
    for rel in LIB_DIRS:
        d = root / rel
        for name in LIB_NAMES:
            if (d / name).is_file():
                return (d / name).resolve()
    raise HarnessError(
        "找不到宿主引擎库；先构建 host 目标（build/host-gpu），"
        "或用 SPK_ENGINE_LIBRARY 指定 spektrafilm_engine 的路径")


def find_resources(root: Path, library: Path) -> Path:
    explicit = os.environ.get("SPK_ENGINE_RESOURCES")
    if explicit:
        p = Path(explicit).expanduser().resolve()
        if not p.is_dir():
            raise HarnessError(f"SPK_ENGINE_RESOURCES 不是目录: {p}")
        return p
    # 构建产物旁边的那份优先：它和这个 DLL 一起编出来的。
    for beside in (library.parent / "resources", library.parent.parent / "resources"):
        if beside.is_dir():
            return beside.resolve()
    for rel in RESOURCE_DIRS:
        d = root / rel
        if d.is_dir():
            return d.resolve()
    raise HarnessError("找不到引擎资源目录（resources/）")


def prepare() -> dict:
    """把 ctypes 绑到宿主构建上，返回 {root, library, resources, spk}。

    Windows 上 DLL 的依赖（libstdc++/libwinpthread）放在同一个目录，而
    `ctypes.CDLL` 不会把该目录加进依赖搜索路径，所以两者都要做：
    `os.add_dll_directory`（3.8+）和 PATH 前置。少一个就是 exit 127 或
    「找不到 libstdc++-6.dll」。
    """
    root = engine_root()
    library = find_library(root)
    resources = find_resources(root, library)

    lib_dir = str(library.parent)
    if os.name == "nt" and hasattr(os, "add_dll_directory"):
        os.add_dll_directory(lib_dir)
    os.environ["PATH"] = lib_dir + os.pathsep + os.environ.get("PATH", "")

    # spk_ctypes 用这两个环境变量解析默认库/资源；显式传参前先钉住，
    # 免得它回头去找 upstream/engine/build 里那份旧 DLL。
    os.environ["SPEKTRAFILM_ENGINE_LIBRARY"] = str(library)
    os.environ["SPEKTRAFILM_ENGINE_RESOURCES"] = str(resources)

    tests_dir = str(root / "upstream" / "engine" / "tests")
    if tests_dir not in sys.path:
        sys.path.insert(0, tests_dir)
    import spk_ctypes  # noqa: E402  (必须在环境变量之后导入)

    return {"root": root, "library": library, "resources": resources, "spk": spk_ctypes}


def open_engine(env: dict):
    """建引擎。返回 (engine, skip_reason)。

    `skip_reason` 非空只代表这台机器**没有可用的 Vulkan**（引擎在数学探针处
    拒绝创建），按任务要求标 `SKIP: no-vulkan` 而不是 FAIL——真机/无 GPU 的
    宿主都要能跑完汇总。缺库、缺资源则抛 HarnessError（FAIL）。
    """
    spk = env["spk"]
    try:
        engine = spk.Engine(library=env["library"], resources=env["resources"])
    except spk.EngineError as exc:
        return None, f"no-vulkan ({exc})"
    return engine, None


def fixture(height: int, width: int) -> np.ndarray:
    """确定性夹具：归一化渐变 + 高频细节。

    不随尺寸改变函数形式，所以 64x64 和 6000x4000 是「同一张图的不同采样」
    而不是两张无关的图；细节项保证没有 kernel 看到一张平滑平面而走捷径。
    RGB float32，取值范围 [0,1]。
    """
    v = (np.arange(height, dtype=np.float32) / max(height - 1, 1))[:, None]
    u = (np.arange(width, dtype=np.float32) / max(width - 1, 1))[None, :]
    detail = 0.035 * np.sin(u * 97.0) * np.cos(v * 61.0)
    img = np.empty((height, width, 3), dtype=np.float32)
    img[..., 0] = np.clip(0.02 + 0.75 * u + 0.12 * v + detail, 0.0, 1.0)
    img[..., 1] = np.clip(0.03 + 0.55 * v + 0.20 * u - detail, 0.0, 1.0)
    img[..., 2] = np.clip(0.04 + 0.65 * (1.0 - u) * (1.0 - v) + detail, 0.0, 1.0)
    return img


def digest(rgba: np.ndarray) -> str:
    """sha1 over tightly packed RGBA16, row-major —— 与 windows_lifecycle 的
    sha256(pixels.tobytes()) 同一个对象，只是换了个摘要。"""
    return hashlib.sha1(np.ascontiguousarray(rgba).tobytes(order="C")).hexdigest()


def mean8(rgba: np.ndarray) -> float:
    """0..255 尺度的均值（RGBA16 的 /257），用于「非全黑/全白」的判据。"""
    if rgba.size == 0:
        return 0.0
    return float(rgba[..., :3].mean()) / 257.0


def mb(n: float) -> float:
    return float(n) / (1 << 20)


def render_result(session, spk, tier: str = "full"):
    """渲染一次，返回 (status, info, error)。

    不走 `Session.render`，因为那条路把失败折成 `EngineError` 文本、丢掉了
    数值状态；压测要求把 `status=-5` 这类负数原样打出来（Vulkan 后端的
    `VkResult` 就折在这里，具体码在 `last_error` 里）。
    """
    result = spk.SpkResult()
    lib = session._engine._lib
    status = int(lib.spk_render(session._handle, tier.encode(), ctypes.byref(result)))
    if status != 0:
        return status, None, session._engine._last_error()
    h, w, stride = int(result.height), int(result.width), int(result.row_stride_px)
    flat = np.ctypeslib.as_array(result.rgba16, shape=(h * stride * 4,))
    pixels = np.array(flat.reshape(h, stride, 4)[:, :w, :], copy=True)
    info = {
        "pixels": pixels,
        "width": w,
        "height": h,
        "row_stride_px": stride,
        "elapsed_ms": float(result.elapsed_ms),
        "reprint": bool(result.reprint),
        "negative_was_cached": bool(result.negative_was_cached),
        "sha1": digest(pixels),
        "mean8": mean8(pixels),
    }
    # texture 是 +1 交给调用方的，rgba16 指向它的内存；拷贝已做完，必须还。
    lib.spk_result_free(ctypes.byref(result))
    return status, info, ""


def render(session, spk, tier: str = "full") -> dict:
    """渲染一次；失败抛 HarnessError（带状态码），成功回 info。"""
    status, info, error = render_result(session, spk, tier)
    if info is None:
        raise HarnessError(f"spk_render(status={status}) {error}")
    return info


def memory(engine) -> dict:
    return engine.memory_report()


def pool_bytes(report: dict) -> dict:
    pool = report.get("pool", {})
    return {
        "pool_total": int(pool.get("total_bytes", -1)),
        "frame_high_water": int(pool.get("frame_high_water_bytes", -1)),
        "pool_live": int(pool.get("live_bytes", -1)),
        "pool_free": int(pool.get("free_bytes", -1)),
        "pool_pending": int(pool.get("pending_bytes", -1)),
        "persistent": int(report.get("persistent", {}).get("bytes", -1)),
        "total": int(report.get("total_bytes", -1)),
    }


def cancel(session) -> int:
    """取消当前会话的渲染，返回 spk_cancel 的 rc（0 = 已置位）。

    `spk_cancel` 不在 spk_ctypes 的声明表里，直接调会把 64 位 handle 当 int
    截断（OverflowError / 渲完了才回来），所以这里补上 argtypes，并且只补
    一次。它在引擎里只拿 progress 的 mutex，不进 session lock，因此可以从
    别的线程调。
    """
    lib = session._engine._lib
    fn = lib.spk_cancel
    if getattr(fn, "argtypes", None) is None:
        fn.restype = ctypes.c_int32
        fn.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    return int(fn(session._handle, None))


def rss_bytes() -> int:
    """进程 RSS（字节），没有就返回 -1。

    为什么引擎自己的 memory_report 不够：它只算引擎向 VMA 要的池块，驱动/GDI/
    CRT 那层看不见。30 次开关会话之后 RSS 还在涨，说明有东西绕过了池子的账。
    """
    try:
        if os.name == "nt":
            class Counters(ctypes.Structure):
                _fields_ = [("cb", ctypes.c_ulong), ("PageFaultCount", ctypes.c_ulong),
                            ("PeakWorkingSetSize", ctypes.c_size_t),
                            ("WorkingSetSize", ctypes.c_size_t),
                            ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
                            ("QuotaPagedPoolUsage", ctypes.c_size_t),
                            ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
                            ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
                            ("PagefileUsage", ctypes.c_size_t),
                            ("PeakPagefileUsage", ctypes.c_size_t)]
            c = Counters()
            c.cb = ctypes.sizeof(c)
            k32, psapi = ctypes.WinDLL("kernel32"), ctypes.WinDLL("psapi")
            k32.GetCurrentProcess.restype = ctypes.c_void_p
            psapi.GetProcessMemoryInfo.argtypes = [ctypes.c_void_p, ctypes.POINTER(Counters),
                                                  ctypes.c_ulong]
            if psapi.GetProcessMemoryInfo(k32.GetCurrentProcess(), ctypes.byref(c),
                                          c.cb):
                return int(c.WorkingSetSize)
            return -1
        with open("/proc/self/status", encoding="ascii") as fh:
            for line in fh:
                if line.startswith("VmRSS:"):
                    return int(line.split()[1]) * 1024
    except Exception:
        pass
    return -1


def env_line(env: dict, engine, caps: dict) -> str:
    """环境头：报告里要能复现到「哪个 DLL、哪块卡、什么构建」。"""
    lib = env["library"]
    stat = lib.stat()
    backend = caps.get("backend", {})
    return (f"engine_root={env['root']}\n"
            f"library={lib} ({stat.st_size} bytes, mtime {int(stat.st_mtime)})\n"
            f"resources={env['resources']}\n"
            f"build={engine.build_info}\n"
            f"gpu={backend.get('gpu')} backend={backend.get('render_core')} "
            f"max_mp={caps.get('max_mp')}")
