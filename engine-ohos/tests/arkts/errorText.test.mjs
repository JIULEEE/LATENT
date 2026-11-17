// errorText.ets 的离线回归：node --experimental-strip-types engine-ohos/tests/arkts/errorText.test.mjs
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '../../..');
const mod = await import(pathToFileURL(join(HERE, '.build', 'errorText.ts')).href);
const { explainError, friendlyError, isKnownError, explainUnsupported } = mod;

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

// 12. math probe 族 action 文案（真机 Pura 70 Pro 精度门禁拒绝，不得再写「换机测试」）
{
  const say = explainError('Vulkan math probe: fma is not fused');
  eq(say.title, '设备 GPU 精度不达标', 'math probe title');
  ok(say.action.indexOf('换机测试') < 0, 'math probe action 不含「换机测试」');
  ok(say.action.indexOf('乘加精度') >= 0, 'math probe action 说明乘加精度');
  ok(say.action.indexOf('引擎诊断') >= 0, 'math probe action 指向引擎诊断');
}

// 13. unsupported 面板分流（explainUnsupported）：三类错误族各说各话
{
  const probe = explainUnsupported('Vulkan math probe: fma is not fused · device=Adreno (TM) 740');
  ok(probe.head.indexOf('GPU 精度自检未通过') === 0, 'math probe → 精度自检未通过');
  ok(probe.head.indexOf('缺少 Vulkan') < 0, 'math probe 不再谎称缺少 Vulkan');
  ok(probe.head.indexOf('Vulkan math probe') > 0, 'detail 原文继续贴在后面');
  eq(probe.note, '这台设备的 GPU 未通过本引擎的精度自检，为防成片偏色已停止渲染', 'math probe 说明行');
  eq(probe.a11y, '当前设备不支持引擎渲染，GPU 精度自检未通过', 'math probe a11y');

  const absent = explainUnsupported('no Vulkan device available');
  ok(absent.head.indexOf('缺少 Vulkan') === 0, 'no Vulkan → 缺少 Vulkan');
  eq(absent.note, '模拟器与部分设备缺少 Vulkan 驱动，无法出图', 'no Vulkan 说明行');

  const loader = explainUnsupported('failed to load vulkan loader');
  ok(loader.head.indexOf('缺少 Vulkan') === 0, 'vulkan loader → 缺少 Vulkan');

  const create = explainUnsupported('vkCreateInstance returned -9');
  ok(create.head.indexOf('缺少 Vulkan') === 0, 'vkCreateInstance → 缺少 Vulkan（大小写不敏感）');

  const other = explainUnsupported('resources not deployed');
  ok(other.head.indexOf('引擎初始化失败') === 0, '其它 → 引擎初始化失败');
  ok(other.head.includes('resources not deployed'), '其它族也带原话');
  ok(other.note.length > 0 && other.a11y.indexOf('引擎初始化失败') > 0, '其它族三段齐全');

  const empty = explainUnsupported('');
  eq(empty.head, '引擎初始化失败', '空 detail 只有族名，不带尾点');
  eq(explainUnsupported('VULKAN MATH PROBE: fused? no').head.indexOf('GPU'), 0, '大小写不敏感（大写 detail）');
}

// 13b. family 字段：状态行单行短句用的纯族名（不带 ` · detail` 尾巴）
{
  eq(explainUnsupported('Vulkan math probe: fma is not fused · device=Maleoon').family, 'GPU 精度自检未通过', 'family math probe');
  eq(explainUnsupported('no Vulkan device available').family, '缺少 Vulkan', 'family no vulkan');
  eq(explainUnsupported('').family, '引擎初始化失败', 'family 空 detail');
  eq(explainUnsupported('resources not deployed').family, '引擎初始化失败', 'family 未知族');
  // 状态行接线：unsupportedNow 分支必须走 family，不得再硬编码「缺少 Vulkan」
  const s2 = readFileSync(join(ROOT, 'app/entry/src/main/ets/pages/S2Editor.ets'), 'utf8');
  const sn = s2.slice(s2.indexOf('private statusNote()'));
  ok(sn.includes('当前设备不支持引擎渲染（${explainUnsupported(this.vm.engineDetail).family}）'), 'statusNote 状态行走 family 分流');
  ok(!sn.includes("return '当前设备不支持引擎渲染（缺少 Vulkan）'"), 'statusNote 不再硬编码缺少 Vulkan');
}

// 14. 接线：页面真的调用分流函数（编译抓不到"忘了用"，这里盯源码字符串）
{
  const s2 = readFileSync(join(ROOT, 'app/entry/src/main/ets/pages/S2Editor.ets'), 'utf8');
  const start = s2.indexOf('unsupportedNotice() {');
  ok(start > 0, 'S2Editor 有 unsupportedNotice');
  const body = s2.slice(start, start + 3200);
  ok(body.includes('explainUnsupported(this.vm.engineDetail).head'), 'S2Editor 小字行走分流');
  ok(body.includes('explainUnsupported(this.vm.engineDetail).note'), 'S2Editor 说明行走分流');
  ok(body.includes('.accessibilityText(explainUnsupported(this.vm.engineDetail).a11y)'), 'S2Editor a11y 走分流');
  ok(!body.includes('`缺少 Vulkan · '), 'S2Editor 不再拼固定的「缺少 Vulkan ·」');

  const diag = readFileSync(join(ROOT, 'app/entry/src/main/ets/pages/DiagnosticsPage.ets'), 'utf8');
  const fs2 = diag.indexOf('private fullText(): string {');
  ok(fs2 > 0, 'DiagnosticsPage 有 fullText');
  const fbody = diag.slice(fs2, fs2 + 900);
  ok(fbody.includes('this.headerLines()'), 'fullText 头部插入 headerLines');
  const hi = diag.indexOf('private headerLines()');
  ok(hi > 0, 'DiagnosticsPage 有 headerLines');
  const hbody = diag.slice(hi, hi + 1700);
  for (const needle of ['app=', 'device=', 'os=', 'time=', 'getBundleInfoForSelfSync', 'deviceInfo.brand', 'deviceInfo.productModel', 'deviceInfo.osFullName', 'deviceInfo.sdkApiVersion']) {
    ok(hbody.includes(needle), `headerLines 含 ${needle}`);
  }
}

if (fail > 0) {
  console.log(`errorText: ${n - fail}/${n} 通过，${fail} 失败`);
  process.exit(1);
}
console.log(`errorText: ${n}/${n} 通过`);
