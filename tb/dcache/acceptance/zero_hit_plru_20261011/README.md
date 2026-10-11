# ZERO-hit Model 修复与回归

2026-10-11。修复的是 Model 对当前 CVW 替换策略的预测；没有把本轮 WB/FETCH
mismatch 定性为第二个架构数据错误。此记录不是完整 S4/kill/mutation 验收。

## 修改

原 Model 在 ZERO hit 完成时 touch 命中 way。当前 RTL 的数据写入使用命中 way，
LRU 更新却使用操作开始前的 allocation candidate：优先 first invalid，否则由
PLRU 选择。本次明确采用该实现策略作为参考模型的替换契约。

Model 的 `pending.way` 继续记录数据目标，新增 `pending.lru_way` 保存独立预测的
ZERO history candidate。候选在修改 shadow valid/tag/data 之前锁存；完成 ZERO
时更新该候选的 PLRU。ZERO miss 的 dirty victim WB 规则保持一致。
预测只使用 Model 的 shadow/PLRU；原逐笔类型、地址、数据、ownership 和计数检查保留。

`+DC_MODEL_TRACE` 可选打印每个请求的 hit、数据 way、ZERO LRU way、PLRU、
逐 way 元数据与完整 bus plan，并在首错可能退出前打印实际 BUS 与原预期队首。

同时在当前工作树纳入先前已批准的 HitLineDirty 一行修复：
`|(HitDirtyWay & HitWay)`，对应上游 PR #1971；未改变 per-way dirty producer。

## 原触发点的动态证明

seed 1 / set 3 / rounds 1 / ops 64 / pool 8 / pipe 1：新旧计划的前 27 笔逐字段一致。

- op 25：ZERO hit way 1，独立预测 `zero_lru_way=2`，PLRU 完成后为 `001`。
- op 27：LOAD `33bc70b156f0e8` miss，Model 选择脏 way 0。
- Model 在总线开始前生成 `[WB 3d556c800fb0c0, FETCH 33bc70b156f0c0]`。
- 实际 WB 和 FETCH 的类型、地址均逐笔匹配，后续 LOAD 数据比较通过。
- 整轮 138 REQUEST = 138 COMPLETE；UVM_ERROR/FATAL=0，各 pending/plan 队列为 0。

planner 使用同一已修正策略，因此第 27 笔之后的地址选择/总计数可能变化；没有声称
完整旧 138 笔流保持不变。首错的 ZERO 和 LOAD 触发操作均保留。

## VCS18 实测

| 组 | 实际结果 |
| --- | --- |
| 随机修复回归 | 9/9 PASS；8044 请求全部完成，其中主体混合随机操作 6208 次；无 UVM/SVA 错误 |
| 主体 CMO 语义 | 15/15 命中；默认压力流为 14/15，空组起手的随机流补齐 ZERO miss/all-invalid |
| 旧 acceptance | 36/36 正例 PASS；2 个 checker 负例按原规则检出；GROUP=89.88% |
| SV01 双边 | 独立 SV 与 UVM 的各 6 条轨迹一致，数据/地址/相对周期门禁通过 |
| S3 | 17/17 PASS；13 项旧断言义务通过，14 个目标 cover 均有实际命中 |

随机配置：原 seed 1；seeds 1–4 各 4 rounds × 256 ops，随机选择 set 与初态；
另外空组、部分 invalid、满组 clean、满组 dirty 初态各 2 rounds × 256 ops。
各流仍由现有六种原子操作生成；没有引入十四条场景配方。
all-invalid 主体语义本轮仅命中一次，15/15 表示语义命中，不表示压力或交叉覆盖收敛。

各次 VCS18 版本门禁通过，分阶段 compile/elaboration RC=0；环境设置
VCS_USE_MALLOC=1、VCS_TARGET_ARCH=linux64，清除 VCS_ARCH_OVERRIDE。
常驻 UVM 用例复用同一不可变源码的 VCS18 构建，各 simv run 的目录、RC、日志与 VDB 独立。
SV01 两边分别重新编译/展开。URG 同时加载 design DB 和对应 test DB，负例不进入正常合并。
完整本机编译输入 manifest 与已编译快照逐字节一致。

## 源码和证据

Git 导出基线：`331b0a215b56ede1a109020b7ff3b642e3fcfb3a`，包含实际工作树修改。
Source manifest：`7ab64e613645b065045bf6d2d49a7f0928aa864706730afa9c76f4cc4fc4b07d`。
[verification.json](verification.json) 保存汇总、核心源码 hash、coverage 和 equivalence 门禁。

Guest：`/home/vcs/projects/cvw_zero_plru_fix_20261011_001`。
最终输出：`out/random_fix_001`、`out/acceptance_parallel_002`、`out/s3_parallel_002`。
完整日志、VCD、trace、报告及源码保存在本机 `out/zero_plru_fix_20261011_001/`；
完整 VDB 保存在 guest。旧 acceptance 的 25 个已通过结果在同源码下继续使用；
切换并行时中断的 run 不计 PASS，剩余用例在新目录完成。
首次并行脚本遇到共享目录创建竞争；该次 suite 状态为失败，已完成的 12 个独立
worker 结果各自通过。修复调度脚本后，只补缺失用例，并按完整 38-run matrix 重新
检查 coverage/轨迹门禁；中断/失败调度产物保留，未把它们改写为成功状态。

本轮未重跑历史临时 kill/reset fixture、旧 bug 时序参考或 S3 RTL mutations；
本表不将它们纳入新的 PASS。用户既有 COV/monitor 注释及其他修改未纳入提交。

在 CentOS 桌面 Terminal 启动已修版本 GUI：

```bash
bash /home/vcs/projects/cvw_zero_plru_fix_20261011_001/repro_gui.sh
```

DVE Console 输入 `run`。脚本自动使用 VCS18、启用 Model 诊断、创建新的日志/波形目录。
