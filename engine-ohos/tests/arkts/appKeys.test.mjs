// AppStorage 跨模块键名唯一真相源（model/appKeys.ets）的纯常量契约与引用检查。
// 跑法：bash engine-ohos/tests/arkts/run.sh
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..', '..', '..');
const ETS = join(ROOT, 'app/entry/src/main/ets');

const K = await import('./.build/appKeys.ts');

let passed = 0;
function ok(name, fn) {
  fn();
  passed += 1;
  console.log(`  ok  ${name}`);
}

ok('APP_KEY 所有键值为非空且互不重复的字符串', () => {
  const entries = Object.entries(K.APP_KEY);
  assert.ok(entries.length >= 30, `expected >= 30 keys, got ${entries.length}`);
  const seen = new Set();
  for (const [name, value] of entries) {
    assert.equal(typeof value, 'string', `${name} must be string`);
    assert.ok(value.length > 0, `${name} must be non-empty`);
    assert.equal(seen.has(value), false, `duplicate key value: ${value}`);
    seen.add(value);
  }
});

ok('APP_KEY 规范键名与历史 AppStorage 契约完全一致', () => {
  assert.deepEqual(K.APP_KEY, {
    HAS_IMMERSIVE: 'hasImmersive',
    MATERIAL_TYPES: 'materialTypes',
    SAFE_BOTTOM_VP: 'safeBottomVp',
    STATUS_BAR_VP: 'statusBarVp',
    CUTOUT_TOP_VP: 'cutoutTopVp',
    CUTOUT_LEFT_VP: 'cutoutLeftVp',
    IMMERSIVE_FULLSCREEN: 'immersiveFullscreen',
    PENDING_IMAGE_URI: 'pendingImageUri',
    PENDING_IMAGE_SOURCE: 'pendingImageSource',
    MARKET_REV: 'marketRev',
    MARKET_PANEL_OPEN: 'marketPanelOpen',
    STORAGE_REV: 'storageRev',
    INPUT_SPACE_REV: 'inputSpaceRev',
    INPUT_SPACE: 'inputSpace',
    EXPERIMENTAL_UI: 'experimentalUi',
    IMPORT_LIMIT: 'importLimit',
    IMPORT_ORIGINAL: 'importOriginal',
    ALLOW_24MP: 'allow24mp',
    SHOW_SPLIT_STRIP: 'showSplitStrip',
    KEEP_EXPORT_COPY: 'keepExportCopy',
    CARD_ON_EXPORT: 'cardOnExport',
    LIVE_CARDS: 'liveCards',
    FRAME_SUPPORTED: 'frameSupported',
    BUFFER_BITS: 'bufferBits',
    NATIVE_JPEG: 'nativeJpeg',
    MOCK_RENDER: 'mockRender',
    DELETED_PROJECT_IDS: 'deletedProjectIds',
    TOUR_EDITOR_OPENING: 'tourEditorOpening',
    TOUR_GO_MARKET: 'tourGoMarket',
    EDITOR_PROJECT_ID: 'editorProjectId',
    PENDING_PRESET_APPLY: 'pendingPresetApply',
    THEME_ID: 'themeId'
  });
});

ok('marketOrderKey / marketHiddenKey 生成市场镜像键名', () => {
  assert.equal(K.marketOrderKey('film'), 'market_order_film');
  assert.equal(K.marketOrderKey('paper'), 'market_order_paper');
  assert.equal(K.marketOrderKey('frame'), 'market_order_frame');
  assert.equal(K.marketHiddenKey('film'), 'market_hidden_film');
  assert.equal(K.marketHiddenKey('paper'), 'market_hidden_paper');
  assert.equal(K.marketHiddenKey('frame'), 'market_hidden_frame');
});

ok('model/appKeys.ets 不含 @kit 导入且不写 as const（Node / ArkTS 兼容）', () => {
  const src = readFileSync(join(ETS, 'model/appKeys.ets'), 'utf8')
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/^\s*\/\/.*$/gm, '');
  assert.equal(/@kit\./.test(src), false);
  assert.equal(/\bas const\b/.test(src), false);
});

ok('systemBars 与 bundledSample / EntryAbility / S1Home 统一消费 APP_KEY', () => {
  const bars = readFileSync(join(ETS, 'services/systemBars.ets'), 'utf8');
  assert.match(bars, /from '\.\.\/model\/appKeys'/);
  assert.match(bars, /export const IMMERSIVE_KEY = APP_KEY\.IMMERSIVE_FULLSCREEN;/);
  assert.match(bars, /export const CUTOUT_TOP_KEY = APP_KEY\.CUTOUT_TOP_VP;/);
  assert.match(bars, /export const CUTOUT_LEFT_KEY = APP_KEY\.CUTOUT_LEFT_VP;/);

  const sample = readFileSync(join(ETS, 'services/bundledSample.ets'), 'utf8');
  assert.match(sample, /from '\.\.\/model\/appKeys'/);
  assert.equal(sample.includes("'pendingImageUri'"), false);
  assert.equal(sample.includes("'pendingImageSource'"), false);

  const ability = readFileSync(join(ETS, 'entryability/EntryAbility.ets'), 'utf8');
  assert.match(ability, /from '\.\.\/model\/appKeys'/);
  assert.equal(/const KEY_HAS_IMMERSIVE\b/.test(ability), false);
  assert.equal(/const KEY_PENDING_IMAGE_URI\b/.test(ability), false);

  const home = readFileSync(join(ETS, 'pages/S1Home.ets'), 'utf8');
  assert.match(home, /from '\.\.\/model\/appKeys'/);
  assert.equal(/const KEY_PENDING_IMAGE_URI\b/.test(home), false);
});

console.log(`appKeys.test: ${passed} passed`);
