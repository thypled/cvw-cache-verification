# Wally Dcache 1B 阶段实施建议

> 本文保留 2026-09-07 的历史实施建议。当前实现、后续细化 spec 的范围差异及待验收事项，
> 以 [1B 交接清单](tb/dcache/README.md) 为准；历史建议不代表当前功能均已完成或测试通过。

更新日期：2026-09-07

对应阶段：总建议中的 **S1B**，本文中的“1B”与“S1B”含义相同。

进度基准：`D:/验证项目/cvw/cache_extracted`，HEAD `6ae5837`。

关联文档：[Dcache验证平台建议.md](D:/验证项目/cvw/cache_extracted/Dcache验证平台建议.md)。

本文是独立的 1B 阶段建议文档。接受当前已有验证环境的正确性，仅根据当前实现安排增量工作。当前已有 S1A 的 UVM 组件和 SV01 读路径，1B 直接在 `tb/dcache` 上增加功能。本次交付仅为文档，以下新增文件、字段、场景和退出条件均为实施建议。

## 1. 本阶段目标与边界

1B 的核心交付是 **store → dirty eviction → refetch 的四路独立自检闭环**，并补齐多 set 全局 flush、固定等待以及相应检查和覆盖。

固定条件继续采用：VCS + UVM 1.2，56-bit 物理地址，64 sets × 4 ways，64 B line，64-bit 数据口，8-bit ByteMask，每行 8 拍。S1A 的 SV01 保留为后续扩展的回归基线。

本阶段实现 LOAD、STORE、FLUSH_ALL 三类操作。CBO_INVAL/CLEAN/FLUSH/ZERO 虽已在枚举中预留，其行为模型、driver 和场景仍归 S4；H1/H2 的相邻 dirty forwarding、外部 Stall 与 E/M 异 set 历史触发归 S3；全实例覆盖收敛归 S5。1B 的 E/M 和延迟入口为这些后续场景提供基础。

交付持续使用现有 agent/env/test，不额外建立完整纯 SV 场景套件，不扩展到多 outstanding、完整 AHB VIP 或 CPU/MMU 集成。现有工具和环境不列入本阶段重新验收的任务。

## 2. 当前起点：哪些代码直接沿用

| 文件或组件 | 当前实现 | 1B 应增加的内容 |
| --- | --- | --- |
| `dc_cfg_pkg.sv` | 固定几何、地址/word/line 类型、操作和事件枚举、SV01 数据规则 | mask/tag/set 辅助类型和函数、写回事件定义、超时和延迟配置入口 |
| `dc_item.sv` | `op/addr` | `wdata/mask/gap_cycles`，LOAD/STORE/FLUSH_ALL 的字段约定 |
| `dc_if.sv`、`dc_driver.sv` | reset、LOAD BFM、地址准备、begin/done toggle、load 超时 | STORE/FLUSH_ALL 调用与 E/M 调度入口，继续保持单 M 请求在途 |
| `dc_event.sv`、`dc_monitor.sv` | CPU request/complete、fetch/ACK，字段含 cycle；fetch 去重 | 请求/总线 ID、写数据与 mask、writeback/beat/line，锁存事务归属 |
| `dc_mem_responder.sv` | 8-word 数组、八拍 refill、整行 ACK、锁存地址；拒绝写回 | 稀疏多地址 backing memory、写回采集、可复现的固定等待脚本 |
| `dc_scb.sv` | 固定地址、两次 LOAD、一次 fetch/ACK、独立期望行、最终计数 | 调用新增 Model，按请求检查 read/bus plan、dirty-line 集合和 drain |
| `dc_cov.sv` | 已创建并连接的 subscriber，`write()` 占位 | 实际功能 covergroup、完成事件归类与阶段覆盖统计 |
| `dc_sva.sv` | 4 条断言：bus 无 X、onehot0、对齐、S1A 禁写 | 保留通用断言，限定 SV01 禁写，增加写回拍和保持检查 |
| `dc_test.sv`、`dc_env.sv` | 创建/连线、reset、objection、启动 SV01、等待 `sv01_done` | 配方选择、统一完成条件、responder/SCB drain、阶段结果汇总 |
| `dc_sv01_sequence.sv`、`dc_base_sequence.sv` | 两次同址 LOAD 及基础类 | 保留 SV01；基础类添加简短操作 helper，新配方集中存放 |
| `dc_top.sv`、`dc_cpu_agent.sv`、`dc_uvm_pkg.sv`、`files.f` | DUT/SVA 实例、标准 sequencer、agent 连线与编译入口 | 按依赖加入新增模型和 sequence，复用既有组织 |

当前共 **30 个 `.sv` 文件**，包含注释与空行，不含 DUT、UVM 库、构建脚本和历史教学 TB。操作枚举预留不等于操作实现，COV 类存在不等于已有功能覆盖；这两点用于准确安排新增工作。

建议新增两个主要文件：`tb/dcache/infrastructure/dc_model.sv` 和 `tb/dcache/sequences/dc_s1b_sequence.sv`。其他能力优先扩展原文件，保留当前 `.sv` 命名方式。

## 3. 实施顺序与每一步的交付

| 顺序 | 工作内容 | 可交付的小闭环 |
| --- | --- | --- |
| 1B-01 | 扩展 item/event，新增独立 Model；responder 支持多地址初始化；SCB 从固定地址检查扩展为请求计划 | 原 SV01 仍执行两次 LOAD、一次 fetch/ACK；另一个地址的 cold load 也能独立预测 |
| 1B-02 | 增加 STORE BFM 与 mask merge，增加对应 sequence、checker 和 bins | load A → store hit A → 读回整行；写入字节改变，其余字节保持 |
| 1B-03 | 增加 store miss 的分配和 refill merge | cold store A → 整行读回；写入部分来自 store，其余来自 expected memory |
| 1B-04 | 扩展 writeback responder/monitor/SCB，加入四路 PLRU 与 dirty eviction 配方 | 四路填满 → 定向建立 victim → 第 5 tag miss → 8 拍写回 → refill → victim refetch |
| 1B-05 | 增加 FLUSH_ALL，按 dirty-line 集合检查 | 多 set dirty → flush → 再读命中且值正确 → 第二次 flush 零写回 |
| 1B-06 | 汇总固定等待变体、基础 SVA/COV、watchdog/drain 和 checker 自测 | 六类基础场景统一运行并形成逐项结果表 |

Model 的四路状态结构在 1B-01 建立，1B-04 用替换场景完整验收；不先做平面“最新写值”模型再整体替换。SVA、COV 和诊断随功能增加，1B-06 负责收口。

首个实际编码批次建议完成 1B-01 与 1B-02：先让独立模型和 store hit/mask 工作，再接入需要写回的替换场景。每一步复用上一小步的有效结果，只有新增行为或受影响路径需要回归。

## 4. 请求、调度与事件扩展

### 4.1 最小请求字段

保留 `op/addr`，增加 64-bit `wdata`、8-bit `mask` 和非负 `gap_cycles`。LOAD 不使用写字段；STORE 的 mask 每一位对应输入 word 中相同编号的 byte lane；FLUSH_ALL 的地址不参与逐行寻址，由 DUT 扫描全部 set/way。

1B 以 8 B 对齐的 word 地址发出请求：word 偏移为 `addr[5:3]`，写入 lane 由 mask 选择，数据提前放在对应 `wdata[8*b +: 8]`。不额外增加 LSU 式数据移位、跨 word 或跨 line 拼接。对齐地址上通过 mask 覆盖全部 8 个 lane。

driver 为 STORE 设置 `CacheRW=2'b01`、`ByteMask/WriteData`；为 FLUSH_ALL 设置 `CacheRW=0`、`CMOpM=0` 并驱动 `FlushCache`。全局 flush 的寻址路径依赖 `FlushCache`，应按既有接口语义维持扫描期间的控制，并在完成后撤销。它没有 CPU 读返回值，不对其完成事件套用 LOAD 的读值比较。

E/M 调度继续遵循已有地址准备、M 阶段保持和完成采样约定。增加 E 槽记录与 `gap_cycles` 入口后，1B 基础场景让下一 E 槽空闲，保留安全间隔；S3/S4 再启用相邻发射和 E/M 异 set。store→load 应遵守既有外部结构冒险间隔。此处是新增操作的接入要求，不重写现有 LOAD 采样路径。

### 4.2 最小事件扩展

| 信息 | 建议字段或事件 | 用途 |
| --- | --- | --- |
| CPU 归属 | `op_id`，沿用 `cycle/op/addr` | 一个 request 对应一个 complete，日志可定位 |
| store 输入 | request 中的 `wdata/mask` | Model 从 monitor 观察到的真实输入预测，不从 sequence 获取期望 |
| 总线归属 | `bus_id`、所属 `op_id`、锁存的类型/行地址 | ACK 与旧事务匹配，区分同周期下一笔请求 |
| 写回请求 | `BUS_WRITEBACK` | 与预测 victim 地址和总线计划配对 |
| 写回采样 | `BUS_BEAT`、`beat_index/data` | 检查实际 0～7 拍、缺失/重复、逐拍值 |
| 总线完成 | ACK 关联锁存的 bus 元数据；必要时携带组装的 `line` | 对整行比较并提交已完成的内存副作用 |
| CPU 完成结果 | LOAD 的返回数据，STORE/FLUSH_ALL 的完成标识 | 分类比较，不把写回输出误认为 CPU 返回 |

当前 `dc_event_kind_e` 为 3 bit，新增类型时同步计算所需宽度；不为未来未实现的 CMO/kill 提前堆叠大量事件。reset 枚举已有预留，1B 限于测试开始时 reset；完整 epoch 和在途取消归 S4。

monitor 继续作为 CPU/bus 实际观测入口。对暂停写回，同一 `BeatCount` 会保持多个周期，不能每拍时钟都发布一份数据；由 responder 的实际服务推进标记定义一次 beat 采样，monitor 从接口采集 `ReadDataWord/BeatCount`。该标记是 TB 调度信息，不改变 DUT 端口，也不携带期望数据。拍推进只证明服务发生，地址和数据仍由独立 SCB 比较。

事件对象发布后保持不变。同周期处理按事务归属进行：旧 bus ACK 结清旧 bus；旧 CPU 完成结清旧请求；新 CPU 计划在其新 bus 请求比较前建立。写回 ACK 周期若同时出现下一 FETCH，新请求只记录一次，不能覆盖旧写回地址。1B 基础 CPU 操作串行，先把 writeback→fetch 的交接实现完整。

## 5. 独立 Model 与 SCB

### 5.1 两份内存和一个 shadow cache

`dc_model.sv` 使用纯 SV 类，包含 `shadow[64][4]`、每 set 的 3-bit tree-PLRU、稀疏 `expected_mem` 和一个 pending plan。shadow 行包含 `valid/dirty/tag/line_data`；expected memory 的 key 保留完整 56-bit byte 地址。可以共用确定性的初始化函数，但不与 responder 共享可变存储句柄。

responder 持有自己的稀疏 `backing_mem`。首次读取未写过地址时按相同规则生成初值；收到实际 DUT 写回后只用采到的数据更新自己的内存。初始化图案应包含行地址、word/lane 的差异和高位地址影响，方便定位串行、错 tag 和错拍；SV01 的指定行保留原有 `reference_word()` 图案及预期结果。

CPU STORE 只改变模型 shadow 中受选字节并置 dirty，不直接更新任何外部内存。dirty writeback 检查成功并完成后，Model 用自己的预测行更新 expected memory；responder 用实际行更新 backing memory。最后对被访问/写回地址逐字节核对，不能用 responder 内容反填 expected。

### 5.2 固定四路 tree-PLRU

地址拆分固定为 tag=`addr[55:12]`、set=`addr[11:6]`、word=`addr[5:3]`。优先选择最低编号 invalid way；只有四路均 valid 时才遍历 PLRU 树。模型用“位指向较久未使用的分支”表达：根位指向左/右半树，每半树各一位指向其两个 way；访问某 way 后，把经过的节点指向另一分支。

采用根/左/右的独立位命名即可，不必复制 RTL 位下标或组合网络。每次有效命中或分配按最终访问 way 更新一次行为历史；store hit 也会改变历史。全局 flush 不作为普通命中访问来更新替换历史。

最小手算案例可使用：

| 操作历史 | 下一次 full-set miss 应选择的 way |
| --- | --- |
| 从空组依次装入 way 0、1、2、3 | 0 |
| 上述历史后再 hit way 0 | 2 |
| 再 hit way 2 | 1 |

同 set 地址取 `A(k)=line_base+k*4096`，构造时使用 56-bit 类型并防止溢出。不要把“第 5 tag 一定逐出最早装入行”写进通用 checker；victim 必须来自访问历史。序列如需强制逐出 A，可先访问 A 同半树的另一 way，再访问另一半树中的一个 way，并由模型确认此时 A 是 victim。

### 5.3 请求计划与提交

建议用 `begin_op / complete_bus / finish_op / reset_state` 四个简短入口完成 1B，后续再扩展取消语义。plan 至少包含预期 CPU 读值、命中/分配 way、预期 bus 操作、预期整行及完成后的 shadow/PLRU 更新。

| 请求类型 | 预期 bus plan | 完成后的模型变化 |
| --- | --- | --- |
| LOAD hit | 空 | 返回目标 word，更新访问历史 |
| STORE hit | 空 | 按 mask 合并，置 dirty，更新访问历史 |
| LOAD/STORE miss，invalid 或 clean victim | FETCH(new line) | 装入整行；STORE 再合并并置 dirty |
| LOAD/STORE miss，dirty victim | WRITEBACK(old line) → FETCH(new line) | 写回成功更新 expected memory，再安装新行 |
| FLUSH_ALL | 开始时所有 valid 且 dirty 行构成的写回集合 | 写回后清 dirty，保留 valid/tag/data |

在 CPU request 事件到达时先生成计划，使第一笔 bus 请求已有独立期望。bus 副作用在其完成时提交，CPU 完成时再提交该请求剩余逻辑变化；不得在请求开始时提前把 dirty victim 的数据写入外部 expected memory。

零 mask STORE 的数据必须保持，但该接口上的 STORE 仍可能置 dirty、更新 PLRU，miss 时仍按 write-allocate 处理。本阶段按本地 cache 的操作语义建模，不把零 mask 自动变成没有访问的 NOP。

### 5.4 SCB 的比较范围

SCB 逐请求比较 read data、bus 类型、行地址、写回整行、数量及顺序。hit 的空 bus plan 同样需要检查，出现额外 fetch/writeback 应报错。写回比较覆盖全部 64 个字节，不仅比较曾写过的 word。

flush 使用开始时的 dirty-line 集合匹配实际写回，每完成一行移除一项，检查无漏写、重复、额外写回及意外 fetch；不把 set/way 扫描顺序写死为通用模型要求。CPU 完成时，该请求的 bus plan 必须清空。

SCB 结束条件从单一 `sv01_done` 扩展为 pending CPU 为空、预期计划为空、实际待配对事件为空、responder idle，并检查该场景应有的比较次数。SV01 特定的 2/2/1/1 计数保留为用例级期望，不能继续作为所有 1B 场景的全局上限。

## 6. 八拍内存服务与固定等待

responder 在已有读状态基础上增加写回状态。读按锁存行地址从自己的 backing memory 组装 FetchBuffer；写按 beat 选择 DUT 的 `ReadDataWord`，收齐 8 个 word 后更新 backing memory 并完成事务。

写回时先设置 `SelBusBeat=1` 与 `BeatCount`，按既有采样契约在输出有效后采集，暂停期间保持拍选择。最后一拍采到后再 ACK，ACK 周期不再重复采最后一拍。FETCH 的 FetchBuffer 在整行完成后继续保持，直至既有完成/旁路读取所需窗口结束。

显式服务脚本建议采用三个字段：

| 字段 | 定义 |
| --- | --- |
| `first_delay` | 请求接受后，在既有首拍准备时序外增加的空闲周期 |
| `beat_gap` | 相邻有效拍之间增加的空闲周期；首版统一使用一个固定值 |
| `last_delay` | 第 8 拍已完成到原定 ACK 时点之间增加的等待周期 |

这些字段表示额外等待，零值不移除已有的地址/数据准备周期。读与写回各自保留必要的采样、ACK 时序；不把本接口的服务脚本表述为完整 AHB HREADY 模型。

至少保留基准脚本 `(0,0,0)`，并分别执行首拍等待 `(2,0,0)`、拍间等待 `(0,1,0)`、尾部等待 `(0,0,2)`；组合脚本 `(2,1,2)` 可用于最终 smoke 扩展。这些数值是建议的定向起点，记录脚本才能准确复现。

普通 load/store 超时应覆盖可能的 writeback+fetch 两笔服务，不能机械沿用当前固定 64 周期上限。全局 flush 使用独立预算，按 256 个 set/way 项的扫描、最多 256 笔八拍写回、脚本等待及控制余量推导。预算随服务上界计算并记录，禁止无限等待；无需为工具本身另外建立探测用例。

## 7. 六类基础场景与验收数据

建议 `dc_s1b_sequence.sv` 集中存放配方 helper，通过 test 选择配方。各类可包含几个短场景，不要求恰好六个 test 类。S1B 的名称是阶段归类，不对应复用旧六个练习。

| 编号 | 场景配方 | 必须检查的结果 |
| --- | --- | --- |
| B01 | reset → LOAD 原 `TEST_LOAD_ADDR` → 同址 LOAD | CPU request/complete 各 2；fetch/ACK 各 1；两次读值正确；第二次无总线操作 |
| B02 | load A → store hit A → 读取 A 的 8 个 word | store hit 无总线操作；选中 byte 更新，其他 byte/word 保持；覆盖单 lane、全 mask、交替 mask、零 mask |
| B03 | cold store A → 读取 A 的 8 个 word | clean/invalid 分配下仅一次 fetch；受选字节合并，未选字节为 expected memory 初值；后续读命中 |
| B04 | 同 set 填 4 tag → 命中改变历史 → 第 5 tag → 被逐出行 refetch | invalid-first、clean 替换、dirty 替换分别有检查；dirty 路径严格 WB→FETCH；写回地址/64 B 数据正确，refetch 恢复写入结果 |
| B05 | 多 set 中放 clean/dirty 行 → flush_all → 读回 → 再 flush_all | 第一轮写回集合等于预期 dirty 集合；无 fetch；读回保留命中；第二轮零写回；backing/expected 一致 |
| B06 | B03/B04 在首拍、拍间、尾部及组合固定等待下执行 | 有效拍编号 0～7，无缺失/重复；每事务一次 ACK；持续请求不重复接受；写回 ACK→fetch 不丢不重 |

B02/B03 选择 word 0、一个中间 word 和 word 7，单 lane mask 合起来覆盖 lane 0～7；使用不同字节图案避免同值掩盖错误。B04 必须使“被修改的 A”成为预测 victim 后才检查 A 写回，不能用任意 miss 代替定向替换。

B04 的 clean victim 不会产生写回数据，可通过后续对预测被逐出行及保留行的访问，核对 hit/refetch 行为；实际 way 选择如需覆盖，可加只读观测并与独立预测比较，不能把 DUT way 当作期望来源。

B05 至少包含空/全 clean 集合，以及跨多个 set 的 dirty 集合；选择 set 0、中间 set、set 63，并在末 set 的 way 3 放置一条 dirty 行，检查扫描尾部。可用整 set 四路 dirty 的子例检查各 way。最后一项定位基于独立分配模型，禁止通过 backdoor 填 dirty/data。

高 tag 地址至少保留一个定向子例，并让两个地址仅在高位 tag 上不同，检查模型和 responder 未截断地址。上述边界是 1B 基础代表场景，全 64 set 与更广交叉收敛仍归 S5。

含 store 的用例在主要场景检查完成后，通过真实 flush/writeback 清理残留 dirty 行并核对内存；先记录主要阶段计数，再单独记录清理阶段计数，避免清理产生的写回满足了原本缺失的 eviction 检查。B01 等只读用例不要求写回比较非零。

## 8. 基础 SVA、COV 与诊断

现有 bus 无 X、onehot0、64 B 对齐断言继续沿用。`assert_s1a_no_bus_write` 和 responder 的 S1A 拒写限制一起改成 SV01 专属约束，合法写回场景由其正常 bus plan 检查。

新增检查集中在以下项目：待完成 M 请求的地址/写字段保持；写回有效拍的选择和已知数据；每笔锁存事务只完成一次；有限服务条件下的有界完成。拍数量、地址、整行数据由 SCB 负责；SVA 不要求 ACK 时总线地址仍是旧写回地址，也不要求外部 Stall 时所有内部状态静止。适用的断言前件配套 `cover property`，记录实际触发。

`dc_cov` 从占位实现为功能覆盖。建议 SCB 发布已经分类和比较的完成结果，携带 model hit/miss、victim clean/dirty、mask 类型、word/set/way、bus 路径和延迟类别，再由 COV 采样。既有 monitor 原始订阅可保留给纯事件统计，功能完成覆盖以 SCB 结果为准。

1B 最小覆盖清单：

- LOAD/STORE × hit/miss；STORE × mask 类型；全部 8 个单 lane 以及首/中/末 word。
- invalid-first、full-set clean victim、full-set dirty victim；4 个分配 way 和 4 个实际 victim way。
- FETCH-only、WRITEBACK→FETCH、FLUSH writeback、零写回 flush、第二次 flush 无重复写回。
- 写回 beat 0～7，以及无等待、首拍等待、拍间等待、尾部等待。
- 首/中/末 set、高 tag 代表地址；每条新增关键断言的前件触发。

避免 set×tag×mask×way×delay 的全笛卡尔积。记录未命中的必达 bin 并补最短配方，不用全平台总体覆盖率替代 1B 清单完成度。

诊断至少包含 case、seed、delay script、op_id/bus_id、cycle、op、地址及 set/tag/word、expected/actual 数据或总线类型，另保留最近约 16 个事件。这样出现新增功能失败时能直接定位事务与阶段。

## 9. Checker 自测和阶段退出条件

新增 checker 随新增功能做两个最小自测：独立副本中改变一个期望 byte，应由预定的数据比较报错；屏蔽一次送往 SCB 的写回 beat，应由拍数/顺序或未完成计划检查报错。自测开关默认关闭，单独标注为预期失败用例，不混入正常回归统计，也不修改当前 DUT RTL。

这两个自测用于新增数据与写回 checker 的交付，不重新验证整个现有环境。错 victim、重复 flush 项等扩展自测可以随对应检查加入，CMO 漏失效自测留到 S4。

1B 完成需同时满足：

1. B01～B06 全部在既有 UVM 环境中完成独立自检，正常回归零错误。
2. Model 使用完整 56-bit 地址、64×4 shadow、invalid-first 和四路 tree-PLRU；两份内存独立维护。
3. STORE hit/miss 的 mask merge 正确；dirty eviction 写回地址、全部 8 拍和 refetch 数据均有比较。
4. 全局 flush 的 dirty 集合清空、valid 保留、再次 flush 零写回；尾部 set/way 场景有结果。
5. 拍间等待和写回 ACK→fetch 交接有实际事件；各场景预定的比较次数非零，SV01 保持自身计数要求。
6. 结束时 CPU/bus pending、expected/actual 队列清空，responder idle；普通请求和 flush 均有有限 watchdog。
7. 基础功能 bins 与关键断言触发有逐项记录；两个 checker 自测被对应检查稳定检出。
8. 提交源码版本、用例/脚本、日志与 coverage 索引、逐文件行数；已有环境运行方式继续使用。

建议结果表字段为：`case_id、source_revision、seed、delay_script、cpu_compare_count、wb_line_compare_count、fetch_count、wb_count、ack_count、pending_at_end、required_bins_hit、status、artifact_path`。预期失败自测另外记录 `injected_fault/expected_checker/observed_checker`。

只完成 store 驱动或能够跑通写回流程，不足以标记 1B 完成；阶段完成对应的是上述功能、实际观测、独立预测和检查结果均已交付。

## 10. 代码规模估计与后续交接

当前源码为 1048 物理行，包含注释和空行。原规划的 1B 约 1500～1800 行、最终约 2350～2500 行，是按功能划分作出的早期规模估计，未充分计入实际排版展开，现仅保留为粗略参考，**不再作为阶段配额或物理行数上限**。不能用估算值减去 1048，得出只剩 452～752 行可写。

实际编写时，UVM 宏、参数列表、分支、诊断信息、注释和空行都会展开源码；缩进本身不增加行数，正常换行会增加。以易读、易调试和完整检查为先，无须为排版导致的行数增长压缩代码、删除 checker/COV 或减少必要注释。

阶段交付时记录活动 `.sv/.svh` 的实际物理行数，include 文件仅计一次，用于了解体量，不计算预算剩余量或功能完成率。维护成本主要看职责是否清楚、是否有重复逻辑和不必要的抽象。可用共用 helper 归并 SCB 的重复诊断和 sequence 流程；只有功能范围或重复程度发生实质变化时才重新评估组织方式，单纯超过早期估计不影响验收。

交给 S2 的内容是已经实现的 Model/SCB、三个操作、六类配方、基础 SVA/COV、延迟与 drain，以及对应产物索引。S2 负责统一入口、配置和结果组织，不重写平台。交给 S3/S4 的是 E/M 与等待扩展入口、独立替换历史和稳定事件格式，由后续阶段启用相邻时序、CMO 和合法 kill。

## 11. 本轮进度依据

本轮逐项读取了 `tb/dcache` 的 30 个 SV 文件及 `files.f`，并读取本地 cache 的数据合并、PLRU 与 flush 相关实现以确定新增场景语义。关键入口如下：

- [现有请求与配置](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_cfg_pkg.sv)、[LOAD BFM](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_if.sv)、[driver](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_driver.sv)。
- [monitor](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_monitor.sv)、[读 responder](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_mem_responder.sv)、[SV01 SCB](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_scb.sv)。
- [COV 占位](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_cov.sv)、[基础 SVA](D:/验证项目/cvw/cache_extracted/tb/dcache/infrastructure/dc_sva.sv)、[SV01 配方](D:/验证项目/cvw/cache_extracted/tb/dcache/sequences/dc_sv01_sequence.sv)。
- [PLRU](D:/验证项目/cvw/cache_extracted/src/cache/cacheLRU.sv)、[数据通路与 flush 扫描](D:/验证项目/cvw/cache_extracted/src/cache/cache.sv)、[操作状态与写回控制](D:/验证项目/cvw/cache_extracted/src/cache/cachefsm.sv)。

本文不新增仿真 PASS 或功能覆盖命中声明。既有实现和已获确认的环境继续作为基线，后续结果按 1B 增量交付记录。
