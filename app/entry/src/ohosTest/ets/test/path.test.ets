/**
 * 做什么：证明非 ASCII 路径会被拒绝，ASCII 沙箱路径可通过。
 * 依赖谁：@ohos/hypium、util/path。
 * 被谁用：ohosTest 测试入口。
 */
import { describe, expect, it } from '@ohos/hypium';
import { isAsciiPath, isAsciiRelativePath } from '../../main/ets/util/path';

export default function pathTest() {
  describe('asciiPath', () => {
    it('accepts ascii paths', 0, () => {
      expect(isAsciiPath('/data/storage/el2/base/files/spk')).assertTrue();
      expect(isAsciiRelativePath('spk/profiles/portra.json')).assertTrue();
    });

    it('rejects non-ascii paths', 0, () => {
      expect(isAsciiPath('/data/用户/图片/spk')).assertFalse();
      expect(isAsciiPath('C:\\用户\\Pictures')).assertFalse();
      expect(isAsciiPath('')).assertFalse();
    });

    it('rejects traversal', 0, () => {
      expect(isAsciiRelativePath('../spk')).assertFalse();
      expect(isAsciiRelativePath('spk\\profiles')).assertFalse();
    });
  });
}
