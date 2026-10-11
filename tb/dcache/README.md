# D-cache 1B 交接与验收清单

更新：2026-10-11。**S1B/S2/S3 已验收；当前准备 S4 CMO/合法 kill。**

单 set CMO random 初版已接入 `dc_cmo_random_test`，使用参数化初态、连续混合操作和
独立语义覆盖；入口及边界见 [CMO_RANDOM.md](CMO_RANDOM.md)。本次按用户要求未编译或仿真，
不计为 S4 验收，未加入旧 acceptance/S3 矩阵。

## Sequence / test 分组

| 分组 | sequence 目录 | test 目录 | 内容 |
| --- | --- | --- | --- |
| 公共 | `sequences/common/` | `tests/common/` | sequence 基类；`dc_test` 基类兼默认 SV01 入口 |
| SV01 | `sequences/sv01/` | 复用 `tests/common/dc_test.sv` | 原始双 LOAD 基线 |
| S1B | `sequences/s1b/` | `tests/s1b/` | LOAD/STORE、eviction/refetch、FLUSH_ALL；S2 继续复用 |
| S3 | `sequences/s3/` | `tests/s3/` | pipeline sanity、H1/H2 |
| S4 | `sequences/s4/` | `tests/s4/` | CMO 分段发射基类、单 set 初始化与随机流 |

类名和 `UVM_TESTNAME` 不变；package include 和 `files.f` 保持基类先于派生类。
S4 的 planner/scoreboard 仍在 `infrastructure/`，所有 sequence 类均位于 `sequences/`。

S3 实现与实际证据见 [S3 报告](S3_REPORT.md)：16 个定向配置加调度 sanity、
36 个底座正例、2 checker 负例、SV01 双边对照与 2 个隔离 RTL mutation。
H1/H2 正常和负例均有真实 VCD 特征图；生产 RTL 未修改。新增 per-set assertion
扩大了全局 ASSERT 分母，原断言义务逐条核对，原 verdict 与当前门禁重判均保留。

2026-09-23 的检查精简当时按用户要求未运行 EDA 回归：合并重复断言、删除 STORE 后的 Model 自检、
将 drain 与场景计数分离，并按预定 checker 检出而非固定报错数量判定负例。
当时只完成 Python 判定器测试及历史日志解析兼容性检查。2026-10-03 已针对当前 SV 源快照重新动态验证，见上述 S3 报告。

依据 [DEBUG_LOG.md](DEBUG_LOG.md) 的 `1B completion regression — 2026-09-22`：
VCS18 新建工作库编译/展开成功；36 次正常运行全部 RC=0、UVM_ERROR/FATAL=0、assertion failures=0，
事务/比较计数匹配且 pending/plan 清零；两个 06E 负例均由指定 checker 检出。
正常覆盖合并 36 runs，ASSERT=100%、GROUP=89.88%，关键 cover property 5/5 命中。
验收仅对应日志记录的源快照与 manifest（`19debf9` 基线加当时注释），不自动覆盖后续修改。
S2 已用入库统一入口复现 36 正例＋2 负例，并补齐 SV01 双边轨迹证据；
结果与产物索引见 [S2 验收记录](S2_ACCEPTANCE.md)。S2 剩余工作为 0。
两级 E/M 最小调度已完成 VCS18 sanity 验收，接口见 [PIPELINE_SCHEDULING.md](PIPELINE_SCHEDULING.md)。

原 [S3 独立实施建议](../../Dcache验证平台S3阶段建议.md) 保留规划依据；实际结果以 S3 报告为准。

## 入口与范围

- 唯一活动 UVM 源清单：[files.f](files.f)，顶层 `dc_top`。
- 未指定 `+UVM_TESTNAME` 时运行 `dc_test`（SV01）。
- LOAD、STORE、FLUSH_ALL 与四类 CBO 的串行路径已接通；CBO pipeline、ADDRESS_SETUP 保持、E-only 取消、首沿 M kill、运行中 reset/epoch 入口见 [S4 infrastructure 接口](S4_INFRASTRUCTURE.md)。新增入口默认关闭，正式 S4 场景、SVA、COV 由用户完成。
- CBO 沿用 [CMO 时序参考](CMO_BFM_TIMING.md) 的实际 posedge 完成资格；`require_e_reuse` 可禁止补准备周期掩盖 H4/H5。ZERO hit 的 PLRU 策略与同组其他 dirty 行导致的额外写回仍保持独立检查，未修改 Model 来迎合 RTL。
- Model 的 `expected_mem` 与 responder 的 `backing_mem` 独立维护。
- monitor 只发布 raw event；SCB 检查事务和数据，COV 记录出现过的路径。
- 当前仅支持单 CPU operation、单 bus transaction 在途，以及测试开始时 reset。
- 活动 UVM/VCS18 统一入口：`python scripts/dcache/run.py --suite acceptance --out out/<新目录>`。
  使用与复跑说明见 [runner 文档](../../scripts/dcache/README.md)，环境复核见 [S2 验收记录](S2_ACCEPTANCE.md)。
- `scripts/run_cache_tb.ps1` 是历史教学 TB 入口，不是本 UVM/VCS18 流程。

## 本轮补齐的收尾项

1. Driver 消费 `gap_cycles`，在本次操作结束后插入额外 idle cycles。item 的 soft 默认值为 0，
   保持包括未显式约束该字段的 SV01/B01 在内的原有时序。后续请求仍走原 BFM 的安全准备周期。
2. SCB 分别记录实际执行的 LOAD 数据比较、WB 整行比较次数，结束时与场景期望核对。
3. `DC_SUMMARY` 输出 CPU、STORE、FLUSH、FETCH、WB、beat、ACK、比较次数及 pending/plan 状态。
   比较次数包含失败的比较，摘要不是 PASS 标志；必须同时检查 UVM/SVA 的错误结果。
4. env 在 check phase 再检查 responder idle，并逐字节核对两份外部内存的已访问地址并集；
   未初始化地址按 `initial_byte()` 解释，不把 actual 数据写回 Model。
5. SVA 补 CPU stall 期间请求字段保持、有限服务下 64 周期内 ACK，以及关键前件的 cover property。
   CPU 完成 toggle 允许 BFM 正常撤销请求；bus ACK 周期允许地址切到下一笔事务。
6. 在已有 B01 中增加只相差 bit55 的高 tag LOAD 和低 tag survivor 复读，不增加 test 类。
7. SCB 保留最近 16 个 raw event 的值快照，在有 UVM 错误的 report phase 输出 `DC_HISTORY`。
   记录 cycle、kind、op_id/bus_id、地址及 set/tag/word、beat/data；提前 fatal 可能到不了 report phase。

没有修改 DUT 或缓存预测语义。仅 B01 增加上述两次 LOAD，SV01 及其他场景配方/计数保持不变。

## 正常场景及期望计数

以下为场景期望值，已由 2026-09-22 正常回归逐 run 核对匹配。CPU 列同时适用于 request/complete。

| 阶段 | UVM_TESTNAME | CPU | STORE | FLUSH | FETCH | WB | WB beat | ACK | LOAD 比较 | WB 整行比较 |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| SV01 | `dc_test` | 2 | 0 | 0 | 1 | 0 | 0 | 1 | 2 | 0 |
| B01 | `dc_s1b_test` | 5 | 0 | 0 | 3 | 0 | 0 | 3 | 5 | 0 |
| B02 | `dc_s1b02_test` | 25 | 12 | 0 | 1 | 0 | 0 | 1 | 13 | 0 |
| B03 | `dc_s1b03_test` | 11 | 2 | 0 | 2 | 0 | 0 | 2 | 9 | 0 |
| B04A | `dc_s1b04a_test` | 11 | 0 | 0 | 6 | 0 | 0 | 6 | 11 | 0 |
| B04B | `dc_s1b04b_test` | 8 | 1 | 0 | 5 | 1 | 8 | 6 | 7 | 1 |
| B04C | `dc_s1b04c_test` | 11 | 2 | 0 | 6 | 1 | 8 | 7 | 9 | 1 |
| B05 | `dc_s1b05_test` | 15 | 3 | 2 | 6 | 3 | 24 | 9 | 10 | 3 |

B06 复用 B03、B04B、B04C，不增加新的功能 sequence。
所有正常测试已通过基类 `wait_for_drain()` 等待 SCB 完成及 responder idle，再 drop objection。
LOAD/STORE watchdog 为 64 周期，FLUSH 为 8192，序列结束后的 drain 为 64。

## 等待参数与覆盖验收

基准为 `(0,0,0)`。另外四组为 `(2,0,0)`、`(0,1,0)`、`(0,0,2)`、`(2,1,2)`，
顺序均为 first/gap/last；通过 `+DC_FIRST_DELAY`、`+DC_BEAT_GAP`、`+DC_LAST_DELAY` 设置。
详细时序和参数见 [1B06_AB.md](1B06_AB.md)。64 周期的总线有界完成断言覆盖这些固定配置；
增大自定义延迟前须一并评估断言和 operation watchdog 的预算。

最小 EDA 矩阵：8 个基准场景，加 B03/B04B/B04C 各自的 4 个非零等待变体，共 20 个场景配置。
已完成基准 seeds 1–3 共 24 runs，延迟变体 seed 1 共 12 runs，总计 36 runs；详见 DEBUG_LOG。

功能覆盖见 [1B06_D.md](1B06_D.md)：原 STORE mask/word、CPU path、WB source×beat、
FLUSH zero/one/multi、代表 set、delay profile。delay 在 start-of-simulation 采样最终 responder 配置。
跨 run 合并 delay bins；不要求单次 run 全覆盖，也不要求补齐 STORE×WB_FETCH 或 one-WB FLUSH。

SVA 的 `cover_bus_request`、`cover_cpu_stall`、`cover_wb_service`、
`cover_ack_with_wb_beat`、`cover_bus_ack` 记录关键检查是否被触发。
尾延迟 run 的最后 beat 不必和 ACK 同拍；该 cover 可由 baseline 覆盖。

## 已完成的 EDA 验收与后续复现门禁

仅允许 VCS/Verdi `O-2018.09-SP2`，VCS 根目录固定为：

```text
/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2
```

由既有 EDA 流程使用该目录下的绝对工具路径，运行前检查 `vlogan -ID`、`vcs -ID`。
`vlogan/vcs/simv/urg` 均设置 `VCS_USE_MALLOC=1`，清除 `VCS_ARCH_OVERRIDE`，设置 `VCS_TARGET_ARCH=linux64`；
沿用 VCS18 的私有 work library、`synopsys_sim.setup`、UVM DPI 及分阶段编译/展开适配。

- 当前完整 source revision 的 compile/elaboration 成功。
- 上述正常矩阵 UVM_ERROR/UVM_FATAL 均为 0、无 SVA `$fatal`，进程正常结束。
- 计数及实际比较次数符合表格；pending/plan 为空，responder idle，外部内存核对无错误。
- B05 的 set63/way3 尾部、flush 后 hit 和第二次零 WB 有实际结果。
- B01 中 `TEST_LOAD_ADDR` 与仅 bit55 不同的地址不发生 tag/内存别名，低 tag 复读仍命中。
- 延迟 run 中 WB beat7→ACK→FETCH 不丢失、不重复，ACK metadata 归属正确。
- 功能 coverage、assertion/cover property 报告已导出，并按 source revision 合并。

每个运行至少记录：`test, source_revision, seed, first_delay, beat_gap, last_delay,
process_rc, UVM_ERROR, UVM_FATAL, assertion_failures, DC_SUMMARY, log_path, coverage_path`。
[DEBUG_LOG.md](DEBUG_LOG.md) 的 2026-09-22 记录提供本次 S1B 验收证据和 guest 产物路径。
既有 PASS 只适用于对应源快照；S2 应固化 manifest、逐 run 结果与报告索引，不能仅按最新 HEAD 追认。

## 06E：两个独立的 expected-fail 入口

不新增 testcase 类，直接复用既有场景。普通回归不传 `DC_CHECKER_FAULT`，两个开关默认均为 0。
每次运行只选择一种故障，且只注入一次：

| 既有场景 | 额外 plusarg | 注入位置 | 必须观察到的 checker 结果 |
|---|---|---|---|
| `+UVM_TESTNAME=dc_test` | `+DC_CHECKER_FAULT=expected_byte` | 第一次 LOAD 比较的局部 expected 副本 byte0 翻转一位 | `DC_SCB` 的 `Load mismatch` |
| `+UVM_TESTNAME=dc_s1b04b_test` | `+DC_CHECKER_FAULT=drop_wb_beat` | SCB 忽略第一笔 WB 的 beat3 | `DC_SCB` 的 beat order/count 或 WB 整行 mismatch |

第一个入口不修改 Model/cache/memory；第二个入口在 SCB 内丢弃一次输入处理，不修改 monitor
发布的对象，COV 仍收到完整 raw events，responder 仍采集并写回完整行。没有 DUT 故障注入。

`DC_INJECT` 仅记录注入发生，本身不是 checker 成功检出的证据。选错场景导致未注入会报错，
未知参数或同时开启两种故障会 fatal；这些配置错误不能算 expected-fail 验收通过。
应核对预定 `DC_SCB` 错误文本、op/bus 归属和注入日志，不依赖进程返回码单独判断
（UVM_ERROR 不保证进程非零退出）。记录 `injected_fault/expected_checker/observed_checker`。
负例的错误日志及 coverage 与正常回归分开存放，不纳入正常零错误结果或覆盖率合并。
两项已于 2026-09-22 独立运行并检出：expected_byte 为 1 个 UVM_ERROR，drop_wb_beat 为 7 个 UVM_ERROR，均无 UVM_FATAL；二者 RC 均为 0，已按预定诊断验收。

## 与早期建议的差异和仍未完成的项目

本清单以随后逐步确认的 04/05/06A～D spec 为准，避免把 2026-09-07 建议中的全部扩展
误写为已经实现：

- 06E 两个最小故障注入入口已实现且检出通过，负例日志/VDB 与正常回归隔离。
- COV 按后续 06D 明确采用 raw event history，没有增加 Model 结果端口、way 覆盖或大 cross。
- 没有为每个 STORE 场景追加清理 flush；保留已确认的配方和计数。结束核对针对外部 memory，
  不要求所有 resident dirty line 清零；B05 独立检查实际 flush 语义。
- 未引入早期建议中的显式 E/M 双槽记录；按后续阶段边界保留串行地址准备/额外 gap 入口，
  不把它们表述为相邻 E/M 发射已实现。
- S2 的统一 runner/结果组织及复现验收已完成；相邻 E/M、外部 Stall、CMO 和在途取消仍归 S3/S4。

S1B 已按后续确认的范围完成动态验收；早期建议中的扩展不因此视为已实现。S2 已完成工程整理与统一入口复现，S3～S5 负责后续功能及覆盖扩展。

## 活动源码盘点

S2 验收快照的最新逐文件统计见 [active_sources.tsv](acceptance/s2_20260922/active_sources.tsv)：
32 个活动 SV 文件、4014 行。以下保留为 `59d84b0` 历史盘点。

`59d84b0` 的 `tb/dcache` 下共有 32 个 `.sv`，均由 `files.f` 直接或经 package include 引入。
共 3974 物理行（包含注释/空行，末行无换行也计一行），不含 DUT、UVM 库、历史教学 TB；
未纳入并行编辑中的未提交文件内容。此统计用于盘点，不作为功能完成率或行数配额。

| 目录 | 文件与物理行数 |
|---|---|
| infrastructure | `dc_cfg_pkg` 128；`dc_cov` 352；`dc_cpu_agent` 32；`dc_driver` 81；`dc_env` 58；`dc_event` 24；`dc_if` 227；`dc_item` 24；`dc_mem_responder` 241；`dc_model` 594；`dc_monitor` 186；`dc_scb` 951；`dc_sva` 113；`dc_top` 66；`dc_uvm_pkg` 30 |
| sequences | `dc_base_sequence` 10；`dc_s1b02_sequence` 63；`dc_s1b03_sequence` 69；`dc_s1b04a_sequence` 51；`dc_s1b04b_sequence` 63；`dc_s1b04c_sequence` 73；`dc_s1b05_sequence` 76；`dc_s1b_sequence` 48；`dc_sv01_sequence` 34 |
| tests | `dc_s1b02_test` 40；`dc_s1b03_test` 38；`dc_s1b04a_test` 38；`dc_s1b04b_test` 40；`dc_s1b04c_test` 40；`dc_s1b05_test` 41；`dc_s1b_test` 37；`dc_test` 106 |
