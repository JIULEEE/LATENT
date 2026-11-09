/**
 * 做什么：首页行式网格的行数据源（给 `LazyForEach` 用）。
 * 依赖谁：services/projectStore 的 ProjectMeta。
 * 被谁用：pages/S1Home.ets。
 *
 * 为什么不是直接用 @Local 数组做 ForEach：Scroll 里的 ForEach 会把 50 张卡的 Image 全部挂载，
 * Image 一挂载就解码（与是否可见无关），preview.jpg 是 1600 长边 ≈7.7MB/张。LazyForEach 必须挂在
 * 一个实现 IDataSource 的对象上，由它把「数据变了」翻译成 onDataReloaded，而不是靠数组重建。
 */
import { ProjectMeta } from '../services/projectStore';

/** 行数据源：一行 = 若干张卡（每行几张由 S1Home.columns 决定，折叠/展开会变；这里只管存取与通知）。 */
export class RowDataSource implements IDataSource {
  private rows: ProjectMeta[][] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): ProjectMeta[] {
    return this.rows[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) this.listeners.push(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const at = this.listeners.indexOf(listener);
    if (at >= 0) this.listeners.splice(at, 1);
  }

  /**
   * 整表替换：首页的变更粒度就是「重读整份列表」（导入 / 删除 / 从编辑器返回）。
   * 用 reload 而不是逐行 add/delete：行是「切片」出来的，删中间一项会改变其后所有行的内容，
   * 逐行通知只会把不一致的中间态暴露给 LazyForEach。
   */
  setRows(next: ProjectMeta[][]): void {
    this.rows = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  /**
   * 行键：把整行的 id 都拼进来。
   * 为什么不用「行首 id」：删掉第 3 项后行首会变成下一张，其后每一行的键都变 → 全部行重建、图重新解码。
   */
  static keyOf(row: ProjectMeta[]): string {
    let key = '';
    for (let i = 0; i < row.length; i++) {
      key += `${row[i].id}:${row[i].updatedAt};`;
    }
    return key;
  }
}
