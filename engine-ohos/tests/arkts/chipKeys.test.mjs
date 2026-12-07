// 做什么：`model/chipKeys.ets` 的 key ↔ 文案对照表契约。
// 为什么：S2Editor 的状态只存英文 key；若 key/文案漏配，切换 chip 会「点了没反应」。
// 用法：由 run.sh 拷成 .build/chipKeys.ts 后 `node chipKeys.test.mjs`。
import {
  chipEntryCount, chipKeyOf, chipLabelOf
} from './.build/chipKeys.ts';

let passed = 0;
let failed = 0;

function ok(name, cond) {
  if (cond) {
    passed++;
    console.log('  ok   ' + name);
  } else {
    failed++;
    console.log('  FAIL ' + name);
  }
}

// 与 S2Editor 实际使用的 key 一致；新增 chip 时必须同时更新这里与文档对照表。
const KEYS = [
  'exposure', 'm_filter', 'y_filter', 'c_neutral', 'm_neutral', 'y_neutral',
  'illuminant', 'preflash', 'contrast_mask', 'cm_highlights', 'cm_shadows',
  'cm_core', 'cm_scale', 'glare', 'glare_switch', 'scan_blur', 'scan_white', 'scan_black',
  'exposure_comp', 'density_gamma', 'grain', 'grain_amount', 'grain_sublayers',
  'halation', 'halation_amount', 'halation_boost', 'halation_scatter', 'antihalation',
  'latitude', 'latitude_high', 'latitude_shadow', 'latitude_rolloff',
  'couplers', 'couplers_amount', 'lens_blur', 'format', 'metering', 'overscan_f',
  'imprint', 'rotate', 'crop', 'perspective',
  'local_active', 'local_linear', 'local_radial', 'local_ev', 'local_temp', 'local_sat',
  'local_center_x', 'local_center_y', 'local_angle', 'local_length', 'local_feather',
  'edr', 'camera_filter', 'camera_filter_density',
  // G9：RAW 白平衡（只在 RAW 源图上出现）。
  'raw_wb_temp', 'raw_wb_tint'
];

console.log('1. 对照表条数与 key 唯一性');
ok('条数 = 58', chipEntryCount() === 58);
ok('测试清单覆盖全部条目', KEYS.length === chipEntryCount());
const seen = new Set();
for (const key of KEYS) {
  ok('key 唯一：' + key, !seen.has(key));
  seen.add(key);
}

console.log('2. key → 文案 → key 往返稳定');
for (const key of KEYS) {
  const label = chipLabelOf(key);
  ok(key + ' 有文案', label.length > 0);
  ok(key + ' 往返一致', chipKeyOf(label) === key);
}

console.log('3. 未知输入不把中文当状态');
ok('未知 key → 空串', chipLabelOf('not_a_chip') === '');
ok('未知中文 → 空串（不会把文案当状态存）', chipKeyOf('某个不存在的参数') === '');
ok('空 key → 空串', chipLabelOf('') === '');

console.log(`\n结果：${passed} 项通过，${failed} 项失败`);
if (failed > 0) process.exit(1);
