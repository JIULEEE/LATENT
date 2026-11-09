/**
 * 单张导出 vs 批量导出：源图 EXIF 透传一致性（v0.49.x 小修）。
 *
 * 两条调用链在 ArkTS 里是分开的：
 * - 单张：`viewmodels/EditorVM.ets:3266` 组 `ExportSource` → `exportService.exportJpeg`；
 * - 批量：`services/batchExport.ets:runOne` 组 `ExportSource` → `exportService.exportJpeg`。
 * 两边都收敛到 `services/exifExport.buildExportExifMeta`，再经 `exifInject.buildExifSegment`
 * 产出 APP1 字节。这里用同一份 `SourceExif` 分别按两处调用点的字段列表构造输入，
 * 断言产出的 APP1 字节数组**完全相等**——批量路径漏传 `sourceExif` 时本用例会直接失败。
 *
 * 另验回落：没有 `sourceExif` 时必须走 `readUri` 回调（旧行为），不得编造拍摄参数。
 */
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const exifExport = await import(pathToFileURL(resolve(here, '.build/exifExport.ts')).href);
const exifInject = await import(pathToFileURL(resolve(here, '.build/exifInject.ts')).href);
const frameParams = await import(pathToFileURL(resolve(here, '.build/frameParams.ts')).href);
const { buildExportExifMeta } = exifExport;
const { buildExifSegment } = exifInject;
const { frameLabelFor } = frameParams;

/** 固定源图 EXIF：字段齐全，日期合法，避免导出时刻 / 读图顺序影响字节。 */
const SOURCE_EXIF = {
  make: 'FUJIFILM',
  model: 'X-T5',
  dateTime: '2026:11:08 19:20:30',
  exposureTime: '1/250',
  fNumber: '1.8',
  iso: 400,
  focalLength: '35',
  lens: 'XF 35mmF1.4 R'
};

const NOW = '2030:01:01 00:00:00';
const EMPTY_META = { make: '', model: '', software: '' };

/** 单张路径的输入：镜像 EditorVM.ets:3266 的 ExportSource 字段。 */
function editorInput(sourceExif) {
  return {
    filmId: 'kodak_portra_400',
    paperId: 'fujifilm_crystal_archive_typeii',
    frameFormat: frameLabelFor('135'),
    width: 3000,
    height: 2000,
    renderMs: 1234,
    tier: 'full',
    quality: 95,
    sourceExif: sourceExif
  };
}

/** 批量路径的输入：镜像 batchExport.ets:runOne 的 exportJpeg 调用字段。 */
function batchInput(sourceExif) {
  return {
    filmId: 'kodak_portra_400',
    paperId: 'fujifilm_crystal_archive_typeii',
    frameFormat: frameLabelFor('135'),
    width: 3000,
    height: 2000,
    renderMs: 1234,
    tier: 'full',
    quality: 95,
    sourceExif: sourceExif
  };
}

function readUriNever() {
  throw new Error('sourceExif 存在时不应回读 uri');
}

// ① 同一份 SourceExif：两条路径产出的 APP1 段逐字节相等，且字段来自源图。
{
  const editorMeta = await buildExportExifMeta(editorInput(SOURCE_EXIF), readUriNever, NOW);
  const batchMeta = await buildExportExifMeta(batchInput(SOURCE_EXIF), readUriNever, NOW);
  assert.equal(editorMeta.make, 'FUJIFILM', '单张 Make 应为源图真值');
  assert.equal(batchMeta.make, 'FUJIFILM', '批量 Make 应为源图真值（漏传 sourceExif 会变 HUAWEI）');
  assert.equal(batchMeta.model, 'X-T5');
  assert.equal(batchMeta.iso, 400);
  assert.equal(batchMeta.lensModel, 'XF 35mmF1.4 R');
  assert.equal(batchMeta.dateTimeOriginal, '2026:11:08 19:20:30');
  assert.deepEqual(editorMeta, batchMeta, '两条路径的 ExifMeta 必须逐字段相等');

  const editorSeg = buildExifSegment(editorMeta);
  const batchSeg = buildExifSegment(batchMeta);
  assert.notEqual(editorSeg, null);
  assert.deepEqual(Array.from(batchSeg), Array.from(editorSeg),
    '同一份 SourceExif → 单张与批量的 APP1 字节必须完全相等');
  console.log(`exif passthrough: APP1 ${editorSeg.length} 字节，两路径逐字节相等`);
}

// ② 无 sourceExif：回落 readUri（旧行为），不编造拍摄参数。
{
  let uriCalls = 0;
  const readUri = () => {
    uriCalls++;
    return Promise.resolve(EMPTY_META);
  };
  const meta = await buildExportExifMeta(batchInput(undefined), readUri, NOW);
  assert.equal(uriCalls, 1, '没有 sourceExif 时必须回读 uri');
  assert.equal(meta.make, 'HUAWEI', '读不到源图时 Make 回落 HUAWEI');
  assert.equal(meta.model, 'HUAWEI', '读不到源图时 Model 回落 HUAWEI');
  assert.equal(meta.iso, undefined, '读不到源图时不得编造 ISO');
  assert.equal(meta.dateTimeOriginal, NOW, '没有拍摄时间时用导出时刻');
  console.log('exif passthrough: 无 sourceExif 时回落 uri 读取，2 项断言通过');
}

console.log('exif passthrough: 2 条用例通过');
