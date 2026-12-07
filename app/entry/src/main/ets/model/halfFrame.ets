/**
 * 做什么：135 半格双帧（`overscan_pair`）的**拼版几何与像素搬运**——把一张照片切成
 *         两格 18×24、中间留 1 mm 缝，拼成整幅 37:24 再送进引擎。
 * 依赖谁：`./cropMath`（取偶/取偶偏移），无 @kit。
 * 被谁用：`viewmodels/EditorVM.ets`（主会话 prepared）、`services/filmPreviewService.ets`（卡片预览）。
 *
 * 为什么必须拼版：引擎的双窗 kernel（`shaders/vulkan/spk_overscan_canvas.comp`）把输入沿片方向
 * 切成 `[0,18mm] | 1mm 缝 | [19,37mm]`，采样坐标仍用整幅的 `st.x`。直接把整图缩进片门
 * 会让第二窗看到第一窗右边那段画面（错位窗 + 片边字错位），而不是同一张照片的两格。
 *
 * 几何口径（与引擎 `pipeline/overscan.cpp:527-562` 一致）：
 *   整幅 37 × 24 mm，单窗 18 × 24 mm，缝 1 mm，`PAIR_PORTRAIT_RATIO = 24/37`。
 * 取像素时**短边不缩放**：画布短边 = 源图短边，单格沿片方向 = evenDown(0.75 × 短边)，
 * 于是每格都是源图的 1:1 中心裁切（零重采样），缝 = 长边 − 2 × 单格。横竖两个朝向都支持。
 */
import { evenDown, evenOffset, evenUp } from './cropMath';
import { PAIR_ALONG_MM, PAIR_GATE_ALONG_MM, PAIR_ACROSS_MM } from './frameParams';

/** 拼版画布：所有长度单位都是像素。 */
export interface HalfPairGeometry {
  /** 整幅宽（像素）。 */
  width: number;
  /** 整幅高（像素）。 */
  height: number;
  /** 单格宽（像素）。 */
  tileWidth: number;
  /** 单格高（像素）。 */
  tileHeight: number;
  /** 两格之间的缝（像素）。 */
  gap: number;
  /** true = 竖幅（两格上下叠），false = 横幅（两格左右并排）。 */
  vertical: boolean;
  /** 从源图取单格的居中裁切矩形。 */
  cropX: number;
  cropY: number;
  cropWidth: number;
  cropHeight: number;
}

/**
 * 按源图尺寸算拼版几何。朝向跟随源图：横幅 → 37:24 横排，竖幅 → 24:37 竖排。
 * 单格沿片方向固定为短边的 18/24，保证与引擎的 18 mm 窗一致。
 */
export function halfPairGeometry(srcWidth: number, srcHeight: number): HalfPairGeometry {
  const w = Math.max(2, Math.round(srcWidth));
  const h = Math.max(2, Math.round(srcHeight));
  const vertical = h > w;
  const short = vertical ? w : h;
  const long = evenUp((short * PAIR_ALONG_MM) / PAIR_ACROSS_MM);
  const tileAlong = evenDown((short * PAIR_GATE_ALONG_MM) / PAIR_ACROSS_MM);
  const gap = long - 2 * tileAlong;
  if (vertical) {
    return {
      width: short,
      height: long,
      tileWidth: short,
      tileHeight: tileAlong,
      gap: gap,
      vertical: true,
      cropX: 0,
      cropY: evenOffset((h - tileAlong) / 2),
      cropWidth: short,
      cropHeight: tileAlong
    };
  }
  return {
    width: long,
    height: short,
    tileWidth: tileAlong,
    tileHeight: short,
    gap: gap,
    vertical: false,
    cropX: evenOffset((w - tileAlong) / 2),
    cropY: 0,
    cropWidth: tileAlong,
    cropHeight: short
  };
}

/**
 * 拼版：从 `src`（RGBA，`srcWidth × srcHeight`）中心裁出单格，复制到画布两个位置，
 * 中间 1 mm 缝留黑（缝在两窗之外，引擎不会采样它）。
 *
 * 单格与裁切矩形尺寸完全相等（见文件头），所以这里是纯行拷贝，没有缩放。
 */
export function halfPairCanvas(src: ArrayBuffer, srcWidth: number, srcHeight: number): ArrayBuffer {
  // v0.49.0 审查 S1：步长必须用**取整后的几何**，否则奇数宽（如 4001）会让每一行错 1 像素。
  const sw = Math.max(2, Math.round(srcWidth));
  const sh = Math.max(2, Math.round(srcHeight));
  const geo = halfPairGeometry(sw, sh);
  const out = new ArrayBuffer(geo.width * geo.height * 4);
  const from = new Uint8Array(src);
  const to = new Uint8Array(out);
  const rowBytes = geo.cropWidth * 4;
  const srcRowBytes = sw * 4;
  // 第一格
  for (let y = 0; y < geo.cropHeight; y++) {
    const srcFrom = (geo.cropY + y) * srcRowBytes + geo.cropX * 4;
    to.set(from.subarray(srcFrom, srcFrom + rowBytes), y * geo.width * 4);
  }
  // 第二格：沿片方向偏移 单格 + 缝
  const offsetAlong = geo.tileWidth + geo.gap;
  if (geo.vertical) {
    const dstRow = (geo.tileHeight + geo.gap) * geo.width * 4;
    for (let y = 0; y < geo.cropHeight; y++) {
      const srcFrom = (geo.cropY + y) * srcRowBytes + geo.cropX * 4;
      to.set(from.subarray(srcFrom, srcFrom + rowBytes), dstRow + y * geo.width * 4);
    }
  } else {
    for (let y = 0; y < geo.cropHeight; y++) {
      const srcFrom = (geo.cropY + y) * srcRowBytes + geo.cropX * 4;
      to.set(from.subarray(srcFrom, srcFrom + rowBytes), y * geo.width * 4 + offsetAlong * 4);
    }
  }
  return out;
}

/** 异步分块版：每 128 行让出一次事件循环，避免 12 MP 拼版把 UI 线程卡死。 */
const PAIR_CHUNK_ROWS = 128;

export async function halfPairCanvasAsync(src: ArrayBuffer, srcWidth: number,
  srcHeight: number): Promise<ArrayBuffer> {
  const sw = Math.max(2, Math.round(srcWidth));
  const sh = Math.max(2, Math.round(srcHeight));
  const geo = halfPairGeometry(sw, sh);
  const out = new ArrayBuffer(geo.width * geo.height * 4);
  const from = new Uint8Array(src);
  const to = new Uint8Array(out);
  const rowBytes = geo.cropWidth * 4;
  const srcRowBytes = sw * 4;
  const offsetAlong = geo.tileWidth + geo.gap;
  for (let y = 0; y < geo.cropHeight; y++) {
    const srcFrom = (geo.cropY + y) * srcRowBytes + geo.cropX * 4;
    to.set(from.subarray(srcFrom, srcFrom + rowBytes), y * geo.width * 4);
    if (geo.vertical) {
      const dstRow = (geo.tileHeight + geo.gap) * geo.width * 4;
      to.set(from.subarray(srcFrom, srcFrom + rowBytes), dstRow + y * geo.width * 4);
    } else {
      to.set(from.subarray(srcFrom, srcFrom + rowBytes), y * geo.width * 4 + offsetAlong * 4);
    }
    if (y % PAIR_CHUNK_ROWS === PAIR_CHUNK_ROWS - 1) {
      await new Promise<void>((resolve) => setTimeout(resolve, 0));
    }
  }
  return out;
}

/** 整幅比例误差（相对 37:24），用于单测与运行期自检。 */
export function halfPairRatioError(width: number, height: number): number {
  const ratio = Math.max(width, height) / Math.min(width, height);
  const want = Math.max(PAIR_ALONG_MM, PAIR_ACROSS_MM) / Math.min(PAIR_ALONG_MM, PAIR_ACROSS_MM);
  return Math.abs(ratio / want - 1);
}

/** 单窗片门 18×24 在源图朝向上的像素宽高比：横幅 24:18（4/3），竖幅 18:24（3/4）。 */
export function halfSingleAspect(width: number, height: number): number {
  return width >= height ? PAIR_ACROSS_MM / PAIR_GATE_ALONG_MM : PAIR_GATE_ALONG_MM / PAIR_ACROSS_MM;
}

/** 双窗整幅 37×24 在源图朝向上的像素宽高比。 */
export function halfPairAspect(width: number, height: number): number {
  return width >= height ? PAIR_ALONG_MM / PAIR_ACROSS_MM : PAIR_ACROSS_MM / PAIR_ALONG_MM;
}

/** 归一化裁切框（x/y/w/h ∈ 0…1）。 */
export interface HalfCropRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

/**
 * 居中裁切到指定像素比例。与 `geometryParams.centeredCrop` 同一算法，
 * 但保持为纯函数，Node 单测可直接断言 37:24 / 18:24 的裁切框数值。
 */
export function halfCenteredCrop(width: number, height: number, aspect: number): HalfCropRect {
  if (width <= 0 || height <= 0 || aspect <= 0) return { x: 0, y: 0, w: 1, h: 1 };
  const current = width / height;
  if (current > aspect) {
    const w = aspect / current;
    return { x: (1 - w) / 2, y: 0, w: w, h: 1 };
  }
  const h = current / aspect;
  return { x: 0, y: (1 - h) / 2, w: 1, h: h };
}

/**
 * 任意画幅的片门居中裁切框（`ratio` = `frameRatioFor(format)`，如 135_half 的 0.75）。
 * 关闭双帧 / 16bit 单窗都要先把源图裁成片门形状，否则引擎 `overscan.cpp` 的
 * 形状闸会以 `not the ... gate's shape` 拒绝渲染。
 */
export function halfGateCrop(width: number, height: number, ratio: number): HalfCropRect {
  const wide = ratio >= 1 ? ratio : 1 / ratio;
  const tall = ratio >= 1 ? 1 / ratio : ratio;
  return halfCenteredCrop(width, height, width >= height ? wide : tall);
}

/** 单窗 135_half 的居中裁切框（横幅 24:18 / 竖幅 18:24）。 */
export function halfSingleGateCrop(width: number, height: number): HalfCropRect {
  return halfGateCrop(width, height, PAIR_GATE_ALONG_MM / PAIR_ACROSS_MM);
}
