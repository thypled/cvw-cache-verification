# Wally Dcache S4 验证建议：管理缓存行，以及正确地取消请求

2026-10-03。本文接着 [S3 验收报告](tb/dcache/S3_REPORT.md)往下讲。S3 已经完成；这里讨论的是接下来怎样验证 S4，尚未实现或仿真这些新用例。

阅读时可以先看前七节，理解各项操作和测试为什么这样安排，再看后面的模型、用例组织和验收方法。本文以提取仓库 `732bd34` 及撰写时的工作区源码为依据，核对了现有 RTL、TB、父工程 `f53653226` 的相关连接和历史修复。父工程只用于核对设计依据，不成为提取平台的新编译依赖。S3 的 PASS 只证明报告所列的源快照与场景，不能直接变成 S4 的 PASS。

## 1. S3 之后，还需要回答哪些问题

S3 已经解决了一个很重要的问题：当前请求还在使用缓存时，验证环境可以提前准备下一条请求的地址，并且知道应当在哪个时钟边沿保存当前请求的返回值。它也能让当前请求停留有限几个周期，再继续执行。

例如，当前正在读 A，下一条要读 B。`PAdr` 保留 A，`NextSet` 提前给出 B 所在的组。当前读操作可以完成时，driver 先保存 A 的返回数据，随后才让 B 成为新的当前请求。这就是后文会用到的 S3 调度能力。它并不表示同时执行两条 M 阶段请求，也不表示总线上可以有两笔尚未完成的传输。

后文把正在执行的请求称为 M 请求，把下一条请求提前给出的地址称为 E 预备地址。driver 负责驱动引脚，monitor 记录引脚上实际发生的事，Model 独立计算预期，scoreboard（SCB）将实际结果与预期比较。保留这些类名是为了便于找到代码，具体动作会在每个例子中展开。

S4 要利用这套能力回答三类新问题：

1. 对一条缓存行做 CLEAN、FLUSH、INVAL 或 ZERO 后，缓存和外部内存各自应该保存什么？下一次 LOAD 应该命中，还是重新从内存取数？
2. CMO 刚完成就访问另一个地址时，SRAM 是否已经读到了新地址？会不会把前一条操作的数据交给后一条 LOAD？
3. 一条请求被取消或执行期间发生复位时，哪些动作应当停止，哪些已经发生的动作必须保留？后面的请求还能否正常执行？

CMO 是 cache management operation，即缓存管理操作。这里每条 CBO 指令针对一条 64 字节缓存行。后文把四种操作简称为 CLEAN、FLUSH、INVAL、ZERO；`FLUSH_ALL` 始终表示已有的全缓存写回操作。

继续使用 64 个 set、每组 4 个 way、每行 64 字节、每字 64 位、56 位物理地址。set 是一组缓存位置，way 是这组中的一个位置。模型、八拍总线 responder 和统一回归脚本都继续使用现有实现。VCS/Verdi 版本仍固定为 `O-2018.09-SP2`。

FETCH 表示从外部内存取回一整行，WB 表示把缓存行写回外部内存，ACK 表示这笔行传输完成。responder 是验证环境中接收这些总线请求、提供数据与 ACK 的部件；这里一整行由八个 64 位数据拍组成。

S4 包括 H3～H5、上述四种 CMO、合法的请求取消，以及运行期间的复位和事件归属处理。完整 CPU 的异常、中断、HPTW、真实 AHB、不可缓存地址的 ZERO、跨行未对齐访问仍不在这次单元验证中。遍历全部 set、word、byte lane 的系统性覆盖留给 S5；S4 会完整检查所选 ZERO 行的八个 word，因为只检查一个 word 无法证明整行清零。

## 2. 先分清缓存里的值和内存里的值

假设内存中 A 的某个字节是 `0x11`。CPU 将它写成 `0x77` 后，缓存中的 A 变为 dirty，外部内存仍是 `0x11`。dirty 的意思就是缓存中保存了尚未写回的修改。

这时四种操作的区别很直观：

- **CLEAN(A)** 把 `0x77` 写回内存，保留缓存中的 A。接下来读 A 应当命中，读到 `0x77`。
- **FLUSH(A)** 先把 `0x77` 写回内存，再让缓存中的 A 失效。接下来读 A 必须重新取一行，仍读到 `0x77`。
- **INVAL(A)** 按本项目已有规划丢弃缓存中的 A，不保存这次尚未写回的修改。接下来重新取数应当读到 `0x11`。
- **ZERO(A)** 把 A 所在的整条缓存行改成零，保留为 valid、dirty。此时内存不一定已经变成零；以后 CLEAN 或逐出 A，才应通过真实写回把零送到内存。

因此，模型不能只记“CPU 最后写过什么”。现有的两份内存应继续分开：responder 的 `backing_mem` 表示外部实际收到的数据，Model 的 `expected_mem` 表示按已核对的写回应该留下的数据；模型中的缓存副本（shadow cache）另存缓存内容，包括尚未写回的修改。valid 表示这条缓存行有效，invalid 表示这个位置目前没有可用的缓存行。INVAL 和复位都不会自动替 CPU 保存 dirty 数据。

### 2.1 CLEAN、FLUSH、INVAL 的基本行为

下表中的 miss 表示目标地址不在缓存里，不表示随后一定需要 FETCH。前三种 CMO 不需要为了管理一条不存在的行而把它取进来。

| 操作前目标行的状态 | CLEAN 后应发生什么 | FLUSH 后应发生什么 | INVAL 后应发生什么 |
| --- | --- | --- | --- |
| 目标不在缓存中 | 不分配、不 FETCH，其他行保持 | 不分配、不 FETCH，其他行保持 | 不分配、不 FETCH，其他行保持 |
| 目标在缓存中，且为 clean | 保留目标；后续 LOAD 命中 | 目标失效；后续 LOAD 重新 FETCH | 目标失效；后续 LOAD 重新 FETCH |
| 目标在缓存中，且为 dirty | 写回目标整行，清 dirty，保留 valid | 写回目标整行，随后清 valid | 不写回目标；丢弃缓存修改，清 valid |

基本用例先让同组其他行保持 clean，以便确定总线计数：只有 dirty CLEAN、dirty FLUSH 各需要一笔写回，其他情况不需要总线传输。每笔完整写回都检查八个实际服务拍、整行数据和 ACK。随后再专门加入“同组其他行是 dirty”的测试，处理第 4.3 节的问题。

### 2.2 ZERO 要把命中和替换分开考虑

ZERO 不需要先 FETCH 目标的旧内容，因为它会覆盖整行。需要保留的是被替换掉的另一条 dirty 行。

| 操作前的情况 | 需要检查的结果 |
| --- | --- |
| 命中 clean 目标 | 目标整行变零，valid=1、dirty=1；其他行保持 |
| 命中 dirty 目标 | 目标的旧内容被零替代；其他行保持 |
| miss，组内有 invalid way | 在独立模型选出的第一个 invalid way 中建立零行；没有 FETCH |
| miss，满组，模型选出的 victim 为 clean | 替换该行，建立零行；没有 FETCH、没有必要的写回 |
| miss，满组，模型选出的 victim 为 dirty | 先完整写回 victim 的旧内容，再建立零行；仍没有目标 FETCH |

这里的 victim 指满组时需要让出位置的缓存行，由独立的四路 tree-PLRU 模型预测。不能因为看见 DUT 选了某个 way，就把模型的选择改成同一个 way。

命中时应更新的目标、miss 时必须保存的 victim，以及可能出现的额外写回，需要分别检查。基本用例按最少必要传输建立明确预期；当前 RTL 在某些四路组合下可能走更保守或错误的路径。若出现额外写回，先按预期不符保留失败，再依据地址、数据和其他行的状态判断原因，不能把“多一次写回”直接等同于“数据一定错误”，也不能直接忽略它。

### 2.3 FLUSH_ALL 仍然是另一种操作

已有 `FLUSH_ALL` 会扫描整个缓存，把 dirty 行写回，并保留它们的 valid。它不是对每一行执行 CBO_FLUSH。

S4 可以安排这样一组连续操作：先把 A、B、D 写脏，对 A 做 CLEAN，对 B 做 INVAL，再对 C 做 ZERO。此时执行 FLUSH_ALL，应该写回 C 的零行和 D 的修改；A 已经 clean，B 的未写回修改已经被丢弃。再次 FLUSH_ALL 应当没有写回。A、C、D 随后仍可命中，B 则需要重新 FETCH 并得到旧内存内容。

让这四行使用不同 set，可以先把这个组合的含义验证清楚，再考虑其他地址关系。检查前要分别保存各段的计数，避免最后的清理写回掩盖前面本来就应该发生的写回。

## 3. 把 CMO 送到 DUT 时，具体应怎样驱动

### 3.1 操作编码以实际逻辑为准

本地 `CMOpM` 端口注释把 clean/flush 的名字写反了。应沿用总计划中已经明确的编码：

| TB 操作 | `CMOpM` | `CacheRW` |
| --- | --- | --- |
| CBO_INVAL | `0001` | `00` |
| CBO_CLEAN | `0010` | `00` |
| CBO_FLUSH | `0100` | `00` |
| CBO_ZERO | `1000` | `00` |

可以从 [cachefsm.sv](src/cache/cachefsm.sv) 的 `ClearValid`、`ClearDirty` 条件核对：bit2 对应写回后失效，bit1 对应写回后保留。父工程 controller 的 immediate 译码也与上述编码相符。不要只复制端口注释。

合法 ZERO 必须同时令 `WriteData='0`。父工程 LSU 会提前选择零数据，提取出的 cache 不负责凭空生成零。`ByteMask` 可先固定为全 1；检查整行写入依靠实际的行写使能及八个 word 的读回，不把 ZERO 当成一次普通单字 STORE。其他 CMO 将无关写字段置零，`FlushCache`、`InvalidateCache`、`SelHPTW` 保持为 0。正常请求的 `FlushStage` 为 0。

`PAdr` 可以指向行内任意字节；模型使用 `line_addr()` 找到被管理的整行。建议至少用行内偏移 `0`、`27`、`63` 做代表。普通后续 LOAD 仍使用字对齐地址；CMO 的行内偏移不会把测试变成跨行未对齐 LOAD。

### 3.2 CMO 没有 LOAD 返回值

driver 仍要报告一次请求开始和一次正常完成，但 CMO 完成时不比较 `ReadDataWord`。当前 RTL 在 `ADDRESS_SETUP` 等状态会把 `FetchBuffer` 接到读数据输出上，这个数只有在真正的 LOAD 完成时才有对应的读值含义。

monitor 应检查 TB 宣告的操作与实际 `CMOpM/CacheRW` 相符，再发布事件。Model 从这些实际观察到的地址、操作和写字段建立预期，不直接读取 sequence 私下保存的答案。

### 3.3 “CMO 后立即读 B”究竟是怎样的时序

设 A 在 set S，B 在另一个 set T，B 已经在缓存中。CMO 处理 A 时，数组需要访问 S。即便 `NextSet` 已经放了 B，数组也未必真的读过 T。因此，地址出现在引脚上，和新地址经过一次有效 SRAM 读取，是两件事。

对于当前无需写回的 CMO，建议按下表核对波形。P0、P1 是连续的上升沿，N0、N1 是其前后的下降沿；每个上升沿的 monitor 数据都来自 `input #1step`，即边沿到来前的稳定值。

| 时点 | driver 和 DUT 此时做什么 | 验证环境应保存什么 |
| --- | --- | --- |
| N0 之前 | 已完成 A 的地址准备 | A 的 tag/data 查找来源已经有效 |
| N0 | `PAdr=A`，发出 CMO；`NextSet=B` | 只为 A 发布请求开始，B 还没有 op_id |
| P0 | 在 ACCESS 中处理 A；CMO 要求 `CacheStall=1`，随后转入 ADDRESS_SETUP | 记录 A 的操作和实际写入/失效条件；此时不能说 B 已读好 |
| P1 | 若外部 Stall=0，CMO 可以结束；这一边沿应实际读取 T | 保存 A 的完成资格，检查 `CacheEn`、tag/data 的读 set 都对应 B |
| N1 | 撤销 A 的 `CMOpM`，发布 A 完成，再发出 LOAD B | B 使用已经读好的数组结果，不额外插入闲置周期 |
| 后续 LOAD 完成边沿 | 采样 B 的返回数据 | 由 SCB 按 B 的 op_id 比较，不能拿 A 的缓存或 FetchBuffer 内容充数 |

需要写回的 CMO 在中间多了八拍服务和 ACK，之后仍要完成新地址读取。CMO 控制必须保持到自己的完成边沿，在交给 B 时撤销，防止它又被当成下一条 CMO。

这里要复用并扩展 [dc_driver.sv](tb/dcache/infrastructure/dc_driver.sv)，而不是重写 S3。当前流水分支只接受 LOAD/STORE，接入 CMO 时必须明确补上操作分派、引脚驱动、完成处理和预读记录。`gap_cycles=0` 本身不能证明上表发生过；原串行 BFM 仍有安全准备周期。

还有一个容易漏测的情况：若错误 RTL 没有给 B 留出正确的读取边沿，driver 可能因为“预读未就绪”自动补一个准备周期，最后数据仍然正确。因此 H4/H5 的专门用例还必须检查：**这个场景实际按预期经过了 ADDRESS_SETUP，且 B 没有靠额外准备周期才得到正确数据。** 原有自动准备功能可以保留，但被它补救过的执行不能算历史窗口已经通过。

### 3.4 外部 Stall 要放在说明过的位置

S3 的 `stall_cycles` 只支持已经准备好的 ACCESS 命中，不能直接拿来让 CMO 从第一拍就 Stall。CMO 通常会自己拉高 `CacheStall`，当前 driver 对这种组合也会报配置错误。

S4 建议新增一个明确的用法：等 CMO 到达 ADDRESS_SETUP 后，外部再保持 1 或 3 个周期，然后释放。保持期间不发布完成；释放后经过一个允许前进的上升沿，才让后续 LOAD 接替。确认 CMO 的写回、清零或失效没有因此重复发生。

总线等待继续使用 responder 的 `first_delay/beat_gap/last_delay`。它控制的是一行传输服务有多慢，与外部 Stall 是不同的事情。

## 4. H3：怎样证明 CLEAN 与 FLUSH 的区别真的被检查了

历史问题 H3 是 clean 行执行 FLUSH 后没有失效。修复先加入 clean 行的失效路径，随后又限制了提前失效的条件，避免 dirty 路径在写回之前丢失有效选择。依据见 [b7b7c7972](https://github.com/openhwgroup/cvw/commit/b7b7c797265fe789e6875b015b0a2d0309b138de) 和 [383fce552](https://github.com/openhwgroup/cvw/commit/383fce552227c1201df7fc111bcc237833f8e416)。本节测试是针对当前提取配置设计的，不是原历史系统测试的照搬。

### 4.1 从一个“数据相同也可能出错”的例子开始

先 LOAD A，使它以 clean 状态进入缓存，再执行 FLUSH(A)，随后重新 LOAD A。

这两次 LOAD 很可能读到完全相同的数据。只比较数值，就算 FLUSH 根本没有失效 A，测试也会通过。因此必须同时检查第二次 LOAD 产生了一次真实 FETCH；FLUSH 自己则没有写回，也没有 FETCH。

与它配对的用例是 CLEAN(A)。操作后再次 LOAD A 应当命中，没有 FETCH。把这两个用例放在一起，可以证明验证环境分得清“保留”和“失效”，而不是碰巧读到了正确数值。

### 4.2 再加入 dirty 行和写回顺序

通过合法 LOAD/STORE 为 A 准备八个可区分的 word，并做一次部分字节 STORE。保留修改前后的独立期望，这样整行写回比较既能发现漏掉最新数据，也能发现不该改的字节被覆盖。

对 dirty A 执行 FLUSH 时，应看到：

1. 总线写回地址是 A 的行地址；实际服务拍恰好为 0～7，内容是 A 的最新整行。
2. 在 ACK 之前，目标行仍能为这笔写回提供正确的 tag 和数据，不能提前失效导致地址或数据选择丢失。
3. 完成写回之后 A 失效。再次 LOAD A 发生 FETCH，读回刚才保存的内容。

dirty CLEAN 使用相同的数据准备方法，但完成后 A 仍 valid。接下来的 LOAD 命中，再 CLEAN 一次不应重复写回；也可以再做 FLUSH_ALL，确认 A 已不在需要写回的 dirty 行集合里。

这里既要有每拍及整行的 SCB 检查，也要有只读的局部断言，观察写回完成前后的 valid/dirty 更新。仅在很久以后读回正确，不能证明中间没有提前清 valid。

### 4.3 四路配置里，不能只看目标行

当前 [cacheway.sv](src/cache/cacheway.sv) 的 `HitDirtyWay = Dirty & ValidWay` 没有与 `HitWay` 相与，顶层 `HitLineDirty` 又对所有 way 求或。所以，信号虽然叫“命中行 dirty”，实际表达式还会受同组其他有效 dirty 行影响。

另外，`LineDirty` 主要对应被选作 victim 的位置，ZERO 的路径判断会使用它。这意味着“目标是否 dirty”和“候选 victim 是否 dirty”应分别安排测试。

建议先将同组四行 A、B、C、D 填满，让它们的数据明显不同，再逐项执行：

- A clean、B dirty：对 A 做 CLEAN 和 FLUSH，检查是否出现额外写回，写回的是谁，以及 B 的数据和 dirty 状态是否保持。
- A 不在缓存中、组内存在 dirty 行：对 A 做 CLEAN、FLUSH、INVAL，确认没有误分配 A，也没有因为某个 way dirty 就把它当成 A。
- A 已命中、B 为另一个 dirty 候选 victim：对 A 做 ZERO，检查实际被清零的仍是 A，B 没有被覆盖，也没有出现两份相同 tag 的有效行。
- A dirty、独立模型选出的另一候选 victim 为 clean：再对 A 做 ZERO，区分目标 dirty 和候选 victim dirty 两种条件。

准备 dirty 数据本身会改变 PLRU，所以要在准备结束后重新执行确定的命中历史，再由模型算出候选 victim。不要根据 DUT 的 `VictimWay` 倒过来选择刺激或期望。

若上述用例出现额外写回，应保留精确失败记录并定位。如果只是设计允许的保守写回，必须在最终验收前写明允许的条件、行地址和数据检查，并把它作为明确的项目约定；如果污染其他行、错误丢弃 dirty 数据或产生重复 tag，就应当保留为功能失败。不能从本次 DUT 日志反推“正确次数”，也不能把异常路径全部放进允许列表。

这些是当前源码给出的测试线索，本次没有执行动态复现，不能据此宣布当前 RTL 已存在某个新 bug。

## 5. H4、H5：CMO 之后紧接的那一次访问

H4 的历史修复为不需要逐出 dirty 行的 ZERO 增加了 Stall 和 ADDRESS_SETUP；H5 又把相关处理扩展到其他无需写回的 CMO。分别见 [d08350fdd，关联 #1725](https://github.com/openhwgroup/cvw/commit/d08350fdda402f48ac1bdf93611dc6ba110662c9) 和 [0e36f780e，关联 #1746](https://github.com/openhwgroup/cvw/commit/0e36f780e2bcb802338058fb621b8bf3986284f7)。当前 RTL 包含这些条件，正常用例预期应通过，是否真的经过关键时序要由波形和检查记录证明。

### 5.1 先把 A、B 准备成容易分辨的两行

沿用地址公式 `line(set, tag) = (tag << 12) | (set << 6)`。例如 A 使用 set 3、tag `0x10`，B 使用 set 7、tag `0x20`。同组其他行更换 tag，相邻物理行另选为观察对象。

通过合法 STORE 写入 A/B 各自的非零图案，八个 word 也各不相同。需要 clean 状态时，先用已经验证的 FLUSH_ALL 保存数据，再读回确认。这样不用改 responder 的初始数据函数，也不会因为 A 和 B 恰好都是零，而发现不了“把 A 的数据当成 B 返回”的错误。

### 5.2 H4：ZERO(A)，立即 LOAD B

先选择 ZERO 不需要写回的情况。让 `PAdr` 处理 A，同时用 `NextSet` 准备 B，严格按第 3.3 节执行。

首先检查紧接着的 LOAD B 返回 B 的原图案。然后读取 A 的八个 word，每个都应为零；读取 B、A 的相邻物理行以及同组其他有效行，确认没有被清零或串用 tag。ZERO 操作期间不应为了 A 发起 FETCH。

最后 CLEAN A，通过真实八拍写回证明整行零确实送到内存，再 INVAL A、LOAD A，确认重新取回的仍为零。清理动作在这些主要检查之后执行，并单独计数。

依次增加下列变化：

- ZERO 地址使用行内偏移 0、27、63，后续仍逐字读完整行。
- A 原先不存在，但组内有 invalid way；仍应直接建立零行，不 FETCH。
- A 原先不存在，满组的 victim 分别为 clean、dirty；dirty 情况必须先保存 victim，并通过之后重新读 victim 证明没有丢数据。
- 后继地址改为同组不同 tag，再交换 A/B 所在 set，排除只对固定一组地址正确的情况。

其中“无需写回、下一请求访问不同 set、没有额外准备周期”是 H4 必须实际出现的组合。dirty eviction 的较长流程不能替代它。

### 5.3 H5：INVAL(A)，立即访问 A 或 B

INVAL 后先做两种不同的后续访问：

**立即 LOAD B** 用来检查新地址有没有正确进入数组。B 已经在缓存中，应直接返回 B 的图案。

**立即 LOAD A** 用来检查 A 是否确实失效。必须发生新的 FETCH。若 A 原先 dirty，而且没有 CLEAN，读回的应是旧内存数据；若先 CLEAN 再 INVAL，读回的才是更新后的数据。

把 dirty INVAL 的例子做成两轮，每轮 STORE 不同的数据，再 INVAL、重新 LOAD A。两轮都应回到各自已保存的内存值，不能把第一次失效前的缓存数据偷偷留给第二轮。

同样选取 0、27、63 三个 CMO 偏移。再把“无需写回的 CLEAN/FLUSH 后立即 LOAD B”补上，验证当前推广后的 ADDRESS_SETUP 处理确实适用于这些操作。需写回的 CLEAN/FLUSH/ZERO 各保留一个 ACK 后继续访问 B 的例子，检查旧总线和新 CPU 请求没有认错归属。

## 6. 取消请求：必须说明到底取消到哪一步

这里的 kill 表示上游取消一条尚未产生不可撤回影响的请求。`FlushStage` 是流水级取消信号，与 CBO_FLUSH、FLUSH_ALL 都不是同一件事。

“CPU 尚未报告完成”不等于“什么都没发生”。STORE 命中可以在第一个写入上升沿就修改 SRAM；ZERO 和 INVAL 也可能在 ACCESS 的第一个作用边沿改变状态。到了下一个下降沿才拉高 `FlushStage`，已经不能把这些修改解释成从未发生。

`CacheCommitted` 也不是完整的取消许可。它在 ACCESS 中为 0，但命中写入可能就在这一状态发生，普通 miss 的组合总线请求也可能已经出现。

### 6.1 第一批取消测试只选择清楚的时间点

建议必测以下两类：

**下一条请求只准备了 E 地址，还没成为 M 请求。** 取消它时撤销地址预备记录，让它永远不要产生 CPU_REQUEST，也不分配 op_id。这个动作只取消后继请求，不对正在执行的 M 请求拉高 `FlushStage`；旧请求照常完成。之后发送另一个合法请求，确认没有被“之前承诺要发出的地址”卡住。

**M 请求已经被观察到，但 `FlushStage` 在它的第一个作用上升沿之前就有效。** A 的地址应当事先读好；driver 在同一个发射下降沿给出操作字段和取消信号，使第一个作用上升沿上的最终写使能受到抑制。monitor 可以在同一次采样里观察到请求开始和取消，必须先为这个请求建立记录，再终结为取消，不能把它发布成正常完成。

第二类先做 LOAD hit、clean STORE hit、dirty STORE hit，以及四种 CMO 的命中情况。ZERO 还可加一个目标 miss、存在 invalid way 的例子。每例都确认此前没有接受任何总线请求，也没有经历过一次未被抑制的目标更新。

取消边沿之后，在约定下降沿撤销被取消请求的 `CacheRW/CMOpM` 等字段，再解除取消控制，防止残留操作在下一拍重新执行。与父工程连接保持一致，M 取消时让 `InvalidateFlushStage` 随 `FlushStage`，而 `InvalidateCache` 仍为 0。driver 结束这个 item，但只发布一次取消，不发布正常 done。取消功能默认关闭，既有 sequence 的行为保持原样。

对 STORE，准备可区分的旧数据和待写新数据，取消后 LOAD 仍读旧数据。clean 目标不能被置脏，原本 dirty 的目标则仍保留取消前的修改。对 INVAL/FLUSH，目标仍应有效；对 ZERO，原图案不能变零；对 CLEAN，取消前的 dirty 状态应保留，之后一次合法 CLEAN 仍应写回。

每种用例都再执行一条新请求。只看到被取消请求没有完成，却从此再也不能访问缓存，仍然是失败。

### 6.2 直接检查最终写使能

在取消的作用边沿，观察各 way 的 `SelectedWriteWordEn`、`SetValidEN`、`ClearValidEN`，确认没有 data/tag/valid 写入；dirty 数组与对应 set 的 PLRU 存储也不得出现未经允许的修改。

不能只检查 `SetDirty=0`。上游控制可能仍然表示“这是一条 STORE”，真正防止写入的是后面的 `~FlushStage` 条件。也不能要求所有 SRAM 输出寄存器或 `CurrLRU` 完全不变化；读结果刷新与写坏存储是不同现象。

写使能在边沿前采样，数组状态在这次非阻塞赋值生效后检查。每个检查都要有真实取消次数记录，避免断言从未遇到取消却显示成功。

### 6.3 已经开始的传输不能用普通 kill 随意打断

若已经有 bus pending、已经实际服务写回拍，或者 CMO 已进入不可随意中断的阶段，普通取消测试应当等待这条请求正常结束，取消其尚未发出的后继请求。测试不能在八拍写回的中间随机拉 `FlushStage`，然后要求模型替 DUT 撤销已经送出去的数据。

还要注意 cache 与系统总线的边界：当前 cache 的 `CacheBusRW` 组合逻辑并不统一由 `FlushStage` 清零；父工程的 `buscachefsm` 另有 `Flush` 条件来阻止新的 AHB 传输。当前简化 responder 尚未模拟这项取消约束。

因此，第一批合法 kill 用例选取取消时没有总线请求的窗口。若进一步测试“miss 请求已出现在 cache 引脚，但外部总线尚未接受就被取消”，应先补充明确的 responder 接受规则及实际接受标记。monitor 分别记录引脚请求和实际接受，不能靠隐藏 `CacheBusRW` 事件伪装成没有请求。这是后续可加的端口协议测试，不把它偷偷混进已经列出的无总线取消用例。

## 7. 运行中复位：缓存可丢弃，已写回的内存不能倒退

复位与普通 kill 分开实现。它可以终止当前缓存处理，但测试应明确 reset 同时作用于 DUT、driver 的等待过程以及 responder，并保证它们按约定停止旧工作。

### 7.1 先利用当前 responder 的整行提交规则

当前 [dc_mem_responder.sv](tb/dcache/infrastructure/dc_mem_responder.sv) 会先收集八个写回 word，调用 `acknowledge_bus()` 时才一次性写入 `backing_mem`。接收到前几拍不会立即改外部内存；八拍已收齐但还在 `last_delay` 中，也尚未提交。

S4 运行中复位可沿用这个规则：

- ACK 之前复位：未提交的整行写回被丢弃，外部内存保持原值。
- ACK 已经提交并被监测到之后复位：这次外部写回永久保留，即使对应 CPU 请求还没报告完成。
- FETCH 尚未完成时复位：丢弃正在接收的数据和待完成请求，重新开始后仍须正常 FETCH。
- 已完成 STORE 或 ZERO 的数据还只在缓存中：复位会使缓存失效，随后读回已保存的外部内存值。

这是本平台 responder 的内存规则，不代表真实 AHB 系统允许回滚已发送的部分写拍。S4 的结论应标明这一范围。

### 7.2 避免 ACK 与 reset 在同一仿真时刻争先后

responder 在下降沿更新内存、发出 ACK，monitor 在后面的上升沿观察它。如果 reset 恰好与 responder 在同一下降沿由两个独立进程驱动，就可能出现“实际内存已经更新，monitor 却直接清空记录”的问题。

建议给运行中 reset 一个确定的驱动位置：在上升沿采样处理完成之后、下一下降沿之前的固定时点提出；同时撤销 CPU 操作字段。保持 reset 至少三个上升沿，再在约定下降沿释放。这样，前一个下降沿产生的 ACK 已经有机会进入旧请求的记录，下一下降沿的服务则会看到 reset。

第一轮专门区分“ACK 尚未产生”和“ACK 已观察到”两个测试，不制造同一时刻的竞态。若以后增加同边沿边界测试，先规定唯一的采样和处理顺序，再写对应预期。

复位结束后检查 valid 已清除、FSM 和 responder 可以重新接受请求，再重新进行地址准备。不要求 DirtyBits 或整块数据 RAM 被复位为零；invalid 行的这些旧值不应参与合法命中。

### 7.3 用 epoch 分清复位前后的请求

epoch 可以理解为“第几次复位之后的执行”。例如复位前的请求是 `(epoch=0, op_id=12)`，复位后的请求是 `(epoch=1, op_id=1)`。即使 op_id 重新从 1 开始，它们也不会被误认为同一条请求。

每次运行中复位只产生一次 RESET 事件，并增加一次 epoch；reset 连续保持三个周期不能变成三次复位。普通 kill 只结束指定 op_id，不必同时让整个环境换 epoch。bus 记录保存自己的 epoch 和所属 CPU 的 op_id，旧 ACK 不能被归到复位后的新请求。

复位前尚未完成的 CPU/bus 都记录为“被复位终止”，然后才清空等待状态。已经核对成功的写回继续留在 `expected_mem`，responder 的 `backing_mem` 也不能重新初始化。现有 `dc_model.reset_state()` 不删除 `expected_mem`，这点应保留；现有 monitor 只在 reset 时清自身记录，还没有真正发出 RESET 事件，因此运行中复位尚未接通。

driver 被复位打断后应结束本 item 的等待，给 sequencer 一次明确的终结通知，撤销 E 预备地址，并进入复位后等待。不能继续等旧请求的 done 直到超时，也不能在 reset 释放后再次发出旧 done。

建议至少运行这六个例子：空闲时复位并比较 clean/dirty 行的读回；FETCH 中途复位；写回中间拍复位；八拍完成但 ACK 仍在等待时复位；ACK 已完成但 CPU 尚未完成时复位；FLUSH_ALL 已写回一行、正在处理另一行时复位。最后一种应保留第一行的内存更新，丢弃未提交行的传输，不能把整次 FLUSH_ALL 一起撤销。

## 8. 模型、monitor 和 scoreboard 怎样各做各的工作

### 8.1 Model 先根据已知内容写出预期

在 [dc_model.sv](tb/dcache/infrastructure/dc_model.sv) 中扩展现有 `begin_op/complete_bus/finish_op`，增加四种 CMO 以及取消处理。继续使用一个 shadow cache，不另建一套 CMO 专用模型。

请求开始时，根据 shadow 中的 valid、dirty、tag、data 和独立 PLRU，决定目标是否存在、应当操作哪个 way、是否需要写回，以及允许的总线顺序。无总线操作的 CMO，其 bus plan 就应为空；任何实际额外请求都需要报出。

总线写回完成时，先由 SCB 核对地址、八个实际拍及整行内容，再更新 `expected_mem`。对于 dirty CLEAN/FLUSH，按已经确认的操作语义更新目标 dirty/valid；对于 ZERO miss 的 dirty victim，保存旧行后再建立零行。绝不能从 DUT SRAM 读出一整行，直接把它填进期望内存。

正常完成时确认所有必须完成的 bus 工作都已结束，再确认目标状态；预期行为尚未实现时不能只为了排空队列而删除计划。普通 kill 只允许撤销尚未生效的操作。运行中 reset 则按上一节保留已经完成的外部影响，再清除 cache 和未完成计划。

### 8.2 CMO 的 PLRU 规则也需要写明

CLEAN、FLUSH、INVAL 不能未经分析就套用普通 LOAD/STORE 的“完成时 touch 命中 way”。这里 touch 是把一次访问记入替换历史，影响下一次满组时选谁。当前 FSM 没有为这些 CMO 给出同样的历史更新条件。

ZERO 更值得单独检查：它会使用 `SetValid`，而 [cacheLRU.sv](src/cache/cacheLRU.sv) 在 `SetValid=1` 时选择 victim 编号作为历史更新输入。即使 ZERO 命中，这条选择也可能与普通 STORE 不同。

建议在接入模型前固定本项目的替换约定。若保留当前规则，模型也应根据自己算出的 invalid-first/PLRU 候选位置计算 ZERO 的历史变化，而不是读取 DUT 的 `NextLRU` 或 `VictimWay`；同时，数据究竟应写入命中目标还是 miss 的分配位置，要另外检查。若决定改变该策略，应作为明确的 RTL 行为变更处理，不能用模型偷偷改写项目约定。

通过 CMO 后再制造一次可观察的替换来检查这个规则；需要观察 victim 时，把候选行准备为 dirty，并在准备后重建访问历史。S3 的 H2 checker 对普通命中历史的覆盖不能自动替代 ZERO 的新路径。

### 8.3 monitor 只说明实际发生了什么

`dc_event` 可以增加 epoch、取消原因和必要的原始控制记录；不要增加 `expected_hit`、`expected_victim` 一类预测字段。需要给覆盖率提供模型分类时，用独立的 Model/SCB 结果记录，并带上关联 ID。

CPU context 和 bus context 继续分开保存。ACK 使用那笔 bus 开始时锁存的地址，不能使用 ACK 当拍可能已经改变的 `CacheBusAdr`。BUS_BEAT 仍只在 responder 真正服务了一个写回 word 时发布，不因 `BeatCount` 保持不变而重复计数。

普通执行保留 S3 的处理顺序：先记录旧 bus 的服务/ACK，再结束旧 CPU 请求，再建立新 CPU 请求和它的新 bus。取消有两个明确例外需要测试：旧请求被 kill 后才能建立新请求；同拍刚开始就被 kill 的新请求，要先建立再取消。同一请求不能同时 COMPLETE 和 KILL。

reset 时先按已经约定的采样顺序保留此前完成的写回，再发布一次 RESET，终结旧 epoch 的未完成工作。在 reset 期间对 toggle 做同步；复位释放后不能把旧 toggle 的差异误认成新请求。

现有事件枚举为 3 bit、已经用了 7 个值。只加一种 CPU_KILL 恰好还能放下；若进一步区分 BUS_ABORT 等事件，就必须扩宽枚举并更新相关打印、覆盖和解析，不能让新增类型截断后变成旧事件。

### 8.4 结束条件要能解释每一条未正常完成的请求

已有无取消测试仍要求 `cpu_req == cpu_done`。S4 含取消和复位的测试应分别计数，例如：

```text
CPU 请求数 = 正常完成数 + 被 kill 的请求数 + 被 reset 终止的请求数
已接受的 bus 数 = 已 ACK 的 bus 数 + 被 reset 终止的 bus 数
```

两式只在最后没有 pending 时成立。各类终结互斥，每条 ID 只能计一次。只准备 E 地址后被取消的请求尚未成为 CPU_REQUEST，单独记录，不塞入上述 CPU 计数。

正常完整写回仍要求八个服务拍。被 reset 终止的写回可能只有三拍或已经八拍但未 ACK，因此不能再机械使用 `beats == 8 * wb`；要逐 bus 保存已服务的拍号、终结原因和预期数量。已完成写回的整行比较必须照常发生，不能因为增加了 reset 就放宽所有写回检查。

最后确认 Model、SCB、monitor、driver 和 responder 都没有遗留工作，再比较两份外部内存。需要将 resident dirty 数据送到内存作进一步检查时，再安排真实 CLEAN/FLUSH_ALL；“等待工作结束”本身不会把 dirty 数据写回。

## 9. 怎样组织用例，才能既完整又容易定位失败

建议用少量 test 类承载下面几组 case，每组中的关键步骤有自己的计数和检查记录。以下名称都是待实现建议，当前 runner 尚不支持 `s4` 或这些新 test。

### 9.1 先做十四种基本语义情况

INVAL、CLEAN、FLUSH 各有 miss、clean hit、dirty hit 三种，共九种；ZERO 有第 2.2 节的五种，共十四种。每种从清楚的独立初始状态开始，后续 LOAD 验证保留/失效/清零，并检查该出现和不该出现的总线操作。

这些用例不能只说“至少比较过一次”。以 clean FLUSH 为例，最短操作清单为 `LOAD A → FLUSH A → LOAD A`：CPU 请求/完成各 3，CMO 1，LOAD 比较 2，FETCH 2，WB 0，ACK 2。对应的 clean CLEAN 三步例中 FETCH/ACK 各为 1。这个差异应在运行之前写入预期表。

对数据准备较长的用例，分别列出准备、主要检查、最后清理的计数，再相加形成整次 run 的准确预期。实现完成后把具体数值登记到 runner，不从仿真输出生成它自己的答案。

### 9.2 接着补会暴露问题的组合

| 用例组 | 应明确安排的内容 | 怎样知道这一组确实测到了 |
| --- | --- | --- |
| 同组其他行 dirty | 第 4.3 节各组合；让目标与候选 victim 分别处在不同状态 | 目标操作正确；其他行的 tag、数据、dirty 保持；额外写回有明确结论 |
| H4/H5 连续访问 | ZERO、INVAL 为主，补 CLEAN/FLUSH；CMO 后直接访问不同 set；加入同组不同 tag、交换两组、立即重读目标 | 波形证明实际读取了下一 set，且没有额外准备周期；后续数据和 FETCH 次数正确 |
| CMO 内的有限保持 | ZERO/INVAL 各在 ADDRESS_SETUP 保持 1、3 周期；至少一个需写回的 CMO 做同样检查 | 不提前完成、不重复修改，释放后能继续访问 |
| 合法 kill | E 地址取消；首次作用边沿取消 LOAD/STORE/四种 CMO；取消后正常访问 | 有请求的各终结一次，没有晚到 done；最终写使能受抑制，旧数据保持 |
| 运行中 reset | 第 7.3 节的六种情况，并在多次 reset 后继续访问 | epoch 正确，部分传输有去向，已完成的内存更新保留 |
| 与 FLUSH_ALL 连用 | 第 2.3 节的混合行状态；第二次 FLUSH_ALL；复位中止扫描 | 写回集合与独立模型相符，无漏写、重复或额外 FETCH |

代表性测试应分布到四个 way，而不是一直使用 cold fill 的 way0。可优先让 clean FLUSH、dirty CLEAN/FLUSH、ZERO 命中及 kill STORE 覆盖全部 way；不要求每个地址偏移、Stall 长度和 delay 都与全部 way 相乘。

先使用 seed=1、总线等待 `(0,0,0)`。随后为 dirty CLEAN、dirty FLUSH、ZERO dirty victim 以及一个写回后立即访问 B 的例子增加 `(2,1,2)`。reset 的“八拍完成但还没有 ACK”必须单独选择 `last_delay>0`，并证明 reset 发生在该等待区间。

这里列的是必须解释和覆盖的情况，不能简单把一行表格当作一次 run。真正执行前应展开为固定 case 清单，写明每例的操作、地址、way、等待、取消/复位时点及准确预期计数；再由这份清单给出总 run 数。定向刺激没有随机变化时，不靠重复大量 seed 增加完成感。

## 10. 检查和覆盖应怎样配合

SCB 负责端到端行为：返回值、是否应该 FETCH、写回地址与数据、完成次数、取消归属，以及外部内存。只读 SVA 负责几拍之内的内部关系。建议新增的检查保持少而具体：

- dirty FLUSH 的写回完成之前不提前清除目标 valid，完成后正确失效；CLEAN 完成后保留 valid、清 dirty。
- 无需写回的 CMO 在 ACCESS 中阻塞过早完成，并经过正确的新地址读取；后继 LOAD 的准备记录对应实际启用的 tag/data 读边沿。
- 合法 kill 作用时最终 data/tag/valid 写使能关闭，dirty 和 PLRU 存储没有被取消请求修改。
- 一笔请求只有一个终结事件；bus 的 epoch/op_id/bus_id 始终匹配，reset 后没有旧请求完成。
- 在有效查找窗口，命中 way 至多一个；ZERO 后没有因为错误分配产生重复有效 tag。

状态检查既可以只读观察 DUT，也可以读取 Model 单独发布的预测记录；期望不能由正在被检查的 DUT 控制信号自己定义。例如不能因为 DUT 说“没写回”，就把这次 CMO 的期望改成无需写回。

已有的 CPU 字段保持断言目前主要围绕 `CacheRW`，要补上 CMO 期间的 `CMOpM` 及相关字段，并只在已确认的正常完成、合法 kill 或 reset 时允许撤销。正常等待总线 ACK 的断言不能被普通 `FlushStage` 随意关闭；只有允许的 reset 才终止对应等待。涉及上一拍值的检查要保护首次采样和复位边沿，无效行的未知 dirty/data 不作为合法数据来比较。

每条关键 SVA 都配触发计数或 cover。至少区分三件事：测试准备出了目标条件，DUT 实际走到了对应周期，之后的检查确实执行了。比如 H4 要记录 ZERO 无写回、后继不同 set、实际新地址读取和后继 LOAD 比较，只有一个“执行过 ZERO”覆盖点不够。

功能覆盖重点放在四种 CMO 与目标状态、ZERO 的三种分配情况、同组其他 dirty 行、三个代表偏移、后继同/异 set、取消位置、reset 相对 ACK 的先后关系。miss 不再交叉 clean/dirty；E 预备取消也不冒充 M 请求取消。使用 case 清单对应必达覆盖项，避免制造大量没有语义的组合。

旧 S1B/S2/S3 的检查义务应继续保留。新增覆盖会改变总百分比的分母，不能为了达到旧 GROUP/ASSERT 百分比而删除新检查，也不能因为总百分比降低就跳过旧义务。旧组按原清单验收，新组按 S4 清单验收，全局 assertion failure 仍必须为零。正常用例、checker 自测、RTL 突变的覆盖分别保存。

## 11. 怎样证明检查器不是“什么都能通过”

沿用 S3 的办法：当前 RTL 正常运行，再在独立源快照中只改变一小处相关 RTL，使用相同刺激，要求指定检查报错。这叫机制突变；它证明测试能发现这一类错误，不等于完整复现旧 CPU/SoC。

建议为 H3～H5 至少保留以下四个独立突变：

| 独立突变 | 只在副本中改变什么 | 应由什么检查首先识别 |
| --- | --- | --- |
| H3：clean FLUSH 不失效 | 去掉 ACCESS 中 clean FLUSH 的清 valid 条件，保留 INVAL 和 dirty ACK 路径 | FLUSH 后 valid 检查，或后续 LOAD 缺少预期 FETCH；数据相等不能算通过 |
| H3：dirty FLUSH 过早失效 | 去掉 ACCESS 中保护 dirty 路径的条件 | 写回 ACK 前目标 valid 的检查；地址/整行数据失败可作后续证据 |
| H4：ZERO 没有重新准备地址 | 只对无需写回的 ZERO 撤去相应 Stall 和 ADDRESS_SETUP 处理，保留其他 CMO | ZERO 后新地址读取及状态顺序检查；用例不得靠 driver 额外准备周期补救 |
| H5：其他 CMO 没有重新准备地址 | 保留 ZERO 的修复，把其他无需写回 CMO 的 Stall/ADDRESS_SETUP 处理退回相应历史行为 | INVAL 后新地址读取及状态顺序检查，配对的后继 LOAD 比较 |

H4/H5 的 Stall 条件与状态跳转要作为同一个有解释的机制调整，不能只破坏其中一处，制造一个与历史问题无关的永久停机。每次只应用一个 patch，并记录实际编译文件的哈希。

新增 kill 写使能检查也应有一个针对性自测，例如在独立副本中仅移除 data 写使能上的 `~FlushStage`，以已准备好的 STORE hit 取消例触发。预定结果是最终写使能检查报错，不能要求必须等到后续读值才发现。

epoch/取消检查属于 TB 事件处理，另安排很小的事件自测：向 checker 送入已终结请求的晚到 COMPLETE，以及旧 epoch 的 ACK，要求精确拒绝。这类自测应独立标明，不能当成真实 DUT 总线行为，也不能与 RTL mutation 的覆盖混在一起。

负例通过的条件不是“simv 返回非零”。必须先成功通过版本检查、编译和展开，确认目标条件已经出现，随后看到预先指定的诊断及匹配的 cycle/ID/地址。许可证错误、超时、错误操作编码、其他 SVA 抢先报错，都不算该负例检出成功。

若 `$fatal` 提前结束使 `DC_SUMMARY` 来不及打印，可以在对应负例分支中允许，但必须保留触发记录和精确报错。正常分支不能因此放宽。突变仍然通过时，应检查刺激、采样和检查本身；没有找到原因以前，该项保持未完成。

## 12. 建议按什么顺序实现和验收

### 12.1 每一步先得到一个可以解释的小结果

**S4-00：把语义和边沿写清楚。** 固定 CMO 编码、上面的基本行为表、ZERO 替换历史规则、允许的取消位置，以及 responder 的 reset/ACK 先后规则。列出每个历史机制的预期诊断。尤其先确认同组 dirty 与 ZERO 命中时的实际路径，不把疑点藏进模型。

**S4-01：先接通串行 CMO。** 修改 `dc_cfg_pkg/dc_item/dc_if/dc_driver` 中需要的部分，扩展 Model/SCB 和 monitor 引脚检查。先跑十四种基本语义情况及 H3 的 clean/dirty 对照。此时先把“操作做了什么”验证清楚。

**S4-02：让下一条访问紧接 CMO。** 扩展已有流水 driver，完成第 3.3 节的逐周期检查，再运行 H4/H5、CMO 后的不同地址访问和 ADDRESS_SETUP 中有限 Stall。保存至少一组正常波形，能看见前后两条请求如何使用数组。

**S4-03：增加四路之间的干扰组合。** 执行目标 clean/dirty、其他 way dirty、ZERO hit/victim 不同的例子，覆盖四个 way；检查 CMO 后的 PLRU 和 FLUSH_ALL 组合。额外写回等差异必须在本步得到清楚结论，不能留到最后修改总计数来消化。

**S4-04：接通 kill、reset 和 epoch。** 先验证第一次作用边沿的取消，再验证运行中 reset。同步修改 driver 的终结处理、monitor 的事件顺序、Model/SCB 的计数以及 responder 的复位配合。每增加一个取消时点，都有取消后正常访问的检查。

**S4-05：运行独立负例并完成全套回归。** H3～H5、kill 检查和事件自测都要有指定检出。再用当前完整源码跑旧 acceptance、S3 和 S4 正例，整理报告。每步完成后记录修改、验证以及独立 commit/push，再进入下一步。

这些步骤默认修改 TB、脚本和说明。若发现真实 RTL 问题，先保存最小合法复现、当前版失败和根因，再单独处理 RTL 修复及对应回归，不能通过改期望掩盖它。

### 12.2 文件应怎样分工

现有 `dc_item/dc_if/dc_driver` 负责操作与时序，`dc_event/dc_monitor` 负责实际事件，`dc_model/dc_scb` 负责独立预测和比较，`dc_mem_responder` 负责真实服务和外部内存。新增 sequence/test 可按 CMO 语义、连续访问、kill/reset 分组，参数化 case；不需要另一套 driver 或 virtual sequencer。

只读局部检查可单独放入 `dc_cmo_sva.sv`、`dc_cancel_sva.sv` 等文件，名称在实施时确定。新增文件都加入 `files.f`、UVM package、runner 实际文件清单和源快照，避免出现“本地有检查，但 guest 没编进去”。

`scripts/dcache/run.py` 注册 case 和准确计数，`check.py` 区分正常完成、合法取消、reset 终止和独立负例。未知 case、缺少取消摘要、遗漏关键比较均应失败。Python 日志解析自测要有缺字段、错计数、错误诊断和不匹配 manifest 的例子；这能验证判定规则，但不能替代 SV 仿真。

### 12.3 回归仍从现有入口运行

当前已经可用的命令是：

```sh
python scripts/dcache/run.py --suite acceptance --out out/NEW_BASELINE
python scripts/dcache/run.py --suite s3 --out out/NEW_S3
```

建议实施时再加入 `s4` 与 `s4-mutation`，以及单独的事件自测分支；本文不把尚不存在的命令写成现在可以直接运行的入口。旧 `acceptance` 继续表示 36 正例、2 checker 负例及 SV01 双边对照，`s3` 继续包含原 16 个定向配置和调度 sanity。

每轮导出当前源文件到新的 guest project/build/output，保留 manifest。使用 VCS18 绝对路径 `/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2`，编译前核对 `vlogan -ID`、`vcs -ID`。继续设置 `VCS_USE_MALLOC=1`、`VCS_TARGET_ARCH=linux64`，清除 `VCS_ARCH_OVERRIDE`，保留已有 WORK、`synopsys_sim.setup`、UVM DPI 和分阶段编译适配。

coverage 在 elaboration 和 simv 阶段打开，不给 `vlogan` 传 `-cm`。URG 同时加载 design DB 和各 run DB，检查日志中没有 `Design Not Loaded Yet`。正常与各类负例的日志/VDB 分开，不能合并后再声称正常覆盖增加了。

等待上限从实际最长操作计算：一行八拍服务的主体为 `8 + first_delay + 7*beat_gap + last_delay`，再加请求接受、ACK、状态切换和 CPU 保持余量。CMO 自己通常最多需要一笔写回，后继 LOAD 是另一条独立请求；FLUSH_ALL 则按扫描项数和最多写回行数计算。沿用现有有限上限时要确认足够，不能仅靠放大 timeout 隐藏停机。

### 12.4 最后应交出哪些看得懂的证据

每个主要例子至少保存：源快照和工具版本、实际命令及返回码、操作与总线轨迹、预期/实际计数、UVM/SVA 错误统计、覆盖路径，以及所有未完成队列最终为空的记录。reset 用例还要保存终止的 CPU/bus ID 和已保留的内存更新；负例另保存 patch、哈希、目标触发周期和指定诊断。

H3 波形重点展示目标 valid/dirty、写回数据和 ACK 的先后。H4/H5 展示 `PAdr/NextSet`、`CMOpM`、FSM、`CacheStall/Stall`、`CacheEn`、tag/data 实际读 set、前后 op_id 及后继 LOAD 数据。kill/reset 展示作用边沿、最终写使能、epoch 和旧工作怎样结束。每张图配一段按时间顺序解释的文字，读者不用先猜缩写才能理解。

S4 可以宣布完成时，应同时满足以下条件：

1. 四种 CMO 的基本行为、四路干扰情况和 FLUSH_ALL 组合都有明确结果，所有预期总线操作及数据均被真实 monitor/SCB 核对。
2. H3 的 clean FLUSH 失效、dirty FLUSH 写回顺序，H4/H5 的新地址读取，都实际发生且检查通过；H3～H5 的独立机制突变被指定检查检出。
3. 合法 kill 没有改变被取消操作不该改变的存储；每条请求恰好有一个终结；reset 之后已写回内存保留，新请求可以继续执行，旧事件不会被当成新事件。
4. 当前源码下，旧 acceptance、S3 及固定的 S4 正常清单均通过；比较次数正确、没有 pending、没有未解释的额外写回或缺失覆盖。
5. 新的 `S4_REPORT.md`、逐例计数和产物索引可复查，摘要追加到 `DEBUG_LOG.md`，使用说明和提交记录完整。若只重判旧日志，明确注明没有重新仿真；SV 或 filelist 有变化则必须重新运行 VCS18。

建议从 S4-00 和 clean A 的 CLEAN/FLUSH 对照例开始。这个小例子首先迫使 driver、Model、SCB 一致地区分“数据仍相同，但缓存是否还保留这条行”，随后再加入 dirty 写回、连续访问和取消，后面的每一种失败都更容易解释。

---

继续阅读：[总验证计划](Dcache验证平台建议.md)、[S3 阶段建议](Dcache验证平台S3阶段建议.md)、[S3 实际验收](tb/dcache/S3_REPORT.md)、[现有流水时序](tb/dcache/PIPELINE_SCHEDULING.md)、[回归脚本说明](scripts/dcache/README.md)。总计划中“S3 尚未执行”等旧表述属于此前规划，当前阶段状态以 S3 验收报告为准。
