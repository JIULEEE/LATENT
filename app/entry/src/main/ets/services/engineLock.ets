/**
 * 做什么：引擎 native 会话的模块级互斥（v0.48.2 M9）。
 * 依赖谁：无。
 * 被谁用：`viewmodels/EditorVM`（编辑器生命周期）、`services/batchExport`（批量开图）。
 *
 * 为什么需要：native 会话是全局单例。编辑器退出（closeSession）与批量 runBatch
 * 同时开/关会话时，后者的 open 可能落到前者已销毁的会话上，表现为「批量第一张必失败」
 * 或编辑器回来黑屏。UI 层的 `bulkBusy` 只在首页生效，挡不住这条竞态。
 *
 * 语义：同一时刻只允许一个 owner。同一 owner 重复 acquire 是幂等的（编辑器重建会反复
 * open/close，但 owner 生命周期从 beginOpen 到 closeSession，不在中间释放）。
 */
const NO_OWNER = '';

class EngineLock {
  private owner: string = NO_OWNER;

  /** 抢锁；成功（或本来就是自己持有）返回 true，被别人占用返回 false。 */
  acquire(owner: string): boolean {
    if (this.owner === NO_OWNER || this.owner === owner) {
      this.owner = owner;
      return true;
    }
    return false;
  }

  /** 释放；只有当前 owner 能释放，避免晚到的调用把别人的锁清掉。 */
  release(owner: string): void {
    if (this.owner === owner) this.owner = NO_OWNER;
  }

  isBusy(): boolean {
    return this.owner !== NO_OWNER;
  }

  currentOwner(): string {
    return this.owner;
  }
}

export const engineLock: EngineLock = new EngineLock();
export const ENGINE_OWNER_EDITOR = 'editor';
export const ENGINE_OWNER_BATCH = 'batch';
