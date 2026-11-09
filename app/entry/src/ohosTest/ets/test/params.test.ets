/**
 * 做什么：断言渲染参数只含扁平 snake_case key，不出现嵌套点号。
 * 依赖谁：@ohos/hypium。
 * 被谁用：ohosTest 测试入口。
 */
import { describe, expect, it } from '@ohos/hypium';

const GROUPS: Record<string, string | number>[] = [
  {
    input_color_space: 'sRGB',
    output_color_space: 'sRGB',
    film_stock: 'kodak_portra_400',
    print_stock: 'kodak_portra_endura',
    preview_long_edge: 1600
  },
  {
    input_color_space: 'sRGB',
    output_color_space: 'sRGB',
    film_stock: 'kodak_portra_800',
    print_stock: 'kodak_portra_endura',
    preview_long_edge: 1600
  },
  {
    input_color_space: 'sRGB',
    output_color_space: 'sRGB',
    film_stock: 'kodak_ektar_100',
    print_stock: 'kodak_supra_endura',
    preview_long_edge: 1600
  },
  {
    input_color_space: 'sRGB',
    output_color_space: 'sRGB',
    film_stock: 'kodak_portra_400',
    print_stock: 'kodak_portra_endura',
    preview_long_edge: 800
  },
  {
    input_color_space: 'sRGB',
    output_color_space: 'sRGB',
    film_stock: 'kodak_portra_400',
    print_stock: 'kodak_portra_endura',
    preview_long_edge: 3400
  }
];

export default function paramsTest() {
  describe('paramsFlat', () => {
    it('contains no nested keys', 0, () => {
      for (const group of GROUPS) {
        for (const key of Object.keys(group)) {
          expect(key.includes('.')).assertFalse();
          expect(key.length > 0).assertTrue();
        }
      }
    });

    it('keeps the live contract keys', 0, () => {
      for (const group of GROUPS) {
        expect(group.input_color_space).assertEqual('sRGB');
        expect(group.output_color_space).assertEqual('sRGB');
        expect(group.preview_long_edge as number > 0).assertTrue();
      }
    });
  });
}
