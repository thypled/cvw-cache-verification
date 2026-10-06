# S4 infrastructure 接口与审查记录

日期：2026-10-06。范围是现有验证平台的 infrastructure；正式 S4 sequence/test、
SVA、COV 由用户完成。基础设施回归不能替代 S4 的功能、历史机制及覆盖验收。

## 审查结论

| S4 需要的能力 | 原有缺口 | 本次处理 |
| --- | --- | --- |
| 串行 CBO 完成 | BFM/Model/SCB 已接入，但 SCB 总比较次数仍把 CBO 算作 LOAD | 单独配置并计数正常完成的 CBO |
| H4/H5 的立即后继 | pipeline 只接受 LOAD/STORE，不能兑现 CBO 完成沿的后继读取 | 复用原有 E promise，增加 CBO 驱动及完成分派 |
| 防止准备周期掩盖 H4/H5 | 自动修复未就绪的 E 读取可能让后继数据最终正确 | 可选 `require_e_reuse`；缺少真实读取或同沿交接就失败 |
| ADDRESS_SETUP 中有限 Stall | 现有 `stall_cycles` 从 ACCESS 开始，仅适用普通 hit | 单独增加 `cbo_stall_cycles`，作用后再保持 ADDRESS_SETUP |
| E-only 取消 | 已预告的地址必须被消费，无法撤销 | `cancel_e_preview` 撤销地址 promise，不创建 CPU 请求 |
| 首次作用沿的 M kill | 没有独立终结事件，Model 会兑现被取消的操作 | REQUEST 后发布 CPU_KILL；独立取消 pending prediction |
| 在途 reset | monitor 没发 RESET，driver 继续等待旧 done，ID 会重复 | 单次 RESET、epoch、驱动等待终止、复位后重新准备地址 |
| reset 时部分 bus 终止 | 原计数假定每个请求均完成、每笔 WB 都进行整行比较 | 区分 CPU/bus reset 终结；完整 WB 仍做八拍及整行检查 |
| 交接/取消后的 cold LOAD | responder 在 negedge 可能接收旧 M 与新 SRAM 读结果组成的半周期假 miss | 已资格完成的 CPU 边沿不再接受该旧 M 的组合请求 |

以下改动不引入：另一套 driver/shadow cache、virtual sequencer、预测字段注入 raw event、
随机 kill 时点、传输中普通 kill、AHB 接受协议、DUT 行为修改、通用 reset 调度器。
它们不解决这次 S4 已列出的必要入口，或超出当前明确的合法窗口。

Responder 已符合整行 ACK 提交和 reset 丢弃未提交数据的约定；保留其状态机和内存提交规则。
仅补充 BUS_IDLE 接受资格：上个 posedge 已允许当前 CPU 操作完成时，不在撤销/替换 M 的
negedge 接受其半周期组合 miss。繁忙的 CBO/WB/FETCH 边沿仍可按原时序服务。
不增加 S4 runner/test 名称或计数配方：当前没有对应的正式用户场景。

## 驱动接口

默认所有新增 item 字段为 0，保留原有串行请求及 S3 普通 hit 的调度。

| `dc_item` 字段 | 用法 |
| --- | --- |
| `pipelined=1` | LOAD/STORE/四类 CBO 均可进入现有单 M、单 E 地址槽 |
| `e_preview_valid/e_preview_addr` | 当前 M 发布下一请求的 E 地址，完成沿确认 tag/data 的真实读取 |
| `require_e_reuse=1` | 放在必须紧接前驱的 item 上；前驱读未就绪或交接已经错过时直接报 `DC_PIPE_REUSE` |
| `cbo_stall_cycles=0..3` | 仅 CBO 使用；CacheStall 下降且 CacheCommitted 为 1 后，于 negedge 开始保持，释放后再经过完成 posedge |
| `stall_cycles=0..3` | 原 LOAD/STORE ACCESS hit 保持；CBO 必须为 0 |
| `cancel_e_preview=1` | 当前 item 确实提供 E preview，但完成后撤销 promise；下一 item 可改为其他地址 |
| `kill_before_effect=1` | 只在已准备好的 pipeline 请求发射 negedge 同时拉高 FlushStage/InvalidateFlushStage；首次作用 posedge 后撤销 |

E preview 仍要求 `gap_cycles=0`。首沿 kill 不与 E preview 或外部 Stall 混用。
FLUSH_ALL 不进入 pipeline/普通 kill；运行中 reset 可以终止它。

CBO ZERO 固定 `WriteData='0`、`ByteMask='1`，其他 CBO 的无关写字段为 0；
四类 CBO 均使用 CacheRW=00。Monitor 在请求的同一个 #1step snapshot 检查编码，
并检查 ZERO 的零数据和完整 mask。

Driver 保留原 `pipe_requests/adjacent_handoffs/setup_bubbles/held_cycles` 含义，
新增 `cbo_ready_edges/cbo_held_cycles/e_cancel_count/kill_count/reset_abort_count`。
正式场景可核对这些计数；它们不是 DUT 行为期望，也不进入 raw event。
`reset_abort_count` 记录 driver 所持 item 的等待被 reset 打断，包含完成后尚未结束的 gap；
CPU 请求是否被 RESET 终结，单独由 SCB 的 `cpu_reset_count` 记录。

## 取消、复位与实际事件

首沿 kill 必须满足 CacheCommitted=0、没有 bus pending、CacheBusRW=00、没有 ACK/service。
Monitor 不隐藏不合法的 bus 引脚活动；窗口不合法就报告 `DC_KILL_WINDOW`。
同一采样中的新请求按 REQUEST → KILL 发布，不产生正常 COMPLETE。
Model 只删除该请求的尚未兑现的计划，不改变 shadow/PLRU/expected_mem；
已经发生过总线完成的 pending 不允许取消。

`vif.runtime_reset()` 是运行中复位入口：

1. 等一个 mon_cb 上升沿采样结束，再延后 1 ps 提出 reset 并撤销 CPU 字段。
2. 前一个 negedge 的 ACK 已进入旧 epoch；下一个 negedge responder 看到 reset。
3. reset 保持三个采样上升沿，随后在 negedge 释放。

启动复位仍使用原 `reset_the_dut()`。不在 ACK 所在 negedge 用另一个并发进程直接拉 reset。
Driver 在 reset 断言时结束所持 item 的驱动等待，清除 E promise，且只调用一次 item_done；
reset 释放后才驱动下一 item，不发布旧 done。
在 `get_next_item()` 等待期间发生的 reset 也会撤销 E promise，不要求恰有一条活跃 M。

每次 reset 持续期间只发布一次 RESET。启动 epoch 为 0；每次运行中 reset 增加 1。
CPU/bus event 均携带 epoch，bus 使用开始时锁存的 epoch、op_id、bus_id、地址。
SCB 拒绝旧 epoch 事件。RESET 先计数未终结工作，再清 pending/计划和缓存状态。
`expected_mem` 和 responder `backing_mem` 均保留已 ACK 的写回；未 ACK 的部分写回被丢弃。

## SCB 配置与结束义务

旧配置仍可使用。新增配置默认 0：

| 字段 | 期望 |
| --- | --- |
| `expected_cbo_count` | 正常完成的 CBO 总数 |
| `expected_kill_count` | 被首沿 kill 终结的 CPU 请求数 |
| `expected_cpu_reset_count` | RESET 终结的未完成 CPU 请求数 |
| `expected_bus_reset_count` | RESET 终结的未 ACK bus 请求数 |
| `expected_reset_writeback_count` | 上项中的 WB 数，含八拍已收齐但还没有 ACK 的 WB |
| `expected_reset_count` | 运行中 reset 次数，启动复位不计入 |
| `expected_store_req_count` | 默认 -1，沿用 `expected_store_count`；有取消/reset STORE 时单独配置请求数 |
| `expected_flush_req_count` | 默认 -1，沿用 `expected_flush_count`；FLUSH_ALL 被 reset 时单独配置请求数 |

`expected_store_count/expected_flush_count` 仍表示正常完成数量。
`expected_fetch_count/expected_writeback_count` 表示实际开始的 bus 数，包含随后被 reset 的 bus。
`expected_wb_beat_count` 表示实际服务拍总数，包含 reset 前的部分拍，必须由场景独立给定。

LOAD 比较次数 = expected_cpu_done_count − STORE 完成 − FLUSH_ALL 完成 − CBO 完成。
完整 WB 整行比较次数 = expected_writeback_count − expected_reset_writeback_count。
完整 WB 的逐拍编号、八拍数量、数据和 ACK 比较仍保留。

结束时同时要求：CPU 请求 = COMPLETE + KILL + RESET 终结；bus 请求 = ACK + RESET 终结；
SCB/Model/monitor/responder 无 pending，driver 无未消费的 E promise，外部内存一致。
原 `DC_SUMMARY` 格式保留；新增 `DC_S4_SUMMARY` 报 epoch 和 CBO/kill/reset 终结计数。

## 继续暴露的设计差异

ZERO hit 时数据 way 与 PLRU touch way 可能不同；当前 Model 仍 touch 数据 way。
CLEAN/FLUSH 对目标 clean、同 set 其他 dirty 的情形可能多一次 WB；Model 仍只按目标 dirty 预测。
本次不修改这两项策略，不改 DUT，也不放宽 extra-WB 检查。
S4-03 用户场景可能因此报出明确的差异，应先决定设计约定再处理；不能改总计数掩盖。

## 本次仿真证据

见 [仿真证据摘要](acceptance/s4_infra_20261006/README.md) 及 DEBUG_LOG.md 的 2026-10-06
S4 infrastructure 条目。12 项临时完整 UVM 检查、26 个原有 CBO 时序场景、旧 acceptance
和 S3 均已在本次最终源码快照下重新仿真通过。正式场景、SVA/COV 与完整 S4 验收
不在本次交付范围内；这里只记录实际运行的基础设施回归及其源码快照。
