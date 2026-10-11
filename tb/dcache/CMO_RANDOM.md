# 单 set CMO random 初版

2026-10-11：代码已接入，**按用户要求未运行 SV 编译或仿真，也未新增正确性测试套件**。
不是 S4 验收或覆盖率达标声明。既有 S1B/S2/S3 PASS 不适用于这次新增源码。

## 运行入口

新入口是 UVM 的 `dc_cmo_random_test`，已经加入 `tb/dcache/files.f`。
本次不修改 Python runner、判定器或测试脚本。后续在独立 Linux guest 快照中完成
VCS18 版本门禁及 files.f 编译/展开后，可直接选择该 UVM test（本次没有执行）：

```sh
./simv +UVM_TESTNAME=dc_cmo_random_test +ntb_random_seed=1 \
  +DC_RANDOM_SET=3 +DC_RANDOM_ROUNDS=4 +DC_RANDOM_OPS=256 \
  +DC_RANDOM_POOL=8 +DC_WAVE
```

只允许使用 VCS18，遵守 AGENTS.md 的绝对安装路径、版本门禁、环境、分阶段构建和
独立 coverage DB 约定。可用 `+DC_FIRST_DELAY=2 +DC_BEAT_GAP=1 +DC_LAST_DELAY=2`
改变 responder 等待；仍需遵守现有 watchdog 范围。没有加入旧 acceptance 或 S3 矩阵，
当前 Python runner 的 `--test` 列表也未扩展。`+DC_WAVE` 保存整个 run 的 `dc_history.vcd`。

| plusarg | 默认及范围 |
| --- | --- |
| `DC_RANDOM_ROUNDS` | 4；1～64 段 |
| `DC_RANDOM_OPS` | 256；每段 1～4096 条主体操作 |
| `DC_RANDOM_POOL` | 8；每组 5～32 条不同 tag |
| `DC_RANDOM_SET` | -1 每段随机选组；或固定 0～63 |
| `DC_RANDOM_VALID` | -1 随机；或固定 0～4 条有效行 |
| `DC_RANDOM_DIRTY` | -1 在有效行中随机；固定值要求显式 valid 且 dirty≤valid |
| `DC_RANDOM_PIPE` | 1 使用 E preview；0 使用现有串行 BFM |

例如 `+DC_RANDOM_VALID=4 +DC_RANDOM_DIRTY=4` 固定满组全脏初态；
`+DC_RANDOM_VALID=0 +DC_RANDOM_DIRTY=0` 固定空组初态。它们控制初态，不指定下一条 CMO。
UVM 日志记录有效配置和完整计划操作流；运行时应另保留 seed、命令及源快照。

## 组成与状态归属

- `dc_init_set_sequence`：固定本段 set，生成不同 tag，真实 LOAD 建立 clean 行，
  对随机子集 STORE，再以随机 hit 历史改变 PLRU。默认 65% 选择满组，否则均匀选择
  0～3 条有效行；dirty 数量在 0～valid 间选择。访问和写入顺序、数据、word、mask 都变化。
- `dc_set_random_sequence`：混合 LOAD/STORE/CLEAN/FLUSH/INVAL/ZERO；在 resident、
  曾访问但已离开的 history、尚未访问的 fresh 候选间选择。池是有限工作集，fresh
  耗尽后继续回访/替换，而不是强行新增地址。每段重新随机 tag，扩大跨段地址空间。
- 本段结束后随机顺序读取用过的池内地址，每行八个 word。这些 PROBE 请求单独统计，
  不计入主体压力/语义覆盖。它们检查最终可观察状态，不保证检出之前已被合法覆写或丢弃的值。
- 重用旧 set 时，根据 planner 的驻留记录发送真实 INVAL 清空有效行。这个 INIT 阶段
  可以合法丢弃 dirty 数据；不是 FLUSH_ALL，不写 DUT 内部状态，不全局 reset，不重置 PLRU。
  所有段共享连续的 cache/内存历史，启动仅 reset 一次。

生成与发射分开：`dc_cmo_stream` 用**现有 dc_model 的私有实例**推演完整请求流，
调用其已有 begin/complete_bus/finish 接口得到后继状态和总 FETCH/WB 期望。
没有另写 cache 算法，不读取 DUT，也不推进运行中 SCB 的 Model。
planner 使用的本地 dc_event 仅用于调用已有 Model API，不发布到 monitor 分析端口；
其本地序号不充当实际 op_id。实际 ID 仍由 monitor 分配。

每段 build 完成后固定 E 地址承诺，再发射。随机主体及追读使用 pipeline，
CBO 的后继设置 require_e_reuse；结构性的 STORE→LOAD bubble 仍由原 driver 处理。
随机 1/8 的 CBO 请求使用 1～3 拍 ADDRESS_SETUP 保持。INIT 串行，段边界不留下 E promise。
本版不包含 kill、运行中 reset、FLUSH_ALL、错误注入或普通 ACCESS 外部保持。

## 权重与检查

基准操作权重为 LOAD 20、STORE 30、INVAL/CLEAN/FLUSH 各 10、ZERO 20。
不满组时 LOAD/STORE 各加 20；dirty 少于两条时 STORE 加 25；全脏时 CLEAN 加 30。
管理类 CMO 偏向 resident（75%），分配类偏向 miss（resident 40%）；脏行不足的 STORE
偏向 resident（75%）。另保留 15% 从整个池选择地址。所有值都是初始策略，不是验收阈值。

`dc_cmo_random_scb` 仅在新 test 中通过 factory 替换原 dc_scb。基类只增加 write 的
virtual 声明，旧测试的实例、期望计数和逐笔行为不变。
新类先核对实际请求是否与已生成操作流一致，再调用原 SCB 完成所有 ownership、总线、
数据、终结及 drain 检查。固定总计数来自发射前 reference plan，绝不从实际完成量回填。

每个 REQUEST 在 live Model 更新之前快照 hit/dirty、occupancy、victim 和 PLRU，
只在该请求正常 COMPLETE 且尚无 UVM 错误时采样语义。Model 分类与实际 WB/FETCH
轨迹分开保存。新 test 设置首个 UVM_ERROR 结束，避免错误后的状态分歧继续贡献覆盖。
ZERO 的数据目标与替换历史对象分开预测：hit 时写零到命中 way，LRU 则按当前
CVW 的规则更新操作开始前的候选 way（first invalid 优先，否则由参考 PLRU 选择）。
Model 只使用自己的 shadow/PLRU，不读取 DUT victim/history，也不按实际 WB 回填计划。
clean 目标的 dirty 判定只归约命中 way，避免同组其他 dirty 行引发 extra-WB。

## 覆盖与日志

`semantic_cg` **只统计随机主体**，包含 15 个具名语义 bin：

| bin ID | 含义 |
| --- | --- |
| 0～2 | CLEAN miss / hit clean / hit dirty |
| 3～5 | FLUSH miss / hit clean / hit dirty |
| 6～8 | INVAL miss / hit clean / hit dirty |
| 9～10 | ZERO hit clean / hit dirty |
| 11～12 | ZERO miss 全组 invalid / 部分 invalid |
| 13～14 | ZERO miss 满组 clean victim / dirty victim |

这保留原来的十四项并补充部分 invalid。occupancy、dirty 数、other-dirty、选中 way、
PLRU history 单独记录；没有建立包含大量不可能组合的全交叉。

- `DC_RANDOM_CONFIG`、`DC_RANDOM_INIT`：配置及每段初态。
- `+DC_MODEL_TRACE` 可选输出逐请求 Model hit/data-way/LRU-way/PLRU、逐 way 元数据、
  完整 bus plan，以及实际总线与原预期队首；总线诊断在首错可能终止前打印。
- `DC_RANDOM_PLAN`：发射前独立推演的总计数。
- `DC_RANDOM_ITEM`：完整已计划操作流（phase 0=INIT、1=RANDOM、2=PROBE），包括字段及交接承诺。
- `DC_CMO_BIN`：每个语义的 INIT/RANDOM/PROBE 完成量。
- `DC_RANDOM_SUMMARY`：分阶段完成量、主体实际 cache-only/FETCH-only/WB-only/WB+FETCH 路径、语义命中数。
- `DC_RANDOM_PAIR`：主体中前后完成的操作组合；这是操作顺序，不声称两者间没有准备 bubble。
- `DC_PIPE_SUMMARY`：原 driver 的真实 adjacent/setup 计数（主体和追读合计）。
- 原 `DC_SUMMARY`、`DC_S4_SUMMARY` 继续输出。后续实测仍须保留 UVM/SVA、RC、
  source manifest；合并 URG 时仍须同时加载 design DB 和 run DB。

SCB 沿用原有逐笔检查和结束计数检查。
**本版不强制 15/15；零错误不表示语义覆盖或压力目标已经收敛。**
未命中的 bin 在 UVM 日志中以零计数保留。

## 边界与后续

单 set 局部语义可以复用，但共享读地址 mux、旁路和 E/M 控制不具备这种简化。
本版各段串行、有准备边界，不能替代 CMO 的双 set 连续交接测试，也不声称全 64 组覆盖。
先观察真实运行中的首错、语义空洞及主体 WB/FETCH 密度，再调权重或增加双组序列。

本次没有新增或保留 Python 修改、脚本测试或 UVM 自测套件。
首版交付时未使用 SV 编译器，彼时 VCS18 兼容性与动态行为待实测。
2026-10-11 已完成 ZERO-hit Model 策略修复的 VCS18 回归：9 个随机 runs、
旧 acceptance、SV01 双边和 S3 均通过；范围、源 hash 和实际覆盖见
[修复回归记录](acceptance/zero_hit_plru_20261011/README.md)。
