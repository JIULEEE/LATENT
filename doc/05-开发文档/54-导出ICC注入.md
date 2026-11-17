# 导出 ICC 注入（v0.9.1）

> 做什么：让导出的 JPEG 带上色彩描述（APP2 / `ICC_PROFILE` 段）。
> 为什么：`ImagePacker` 不带 ICC，成片在尊重色彩管理的软件里只能被当作 sRGB 猜测；
> 输入若不是 sRGB，这个"猜"会把颜色解释错。

## 1. 平台事实（先查证，再动手）

| 问题 | 结论 | 证据 |
|---|---|---|
| `PackingOption` 有 ICC 字段吗 | **没有**，只有 `format` / `quality` / `desiredDynamicRange` 等 | `@ohos.multimedia.image.d.ts` 的 `interface PackingOption` |
| 底层支持 ICC 吗 | **支持**，`ImagePacker` 会报 `62980172 Failed to encode icc` | 该错误码只在编码 ICC 失败的路径上出现 |
| 仓库里有 profile 吗 | 有，`resources/rawfile/spk/io/sRGB.icc` | 随包携带的资源清单（`resources/` 共 74 项） |
| 能否直接写 `packToFile` + 后处理 | 不能，`packToFile` 直接写 fd，插不了段间数据 | 需要先 `packing()` 拿字节 |

结论：**先编码成字节，插 APP2 段，再写 fd/文件**。代价是编码产物在内存里过一遍（24 MP JPEG 约 8–15 MB），换来的是色彩正确。

## 2. APP2 段格式（实现依据）

```
FF E2  LEN_HI LEN_LO  "ICC_PROFILE\0" (12B)  SEQ (1B)  COUNT (1B)  DATA...
```

- `LEN` 含自身 2 字节，段最大 65535 → 单段 payload 上限 `65533 - 14 = 65519`。
- `SEQ` 从 1 开始，`COUNT` 为总段数，最多 255 段（≈16 MB profile，远超需要）。
- 必须插在 **SOI 之后、第一个其它段之前**（严格的读取器只认这个位置）。

## 3. 实现

| 文件 | 内容 |
|---|---|
| `app/entry/src/main/ets/model/iccInject.ets` | `isJpeg` / `hasIcc` / `injectIcc(jpeg, icc)` / `parseIccSegments` —— 纯函数，无 import，Node 可直接跑 |
| `app/entry/src/main/ets/services/iccService.ets` | `srgbProfile(context)`：`resourceManager.getRawFileContentSync('spk/io/sRGB.icc')`，校验「首 4 字节声明长度 == 实际长度」后缓存 |
| `app/entry/src/main/ets/services/exportService.ets` | `iccForExport(context)` + `packBytes()`；`packToFd` / `writeJpeg` 从 `packToFile` 改为 `packing()` → `injectIcc` → `fs.writeSync` |

## 4. 关键决定：只给 sRGB 写

`iccForExport()` 读 `AppStorage('inputSpace')`，**非 `sRGB` 一律返回 `null`**。

理由：ICC 描述的是"这些像素实际编码在哪个空间"。把 Display P3 的像素贴上 sRGB 的 profile 是**谎报**——看图软件会按 sRGB 解释，颜色反而比不带 profile 更错。仓库目前只随包带了 sRGB 一个 profile，所以非 sRGB 输入时不写，等后续补 P3/AdobeRGB 的 profile 再打开。

## 5. 验证（离线，12 条）

`engine-ohos/tests/arkts/iccInject.test.mjs`，用仓库里**真实的** `sRGB.icc`：

1. `sRGB.icc` 真伪：偏移 36 处是 `acsp`、首 4 字节声明长度 == 实际长度
2. 非 JPEG（PNG 头）原样返回
3. 空 profile 原样返回
4. 插完 SOI 仍是前两字节，APP2 紧跟其后
5. 段长 == `2 + 12 + 2 + len`
6. 序号 1 / 总数 1
7. **profile 逐字节还原**
8. 原 JPEG 其余字节顺序不变
9. 幂等：已有 ICC 不再插
10. 200 KB 假 profile 切 4 段、每段 ≤65519、总长自洽
11. 插入后 APP0 后移，解析器仍能扫描到
12. 最小图（SOI+EOI）也能插

已接入 `engine-ohos/tests/arkts/run.sh`（拷到 `.build/`，测试用 `pathToFileURL` 导入 `.build/iccInject.ts` —— Node 按**测试文件所在目录**解析相对路径，不是 cwd）。

## 6. 未验证（需要真机）

1. 真机导出后，文件在 macOS 预览 / Photoshop 里是否被识别为 sRGB（`sips -g profile` / `exiftool`）。
2. 24 MP 档 `packing()` 的内存峰值是否会触发 OOM（编码产物 + 画布同时驻留）。
3. 系统图库的 look 工具是否读 APP2（部分国产 ROM 只读 EXIF 的 `ColorSpace` 标签）。
4. `packing()` 与 `packToFile` 在同质量参数下是否逐字节等价（若有差异，需要重新做质量基线）。

## 7. 回滚

`exportService` 里把三处 `iccForExport(context)` 改成 `null`，即恢复"不带 ICC"的旧行为，其余代码不用动。
