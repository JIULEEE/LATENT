/**
 * 做什么：锁死界面上三类读数的格式。
 * 依赖谁：@ohos/hypium、util/format。
 * 被谁用：ohosTest 测试入口。
 */
import { describe, expect, it } from '@ohos/hypium';
import { formatBytes, formatEv, formatMs } from '../../main/ets/util/format';

export default function formatTest() {
  describe('formatReadout', () => {
    it('formats milliseconds', 0, () => {
      expect(formatMs(2131)).assertEqual('2.1 s');
      expect(formatMs(999)).assertEqual('999 ms');
    });

    it('formats bytes', 0, () => {
      expect(formatBytes(818344004)).assertEqual('780 MB');
    });

    it('formats exposure', 0, () => {
      expect(formatEv(0.35)).assertEqual('+0.35 EV');
      expect(formatEv(-0.2)).assertEqual('-0.20 EV');
    });
  });
}
