/**
 * 做什么：在 S0 与 S2 之间传递首帧 PixelMap/读数，不放进响应式字段。
 * 依赖谁：@kit.ImageKit、model/types。
 * 被谁用：EditorVM（写入）、S2Editor（读取）。
 */
import { image } from '@kit.ImageKit';
import { RenderReport } from '../model/types';

export class FrameStore {
  private static pixmap: image.PixelMap | null = null;
  private static report: RenderReport | null = null;
  private static logPath: string = '';

  static set(pixmap: image.PixelMap | null, report: RenderReport | null, logPath: string): void {
    FrameStore.pixmap = pixmap;
    FrameStore.report = report;
    FrameStore.logPath = logPath;
  }

  static getPixelMap(): image.PixelMap | null {
    return FrameStore.pixmap;
  }

  static getReport(): RenderReport | null {
    return FrameStore.report;
  }

  static getLogPath(): string {
    return FrameStore.logPath;
  }
}
