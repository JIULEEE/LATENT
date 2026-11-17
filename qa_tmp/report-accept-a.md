# LATENT 真机验收 · 第一段（非编辑器流程）

- 包：`engine-ohos/dist/LATENT-v0.36.0-arm64-sign.hap`
- 目标机：`2NP0224A10015764`（HBN-AL00，1260×2844 px，1vp = 3.375px）
- 纪律：不碰模拟器 `127.0.0.1:5555`（另一子代理占用）；`app/**`、`engine-ohos/**` 只读。

## 0. 设备状态（阻塞）

| 时间 | `hdc list targets` | 备注 |
|---|---|---|
| 20:32 | `2NP0224A10015764 USB Offline` | 首次查询即 Offline |
| 20:33 起 | 仅 `127.0.0.1:5555` | 真机条目彻底消失 |
| 20:35–20:39 | 仅 `127.0.0.1:5555`（每 10s 轮询，日志 `qa_tmp/_devpoll.log`） | 未恢复 |

补充证据：`Get-PnpDevice -PresentOnly | ? FriendlyName -match 'HDC|HUAWEI|Pura'` → **空**，
即 USB 链路在 Windows 侧已不存在（不是 hdc server 枚举问题）。
另起独立 server（`hdc -s 127.0.0.1:18711 start/list targets`）同样枚举不到设备，
因此**没有**执行 `hdc kill`（避免打断占用模拟器的另一子代理）。

→ 安装、启动、dump、截图、导出拉回全部无法执行。以下每项的“真机”列为 **BLOCKED**，
“静态”列为代码侧取证（只读 grep / 阅读，非运行结果）。

（进度：0/7 项完成真机验证；设备恢复后立即补跑并回填。）
