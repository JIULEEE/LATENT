// errorText.ets 的离线回归：node --experimental-strip-types engine-ohos/tests/arkts/errorText.test.mjs
import { pathToFileURL } from 'node:url';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const mod = await import(pathToFileURL(join(HERE, '.build', 'errorText.ts')).href);
const { explainError, friendlyError, isKnownError } = mod;

let n = 0;
let fail = 0;
function ok(cond, label) {
  n += 1;
  if (!cond) {
    fail += 1;
    console.log('  FAIL', label);
  }
}
function eq(actual, expected, label) {
  n += 1;
  if (actual !== expected) {
    fail += 1;
    console.log(`  FAIL ${label}: got ${JSON.stringify(actual)} want ${JSON.stringify(expected)}`);
  }
}

// 1. 空输入 = 引擎没起来
eq(explainError('').title, '引擎未启动', '空串');
eq(explainError(null).title, '引擎未启动', 'null');
eq(explainError(undefined).title, '引擎未启动', 'undefined');

// 2. 真机 2026-11-03 的截断错误
eq(explainError('Unexpected end Text in JSON').title, '引擎返回不完整', '截断 JSON');
ok(isKnownError('Unexpected end Text in JSON'), '截断 JSON 属已知');

// 3. 45MP 的 DEVICE_LOST（设计文档 原文）
eq(explainError('vkGetQueryPoolResults: VK_ERROR_DEVICE_LOST').title, '显存不足', 'device lost');
eq(explainError('device lost').title, '显存不足', 'device lost 小写');

// 4. validate_delta 的两类拒绝
eq(explainError("unknown parameter 'io'").title, '参数与引擎不匹配', '未知参数');
eq(explainError('print_exposure: value 25 out of range [0.05, 20]').title, '参数超出范围', '越界');

// 5. overscan 的画幅前置条件（overscan.cpp:530 原文）
eq(explainError('overscan: crop the picture to the gate first').title, '画幅比例不匹配', '画幅比例');

// 6. 引擎启动自检原文（真机日志）
eq(
  explainError('Vulkan math probe differs from exact product residual at index 0 (got 4.64904559e-09, want 7.45057349e-11)').title,
  '设备 GPU 精度不达标',
  'math probe'
);

// 7. 存储与权限
eq(explainError('No space left on device').title, '存储空间不足', '无空间');
eq(explainError('permission denied').title, '没有权限', '权限');

// 8. 大小写不敏感
eq(explainError('OUT OF MEMORY').title, '内存不足', '大小写');

// 9. 未知错误：保留原话、限长、去掉换行
const long = 'X'.repeat(80);
eq(explainError(long).title, `${'X'.repeat(48)}…`, '未知错误截断');
ok(!explainError('line1\nline2\tline3').title.includes('\n'), '换行被清掉');
eq(explainError('line1\nline2\tline3').title, 'line1 line2 line3', '空白折叠');
ok(!isKnownError('some brand new failure'), '未知错误不属已知');
ok(isKnownError(''), '空串按已知处理');

// 10. 每条规则的 action 都必须非空（UI 会直接展示）
const raws = [
  'Unexpected end Text in JSON',
  'VK_ERROR_DEVICE_LOST',
  'out of memory',
  'out of range',
  "unknown parameter 'x'",
  'crop the picture to the gate first',
  'math probe failed',
  'engine not created',
  'timeout',
  'ENOSPC',
  'permission denied'
];
for (const raw of raws) {
  const say = explainError(raw);
  ok(say.title.length > 0 && say.action.length > 0, `action 非空: ${raw}`);
  ok(say.title.indexOf('重建失败') < 0, `title 不带前缀: ${raw}`);
}

// 11. 状态行文案
eq(friendlyError('VK_ERROR_DEVICE_LOST'), '重建失败 · 显存不足', '状态行文案');
eq(friendlyError(''), '重建失败 · 引擎未启动', '状态行空输入');

if (fail > 0) {
  console.log(`errorText: ${n - fail}/${n} 通过，${fail} 失败`);
  process.exit(1);
}
console.log(`errorText: ${n}/${n} 通过`);
