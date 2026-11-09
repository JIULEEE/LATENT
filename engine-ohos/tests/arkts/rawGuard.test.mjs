// RAW 导入尺寸判定（app/entry/src/main/ets/model/rawGuard.ets）离线断言。
import { pathToFileURL } from 'node:url';
import path from 'node:path';

const mod = await import(pathToFileURL(path.join(process.cwd(), '.build', 'rawGuard.ts')).href);
const { extensionOf, isRawName, probeVerdict, RAW_EXTENSIONS } = mod;

let failed = 0;
function ok(cond, name) {
  if (!cond) { failed++; console.log(`FAIL ${name}`); }
}
function eq(a, b, name) { ok(JSON.stringify(a) === JSON.stringify(b), `${name} (got ${JSON.stringify(a)})`); }

// extensionOf / isRawName
eq(extensionOf('file://docs/storage/Users/currentUser/Download/RW图片.ARW'), '.arw', 'ARW 后缀');
eq(extensionOf('file://docs/storage/Users/currentUser/Download/RW图片.arw'), '.arw', '用户样例 RW图片.arw 小写后缀');
eq(extensionOf('file://docs/storage/Users/currentUser/Download/RW图片.ArW'), '.arw', '混合大小写后缀');
ok(isRawName('file://docs/storage/Users/currentUser/Download/RW图片.arw'), true,
  'RW图片.arw 命中 LibRaw 分流');
eq(extensionOf('C:\photos\a.dng'), '.dng', 'Windows 路径后缀');
eq(extensionOf('/a/b/c.NEF'), '.nef', '大写归一');
eq(extensionOf('noext'), '', '无后缀');
eq(extensionOf(''), '', '空串');
eq(extensionOf('weird.'), '', '尾点是点');
eq(isRawName('x/y/IMG_0001.cr2'), true, 'cr2 是 RAW');
eq(isRawName('x/y/IMG_0001.JPG'), false, 'jpg 不是 RAW');
eq(isRawName('x/y/IMG_0001.jpeg'), false, 'jpeg 不是 RAW');
eq(isRawName('noext'), false, '无后缀不是 RAW');
ok(RAW_EXTENSIONS.indexOf('.arw') >= 0 && RAW_EXTENSIONS.indexOf('.jpg') < 0, '后缀表内容');

// probeVerdict
eq(probeVerdict(1318, 1036).kind, 'ok', '1318x1036 正常');
eq(probeVerdict(6000, 4000).kind, 'ok', '6000x4000 正常');
eq(probeVerdict(3120, 4160).kind, 'ok', '竖图正常');
eq(probeVerdict(1024, 683).kind, 'preview', '1024x683 视为预览');
eq(probeVerdict(1672, 1115).kind, 'ok', '1672 刚好过预览线');
eq(probeVerdict(1616, 1080).kind, 'ok', 'ARW 1616x1080 长边过 1200，按 ok 放行');
eq(probeVerdict(8, 8).kind, 'bogus', '8x8 必须拒');
eq(probeVerdict(199, 3000).kind, 'bogus', '短边不足');
eq(probeVerdict(0, 0).kind, 'bogus', '零尺寸');
eq(probeVerdict(NaN, 100).kind, 'bogus', 'NaN 尺寸');
eq(probeVerdict(-5, 100).kind, 'bogus', '-5 尺寸');
eq(probeVerdict(5000, 100).kind, 'bogus', '长条比例异常');
eq(probeVerdict(8000, 2000).kind, 'ok', '4:1 全景仍接受');
ok(probeVerdict(8, 8).message.indexOf('8×8') >= 0, 'bogus 文案带实际尺寸');
ok(probeVerdict(1024, 683).message.indexOf('1024×683') >= 0, 'preview 文案带尺寸');
eq(probeVerdict(6000, 4000).message, '', 'ok 无提示文案');

console.log(failed === 0 ? 'rawGuard: all passed' : `rawGuard: ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
