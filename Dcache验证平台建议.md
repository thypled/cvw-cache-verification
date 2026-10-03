# Wally Dcache 轻量验证平台建议：VCS 单工具、固定最终配置

> 2026-10-03 状态更新：S3 已按既定范围完成。实际代码、VCS18 结果、隔离突变和波形见 [S3 验收报告](tb/dcache/S3_REPORT.md)。以下原规划/历史记录保留，不作为当前未完成状态。


初次考察日期：2026-09-04

阶段规划修订：2026-09-05（SV 初级阶段完成后提前引入 UVM）

实现进度更新：2026-09-22（S1B/S2 已验收，下一阶段为 S3 bug 复现）

> 当前状态以第 9 节和第 13 节为准；第 2 节等保留的 2026-09-07 盘点是历史起点，不代表当前仍缺少 S1B 功能。S1B 验收依据为 [DEBUG_LOG](tb/dcache/DEBUG_LOG.md) 的 `1B completion regression — 2026-09-22`；S2 的新入口复现及 SV01 对照见 [S2 验收记录](tb/dcache/S2_ACCEPTANCE.md)。

考察对象：`D:/验证项目/cvw/cache_extracted`  
交付性质：S1B 验收状态与后续验证计划。已有 LOAD/STORE/FLUSH_ALL、独立 Model/SCB、基础 SVA/COV 和固定等待验收证据。

历史修订约束（2026-09-07）：按用户要求，接受当前已有验证环境的正确性，本次仅考察实现进度，不重新审查环境正确性或工具可用性。仅以 VCS 为目标；取消多模拟器对照与配置矩阵。从第一版 SV TB 开始使用同一最终配置，后续增加场景、检查和覆盖，不通过更换几何参数推进阶段。旧六个习题的验证代码全部不复用。本次仅更新本文并新增 [S1B 阶段建议](D:/验证项目/cvw/cache_extracted/Dcache验证平台1B阶段建议.md)，不修改 RTL/TB，也不运行 VCS。

## 1. 结论与推荐路线

建议将验证对象固定为 `cache.sv` 的 Dcache 实例，即 `READ_ONLY_CACHE=0`。从第一天使用 **64 sets × 4 ways × 64-byte line、64-bit 数据口、56-bit 物理地址**，即 16 KiB Dcache；工具目标固定为 **VCS + UVM 1.2**，采用以下路线：

1. **S1 保留已完成的 SV 初级测试基线**：当前 `tb/tb_cache.sv` 的 SV01 覆盖 clean load miss→八拍 refill→同址 hit；它不代表原 S1 的完整读写/替换/flush 清单已经完成。
2. **S1A 已有实现，作为后续扩展基线**：`tb/dcache` 已建立 CPU BFM、读 responder、monitor、SCB、agent/env/test/sequence、SVA 和编译清单，SV01 已写成 UVM sequence。沿用这些组件，功能范围见第 2.5 节。
3. **插入 S1B：在 UVM 上补齐原 SV 阶段余项**：补齐 store/mask、store miss merge、四路 Model/PLRU、dirty eviction、全局 flush、写回与基础 SVA/COV；新场景直接写为 UVM sequence，不另建对应的纯 SV 测试套件。
4. **原 S2 缩减为 UVM 环境整理与验收**：复核组件连接、配置、生命周期、回归入口和证据完整性，复用 S1A/S1B 的交付，不再重复封装或重写模型。
5. **S3～S5 按设计相关的历史 bug 增量扩展并收敛**：从 dirty forwarding、PLRU/stall，到 CMO、flush/kill；HPTW/LSU 完整系统问题另列可选集成清单。工具争议不作为 DUT 验证主线。

这里的“最小 SV TB”指最少激励与组织层次，不指缩小 DUT。现有固定参数与八拍读传输已在 S1A 中保留，CPU 请求/完成和 fetch/ACK 事件已有实现；完整四路模型及写回事件在 S1B 中补齐。不经历 1-way→2-way→4-way、32-bit→64-bit 的重复迁移。第 3～8 节描述目标环境契约，当前实现以第 2.5 节为准，未实现的能力按第 9 节逐步补齐。

这里的“从零建立”仅指最初独立于旧六个练习建立验证代码；沿用原始 `src/` RTL 及其必需依赖。当前 SV01 是本次新平台的迁移来源，不要求重新从零实现。新平台不复制旧六个练习的 TB、helper、checker、fake bus 或 hazard shim，不链接旧 `common/*.svh`，不调用旧练习的运行脚本。旧材料保留原状，无须先整理它们才能启动新平台。

原建议的 **约 2350～2500 行** 是按功能划分作出的早期规模估计，未充分计入实际编码的排版展开，现修正为粗略参考，**不再作为物理行数上限或阶段验收门槛**。UVM 宏、参数列表、诊断信息、注释和空行会显著增加源码行数；正常换行和排版应以可读性为先。平台保持 cache 单元级范围，控制重复实现和不必要的抽象；完整 CPU、MMU、AHB VIP 与 SoC 验证仍不在本计划内。

简明不等于只保留 driver 和几个读写测试。应把代码优先留给四个核心：

| 核心 | 必须回答的问题 |
| --- | --- |
| Model | 按独立行为语义，这个请求应读到什么、应产生哪些行级访存？ |
| SCB | 实际返回值、写回地址、整行数据、顺序及数量是否符合预测？ |
| SVA | 每个时钟边沿，关键控制、写使能及接口约束是否成立？ |
| COV | 关键状态组合与历史缺陷触发条件是否真正发生？ |

首轮不要增加 virtual sequencer、RAL、通用 AXI/AHB VIP、乱序事务表和多层继承。这些不是当前 DUT 的必要复杂度。

## 2. 本地 RTL 与现有测试的考察结果

### 2.1 版本与证据边界

本轮进度基准为提取目录自身仓库 HEAD `6ae5837`（2026-09-07，`Add SVA hooks and event coverage placeholder`）；最近的实现增量包括 UVM 启动框架、读 responder、monitor 标记与 agent 连线、SVA 接入和 COV 占位。以下父仓库版本与历史结论保留为 2026-09-04 初次考察记录，本轮未重新核验上游历史或外部 issue 状态，不将它们作为 2026-09-07 的实时信息。

父仓库 origin 为 `https://github.com/openhwgroup/cvw.git`。本地父仓库 HEAD：

```text
21e2c033ab56ee151eaf458f0d5d024c627dd63c
2026-08-27  docs: add local FPU UVM documents 2026-08-27
```

提取目录中的五个 cache RTL 文件与父仓库对应文件逐一 SHA-256 比较，结果相同；相关父仓库 RTL 没有未提交修改。最近一次影响 cache 目录的本地历史提交是：

```text
f0d656da087cf5fe972819ca8563ad7aa4b82e9d
Revert ... harden HPTW vs ITLB-miss store drop (#1538) (#1774)
```

因此不能按文件头中的 “Modified: 2023” 判断版本，也不能认为近期所有历史修复都已保留。前序 RTL 结论针对当时的本地快照；GitHub issue 状态为初次查询时所见，不表示当前上游状态。

### 2.2 实际结构

| 模块 | 本地实现特征 | 对验证的影响 |
| --- | --- | --- |
| `cache.sv` | 统一 I$/D$ 数据通路；地址选择、way 合并、字节写掩码、refill 合并、flush 扫描 | 作为主 DUT，避免只测子模块就宣称 Dcache 验证完成 |
| `cachefsm.sv` | ACCESS、FETCH、WRITEBACK、WRITE_LINE、ADDRESS_SETUP、FLUSH、FLUSH_WRITEBACK，共 7 个状态 | 单个阻塞式 miss 流程，无 MSHR、事务 ID 或乱序返回接口 |
| `cacheway.sv` | 每 way 的 tag/data RAM、valid/dirty；读地址寄存；写时字节使能 | 检查 tag/data/valid 对齐、掩码保持、写后读与 dirty forwarding |
| `cacheLRU.sv` | tree-PLRU，优先选择最低编号 invalid way；LRU 读写旁路 | 多路时才有意义，不能把 true LRU 队列当作黄金算法 |
| `subcachelineread.sv` | 从行中按 `MUXINTERVAL` 选择 `WORDLEN` 位窗口 | 本计划始终固定两者为 64 bit，跨界/倍宽接口不属于本次验收 |

正常读写表现为 write-back、write-allocate：clean miss 取行，dirty victim 先写回再取行，store miss 将字节写入与取回行合并。

```mermaid
flowchart LR
  CPU["CPU/LSU 侧<br/>NextSet + PAdr + CacheRW"] --> ADR["地址与控制选择"]
  ADR --> WAY["NUMWAYS × cacheway<br/>tag / data / valid / dirty"]
  WAY --> MERGE["way 合并 + 字选择<br/>ReadDataWord"]
  WAY --> LRU["tree-PLRU<br/>invalid 优先"]
  LRU --> WAY
  FSM["cachefsm<br/>7 states"] --> ADR
  FSM --> WAY
  FSM --> BUS["行级总线接口<br/>CacheBusRW / Adr / Ack"]
  BUS --> FB["FetchBuffer<br/>由外部接口持有"]
  FB --> WAY
  FB --> MERGE
  MERGE --> CPU
  MERGE --> BUS
```

主要证据：[cache 数据通路](D:/验证项目/cvw/cache_extracted/src/cache/cache.sv:31)、[状态机](D:/验证项目/cvw/cache_extracted/src/cache/cachefsm.sv:80)、[cacheway](D:/验证项目/cvw/cache_extracted/src/cache/cacheway.sv:31)、[PLRU](D:/验证项目/cvw/cache_extracted/src/cache/cacheLRU.sv:31)。

### 2.3 一次固定最终配置，不建立配置矩阵

旧练习采用 4 sets、1 way、16 B line、32-bit 数据口，本次复查时位于 `exercise_tb`。它们不参与新平台的参数定义、编译或实现，不移动、恢复或复制它们。

| 参数 | 新平台唯一固定值 |
| --- | --- |
| READ_ONLY_CACHE | 0 |
| PA_BITS | 56 |
| NUMSETS / NUMWAYS | 64 / 4 |
| LINELEN | 512 bit，即 64 byte |
| WORDLEN / MUXINTERVAL | 64 / 64 bit |
| LOGBWPL / 每行数据拍数 | 3 / 8 |
| ByteMask 宽度 | 8 bit |
| P.XLEN / P.LLEN / P.AHBW | 64 / 64 / 64 |
| P.CACHE_SRAMLEN | 128 bit，每 way 的数据行由 4 个子阵列组成 |
| USE_SRAM | 0，行为 RAM |
| P.ZICCLSM_SUPPORTED | 0，本计划不验证 LSU 倍宽/跨行未对齐路径 |
| 总数据容量 | 64 × 4 × 64 B = 16 KiB |

这是原建议最后一档的具体化，不是直接导入完整 `rv64gc` 配置：cache 几何与父仓库 [rv64gc 配置](D:/验证项目/cvw/config/rv64gc/config.vh:128) 一致；56-bit PA 依据 [共享配置](D:/验证项目/cvw/config/shared/config-shared.vh:18)。但完整 rv64gc 开启未对齐访问，LSU 可将 cache 的 WORDLEN 扩为 128 bit；本计划保持先前约定的 64-bit 单元接口，不承诺完整 RV64GC 集成覆盖。

地址划分一次定义：tag=`PAdr[55:12]`，set=`PAdr[11:6]`，line offset=`PAdr[5:0]`，word=`PAdr[5:3]`，byte lane=`PAdr[2:0]`。构造同 set 不同 tag 的地址可使用 `A(k)=line_base+k*4096`，并检查 56-bit 地址不溢出。

所有几何常量只放在 `dc_cfg_pkg.sv` 一处；DUT 参数和 `cvw_t P` 对应字段保持一致。地址、mask、line、beat 类型从这些常量导出，但不开发运行期重配置或泛化到任意 way 数的框架。

S1A 保留现有八拍 refill 检查；S1B 补齐 64×4 的 shadow cache、每 set 3-bit tree-PLRU 和八拍写回检查。PLRU 可以用清晰的固定四路树算法，不需要同时支持 1/2/8-way。Model 的稀疏内存以完整 56-bit 地址为 key，不分配 2^56 字节数组，也不将 tag 截成 32 bit。

调试时先访问 1～2 个 set 和少量 tag；之后扩展到所有 64 个 set、8 个 word、8 个 byte lane，以及高位 tag。这是改变访问集合，不是改变 DUT 配置。第 5 个同组 tag 才会在组已满时强制替换，victim 由独立 PLRU 预测，不能默认一定是第 1 条线。

退出覆盖范围也固定：验证这一实例的数据与控制行为，不宣称验证参数化 RTL 的全部配置、真实 SRAM 宏、倍宽未对齐接口或完整 SoC。固定配置减少迁移成本，但不能取消正常的缺陷定位与必要修正。

### 2.4 新平台与旧六个练习完全解耦

旧练习不作为源码基础、不作为接口规范，也不作为新平台已通过测试的证据。新平台直接以本地 cache RTL、父工程真实接线和明确的行为语义为依据，独立编写以下部分：

| 新建部分 | 边界 |
| --- | --- |
| 配置包与地址函数 | 固定 56-bit PA、四路、64 B line，不引用旧 cache_tb_pkg |
| dc_if / CPU BFM | 独立定义 clocking、E/M 调度和唯一驱动者，不复制 common include |
| 行级内存 responder | 独立实现八拍服务、等待与 ACK，写回由 DUT 实际输出采集 |
| Model / SCB | 独立行为预测和事件比较，不继承练习中的层次化检查方法 |
| SVA / COV | 由接口契约和设计不变量推导，不移植练习 TODO 或替代 DUT 的 shim |
| build/run 入口 | 新建 VCS filelist/Makefile，不调用旧 Verilator 练习 runner |

初级 SV01 已按用户反馈完成，S1A 的 UVM 读路径也已有代码实现；下一里程碑是 **S1B 的 store→dirty eviction→refetch 四路自检闭环**。直接扩展当前 `tb/dcache`，不先清理旧习题、不把旧习题分别包装成 UVM test。

后续“复用”只指复用本次新建、已验收的 SV BFM/检查/SVA/数据类型，并将组织方式迁移为 UVM；完整 Model 等缺失能力在 S1B 新增。所有活动 `.sv/.svh` 纳入源码规模记录，不设硬性行数配额；通过复用共用逻辑避免长期维护两套完整场景。

### 2.5 当前实现进度（2026-09-07）

本节只区分“已实现能力”和“下一阶段新增能力”，接受既有环境为工作基线。枚举预留、空组件及接口端口不计为相应功能已经实现。

| 部分 | 当前已实现 | S1B 增量 |
| --- | --- | --- |
| 固定配置与顶层 | `dc_cfg_pkg.sv` 固定 56-bit PA、64×4、512-bit line、64-bit word；`dc_top.sv` 接入 DUT、vif、SVA；`files.f` 已存在 | 保持配置，增加模型/sequence 的编译依赖 |
| UVM 组织 | 标准 sequencer、driver、monitor、agent、env、test 已创建并连接；test 有 reset、objection 和 SV01 完成等待 | 扩展用例选择、统一 drain 和分级 watchdog |
| CPU 请求 | `dc_item` 含 `op/addr`；driver 仅分派 LOAD；`dc_if.cpu_load` 有地址准备、等待、64 周期 load 超时及 begin/done toggle | 增加 `wdata/mask/gap_cycles`，实现 STORE、FLUSH_ALL，增加 E/M 调度入口 |
| 事件 | `dc_event` 含 `kind/op/addr/data/cycle`；monitor 发布 CPU request/complete、bus fetch/ACK | 补充请求/总线 ID、写数据/mask、writeback/beat/整行信息；扩展写回 ACK 与下一 fetch 交接处理 |
| 内存服务 | `dc_mem_responder` 有 IDLE/FILL/ACK、锁存地址、8-word 数组、八拍填充和整行 ACK；当前拒绝 bus write | 56-bit 地址索引的稀疏 backing memory、实际八拍写回、显式等待脚本 |
| 数据检查 | `dc_scb` 独立构造 SV01 期望行，检查固定地址、两次 load、一次 fetch/ACK、读值及最终计数 | 新增独立 `dc_model`，将 SCB 扩展为逐请求预测与总线计划比较 |
| SVA | `dc_sva` 已实例化，含 bus 控制无 X、onehot0、64 B 对齐及 S1A 禁写共 4 条断言 | 将禁写限定在 SV01；增加基础写回/保持/完成断言和触发覆盖 |
| COV | `dc_cov` 已创建并订阅 monitor，`write()` 目前为占位，无 covergroup | 实现按已检查完成事件采样的功能覆盖 |
| 场景与模型 | `dc_sv01_sequence` 连续发起两次 `TEST_LOAD_ADDR` 的 LOAD；操作枚举已预留 STORE/FLUSH_ALL/CMO；尚无 `dc_model.sv` | 新增 store/mask、merge、四路替换、flush 和等待配方；CMO 实现仍归 S4 |

按 `tb/dcache/*.sv` 每文件计一次、包含注释和空行统计，当前为 **17 个 SV 文件、1048 行**，另有 `files.f`。这不是最终覆盖率或阶段完成百分比；原“整个 UVM 平台尚待建立”的描述已过时。详细扩展任务、六类场景和验收项见 [S1B 阶段建议](D:/验证项目/cvw/cache_extracted/Dcache验证平台1B阶段建议.md)。

## 3. 既有接口契约与后续扩展约束

### 3.1 CPU 侧不是 valid/ready

真实 LSU 将 E 阶段地址低位接到 `NextSet`，M 阶段物理地址接到 `PAdr`。cache 本身没有独立 `req_valid/req_ready/rsp_valid`。

因此 `CacheRW!=0 && !CacheStall` 不能无条件当成标准握手；地址刚驱动时 tag/data 可能还对应上一笔。`CacheCommitted` 也不是 “CPU 指令已提交/响应有效”，而是 cache 正在执行不应被随意中断的多周期过程。本地 D$ 的 ADDRESS_SETUP 中它仍为 1。

第一版 BFM 使用显式阶段，不依靠组合输出碰运气：

1. 空闲时准备 `NextSet=next_addr[11:0]`，`CacheRW=0`，给 SRAM 一个地址采样边沿。
2. 下一阶段再给出匹配的 `PAdr/CacheRW/ByteMask/WriteData`；维护一个 pending 请求及本地递增 ID。
3. 在保持 M 阶段期间稳定当前请求。只在已经完成地址准备、未被 kill、允许流水前进且 cache 不再阻塞时产生一次 `op_done`。
4. miss 结束时的读结果必须在合法完成采样点取得；不能一直等 `CacheCommitted=0` 后才任意取数，因为 ADDRESS_SETUP 仍选择 `FetchBuffer`。
5. retire 后撤销请求。已验收 S1B 保留串行安全调度与 `gap_cycles`，未实现显式 E/M 双槽；S3 按独立建议新增 E 预备/M 当前事务及相邻完成采样，保持 raw event 与预测分离。

推荐统一使用 negedge 驱动、posedge 的 clocking input `#1step` 采样。明确采的是本边沿之前的输出，不把 NBA 后值与边沿前值混着使用；需要观察寄存器更新的 SVA 使用下一采样边沿关系。

`op_begin/op_done/op_kill` 是 TB 的观测事件，不是 DUT 新增端口。monitor 根据接口及薄流水包装器的阶段标记重建事件，检查标记与真正驱动的引脚一致；Model 的地址、数据和操作来自 monitor，不直接来自 sequence 里的期望值。

始终只允许一个 M 阶段请求在途；下一 E 阶段请求能否预备由同一套流水契约决定，简单用例暂不使用这一能力，不引入多 miss outstanding。

### 3.2 Stall、FlushStage 与结构冒险

- `Stall` 是外部流水保持输入，`CacheStall` 是 cache 产生的阻塞输出。不能为了方便直接短接二者。
- 不能写 “Stall 时所有内部状态必须不变” 的断言：在途 refill/writeback 可以继续推进，ADDRESS_SETUP 则可能等待外部释放。
- 不能用 `CacheCommitted` 当作全部系统提交条件；真实 LSU 还合并 HPTW 与总线的 committed 状态。
- 普通合法回归不在已不可中断的总线事务中随机拉 `FlushStage`。kill 测试必须区分提交前取消、外部 flush 协议、复位终止这三种情况。
- 真实 controller 有 store/AMO 后接 load/AMO 的 `StoreStallD`。单元 TB 应实现这一外部环境契约，不能默认裸 cache 自己负责全部结构冒险。

后期时序测试只保留真实流水必须的 bubble，不人为给所有操作额外插空拍，否则可能屏蔽 CMO 的 ADDRESS_SETUP 类缺陷。

证据：[LSU cache 接线](D:/验证项目/cvw/src/lsu/lsu.sv:331)、[StoreStallD](D:/验证项目/cvw/src/ieu/controller.sv:476)、[CacheCommitted/CacheStall](D:/验证项目/cvw/cache_extracted/src/cache/cachefsm.sv:147)。

### 3.3 行级总线：不是 AHB 引脚，不需要先实现完整 VIP

| 信号 | TB 责任 |
| --- | --- |
| CacheBusRW / CacheBusAdr | monitor 捕获新行级操作；同一笔持续请求不能重复入队 |
| CacheBusAck | responder 返回一笔行操作的完成；不是每一个 beat 的 ready |
| FetchBuffer | responder 组装整行，refill 后保持至 cache 已写入并完成所需旁路读取 |
| BeatCount / SelBusBeat | 写回时选择 DUT 输出的行内窗口；暂停时保持，推进时采集一次 |
| ReadDataWord | CPU 读返回和总线写回复用，必须按事件类型解释 |

responder 内部只需要 `idle / fetch / writeback / ack` 一类简明状态与一笔 outstanding 记录。读数据来自自己的 byte-addressed `backing_mem`；写回数据必须从 DUT 逐拍采样，不能用参考模型数据代替。

重要边界：WRITEBACK 完成的 ACK 周期，cache 可以已经输出下一笔 FETCH 的请求/地址。因此：

- 使用锁存的 outstanding 地址检查上一笔写回；不要在 ACK 时把当前 `CacheBusAdr` 当成旧写回地址。
- ACK 周期不再采一次旧写回 beat；新读请求单独排队，或在其下一持续周期捕获，不能丢失也不能重复。
- 不写 `CacheBusAck |-> |CacheBusRW` 或 “ACK 时地址必须还是旧地址” 这样的错误断言。
- ACK 基于锁存事务与进度产生，避免对即时 `CacheBusRW` 做组合应答而形成组合环。

当前 S1A 已实现固定八拍读服务；S1B 将既有节奏记录为基准脚本，统一 `first_delay`、`beat_gap`、`last_delay` 三个额外等待字段并补齐写回服务。先赋固定值，后期仅改变取值和约束。这些是此行级 responder 的服务节奏，不应冒充真实 AHB `HREADY` 的全部语义。

### 3.4 CMO 编码与 zero 数据约定

本地接口注释把 clean/flush 的名字写反了。实际 controller 将指令编码 immediate=1 映射到 bit1、immediate=2 映射到 bit2；FSM 的 bit2 路径会清 valid。因此 TB 应使用：

| TB 操作 | CMOpM | 本地预期行为 |
| --- | --- | --- |
| CBO_INVAL | 0001 | 目标命中行失效，不主动保存其 dirty 数据 |
| CBO_CLEAN | 0010 | dirty hit 写回并清 dirty，保留 valid |
| CBO_FLUSH | 0100 | dirty hit 先写回再失效；clean hit 也要失效 |
| CBO_ZERO | 1000 | 分配/更新目标整行为零，置 dirty；必要时处理 dirty victim |

该映射与 ISA 中 immediate=1 为 clean 的定义相符；不要复制错误注释作为 Model 的操作表。[RISC-V 官方编码说明](https://docs.riscv.org/reference/isa/v20240411/_attachments/riscv-unprivileged.pdf)

另外，cache 的 zero 数据通路使用输入 `WriteData`，真实 LSU 在 CBO_ZERO 时提前把该数据置零。因此 TB 的合法 zero 请求必须同时驱动 `WriteData='0`，并令 `CacheRW=0`、只设置 CMO。不能用随机非零 WriteData 检查它是否自己生成全零后，直接判定 cache 错误。

证据：[CMO 实际译码](D:/验证项目/cvw/src/ieu/controller.sv:385)、[ClearValid 的 bit2 路径](D:/验证项目/cvw/cache_extracted/src/cache/cachefsm.sv:159)、[上游零数据选择](D:/验证项目/cvw/src/lsu/lsu.sv:183)、[cache 写数据合并](D:/验证项目/cvw/cache_extracted/src/cache/cache.sv:172)。

## 4. 推荐 UVM 环境

### 4.1 环境框图

```mermaid
flowchart TB
  TEST["dc_test<br/>配置 / 用例选择 / objection"] --> SEQ["dc_sequence<br/>统一操作表 + 少量定向配方"]
  subgraph ENV["dc_env"]
    subgraph CPUAG["dc_cpu_agent"]
      SEQR["uvm_sequencer #dc_item"] --> DRV["dc_driver<br/>调用复用的 CPU BFM"]
      MON["dc_monitor<br/>CPU + bus 的唯一采样入口"]
    end
    MEM["dc_mem_responder<br/>服务延迟 + backing_mem"]
    SCB["dc_scb<br/>按周期排序、配对、比较、超时"]
    MODEL["dc_model，纯 SV 类<br/>shadow cache + expected memory + PLRU"]
    COV["dc_cov<br/>功能覆盖 + bug bins"]
    MON -->|"op / bus / reset events"| SCB
    SCB -->|"begin / finish / cancel"| MODEL
    MODEL -->|"expected read / bus plan"| SCB
    SCB -->|"已归类的实际事件与结果"| COV
  end
  SEQ --> SEQR
  DRV --> IF["dc_if<br/>CPU 驱动、bus 驱动、采样 clocking"]
  IF --> DUT["cache DUT<br/>READ_ONLY_CACHE=0"]
  DUT --> IF
  MEM <--> IF
  IF -.->|"被动采样"| MON
  SVA["dc_sva<br/>接口断言 + 只读内部 bind"] -.-> DUT
```

图中不允许出现 `backing_mem → Model` 的运行期取值连接，也不允许 Model 通过 `dut.VictimWay` 决定自己的 victim。虚线为观测/检查，不是 DUT 控制路径。

### 4.2 为什么只保留一个 active agent

CPU 有明确的 sequence→driver 激励需求，保留一个标准 agent。内存侧由 DUT 发起请求，仅需一个 reactive UVM component，暂不增加 bus sequencer 和 bus sequence。

CPU 与 bus 由同一个 monitor 统一采样，发布带 cycle、epoch 和本地事务 ID 的事件；这样比两个 monitor 在同一仿真时刻竞争调用 SCB 更容易控制顺序。后续真要复用外部 bus agent，再拆分。

`dc_model` 是不继承 UVM 的纯 SV 类，`dc_scb` 持有它。COV 可为轻量 subscriber；SVA 为 module/checker，经 top/bind 连接，不伪装成 UVM class。

沿用现有 `uvm_sequencer#(dc_item)` 和 virtual interface 传递方式。S1B 增加超时与延迟策略时集中管理配置；字段较多时可使用一个轻量 cfg 对象，不为每一个字段分别做 config_db 操作，也不以新增 cfg 类作为阶段前置条件。

## 5. Model 与 SCB 的核心设计

### 5.1 两份独立存储，避免自洽式漏检

responder 持有实际 `backing_mem`；Model 持有独立的 `expected_mem` 和 `shadow[set][way]`。两者只在初始化时使用相同、确定的 `init_byte(address, seed)` 规则，不共享可变数组句柄。

影子行最小字段：`valid、dirty、tag、data[LINE_BYTES]`；每 set 再保存 tree-PLRU 位。地址拆分和 byte merge 用简短函数完成。

| 事件 | responder 的实际状态 | Model 的预测状态 |
| --- | --- | --- |
| CPU store hit | backing_mem 不变 | 合并 shadow 行的受选字节，置 dirty |
| CPU load miss | 提供 backing_mem 对应行 | 从 expected_mem 构造预期行，预测 refill |
| dirty eviction | 接收 DUT 输出的整行，写入 backing_mem | 先按独立 victim/data 检查，成功后提交预期写回 |
| CBO clean | 接收必要的写回 | 清目标 dirty，保留 valid |
| CBO flush | 接收必要的写回 | 写回后目标 valid 清零 |
| CBO inval | 不应凭空更新 backing_mem | 丢弃目标行；随后可能重新读到旧 backing 内容 |

不能只用一个“CPU 最新写值”的平面数组覆盖所有语义：dirty 行的 inval 会丢弃尚未写回的数据，reset 也不等于 flush。若只维护永久最新值，CMO/reset 的预期值就会错误。

### 5.2 预测行为，不复制 FSM

Model 的逻辑是行为级规则：

```text
decode request -> lookup shadow set/tag
hit            -> read / byte-merge / CMO action
miss           -> choose invalid-first or tree-PLRU victim
dirty victim   -> expect WRITEBACK(old_line_addr, old_line_data)
normal miss    -> expect FETCH(new_line_addr, expected_mem_line)
refill/store   -> install line, merge bytes if needed, update PLRU
```

不逐周期重写 ACCESS/FETCH/WRITE_LINE 状态机。内存等待周期由 responder 控制，SCB 检查事件和必要的顺序，SVA 检查微结构控制。

tree-PLRU 在 S1B 补齐，采用独立的固定四路树遍历算法表达，不抄 RTL 的位展开/mux 网络。先用少量手算案例校对模型；后续历史测试增加能区分 tree-PLRU 与 true LRU 的访问历史，不把简单读数据检查冒充完整替换模型。

### 5.3 预测、完成与取消分开

`op_begin` 先形成 pending plan：预期读值、可能的 WRITEBACK/FETCH、目标行变化和 PLRU 变化。SCB 在同周期处理实际 bus 事件之前先建立此计划。

已完成的 bus writeback 是不可随意回滚的外部副作用；CPU 操作最终完成与行写回不是同一个事件。建议 Model 提供 `begin_op / complete_bus / finish_op / cancel_op / reset_epoch` 五个简短入口：

- 无总线命中操作在合法完成点提交逻辑变化。
- miss 的 bus 计划在请求开始时就可用于比较，不能等 CPU 完成后才预测写回。
- killed 请求按已定义的边界取消；只允许撤销尚未生效的计划，不用一句 `pending.delete()` 擦除已完成外部写回。
- reset 清 pending、cache valid 和 PLRU，保留已经提交的外部内存；是否重建整个内存镜像属于新测试初始化，不是 DUT reset 的默认语义。
- 普通 flush/CMO 同一时间只运行一个；首版不与普通请求重叠。

第一版不支持活动 writeback 中途 reset。以后若加入，必须明确逐 beat 外存提交还是整行原子提交的 responder 契约，再调整模型，不能任意选择有利于测试通过的结果。

### 5.4 SCB 至少检查三条路径

1. CPU 路径：读返回、byte mask 合并后再读、完成一次且仅一次、kill 不产生不合法提交。
2. bus 路径：类型、行对齐地址、旧 victim 地址、拍顺序、整行每个字节、操作数量及 WRITEBACK→FETCH 顺序。
3. 结束路径：pending/expected/actual 队列为空，responder 不忙，无超时，关键比较确实执行过。

普通事务的 bus plan 按顺序比较；全 cache flush 可用预期 dirty-line 集合逐项匹配，检查无遗漏、无重复、无多写，不必把 set/way 扫描顺序写死成通用数据正确性要求。

每轮结束先执行 drain/flush，使保留在 cache 内的修改经过真实写回，再比较触达的 backing 字节。对刻意 inval 丢弃的 dirty 数据、reset 丢弃数据按对应语义处理，不能仍要求它们等于“最新 CPU store”。

错误日志至少包含：seed、case/bug_id、epoch、transaction ID、cycle、op、PAdr、set/tag/offset、expected/actual bus op/address/data，以及最近约 16 个事件。

### 5.5 同周期排序与对象所有权

统一采样包可以同时包含本周期 CPU 和 bus 信息。SCB 显式区分：旧请求 retire、新请求进入 M、旧 bus ACK、新 bus 请求、reset/kill。

当前 S1A 事件已含 cycle 和 CPU/fetch/ACK 类型；S1B 扩展每个事件归属的 ID、写回拍及事务类型，区分旧 CPU 请求 retire、新请求进入 M、旧 bus ACK 和新 bus 请求。建立当前请求计划后再比较其 bus 事件；同边沿新旧 CPU 请求交接时，先完成旧请求再建立新请求。reset/合法取消优先处理；epoch/合法 kill 的完整实现和验收归 S4。基础用例把相邻发射槽留空，后期启用相邻发射沿用这套排序契约。

analysis port 写出后不再修改同一个对象；使用 fresh item 或 clone。尤其不能把一个重复填充的 transaction 句柄压入多个队列。

## 6. SVA：少而有效，并区分环境责任

### 6.1 建议保留的断言组

| 组 | 建议断言 | 前提/注意 |
| --- | --- | --- |
| 接口合法性 | bus RW 非 11、有效 bus 地址行对齐、控制信号无 X | 正常 reset 后有效窗口；CPU 的 RW=11 可表示 AMO，不能混淆 |
| CPU 环境契约 | M 阶段 hold 时地址/操作/写数据/掩码稳定 | 这是 BFM 责任，不能直接要求 NextSet 总与 PAdr 相同 |
| 唯一选择 | 有效查找时 `$onehot0(HitWay)`；需要 victim 时 `$onehot(VictimWay)` | 排除 reset/尚未完成地址采样等无效窗口 |
| kill 抑制 | FlushStage 时最终 data/tag 写使能关闭 | 检查实际 RAM 写使能，而不是仅检查上游 SetDirty |
| refill 完整性 | 一笔 refill 写入前已收到对应整行；一笔计划只安装一次 | bind 观测与独立 bus 跟踪组合，不从 SetValid 反向定义成功 |
| 写回稳定性 | 同一笔未完成写回地址不变；暂停拍号稳定 | ACK 结束/下一笔地址切换必须例外处理 |
| invalidation | 合法全局 invalidate 后 valid 清零，受抑制时不应执行该动作 | 排除同周期其他有效写入；Dcache 集成通常不使用该端口 |
| PLRU | 未授权 LRU 写入时该 set 的 LRUMemory 不变；授权时满足独立树更新 | 不误断言整个 CurrLRU 在 Stall 下不变 |

DirtyBits 没有 reset 不是自动的设计错误；valid=0 时它们可以无意义。不要写 `reset |=> DirtyBits=='0`，也不要对整个未初始化 data RAM 做无 X 断言。

### 6.2 少量写法示意

以下只是建议文档中的示意，不是已编译交付代码；`m_hold` 为包装器确认的保持窗口，`lookup_valid` 为已经完成 tag 地址采样的有效查找窗口。内部信号通过只读 bind 取得。

```systemverilog
default clocking cb @(posedge clk); endclocking
default disable iff (reset);

ap_bus_kind: assert property (
  !$isunknown(CacheBusRW) && $onehot0(CacheBusRW));

ap_bus_align: assert property (
  (|CacheBusRW) |-> CacheBusAdr[OFFSET_BITS-1:0] == '0);

ap_hit_unique: assert property (
  lookup_valid |-> (!$isunknown(HitWay) && $onehot0(HitWay)));

// 作为环境检查：只有连续两个采样点都在同一 M 请求保持窗口才比较。
ap_env_hold: assert property (
  m_hold && $past(m_hold) && !$past(reset) && !FlushStage
  |-> $stable({PAdr, CacheRW, CMOpM, WriteData, ByteMask}));

// bind 到每个 cacheway；检查最终写控制。
ap_kill_no_write: assert property (
  FlushStage |-> !(SelectedWriteWordEn || SetValidEN || ClearValidEN));
```

有界完成性必须建立在 “responder 延迟有上界、外部 Stall 会释放” 的条件上。首版使用 SCB watchdog 更直观；普通操作和全 cache flush 使用不同预算，后者随 `NUMSETS*NUMWAYS*beats_per_line` 增长。

每一类关键 SVA 配一个 `cover property` 或命中计数，确保不是 antecedent 从未发生的空通过。环境断言失败标记为 TB/protocol error，DUT 断言失败标记为 design error，避免归因混乱。

## 7. COV：按事件采样，不靠大面积 cross

一个主 covergroup 加少量历史 bug 的 temporal cover 足够起步。操作覆盖在 `op_done/op_kill` 采样；bus 覆盖在实际行级完成时采样；内部状态覆盖只作辅助。

| 维度 | 必要 bins |
| --- | --- |
| op | load、store、flush_all、4 类 CMO、kill；暂不支持项显式排除 |
| lookup | hit、miss-invalid、miss-clean-victim、miss-dirty-victim |
| offset/mask | 8 个 word offset 均命中；8 个单 byte lane、全字节、交替字节、零掩码 |
| 地址关系 | 同行不同 word、同 set 不同 tag、不同 set |
| 固定实例边界 | set 0～63 均访问，包含 set 63、word 7、byte 7；tag 高位有区分度 |
| 时序 | 无等待、短等待、长等待、末拍等待；外部 Stall 类型 |
| way/PLRU | invalid 分配、满组替换、每 way 被命中/写回、不同树路径 |
| CMO | hit/miss × clean/dirty；操作后 hit 或 refetch；无关 way 为 dirty |
| 历史 bug | 每个 bug 的前置条件、触发动作、检查完成三类标记 |

只选择有判别价值的 cross：`op×lookup`、`store_mask×word_position`、`CMO×target_state`、`dirty_eviction×bus_wait`、`stall×same_set_relation`。不设置 simulator×config cross；64 个 set 的访问覆盖与 4 个 way 的行为覆盖分别收敛，不制造全组合覆盖负担。

跨时间的 “store→miss→writeback→refetch” 用小状态标记或 cover property 表达，不用同周期 cross 冒充事件序列。

`CacheMiss/CacheAccess` 是性能事件，不可代替 Model 的 hit/miss 判定。当前 CacheMiss 在 ADDRESS_SETUP 产生，不能简单认为它是请求发起时的 miss 标志；性能计数应后期单独建契约。

覆盖达标建议：定向必达 bins 全部命中；每个 bug 触发链有证据；随机测试未达 bins 逐项解释。不要用一个“总体 95%”掩盖关键 dirty eviction 或 clean-line flush 从未发生。

## 8. 文件结构与代码规模估计

当前 `tb/dcache` 已按职责分为 `infrastructure/`、`sequences/` 和 `tests/` 三个子目录，共 30 个 `.sv` 文件，另有根目录 `files.f`。不为匹配旧目录示意把类文件批量改为 `.svh`。代码仅依赖 `src/` RTL、该目录内的验证代码与既有 VCS/UVM 库；回归入口沿用现有工作方式，需要归档到本目录时在 S2 整理。

```text
tb/dcache/
  infrastructure/
    dc_cfg_pkg.sv        # 参数、typedef、地址辅助函数
    dc_if.sv             # clocking、CPU BFM 和 TB sideband
    dc_uvm_pkg.sv        # UVM 类 include 入口
    dc_item.sv
    dc_event.sv
    dc_driver.sv
    dc_monitor.sv
    dc_cpu_agent.sv
    dc_mem_responder.sv
    dc_model.sv
    dc_scb.sv
    dc_cov.sv
    dc_env.sv
    dc_sva.sv
    dc_top.sv
  sequences/
    dc_base_sequence.sv
    dc_sv01_sequence.sv
    dc_s1b_sequence.sv
    dc_s1b02_sequence.sv
    dc_s1b03_sequence.sv
    dc_s1b04a_sequence.sv
    dc_s1b04b_sequence.sv
    dc_s1b04c_sequence.sv
  tests/
    dc_test.sv
    dc_s1b_test.sv
    dc_s1b02_test.sv
    dc_s1b03_test.sv
    dc_s1b04a_test.sv
    dc_s1b04b_test.sv
    dc_s1b04c_test.sv
  files.f
  Makefile               # 本目录尚无；按需要在 S2 归档既有 VCS 入口
```

原来的逐组件精确行数分配撤回，改用功能职责判断规模是否合理：

| 部分 | 规模控制重点 |
| --- | --- |
| 配置、类型、接口、top 与 UVM 外壳 | 复用已有结构，避免重复配置和不必要的继承层级 |
| CPU driver 与 monitor | 集中调度和事件采样，保留清晰的时序与事务归属 |
| memory responder 与 backing memory | 共用行服务和延迟逻辑，保留实际八拍采集 |
| Model 与 SCB | 优先保证独立预测、完整比较、队列和诊断，按功能需要展开代码 |
| SVA 与 COV | 保留有效检查和触发覆盖，控制无意义的重复与全量交叉 |
| sequence、test 与回归组织 | 共用操作 helper 和定向配方，避免每个场景复制一套流程 |

统计口径：物理行数包含所有活动 `.sv/.svh` 的空行、注释和 bind glue，每个源文件只计一次；复用 helper 和 include 文件均纳入。UVM 库、DUT、构建脚本和历史教学 TB 不计入“活动 UVM 平台”，可另报仓库验证代码总量。物理行数用于记录实际体量，不直接代表功能量、实现进度或维护成本；缩进本身不增加行数，换行、空行和宏展开式排版会增加行数。

当前实测为 1048 物理行。此前 S1B 的 1500～1800 行及最终约 2350～2500 行均属按功能估算的早期参考，不能与当前物理行数相减得出“剩余可写行数”，也不作完成率分母。实际源码因正常排版超过参考值，无须为行数单独解释或压缩代码。仅当新增重复逻辑、无必要的抽象或功能范围扩张增加维护成本时，再评估组织方式；不得为控制行数删除检查、覆盖、诊断或必要注释。

## 9. 分阶段实施与退出条件

推进顺序固定为 **S0 → S1（初级已完成）→ S1A（第一插入阶段）→ S1B（第二插入阶段）→ S2（原 UVM 阶段，减重）→ S3 → S4 → S5**。保留原 S2～S5 编号，便于追踪原规划；原 S1 未完成的任务整体移入 S1B，不再要求先补完纯 SV TB。

当前状态：**S1B/S2 均已完成 2026-09-22 动态验收，下一阶段为 S3**。VCS18 新建工作库编译/展开成功；36 次正常运行（8 tests × seeds 1–3，加 12 个延迟变体）全部 RC=0、UVM_ERROR/FATAL=0、assertion failures=0；比较/事务计数匹配，pending/plan 清零。两个 checker 负例均按预期检出。正常 coverage 合并 36 runs，ASSERT=100%，GROUP=89.88%，关键 cover property 5/5 命中。未覆盖的观察 bin 不作为 S1B 失败或 S2 强制补测项。

证据边界：验收针对 DEBUG_LOG 所记 `19debf9` 基线加当时注释的 guest 源快照，manifest SHA-256 为 `ccf2c27b4798312359e9064df6dce737d95dcce7f08a215c9406f752da32b487`；验收记录已随 `7beb1bb` 入库。不能把该结果自动套用到任意后续工作树。功能细节与计数见 [交接清单](tb/dcache/README.md)。

### S0：冻结单配置与 VCS 构建契约

冻结第 2.3 节的全部尺寸、数据类型和地址函数，以及 CPU E/M 两阶段时序、bus 八拍采样/ACK、CMO 操作表和事件格式。工具采用第 12.1 节的单一 VCS 基线，不安排多版本比较。

固定配置与现有工作环境作为后续阶段的既定输入。`dc_cfg_pkg.sv` 和 `files.f` 已落地，本轮不重开 S0，也不安排许可证、库映射、DPI 或工具可用性复验。

退出条件：单一配置表与 filelist 明确；手工逐周期核对一个 load hit 和一个 load miss；环境里每个输入只有一个驱动者；为实际实施保留日志/VDB 检查项。静态通过不写成 VCS 动态通过。

### S1：固定最终配置的 SV 初级基线（已完成，保留）

当前 `tb/tb_cache.sv` 已使用 64 sets、4 ways、64 B line、64-bit 数据口和 56-bit 地址。SV01 实现 reset→clean load miss→八拍 refill→同地址 hit，检查读值、fetch 地址、请求/ACK 数量及 pending 清空，并保留基础协议断言和触发覆盖。

本阶段保留为 S1A 的行为参照。当前简单 responder 只服务读请求，现有检查不等于完整的四路 shadow cache/PLRU、写回 SCB 或六类基础闭环。原 S1 中尚未完成的 store、替换、flush 和检查能力全部转入 S1B；不为满足旧标题再扩展纯 SV 测试。

交接物：SV01 源码版本、固定参数、显式 load 列表、初始化数据规则、responder 延迟节奏以及已有日志；缺少的同 VCS 轨迹证据在 S1A 等价验收时补录。

### S1A：第一插入阶段——现有简单测试的 UVM 化（已有实现）

本阶段已建立 CPU agent、标准 sequencer、driver、统一 monitor、reactive memory responder、SCB、env、test 和 sequence；SV01 的两次 load、读值及 fetch/ACK 检查已有代码，基础 SVA 已接入。COV 为订阅器占位，完整功能覆盖在 S1B 新增。以下按实际交接物说明，不再作为“重新搭建 S1A”的任务清单。

- `dc_sv01_sequence` 已承载两次同址 load；driver 调用 interface 内的 `cpu_load`。
- 八拍读 responder 已封装为 component，SCB 已实现独立期望行、固定地址、读结果、fetch/ACK 数量及结束计数检查。
- monitor 已发布带 cycle 的 CPU/bus 事件，并逐次创建事件对象；S1B 增加事务 ID 和写回信息，S4 再补完整 epoch/取消语义。
- virtual interface、reset、test objection、load 超时和等待 `sv01_done` 已实现；S1B 扩展统一 drain、watchdog 和可配置延迟。已有配置包足以冻结参数，不以另建 cfg 类作为进入 S1B 的前置条件。

等价证据只比较 **SV01 共有能力**：SV/UVM 在同一 VCS、同一固定配置下使用相同的显式事务列表、初始化规则和显式延迟列表，比较 op/bus 轨迹、读结果、fetch 地址、请求/ACK 数量及对应检查次数。仅使用相同 seed 不足以保证随机调用顺序相同。这是 TB 封装等价检查，不是跨模拟器比对；当前无写回，不设置虚假的“写回比较非零”要求。

交接检查项：引用既有 SV01 记录和上述源码；SV01 的目标计数为 CPU request/complete 各 2、fetch/ACK 各 1。原规划中的功能 COV、通用 drain、事务 ID 和延迟字段按当前进度明确归入 S1B，不再写成已经实现。SV01 专属禁写约束在增加合法 store/writeback 时按用例限定。此前已有的有效验收结论继续沿用，不为本次进度文档重跑 S1A。

### S1B：第二插入阶段——基础功能已验收

复用 S1A 环境，新场景直接以 sequence/定向配方加入。此阶段承担原 S1 的完整基础功能门槛，不要求再制作一套纯 SV 对照场景，也不重建 agent/env/driver 外壳。

| 原 SV 基础闭环 | S1B 的任务与检查 |
| --- | --- |
| 1. reset→cold load→refill→同地址 hit | 复用 S1A 已有的 SV01，作为扩展后的稳定基线 |
| 2. store hit→byte mask→读回 | 新增 store 驱动，覆盖单字节、全字节、交替与零 mask；独立检查受选字节更新及其他字节保持 |
| 3. store miss→refill merge | 预测分配和字节合并，整行逐 word 读回，检查未写字节来自独立 expected memory |
| 4. 四路冲突→dirty eviction→refetch | 同 set 填入 4 个 tag，覆盖 invalid-first 和基础 clean/dirty 替换；由独立 PLRU 预测第 5 个 tag 的 victim、旧行地址和整行数据；写命中更新历史后再预测 victim |
| 5. 多 set dirty→flush_all | 按预期 dirty-line 集合检查无漏写、重复和多写，核对 backing memory；再次 flush 不产生重复写回，valid 后置条件遵守全局 flush 语义 |
| 6. 八拍 refill/writeback 与固定等待 | 扩展 responder 为真实逐拍写回采集；检查第 0～7 拍无缺失/重复、持续请求只计一次，以及 WRITEBACK ACK→FETCH 的交接 |

在本阶段补齐纯 SV `dc_model` 的 64×4 shadow cache、3-bit/set tree-PLRU 和完整 56-bit 稀疏 expected memory，保持其不依赖 UVM；SCB 统一检查 CPU 返回、bus 类型/地址/整行/顺序/数量及结束状态。两份内存各自维护，禁止用 DUT victim 或 responder 数据作为预测来源。先用手算案例校对基础 PLRU，区分 true LRU 的历史配方仍归 S3。

实际交付保留串行安全调度及默认 0 的 `gap_cycles`，未实现显式 E/M 双槽或相邻发射；统一 `first_delay/beat_gap/last_delay` 已通过固定矩阵验收。显式 E/M 调度与相邻发射按 S3/S4 需要扩展，不作为 S2 欠项。扩充基础 SVA/COV、watchdog、全局 flush 超时预算及诊断；删除或限定 SV01 专属的“全程不得 bus write”断言，正常写回由 bus plan 检查。

退出条件：六类闭环全部在 UVM 中自检通过；基础 invalid-first/四路 PLRU、store merge、全局 flush 集合检查有效；错 expected byte 与丢写回 beat 的 checker 自测均稳定失败；正常回归零错误、数据/写回比较非零，结束时所有队列排空。CMO、合法 kill、H1/H2 时序触发及全实例覆盖收敛仍由后续阶段负责。

### S2：环境整理与验收（已完成）

S1B 输入条件已满足，直接复用完整 Model/PLRU、六类基础闭环、36 次正常运行及两个 checker 自测结果。S2 不重写模型、不重做 UVM 迁移、不增加纯 SV 对照场景。

**S2 剩余工作为 0，以下 4 个工作包均已完成。** 活动统一入口为 `scripts/dcache/run.py`；命令说明见 [runner 文档](scripts/dcache/README.md)，完整验收索引见 [S2_ACCEPTANCE](tb/dcache/S2_ACCEPTANCE.md)。`scripts/run_cache_tb.ps1` 仍为历史教学入口。

| 已完成工作包 | 交付内容 | 验收要求 |
| --- | --- | --- |
| S2-01 统一入口与配置 | 将已验证的 guest build/run 流程整理入库；支持 smoke、完整 S1B 矩阵、独立负例及单 test/seed/延迟复跑 | 从干净源码副本用文档命令可运行；固定 VCS18 绝对路径与双版本门禁，正确设置运行环境、WORK、DPI、分阶段编译；独立输出目录 |
| S2-02 自动判定与证据索引 | 归档/整理已有 post-run checker；统一 TSV/JSON 等结果表、源码 commit+dirty manifest、配置、日志/VDB/URG 链接 | 正例核对 RC、UVM/SVA、DC_SUMMARY 计数和排空；负例核对注入及指定诊断，不能仅看 RC；负例不并入正常 coverage；URG 同时加载 design/test DB 并检查诊断 |
| S2-03 环境与交接复核 | 核对 vif/config、组件连线、事件 ownership、objection/watchdog/drain；刷新活动 filelist/源码统计；索引 S1A SV01 等价证据和 S1B 证据 | 检查清单可追溯；S1A 同事务/同延迟 SV-UVM 轨迹若找不到既有证据则补最小对照，不能用单边 UVM PASS 代替；无需重跑已有效的其他历史验收 |
| S2-04 统一入口复现与签收 | 用入库入口在新的 guest build 目录复现 36 正例+2 负例并生成正常 coverage 报告，追加验收记录 | 结果满足 S1B 既有门禁；5 个关键 cover 命中、覆盖缺口解释一致；source/config/命令/结果完整关联，无未解释的整理回归 |

完成结果：VCS18 新建源码/构建目录中，36 个正常 runs 全部零错误、计数匹配且排空；2 个负例按预期检出；URG 正确合并 design DB 与 36 个 normal test DB，ASSERT=100%、GROUP=89.88%、5/5 covers 命中。新增的 SV01 只读对照在原 SV 和 UVM 各运行一次，6 条事务事件的地址、数据及相对周期完全一致。32 个活动 SV 文件的 include 闭包和逐文件统计已归档。

实际源快照为 `1c655ae` 加本次脚本/probe 与现有注释，manifest 为 `496d0c0b4cee02b0b283a96585d805f67a583d0cd555847506b85d3dbfc36c43`。所有证据以该快照为准；源码、命令、配置、结果与报告已相互关联。此前 2–3 工作日是开工估计，现以已完成的验收结果关闭任务，不再作为剩余工作量。

下一步进入 S3 的 H1/H2 相邻 dirty forwarding、Stall/PLRU 历史触发。S4 的 CMO/合法 kill 和 S5 的全实例覆盖收敛保持原阶段边界，本轮没有提前实施。

### 9.1 任务归属与去重规则

| 任务 | 唯一首次交付阶段 | 后续处理 |
| --- | --- | --- |
| 现有 SV01 的 UVM 封装、配置包/vif/objection 与用例完成等待 | S1A 已有 | S1B 扩展既有组件，S2 仅整理复核 |
| SV/UVM 同事务、同延迟等价检查 | S1A，仅限 SV01 | S2 引用证据；新功能不补造 SV 对照版 |
| 完整 Model/PLRU、写回 responder、事务 ID、串行 gap/延迟入口、通用 drain/watchdog | S1B | S2 不重写；S3/S4 复用并启用新场景 |
| 基础六类闭环、全局 flush 集合检查、基础 SVA/COV 与 checker 自测 | S1B（SV01 复用 S1A） | 后续回归保留，不再作为新建任务计数 |
| 统一回归入口、证据索引、环境一致性验收 | S2 | 复核现有交付并补缺，不再整套迁移 |
| H1/H2 相邻 dirty forwarding、Stall/PLRU 历史触发 | S3 | 基础第 5 tag 替换与 invalid-first 复用 S1B |
| H3～H5 CMO、合法 kill 与相关 flush 边界组合 | S4 | 全局 flush 模型/集合检查复用 S1B |
| 固定实例全 set/word/byte/way 覆盖收敛 | S5 | 沿用已有场景补覆盖缺口 |

去重的是首次实现和首次验收任务，既有场景仍留在后续回归中。阶段转换不增加第二套模型、第二套 BFM 或平行维护的 SV 场景集。

### S3：增加设计历史缺陷触发场景

独立实施建议见 [S3 阶段建议](Dcache验证平台S3阶段建议.md)，包括 E/M 调度与采样、H1/H2 配方、局部 checker、16 个建议正常配置、隔离 mutation 和阶段退出条件；目前为规划，尚未执行 S3。

不增加配置、不更换 Model。复用 S1B 已完成的同 set 第 5 条冲突行、有效/无效 way 分配和基础替换检查；新增相邻操作、外部 Stall 和 E/M 地址错开的历史触发配方，扩展 dirty forwarding 与 PLRU 的 SVA/COV。

优先落实后文 H1/H2：先数据正确，再替换与保持窗口正确。H1 的相邻 dirty 旁路用 SVA 直接检查，写回再做最终数据检查；不要为了让旧的一路配方立即逐出 A 而改回 1-way。不得把内部 VictimWay 读出来作为 Model 的选择结果。

退出条件：4-way 中每个 way 都经历命中/dirty eviction；至少一个序列区分 true LRU 与 tree-PLRU；预先列出的历史突变被对应 checker 检出。

### S4：CMO、flush 与 kill

补充 H3～H5 的独立 CMO 语义和合法 kill 生命周期处理；全局 flush 的基础模型与集合检查复用 S1B，仅增加与 CMO/合法取消相关且符合接口契约的边界组合。通过已有 E/M 调度入口启用 CMO 后立即访问不同 set 的配方，不改变固定接口宽度、beat 数或 Model 存储结构。

退出条件：clean/dirty/miss 的 CMO 矩阵通过；必须触发 #1725/#1746 类 SRAM 地址更新窗口；所有数据写回都由真实 bus monitor 检查，而非 backdoor 读取后直接更新 expected。

### S5：固定实例覆盖收敛；集成扩展单列可选项

使用同一编译配置扩展访问集合，覆盖全部 64 个 set、8 个 word、8 个 byte lane、4 个 way、高位 tag、长等待和已有 CMO 配方；必要时补充轻量 SelHPTW 切换/外部保持的端口级场景。

H6/H7 的完整 fence.i trap、#1538 复现，以及 non-cacheable CBO_ZERO、跨行未对齐和真实 AHB，列为需要新范围授权的父工程集成任务，不是本次单元平台必须一路做完的阶段。

退出条件：固定实例必达 bins 收敛，5 个主线历史课题完成适用性/触发/checker 记录；区分“单元边界已覆盖”和“CPU 原始 bug 已复现”。无需其他模拟器或其他参数配置通过，才允许本次平台验收。

## 10. 用真实 GitHub historical bugs 驱动增量

以下按环境依赖顺序排列，而非单纯按提交日期排列。相关修复 diff 已结合本地 Git 历史检查；issue/PR 页面在本次考察中查询。测试配方是本文的迁移建议，不是声称已在本地复现。

筛选规则：保留能转化为独立设计不变量的历史问题，例如字节保持、dirty forwarding、PLRU 更新、CMO 失效和重新寻址；移出只要求解释不同模拟器行为的工具问题。问题最初在哪个模拟器发现，不决定它是否值得测；有明确 RTL 机制、能在固定配置下构造检查，就可以在 VCS 中验证，但没有实测前不保证旧缺陷一定在 VCS 下重现。

H1～H5 为主线设计课题；H6/H7 为集成边界参考。本次不以“GitHub 上所有 cache issue 都复现”作为完成标准。

### H1：dirty bit 同址读写旁路，数据基础阶段

- 历史证据：[8a4868ac5，2024-11-12](https://github.com/openhwgroup/cvw/commit/8a4868ac57e79c4b06b083dde0e8f3b854c7422f)。补丁在更新 dirty 位时，对 tag/data set 相同的情况直接转发新的 Dirty。
- 最小配方：四路已就绪时对 A 做 store hit，分别制造 `CacheSetData==CacheSetTag` 和不相等的合法读地址窗口；用每 way 的 SVA 在下一采样点检查 dirty 更新/旁路。随后通过模型计算的访问历史让 A 成为 victim，再访问同 set 新 tag 检查写回。
- 新增内容：相邻操作配方、dirty forwarding SVA 和对应覆盖；存储与 PLRU 预测从 S1B 复用。
- 检查：同址 dirty 更新必须在对应观测点反映新值，异址读取不能串用；A 真正成为 victim 时写回须包含刚写入的字节，其他行不能被污染。相邻旁路缺陷由时序断言捕捉，较晚写回不替代该检查。
- 四路约束：组未满时新 tag 只分配 invalid way；store A 又会将 A 更新为近期使用。不能把 “A dirty→任意 B miss→必须写回 A” 当成本配置的普遍规则。
- COV：dirty 更新的同址/异址窗口、断言前件命中，以及已预测 dirty victim 的实际写回。
- 本地状态：存在补丁对应的 Dirty forwarding 代码。

### H2：Stall 期间 LRU 地址/状态污染，固定四路时序测试

- 历史证据：[3137fd7db，2024-11-11](https://github.com/openhwgroup/cvw/commit/3137fd7db207472d09ff44bf455f43c831d10a61)。修复增加独立 LRU 地址选择，将 Stall 纳入选择条件。
- 最小配方：4-way 填满 set S，建立确定的 PLRU 历史；M 阶段保持 S，E 阶段预备另一个 set T；施加合法 Stall 后释放，再向 S/T 分别制造替换。
- 新增内容：两阶段地址错开的 Stall 配方与断言/覆盖；补齐当前缺少的 E 预备/M 调度，复用独立 tree-PLRU，保留 driver 的 legacy 行为。
- 检查：受影响 set 的下一 victim 与独立预测一致，未访问 set 的历史不被污染；不要要求每个 Stall 周期整个 LRU 模块完全静止。
- COV：Stall×E/M 同/异 set；替换 victim 的所有 way。
- 本地状态：`AdrSelMuxSelLRU` 已包含 Stall。

### H3：clean 行执行 CBO.FLUSH 后仍 valid，CMO 语义阶段

- 历史证据：[b7b7c7972](https://github.com/openhwgroup/cvw/commit/b7b7c797265fe789e6875b015b0a2d0309b138de) 修复 clean 行 flush 未清 valid；紧随的 [383fce552](https://github.com/openhwgroup/cvw/commit/383fce552227c1201df7fc111bcc237833f8e416) 调整条件，避免 dirty 路径过早清 valid。
- 最小配方：clean A→CBO_FLUSH(A)→load A，必须重新 fetch；dirty A→CBO_FLUSH(A) 必须先写回再失效；CBO_CLEAN(A) 后 load A 应保留命中。
- 新增环境能力：独立 CMO enum、valid/dirty 行模型、对“没有 bus 操作”的检查。
- 检查：语义顺序、写回数据和后续是否 refetch；单独比较 read data 不足以发现 clean 行未失效。
- COV：clean/dirty × clean/flush × 后续 hit/refetch。
- 本地状态：具备修复条件，但仍应加入多路、无关 dirty way 的扩展组合。

### H4：CBO.ZERO 后缺少 SRAM 重新寻址，背靠背阶段

- 历史证据：[#1725](https://github.com/openhwgroup/cvw/issues/1725) 报告 zero 一个地址影响另一个地址；本地修复 [d08350fdd](https://github.com/openhwgroup/cvw/commit/d08350fdda402f48ac1bdf93611dc6ba110662c9) 增加 no-eviction zero 的 stall/ADDRESS_SETUP。
- 最小配方：两个不同 set 的有效行 A/B 保存不同非零图案；CBO_ZERO(A) 后紧接 load B，再读 A 和邻近行。改变 zero 的行内地址低位，并覆盖 hit/miss、clean/dirty victim。
- 新增内容：使用既有 E/M 相邻调度入口的 CMO 配方，以及 CMO 完成/下一 SRAM 寻址的检查；不重写基础接口。
- 检查：A 整行零，B 与邻行不变，zero 的合法 WriteData 必须为零。
- COV：zero-no-eviction→next-op different-set，first/middle/last offset。
- 本地状态：已包含相应 ADDRESS_SETUP 修复。第一版全插 bubble 的 TB 不足以验证该修复。

### H5：CBO.INVAL 后紧接 load 返回错误，CMO 时序推广

- 历史证据：[#1746](https://github.com/openhwgroup/cvw/issues/1746) 报告 inval 后返回非预期数据；[0e36f780e](https://github.com/openhwgroup/cvw/commit/0e36f780e2bcb802338058fb621b8bf3986284f7) 将无 dirty writeback 的 CMO 统一转入 ADDRESS_SETUP，并纳入 stall 条件。
- 最小配方：A/B 不同 set，重复修改 A；在 A 行内不同 offset 做 inval，然后立即访问 A/B。dirty inval 用本地 discard 策略检查 backing 旧值，不套用“最新 store 永远可见”。
- 新增内容：复用 H4 的相邻时序，仅新增配方和覆盖，不新增 driver 类型。
- 检查：无串行数据、目标失效正确、无关行保持；检查因失效导致的真实 refetch。
- 本地状态：已包含全 CMO 的 ADDRESS_SETUP/stall 条件。

### H6：fence.i 与 trap 并发，可选集成参考

- 历史证据：[#1714](https://github.com/openhwgroup/cvw/issues/1714) 与 [PR #1750](https://github.com/openhwgroup/cvw/pull/1750)，引入独立 InvalidateFlushStage 等调整。
- 单元配方：在无其他写入的受控条件下，组合 invalidate 与 InvalidateFlushStage，检查 valid/PLRU 是否按契约保持；检查提交前被 FlushStage 杀死的 store 不写 RAM。
- 新增环境能力：kill/reset epoch、final write-enable SVA、取消覆盖。
- 边界：真实 Dcache 的 `InvalidateCache` 在 LSU 中接 0；全 cache invalidate 属于通用 cache 模块端口测试，不是该 Dcache 实例的主功能。原始 fence.i→I$ invalidate+D$ flush+trap 需要 IFU/LSU/流水集成测试。
- 本地状态：新增端口与相应连线已存在；不据此声称原始 SoC 场景已验证。

### H7：HPTW/ITLB miss 并发导致 store 丢失，可选集成研究

- 历史证据：[#1538](https://github.com/openhwgroup/cvw/issues/1538) 在初次考察时为 reopened/open；相关修复被 [PR #1774](https://github.com/openhwgroup/cvw/pull/1774) 回退，回退说明提到 FPGA Buildroot 失败。本轮未刷新 issue 状态。
- 单元配方：先检查 SelHPTW 导致地址来源切换、切回后 tag/data 重新对齐，以及外部 Stall/FlushStage 下 pending store 的处理。
- 新增环境能力：复用 E/M 控制和数据保持监测；记录外部控制的具体波形脚本。
- 边界：BTB、DTLB/ITLB、页表权限与完整 HPTW 状态不在提取 DUT 内，不能声称在裸 cache 上复现完整 issue。
- 本地状态：包含回退，不能把曾出现过的 fix commit 当作当前已修复证明。列为 open integration risk，而非已完成单元回归条目。

### 10.1 每个 bug 的交付闭环

每个新增项只要求一个小闭环：

```text
GitHub issue/commit/PR
  -> 本地版本适用性与前置条件
  -> 最小端口级 stimulus / 明确的集成缺口
  -> 一个主要 checker + 一个触发覆盖点
  -> 修复版 PASS 与缺陷版/定向突变 FAIL 的证据
```

报告字段建议：`bug_id、source_url、fix_sha、revert_sha、fixed_config_id、vcs_version、precondition、sequence、checker、coverage_bin、expected_status、observed_status`。配置 ID 与 VCS 版本是可追溯信息，不是新增回归矩阵轴。

历史 checkout 经常存在端口和参数漂移，不为了迁就旧版本更改固定配置或长期维护一套旧 TB。允许时在隔离副本中仅回退相关 RTL 条件做突变，并明确标记为“历史缺陷机制的 mutation”，不要宣称等价于完整旧版本。只有旧版本本身可沿用同一接口/配置时才考虑原样复现；否则记录边界。不要在当前工作树反复 checkout、覆盖用户 RTL。

### 10.2 移出主线：TOOL-752

[#752](https://github.com/openhwgroup/cvw/issues/752) 与 [2fc9edff4](https://github.com/openhwgroup/cvw/commit/2fc9edff45194d02d523a411869fcea31e9a0e10) 留作工具历史说明，不设置专门的 VCS/Verilator/Questa 对照任务，不计入主线 bug 完成率，不将其复现作为本平台验收条件。

仍保留不同 way 的 tag/data 隔离、LRU 正确性、合法采样和无竞争写法：这些是设计/TB 的基础要求，不需要以工具争议作为测试理由。使用 VCS 也不能取消 `$past` 首拍保护、clocking 采样或 X 检查。

## 11. 前序考察保留的后续测试线索

本节保留 2026-09-04 的 DUT 测试线索，供后续场景规划使用，不属于本轮实现进度检查的新发现，也不用于质疑现有验证环境。R1/R2 的 CMO 扩展主要归 S4，R3 的全局 flush 基础闭环归 S1B，R4 的全实例收敛归 S5。

### R1：HitLineDirty 的来源未显式按命中 way 限定

本地 `cacheway` 的 `HitDirtyWay = Dirty & ValidWay`，顶层再执行 `HitLineDirty = |HitDirtyWay`。其信号名看起来像“命中行是否 dirty”，实际表达式没有 HitWay 限定。

建议专测：同 set 内 clean A 与 dirty B 共存，在 A 上做 clean/flush/zero，检查不该发生的写回、A/B 的有效性、以及 B 的数据保持。需要结合状态机与选 way 路径复现后，才能判定是正确但保守的操作、性能问题还是功能错误。

证据：[HitDirtyWay](D:/验证项目/cvw/cache_extracted/src/cache/cacheway.sv:115)、[HitLineDirty 汇总](D:/验证项目/cvw/cache_extracted/src/cache/cache.sv:137)。

### R2：CMO/普通 miss 共用输出旁路

`SelFetchBuffer` 在 WRITE_LINE 和 ADDRESS_SETUP 都置位，CMO 也会经过 ADDRESS_SETUP。CPU monitor 不能在每个低 CacheStall 周期盲目比较 ReadDataWord；CMO 没有普通 load 返回，必须确认正在完成的是哪种操作。

建议专测 CMO→load、store miss→load、writeback ACK→fetch 的相邻边界，而不是因为某周期 ReadDataWord “不对”就直接判错。

### R3：全局 FlushCache 不等于 CBO_FLUSH

全局 FlushCache 扫描全部 dirty 行写回，代码并不因此统一清除所有 valid；CBO_FLUSH 是目标行写回并失效。Model 必须用不同操作枚举和后置条件。

全局 flush 中 dirty 清除的时点也不同于普通写回完成；RTL 注释明确讨论单核条件。不要套用 snoop/多核一致性断言。

### R4：固定四路配置下的初始化与边界

新平台一直运行四路，不存在绕开 PLRU 的初期配置。用稀疏访问调试后，仍须覆盖末 set、末 word、末 byte 和高 tag，不能把“只访问前两个 set”误写成完整实例覆盖。VCS 的四态控制检查也不能替代 valid 约束：行为 RAM 的 bit 存储会隐藏部分未初始化 X，复位断言应围绕 valid、控制和合法数据使用点，不围绕全 RAM 清零。

## 12. 工具、回归与验收

### 12.1 只使用一个 VCS 基线

沿用既定 **VCS O-2018.09-SP2 + UVM 1.2** 工作环境，接受其正确性和可用性，不重做工具选型或环境验收。`D:/w1465` 的既有工具记录仅作历史索引；本轮进度更新不新增运行结果。

`tb/dcache/files.f` 已存在；以下调用约定继续沿用，用于未来新增场景的正常回归。本目录的 Makefile/产物索引可在 S2 按需要归档，不作为 S1B 开工门槛：

- 工具明确使用 `-full64`，保持 SystemVerilog 编译和统一时间精度。
- VCS18 使用独立 WORK 库映射；分阶段编译时 UVM 选项、DPI 链接按该安装版本的已知流程处理，不混用 VCS2023 专用选项。
- 按既有记录保留 `VCS_USE_MALLOC=1`，临时清除遗留 `VCS_ARCH_OVERRIDE`；不改系统库、许可证或全局 shell 配置。
- 实施运行时在 Linux VM 的纯英文路径下使用独立工程副本和输出目录，Windows 源码保持清晰，不让旧 AHB/练习产物混入。
- S1B 新增 covergroup 与断言触发点时，将对应 ASSERT/GROUP 结果纳入既有 coverage 产物，记录实际命中项。

相关调用约束见 [现有 VCS18 toolchain](D:/w1465/AHB_Matrix_vcs18_worktree/mk/toolchains/vcs18.mk:1)。这是工具设置参考，不是新 Dcache Makefile 应直接 include 的外部工程依赖。

维持单一 VCS 版本，S1B 不包含跨工具、跨版本或配置矩阵任务。本轮仅编辑文档，不运行许可证探测、编译、仿真或 URG。

使用 VCS 不改变 Model/SCB 的独立性要求；SVA 只负责时序/控制，COV 只证明观察到场景，不能因为采用商用工具就省略数据正确性检查。

### 12.2 推荐回归层次

| 回归 | 内容 | 退出条件 |
| --- | --- | --- |
| 每次修改 smoke | S1A 运行 SV01；S1B 按交付进度扩至基础 6 类闭环，均含 SVA、结束队列检查 | 零错误、适用比较计数非零；S1B 完成后要求写回比较非零 |
| bug regression | 同一配置/同一 VCS 的 H1～H5 定向用例、必要延迟脚本 | 每个主线 bug 的 trigger/check bins 命中 |
| 小规模随机 | 热点 set、冲突 tag、word/mask、有限等待 | 先 10 seeds×100 ops 调环境，再按覆盖缺口扩展 |
| 收敛回归 | 同一配置下全部 set/word/byte/way、高位 tag、长等待、CMO 配方 | 固定实例必达覆盖与数据完整性通过，无未解释排除项 |
| checker 自测 | 注入错字节、丢 beat、错 victim、漏 invalidate | 每个突变被预定 checker 稳定检出 |

seed 数是调试/回归起点，不是正确性证明；每个随机失败保存事务与延迟脚本并缩减为定向用例。

### 12.3 最终验收清单

- 提供活动 SV/SVH 的逐文件物理行数与编译清单；保留正常排版、必要注释和完整检查，不设置物理行数通过门槛。
- 新平台不复制、include 或链接六个旧习题的验证代码；不依赖旧练习 runner。
- 原始 RTL 不因迁就 TB 被修改；若有独立修复另开明确的变更范围。
- S1A 的 SV01 在同一 VCS、同一最终配置、显式事务和延迟脚本下保持 SV/UVM 轨迹一致；S1B 新增场景由独立 Model/SCB 验收，不要求补造纯 SV 对照版。
- S1A/S1B/S2 的封装、功能补齐、环境整理各有唯一归属和验收记录；原 S2 不重复迁移或重写，后续阶段复用已有基础场景。
- Model 不读取 DUT 的数据/dirty/victim 作为期望，不与 responder 共享可变内存。
- CPU load、store merge、bus writeback 整行、地址、数量、顺序均有独立检查。
- SVA 真正启用且关键 antecedent 被触发；环境错误与 DUT 错误分开报告。
- COV 按完成/取消事件采样，历史触发链有明确 bins，未支持功能单独列出。
- 始终使用 64 sets × 4 ways、64 B line、64-bit 数据口；PLRU、八拍与边界覆盖达标，不要求其他配置。
- TOOL-752 不进入 DUT bug 完成率，不要求 Verilator/Questa 或第二 VCS 版本通过。
- 仿真结束前 drain；pending/expected/actual 清空；至少发生过预期的比较和写回。
- 对 #1538、fence.i trap 等完整系统行为明确标注单元级验证边界。

## 13. 建议实际开工顺序

当前 **S1B/S2 均已验收，下一步从 S3 的 H1/H2 bug 复现开工**。复用当前 Model/SCB、基础场景、统一 VCS18 runner、单用例 seed/延迟复跑和证据格式；S2 不再有待办事项。

先定位历史触发条件，再按 **S3 的 H1/H2 → S4 的 H3～H5/合法 kill → S5 的固定实例覆盖收敛** 推进。每项新行为单独实现、验证和提交。H6/H7 留作可选集成扩展，TOOL-752 不进入主线。

整个过程变化的是请求序列、访问地址集合和功能检查的深度；不变化的是 DUT 几何、接口宽度、基本数据结构、VCS 版本和采样契约。发现真实问题仍要修正，但不人为制造配置迁移和旧习题重构的返工。

这一方案以清晰、可维护的实现保持可追溯的闭环：**接口契约正确、参考预测独立、实际观测完整、历史问题能定位。** 代码规模通过功能范围和重复程度控制，正常排版不受行数配额限制。

---

修订记录：2026-09-05 调整为先迁移简单 SV 测试、再在 UVM 中补齐功能；2026-09-07 按当前仓库 HEAD `6ae5837`、`tb/dcache` 全部 17 个 SV 文件及 `files.f` 更新实现进度，并新增独立的 S1B 建议文档。同日按用户反馈修正代码规模陈述：早期功能估算不作为物理行数上限，撤回逐组件行数配额及由此推导的剩余行数。本轮接受现有环境正确性，没有修改 RTL/TB、运行编译仿真或重新查询外部历史资料。1048 行为当前实测体量，阶段退出条件为后续功能目标；历史 GitHub/父仓库材料均保留其原考察时点。

2026-09-22：依据 DEBUG_LOG 更新 S1B 已验收状态，将 S2 明确为 4 个收尾工作包；修正显式 E/M 双槽的阶段归属。本次仅更新文档，未重新运行 EDA。

2026-09-22（S2 完成）：统一 runner、自动判定/索引、环境复核及新目录复现全部验收通过；补齐 SV01 双边轨迹，阶段转入 S3。详见 `tb/dcache/S2_ACCEPTANCE.md`。

2026-09-22（S3 规划）：新增独立 `Dcache验证平台S3阶段建议.md`；核对 H1/H2 历史修复及本地实现，明确相邻采样、事件排序、定向矩阵和隔离突变验收。本次仅更新文档，未执行 S3。
