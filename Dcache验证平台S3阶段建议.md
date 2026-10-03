# Wally Dcache S3 阶段实施建议

> 2026-10-03 状态更新：S3 已按既定范围完成。实际代码、VCS18 结果、隔离突变和波形见 [S3 验收报告](tb/dcache/S3_REPORT.md)。以下原规划/历史记录保留，不作为当前未完成状态。


更新日期：2026-09-22。提取仓库基准：`d392c2c`（S2 runner 与验收证据已入库）。

关联：[总验证计划](Dcache验证平台建议.md)、[S1B 历史建议](Dcache验证平台1B阶段建议.md)、
[S2 验收记录](tb/dcache/S2_ACCEPTANCE.md)、[活动入口](scripts/dcache/README.md)。

**本文为 S3 的实施建议，不是已完成实现或 bug 复现报告。** 本轮只核对本地 RTL/TB、
历史修复 diff 和现有验收范围；没有修改 RTL/TB，没有编译、仿真或新增 PASS 声明。
以下新增文件名、配置字段和 suite 名均为建议，落地后再更新入口说明。

## 1. 本阶段目标与边界

S3 要交付两个历史缺陷机制的验证闭环：

1. **H1：dirty 同址更新旁路。** 在实际 dirty 更新的关键周期直接检查旁路结果，再通过
   模型预测的 dirty eviction/refetch 检查写回与数据完整性。
2. **H2：外部 Stall 下的 LRU 地址选择与历史隔离。** 在 M 阶段保持 set S、E 阶段预备
   set T 的合法窗口中检查 LRU 读地址、授权写入与后续 victim，防止不同 set 的历史混用。

固定 64 sets × 4 ways × 64-byte line、64-bit word、56-bit PA，VCS/Verdi 只用
`O-2018.09-SP2`。复用现有四路 shadow cache/tree-PLRU、独立两份内存、SCB 和八拍 responder。
基础 LOAD/STORE/FLUSH_ALL 不重做；S1B/S2 已验收结果作为回归底座。

本阶段新增的是合法相邻时序、有限外部 Stall、局部时序 checker、定向配方和触发证据。
不引入多 M 请求在途、多 bus outstanding、完整 LSU/CPU、AHB VIP、另一套模型或另一种几何。
CMO、kill/epoch、在途 reset、H3～H5 归 S4，全 set/word/byte 的系统性覆盖收敛归 S5。
S3 要覆盖四个 way 的命中与 dirty eviction，但不扩展成全 set×way×mask×等待笛卡尔积。

当前 RTL 已含 H1/H2 的修复机制。因此正常工作的预期是“当前版 PASS”；检出能力通过
隔离副本中的最小历史机制突变验证。没有运行证据前，不承诺完整历史版本在 VCS18 下必然复现。

## 2. 当前起点：沿用什么，缺少什么

S2 已完成 36 个正常 runs、两个 checker 自测、SV01 双边轨迹与覆盖报告归档。
正常平台有 32 个 SV 文件；4014 行是含现有未提交注释的验收快照统计，不是开发额度。
本次不将工作区现有注释、历史日志或对话文件纳入新实现。

| 部分 | 已有交付 | S3 增量 |
| --- | --- | --- |
| `dc_item/dc_if/dc_driver` | 串行 LOAD/STORE/FLUSH_ALL；默认 0 的额外 `gap_cycles`；安全地址准备 | 显式 E 预备/M 当前事务的最小调度、受控 Stall 与相邻交接，默认关闭 |
| `dc_monitor/dc_event` | 独立 CPU/bus context，op_id/bus_id，锁存 ACK metadata，实际 WB service 标记 | 适配同一观察拍的旧请求完成/新请求开始，保留正确完成数据与归属 |
| `dc_model/dc_scb` | 四路 PLRU、字节合并、bus plan、整行 WB、drain/结束计数 | 复用预测；增加新配方计数和必要的独立预测结果发布，不把 DUT victim 当期望 |
| `dc_sva` | 接口约束、stall 字段保持、有限 bus 完成与 cover property | 每 way dirty forwarding、LRU 地址/存储更新局部检查与非空触发覆盖 |
| `dc_cov` | raw-event CPU path/WB/set/delay 等覆盖 | 单独的 H1/H2 trigger/check bins；预测 way 与实际事件关联，避免冒充 raw event |
| `scripts/dcache` | S2 固定矩阵、严格判定、snapshot/manifest、VDB 隔离 | 注册 S3 case/预期计数/有限 Stall 脚本；新增隔离 RTL mutation 的独立 expected-fail 分支 |

**`gap_cycles=0` 仍会经过旧 BFM 的安全准备周期，不等于背靠背发射已经实现。**
当前 driver 只处理一个 item；当前 monitor 先处理 begin 再处理 done；runner 的 test 名和计数
也仍是 S1B 固定表。S3 必须显式处理这些差异，不能只加两个 sequence 就宣称完成。

## 3. 历史依据与本地适用性

| 课题 | 原始修复证据 | 当前落点 | 本阶段主 checker |
| --- | --- | --- | --- |
| H1 | [8a4868ac57e79c4b06b083dde0e8f3b854c7422f](https://github.com/openhwgroup/cvw/commit/8a4868ac57e79c4b06b083dde0e8f3b854c7422f)，2024-11-12 | `cacheway.sv` 的 `dirty` always_ff；同 set 更新时将 `SetDirtyWay` 转发到 `Dirty` | 下一采样点的 dirty 旁路关系；SCB 验证后续写回数据 |
| H2 | [3137fd7db207472d09ff44bf455f43c831d10a61](https://github.com/openhwgroup/cvw/commit/3137fd7db207472d09ff44bf455f43c831d10a61)，2024-11-11 | `cache.sv` 的 `AdrSelMuxSelLRU/CacheSetLRU`；`cacheLRU.sv` 的独立读、转发及存储路径 | 合法 Stall 窗口的 LRU set 选择、按授权更新，以及后续独立 victim 检查 |

本轮核对了两个 GitHub 提交页面及父仓库本地历史 diff。H2 历史补丁使用 `CacheSetTag2`
命名，本地已改为 `CacheSetLRU`；应迁移其机制，不机械套用旧补丁行号。H1 提交还改了
cache simulator/logger，本阶段只关注 dirty RTL 修复。以下触发配方和矩阵是结合当前代码
提出的工程建议，不是历史作者给出的原始完整系统测试。

本地核对入口：
[cacheway](src/cache/cacheway.sv)、[cache](src/cache/cache.sv)、[cacheLRU](src/cache/cacheLRU.sv)、
[cachefsm](src/cache/cachefsm.sv)。外部协议参考本地父仓库 `src/lsu/lsu.sv` 与
`src/ieu/controller.sv`：前者连接 `NextSet`/M 地址与外部 Stall，后者保留 store 后接 load
的 `StoreStallD`。这些是设计依据，不成为 runner 的父仓库编译依赖。

## 4. 实施顺序与每一步的交付

| 步骤 | 实施内容与文件边界 | 小阶段退出条件 |
| --- | --- | --- |
| S3-00 机制与时序表 | 记录 fix SHA、当前源码摘要、触发前置条件、固定地址/访问历史、mutation diff 设计 | 每个课题有明确 trigger、一个主 checker、指定 expected-fail 原因；时序表区分采样前/NBA 后 |
| S3-01 最小相邻调度 | `dc_item/dc_if/dc_driver`，必要的 monitor 同拍处理；新增小型调度 sanity 配方 | 相邻两次 hit 不串数据/ID；同拍 done/begin 按序；有限 Stall 不重复退休；legacy 默认轨迹和计数不变 |
| S3-02 H1 | 建议 `dc_s3_h1_sequence/test`、独立 dirty bind checker、H1 bins | 四个 way 的同/异 set 窗口真实命中；每个目标行经模型指定历史被逐出；dirty/data 两层检查通过 |
| S3-03 H2/PLRU | 建议 `dc_s3_h2_sequence/test`、`dc_s3_plru_sequence/test`、LRU bind checker、H2 bins | Stall 同/异 set 对照、释放、S/T 后续替换通过；至少一个历史区分 tree-PLRU 与 true LRU |
| S3-04 历史机制突变 | 仅在独立 guest snapshot 应用两个小 patch；扩展 runner 的 mutation 判定 | 修复版通过、M_H1/M_H2 分别被预定 checker 检出，触发证据与源码/patch 哈希齐全 |
| S3-05 阶段收口 | 固化 S3 矩阵、计数、覆盖/证据索引，更新 README/DEBUG_LOG | S2 底座和全部 S3 正例通过；负例隔离；S3 必达 bins 闭合，提交并交接 S4 |

每步完成后先报告该步修改、验证、commit/push，再进入下一步；不以大重构一次性替换现有平台。
默认修改 TB/脚本，生产 RTL 保持原样。若当前修复版出现真实 RTL 缺陷，先给出最小合法复现和
根因，再作为独立修复范围处理，不用改模型或放宽 checker 把失败压下去。

## 5. E/M 调度、Stall 与事件归属

### 5.1 最小入口

建议在既有 item 上增加默认关闭的 timing profile，以及原始激励字段
`e_preview_valid/e_preview_addr`、有限 `stall_cycles`；字段最终命名在 S3-01 冻结。
预备地址属于下一条实际事务的刺激，不包含 expected_hit/expected_way/expected_victim。
第一版可由定向 sequence 为当前 item 提供下一地址，driver 在接收下一 item 时核对相符，
并记录 E 地址是否已经经过有效的 SRAM 采样边沿；不把“引脚上放过地址”当作“预读已生效”。

只保存一个 M 当前事务和一个 E 预备槽。E 槽未晋升时不产生 CPU_REQUEST，不更新 Model，
不消耗 monitor 的 op_id。不得在尚未 `item_done()` 时再次调用同一 sequencer 的
`get_next_item()`；也不得提前 `item_done()` 假称当前事务已完成。
相邻模式应在旧事务实际完成后消费下一 item，复用已完成的 E 预读；sequence 缺项、
地址不符或预读未就绪必须报告配置/调度错误或显式走合法准备流程，不能静默破坏契约。

legacy profile 保留现有 BFM 行为和 `gap_cycles` 默认值。S3 模式才使用新调度。
先做相邻 LOAD hit→LOAD hit 和 STORE→STORE；STORE→LOAD 保留 controller 要求的结构冒险
bubble。不要用非法零间隔 store→load 构造“历史 bug”。

### 5.2 明确采样边沿

相邻模式不能直接沿用“下一 negedge 随手读 ReadDataWord”的做法：在 E/M 异 set 时，
中间 posedge 的 SRAM 更新可能已把输出切到下一 set。建议把 M 完成资格与实际返回数据
在**允许前进的 posedge 之前**用 clocking `input #1step` 一起锁存，在随后 negedge
发布完成 sideband/推进 M，并保持 sideband 中的原 M 地址和数据。具体时序由 S3-01
逐周期核对；不得在驱动新 PAdr 后再采旧 LOAD 返回值。

| 时点 | M 当前事务 | E 预备事务 / 采样要求 |
| --- | --- | --- |
| 准备 | 尚未开始 M 请求 | NextSet 指向 S，经过一个有效数组读取边沿 |
| 发射 | 驱动 M 的 S 地址、操作和写字段，记录一次 begin | NextSet 可指向下一请求的 T；记录预备状态 |
| 有限外部 Stall | 保持 M 引脚，不退休；总线仍按自身协议运行 | E 槽保持；只有实际允许的数组读取才记为预读完成 |
| 释放/完成边沿 | 使用边沿前的 M 数据/ready 判定并锁存；不能因刚撤销 Stall 就立即宣告完成 | 该边沿可能读取 T，必须与旧 M 返回采样区分 |
| 后续 negedge | 发布旧 done；条件满足时晋升下一 M、发布新 begin | 若没有有效预读或存在结构冒险则保留必要 bubble |

`Stall` 是外部输入，`CacheStall` 是 DUT 输出，不能短接。Stall profile 第一版只在已知
hit 的 ACCESS 窗口保持 1 或 3 个周期；每个脚本必须释放。refill/WB 的固定延迟仍由 responder
负责，不能用 `Stall` 冒充 bus delay。现有 64-cycle watchdog 必须把新增有限保持算入预算，
先保持短脚本，不简单调大到掩盖死锁。

### 5.3 同拍事件顺序

当前 monitor 是 begin→bus→done，直接开放相邻模式会覆盖旧 active CPU context。
S3-01 必须先快照全部接口采样值和旧 ownership，再按事务因果发布：旧 bus 的末拍/ACK
先归旧 bus，旧 CPU_COMPLETE 先清旧 pending，然后才发布新 CPU_REQUEST，以及属于新请求
的 bus 起始。不得把 ACK 当拍的新 CacheBusAdr 当成旧事务地址。

同一观察拍的新请求和旧完成都出现时，SCB 必须先完成旧 Model 操作，再建立新计划；
这样相邻 STORE 后继请求才能看到正确的 shadow 状态。bus ACK→FETCH 仍保持已有独立
bus metadata 和去重规则，不能为了排序额外制造/丢弃事件。诊断增加必要的 E/M slot、
采样 cycle、op_id/bus_id 和 profile；保留每个事件独立对象、按值保存 history。

## 6. H1：dirty 旁路配方与检查

### 6.1 刺激和后续数据闭环

定义 `line(set, tag) = (tag << 12) | (set << 6)`。建议取 S=3、T=7，
S 的四行 A0～A3 用 tag `0x10～0x13`，T 的四行 B0～B3 用 `0x20～0x23`。
按顺序 cold LOAD 填入四个 invalid way；映射由已知 invalid-first 规则和独立 Model 建立。
所有 dirty 相关读 set/way 都先完成合法初始化，因为 DirtyBits 本身不靠 reset 清零。

对每个目标 way w 分别执行：

1. 准备四路均 valid、目标 Aw 为 clean 的已知状态。四个子场景独立初始化，避免前一段替换历史泄漏。
2. STORE hit Aw，选一个 word 写入可辨识数据，使用非零部分 mask；再用不同 word/数据做
   第二次写入，便于最终整行比较证明字节保持。同 set 变体 E 预备 S 的后继 STORE，
   异 set 变体 E 预备已就绪 T 的后继 STORE；均须由新调度真实消费。
3. H1 主检查在首次 clean→dirty 的边沿就生效。特别记录旧 dirty=0、新值=1，
   防止只命中“已经 dirty 再写 1”的无区分力窗口。
4. 最后一次访问 Aw 之后，按独立四路树规则访问同组 sibling `A(w xor 1)`，
   再访问另一半树 `A(w xor 2)`，使 Aw 成为下一 victim；中间不再访问 Aw。
   若使用 LOAD，保留 STORE→LOAD 所需 bubble。
5. LOAD 新 tag X，使 Aw dirty eviction。SCB 检查 WB 地址、8 个实际 beat、整行数据、
   ACK→FETCH 顺序。随后 refetch Aw 并核对修改字节和未修改字节。

第 4 步是四路策略：touch w、touch(w xor 1)、touch(w xor 2) 后，下次 tree-PLRU victim 为 w。
本文用独立树规则进行了手算/短脚本核对；这不是动态仿真结果。组未满、尚未建立历史或
中途额外触碰 Aw 时，不能仍声称下一 miss 必须逐出 Aw。

### 6.2 局部 checker

建议新增只读 `dc_s3_dirty_sva.sv`，bind 到每个 cacheway，固定诊断 ID，例如
`S3_H1_DIRTY_FORWARD`、`S3_H1_DIRTY_OTHER_SET`。它观察内部 raw 状态用于断言，
不向 Model 注入期望数据，不改变 `dc_event` 的含义。

在 posedge 采样 update 条件 `CacheEn && (SetDirtyWay || ClearDirtyWay) && !FlushStage`：

- 同 set：下一采样点的 Dirty 应等于上一采样点的 SetDirtyWay。
- 异 set：下一采样点的 Dirty 应等于上拍读 set 的 DirtyBits 值，不能转发写 set 的新值。
- 无更新但 CacheEn 有效：按已知、已初始化的读 set 检查 Dirty 的正常读取。

使用采样前值与 `$past`/显式快照，做好 reset/首拍保护和已知状态保护；不能在 NBA 前后
混用值。历史窗口至少命中一次 0→1；dirty victim 被新 clean 行 refill 后的 1→0 更新
也应被同一 checker 覆盖。若该清零窗口未触发，复用 FLUSH_ALL 补受控案例，不引入 CMO。

较晚的数据写回通过不能代替旁路检查：错误 Dirty 可能在后续重复读中被“修好”，
真正的相邻窗口仍然曾经错误。反过来，局部断言通过也不能替代整行 WB/读回检查。

## 7. H2：Stall 下 set 历史隔离与独立 PLRU

### 7.1 有区分力的前缀

S/T 都填满四个 way，并按需要把候选行置 dirty，使最终 victim 通过真实 WB 地址可见。
置 dirty 会更新历史，因此所有 dirty 准备完成后，必须重新执行明确的 LOAD hit 历史，
不能直接假设还保留 cold-fill 后的 PLRU 状态。

采用抽象位序 `(root,left,right)`，位指向较久未用的分支，得到下列候选：

| set | 预热后显式 hit 历史 | 进入触发窗口前的独立树状态 |
| --- | --- | --- |
| S | 0,1,2,3,0 | (1,1,0) |
| T | 0,1,2,3,1 | (1,0,0) |

随后 M 保持对 S 的 way3 的 LOAD hit，E 预备 T 的下一 LOAD，施加有限 Stall 并释放。
正确历史在 S 的该访问后为 `(0,1,0)`，下次 victim=way1；如果错误地使用 T 的旧树
更新 S，就可能得到 `(0,0,0)`，victim=way0。该例用于把“地址不同”变成可观察的结果差异；
波形仍须证明实际命中了目标窗口，不能仅凭访问列表推断触发成功。

释放后实际执行 T 的预备请求，再分别对 S/T 制造新 tag miss，逐次更新独立模型并核对
WB 地址/整行数据。T 的期望必须包含真实执行过的后继访问；“T 不被污染”不等于
“后来合法访问了 T 也要求它完全不变”。读回保留行，确认数据和 tag 没有串组。

### 7.2 Stall 检查的对象

建议在独立 `dc_s3_lru_sva.sv` 中分层检查：

1. 普通 D-cache、无 FlushCache/SelHPTW/CMO/kill 的目标窗口内，Stall=1 时
   CacheSetLRU 应选择 M 的 PAdr set，而不是 E 的 NextSet。配套记录 E/M 异 set 命中。
2. 对每个被观察 set 的 LRUMemory，以 `CacheEn && LRUWriteEn`、写地址和 reset/有效
   invalidate 条件判断更新授权。未获授权的 set 存储保持；授权时按独立四路树算法核对。
3. 区分 LRUMemory 与 CurrLRU/BypassedLRU。当前 CurrLRU 是无使能寄存器，Stall 下
   仍可能因读/旁路刷新；不能写“Stall 时整个 LRU 不变”。同一 hit 重复 touch 的幂等性
   也不能被误报为多条 CPU 事务。
4. 最终 victim 由行为 Model 预测，再由实际 WB 地址/后续 hit/miss验证；不能读 VictimWay
   后反填 Model。局部断言允许只读观测实际 VictimWay/HitWay，但它们始终是被检查对象。

建议固定主要诊断 ID：`S3_H2_LRU_SET`、`S3_H2_LRU_WRITE`。H2 mutation 优先由地址
选择断言捕获；若使用 nonfatal 收集继续观察功能后果，仍需保留第一处失败，不能仅看最终退出码。

### 7.3 区分 tree-PLRU 与 true LRU

单独保留一个清晰的配方：四路均 valid，执行 way 历史 `0,1,2,3,0` 后制造第五 tag miss。
此时 tree-PLRU victim=2，true LRU victim=1。为让观察可判定，可提前置 dirty，再重新建立
上述历史，检查实际 WB 地址。源码里的 victim 数值不能来自 DUT 层次读取。

模型仍是原 `dc_model`，不新增 true-LRU 黄金模型；只将该手算反例作为其独立校验向量。
S3 的四个 way 命中/dirty eviction 由 H1 四 way 配方及 H2 结果共同闭合，不强求每个 H2
Stall/profile 与四 way 做全交叉。

## 8. 建议的最小定向矩阵、计数与覆盖

以下是待实现配置，不是已有 test。建议三个 test 类承载 H1、H2、PLRU，多 case 参数复用，
不为每行复制一个 test 类。

| case | 配置数 | 主要目的 |
| --- | ---:| --- |
| H1_EQ_w0～w3 | 4 | 同 set 更新，四个 way clean→dirty、dirty eviction/refetch |
| H1_NEQ_w0～w3 | 4 | 写 S/读 T 的不同 set 对照，防止无条件旁路串组 |
| H2_CONTROL | 1 | E/M 异 set、无外部 Stall 的合法控制组 |
| H2_SAME | 1 | E/M 同 set、Stall=3，确认单纯保持不会误报 |
| H2_DIFF_1 / H2_DIFF_3 | 2 | E/M 异 set，分别保持 1/3 cycles，触发独立 LRU 地址选择 |
| H2_SWAP | 1 | 交换 S/T 角色并重建有区分力前缀，排除只对一个 set 正确 |
| PLRU_DISTINGUISH | 1 | 第 7.3 节的 tree-PLRU/true-LRU 区分历史 |

先跑以上 14 配置，responder `(first,gap,last)=(0,0,0)`、seed=1。
再为 H1_EQ_w0 与 H2_DIFF_3 各加 `(2,1,2)` 一组，合计 **16 个 S3 正常配置**。
这些都是定向刺激，不为增加 run 数机械重复大量 seed；只有实际引入随机因素时再扩大 seed。
bus delay 变体主要检查后续 WB/ACK/refill，不替代外部 Stall 的 trigger。

每个 case 在实现时先冻结操作清单和预期 `CPU/STORE/FETCH/WB/beat/ACK/LOAD_compare/WB_compare`，
再登记到 runner。由于 prefix、脏化、后继请求及 refetch 都计入事务，本文不提前编造具体计数；
最终实现必须有逐 case 的明确数值，不能从本次 DUT 日志反推期望或只要求“大于零”。

| 必达覆盖 | 采样来源和关闭条件 |
| --- | --- |
| H1 同/异 set 更新 | bind 记录实际更新边沿；同 set 0→1、1→0 和异 set已知对照均命中 |
| H1 四 way hit/dirty eviction | Model 独立预测 way，与 SCB 匹配成功的真实 hit/WB 关联；0～3 各有证据 |
| H2 Stall × E/M set 关系 | 实际信号观测，不按 sequence “打算施加 Stall”计命中；控制/同 set/异 set/释放都有记录 |
| H2 有区分力历史 | S/T 预期树不同，目标窗口命中，后续两个 set 的 victim/数据检查完成 |
| PLRU 区分 | 既定访问历史和 expected victim=2 被实际替换证实 |
| 每个新 assertion 的前件 | cover property 或等价计数非零；总分高不能替代关键前件命中 |

预测结果如需送 COV，使用明确的 Model/SCB 结果通道/值快照，与 raw monitor 事件分开；
不要给 `dc_event` 加 expected_hit/expected_victim。保留原有 COV，不把其 GROUP=89.88%
机械作为加入新 covergroup 后的唯一门槛。新增必达 bins 按清单关闭，观察 bins 单列解释。S2 原有组的必达要求继续保留；
新历史组在 legacy profile 中禁用或单独报告，runner 按组/清单判断，避免新组的未触发
bins 拉低总百分比而使旧 acceptance 误报失败，也不能借此跳过旧必达检查。

## 9. 隔离历史机制突变与 expected-fail 判定

| mutation | 仅在独立副本中的变更 | 配对正例和预定检出 |
| --- | --- | --- |
| M_H1_NO_DIRTY_FORWARD | `cacheway.sv` 保留 DirtyBits 正常写入和默认读取，仅移除同 set 的 Dirty 新值旁路 | 至少 H1_EQ_w0 的 clean→dirty 窗口；`S3_H1_DIRTY_FORWARD` 必须命中 |
| M_H2_NO_STALL_LRU_SELECT | `cache.sv` 的 LRU 地址选择仅移除 `Stall` 项，保留独立 mux 及其他控制 | H2_DIFF_3；`S3_H2_LRU_SET` 必须命中，局部状态/最终 victim 偏差作为补充 |

M_H2 是针对本地命名与接口的机制突变，不是把整个历史提交回退；M_H1 也不回退无关 logger。
正常源码与两个 mutation 各用独立 project/work library/output/VDB，保存 patch、base hash、
mutated hash 和实际执行 filelist。必须确认修改确实被编译，不能沿用已有 simv。
不在主工作树改 DUT、反复 checkout 历史版本或使用 force 信号。

正常版和 mutation 使用相同 case、刺激和 checker；每次只开一个 mutation，旧的
`DC_CHECKER_FAULT` 必须关闭。S1B 的两个 checker 自测检验的是 checker 自身，不能替代
S3 的 RTL 机制突变；两类负例分别存放。

expected-fail 的成功条件是：版本/compile/elaboration 成功、指定 trigger 有证据、
随后出现预定 checker ID及匹配的 set/way/cycle，其他环境错误不构成检出。
断言 `$fatal` 可能早于 UVM report phase，因此该分支可接受缺少最终 DC_SUMMARY，
但必须有触发记录和精确诊断；超时、许可证失败、编译错误、泛化的非零 RC 一律不能冒充成功。
S3 normal、两个 RTL mutation 与旧 checker-fault 的结果规则显式分开，不放宽旧正常门禁。

如果当前 VCS18 下 mutation 仍通过，先检查是否为无区分力数据/历史、漏触发或 checker
采样错位；仍不能检出则记录“未复现/未检出”与原因，不能宣布课题完成。
不靠伪造 expected 值让 mutation 变红，不默认扩大到 CPU/SoC 来补单元测试证据。

## 10. 回归入口、证据和退出条件

复用 S2 `run.py/check.py`，建议新增显式 `s3`/`s3-mutation` suite 和 case 字段；实现前
当前 CLI 不支持这些名字。原 `acceptance` 保留 S2 的 36 正例、2 checker 负例、SV01 双边
对照含义。新增 test/case 的 source manifest、filelist/include 闭包和预期计数一起注册；
不要使用“未知 test 跳过计数检查”的兼容方式。

若新增 probe 文件放入 infrastructure，它就纳入正常源码清单和统计；若单独放目录，
runner 的 build/filelist/manifest 明确纳入，不能成为未追踪的临时层次访问脚本。
继承 VCS18 双版本门禁、私有 WORK/DPI、`VCS_USE_MALLOC=1`、清除 `VCS_ARCH_OVERRIDE`、
`VCS_TARGET_ARCH=linux64`。覆盖继续在 elaboration/simv 启用，URG 加 design DB，负例不合并。

建议执行次序：每个增量先跑对应定向用例和必要底座 smoke；S3-05 再跑完整 S2 acceptance
与 16 个 S3 正常配置、两个隔离 mutation。不把所有开发试跑都重复成完整回归。
常规回归采用稀疏监测，只在完成、明确失败或需要处理的问题时汇报，不逐 run 轮询/播报。

每个 H1/H2 证据包至少包含：

```text
bug_id, fix_sha/source_url, applicability, source_manifest, mutation_patch/hash,
case_id, seed, CPU timing/Stall script, responder delays,
compile/elab RC, run RC, UVM/SVA counts, primary_checker,
trigger cycle/set/way, observed diagnostic, operation/bus trace,
expected/observed counts, drain state, log/VDB/report paths
```

正常验收还应有关键窗口的小段波形或逐周期信号摘录，能对应 E/M 地址、Stall、CacheEn、
dirty/LRU 更新条件和 op/bus 归属。只为目标窗口开波形，不默认保留每个 seed 的全程巨量 dump。
诊断和 coverage 证明发生过什么；独立 Model/SCB/局部断言负责判断对错。

S3 退出条件：

1. 默认 legacy 行为保持，S2 acceptance 再次通过；新 profile 的预读、完成采样、结构冒险
   和同拍事件排序有定向证据，正常计数明确、pending/plan 排空、responder idle。
2. 当前修复 RTL 下，全部 S3 正常配置零 UVM/SVA 错误；四个 way 命中和 dirty eviction
   均发生，H1/H2 必达 bins 和 assertion 前件闭合。
3. tree-PLRU 与 true LRU 区分配方通过；S/T 后续替换与数据检查符合独立模型。
4. M_H1/M_H2 各自以相同刺激被预定 checker 检出；记录为“历史机制 mutation 复现”，
   除非另有完整旧版本实测，不写成“原始 CPU 历史 bug 已完整复现”。
5. DEBUG_LOG、场景清单、source manifest、计数/报告索引和使用文档已提交；没有未解释失败，
   正常/负例 coverage 隔离。S3 通过不要求 GROUP 或代码覆盖达到 100%。

## 11. 代码组织、交接与建议开工点

优先复用现有类，新增文件限于 H1/H2/PLRU 配方、必要的只读局部 checker，以及最小脚本配置。
不增加 virtual sequencer、通用乱序事务框架、全功能 bus VIP 或第二套 shadow cache。
正常排版、注释和诊断保留；不设置行数配额，不用代码行数推算完成率。

交给 S4 的是：已验证的 E/M 预备与采样契约、有限外部 Stall、同拍 ownership、稳定事件格式、
独立预测/检查分层和历史 mutation 证据流程。S4 再扩 CMO/合法 kill；不要在本阶段提前添加
没有场景支撑的取消/epoch 机制。

**实际开工先做 S3-00/S3-01。** 先把一个合法 E/M 异 set hit 交接和一次有限 Stall 的
逐周期表落成可检查行为，再接 H1；H1 通过后再做 H2 的有区分力历史和两个 mutation。
这使后续每一个失败都能优先归因于历史机制，而不是尚未厘清的 BFM 采样或事件归属。
