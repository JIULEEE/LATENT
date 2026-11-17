# 官方配方封面生成

为 `app/entry/src/main/resources/rawfile/presets/official.json` 里的每条配方渲染一张
320px 封面，输出到 `app/entry/src/main/resources/rawfile/presets/covers/<id>.jpg`。

流程：

1. `spektralab-host.exe` 按配方里的 `filmId` / `paperId` 与 `print` / `shoot` / `frame`
   参数走真实的胶片 + 相纸管线，渲染 RGBA16；
2. `apply_grade.exe` 用 App 同一份 `grade_kernel.h` 应用 `grade` / `lgg` / `curves` / `hsl`；
3. Python 把结果压到长边 320、≤60 KB 的 JPEG。

**封面已经入库，正常构建不需要重跑本工具。** 只有新增/修改官方配方时才有必要重生成。

## 前置条件

- Windows + MSYS2 mingw-w64（`g++.exe`，本仓库默认路径 `C:/msys64/mingw64/bin`）
- Python 3，且安装了 `numpy` 与 `Pillow`
- 已构建的宿主：`engine-ohos/build/host-film/host/spektralab-host.exe`

## 编译 apply_grade

在仓库根目录执行（把 mingw 加进 PATH）：

```bash
export PATH="/c/msys64/mingw64/bin:$PATH"
mkdir -p engine-ohos/tmp/preset-covers
g++ -O2 -std=c++17 \
  -I app/entry/src/main/cpp \
  -I engine-ohos/upstream/engine/third_party/stb \
  engine-ohos/scripts/preset-covers/apply_grade.cpp \
  -o engine-ohos/tmp/preset-covers/apply_grade.exe
```

## 运行

```bash
python engine-ohos/scripts/preset-covers/gen_preset_covers.py
```

只重生成某几条（逗号分隔 id）：

```bash
python engine-ohos/scripts/preset-covers/gen_preset_covers.py \
  --only official_kodachrome_memory,official_pro400h_airy
```

参数（全部有默认值）：

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--resources` | 先 `app/entry/src/main/resources/rawfile/spk`，失败回退 `qa_tmp/hostres` | 引擎资源目录（profiles / io / print_luts / neutral_print_filters / spektrafilm_constants.bin） |
| `--host` | `engine-ohos/build/host-film/host/spektralab-host.exe` | 宿主可执行文件 |
| `--grade` | `engine-ohos/tmp/preset-covers/apply_grade.exe` | 调色内核包装 |
| `--sample` | `app/entry/src/main/resources/rawfile/sample/default_scene.jpg` | 输入样片 |
| `--out` | `app/entry/src/main/resources/rawfile/presets/covers` | 输出目录 |
| `--tmp` | `engine-ohos/tmp/preset-covers` | 中间文件目录 |
| `--only` | 全部 | 逗号分隔的配方 id |

### resources 目录

`rawfile/spk` 是 App 随包资源（含 34 个 `profiles/*.json`），与真机使用同一套材料数据，
所以默认优先用它。`qa_tmp/hostres` 是旧的宿主验收集，未纳入版本库；只有 `spk` 不可读时
才回退。脚本启动时会调用一次 `print_lut_catalog` 验证资源树，资源缺失会在渲染前报错。

### 片门比例

`crop_ratio()` 会先用正则从 `app/entry/src/main/ets/model/frameParams.ets` 的
`FRAME_FORMATS` 读 `id` / `acrossMm` / `alongMm` / `ratio`，读不到才退回脚本内的表；
`135_half` 在 `overscan_pair` 为真时使用整幅 37×24 mm 的比例。

### 注意

- 出现 `FALLBACK` 行说明某条配方渲染失败，脚本会以非 0 退出。先检查 `--resources`
  里的 `profiles/` 是否包含该 `filmId` / `paperId`，不要直接交付回退图。
- 每次运行都会覆盖 `--out` 中对应 id 的封面；不要在未检查 diff 的情况下提交。
