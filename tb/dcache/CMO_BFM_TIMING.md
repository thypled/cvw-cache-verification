# CBO BFM 的完整时序参考

日期：2026-10-05。适用对象：本仓库 `82d0720` 的 cache RTL；64 sets、4 ways、
64-byte line、64-bit word、8 beats、`USE_SRAM=0`、`READ_ONLY_CACHE=0`。
本文给出可直接实现的接口协议、逐沿时序、完整 BFM 模板和独立 VCS18 实测证据。
独立参考台不作为 S4 UVM 验收，也不替代正在实现的 monitor/Model/SCB。

## 1. BFM 的依据已经闭合

BFM 参考的是 **父工程原本如何驱动这个 cache**，而不是先画一张期望波形。
下面三类依据用途不同：

| 依据 | 确定的内容 |
| --- | --- |
| RISC-V 官方 CMO 规范 | 指令编码、操作效果、内存顺序、异常和 CSR 权限 |
| CVW controller、LSU、hazard、地址/控制流水线寄存器 | 端口编码、E 地址预读、M 请求保持、完成后才能晋升下一请求 |
| 当前 cache/cachefsm/cacheway/存储器 RTL 与实测 VCD | 实际写入沿、ADDRESS_SETUP、写回 ACK、总线延迟造成的等待长度 |

[官方规范](https://docs.riscv.org/reference/isa/v20260120/unpriv/cmo.html) 没有规定
`CMOpM`、`CacheStall` 或固定拍数。CLEAN 允许由 FLUSH 实现，ZERO 允许分粒度写入；
本文的“CLEAN 保留 valid、ZERO 整行写入”等是当前 CVW 的具体行为。

父工程源码位于本仓库的上一层。读取时父工程 HEAD 为
`f53653226b21bededca350e46bfb9ff6371cb42f`，实际工作树存在修改。引用的是读取时的实际源字节；
五个父工程文件的 SHA-256 已固化在 summary.json，并在宿主机 parent_reference 中保存副本。实际依据如下：

| 源码位置 | 证据 |
| --- | --- |
| 父工程 `src/ieu/controller.sv:255-256,303-305` | CMO 的 `MemRWD=00`，并设置独立 CMO 控制位 |
| 父工程 `controller.sv:385-395` | ordinary INVAL/CLEAN/FLUSH/ZERO 分别产生 one-hot bits 0/1/2/3；旧名字注释不可采信 |
| 父工程 `controller.sv:445-447` | `controlregM` 的 enable 是 `~StallM`；停顿时 `CMOpM` 保持 |
| 父工程 `src/lsu/lsu.sv:160` | M 地址寄存器 enable 同样是 `~StallM`；停顿时地址保持 |
| 父工程 `lsu.sv:183-214,389-434` | ZERO 先选零数据，再经过 HPTW/atomic/subword/endian 数据路径送到 cache |
| 父工程 `lsu.sv:228-231,331-342` | `NextSet` 来自 E 地址，`PAdr` 来自 M 地址；cache/bus busy 形成 `LSUStallM` |
| 父工程 `src/hazard/hazard.sv:92-101` | `LSUStallM` 导致 `StallW` 和 `StallM`，使 M 请求不能前进 |
| [当前 cache FSM](../../src/cache/cachefsm.sv) `:112-154` | CMO 首个 ACCESS 周期拉高 CacheStall，随后进入 WRITEBACK 或 ADDRESS_SETUP；ADDRESS_SETUP 不再拉高 CacheStall |

因此父工程会保持整条 M 请求，直到所有停顿解除，然后在有效上升沿推进流水线。
独立 BFM 需要复制这项 **保持/交接协议**，不需要复制 FSM 或预测写回用了几拍。

父工程仍有修复前的 `CBIE=01` 译码和扩展开关问题；那些问题已由
[上游 PR #1857](https://github.com/openhwfoundation/cvw/pull/1857) 修正。
本参考直接驱动合法的 cache CMO 端口，不把旧父工程的 CSR bug 当成协议。

ADDRESS_SETUP 有直接的上游历史依据：

- [#1725](https://github.com/openhwfoundation/cvw/issues/1725) 与
  [d08350f](https://github.com/openhwfoundation/cvw/commit/d08350fdda402f48ac1bdf93611dc6ba110662c9)
  为无需 dirty eviction 的 ZERO 增加 stall 和 SRAM 重读阶段。
- [#1746](https://github.com/openhwfoundation/cvw/issues/1746) 与
  [0e36f780](https://github.com/openhwfoundation/cvw/commit/0e36f780e2bcb802338058fb621b8bf3986284f7)
  把上述处理推广到所有无需写回的 CMO。
- [#1903](https://github.com/openhwfoundation/cvw/pull/1903) 限定 ZERO 写回只发生在
  `~Hit & LineDirty`；本地已经同步该修复。

## 2. 完整的正常请求端口协议

| 字段 | 正常 CBO 的驱动规则 |
| --- | --- |
| `CMOpM` | INVAL=`0001`、CLEAN=`0010`、FLUSH=`0100`、ZERO=`1000`；其余时间 `0000`；不能用 enum 数值直接赋给该端口 |
| `CacheRW` | 四种 CBO 均为 `00`；ZERO 也不是普通 STORE |
| `PAdr` | 当前请求的完整物理地址；行内偏移可以是任意 byte；整个操作期间保持 |
| `NextSet` | 准备阶段放当前地址低 12 bits；串行模式可一直保持该值；相邻交接模式发射后放实际后继地址低 12 bits |
| `WriteData` | ZERO 必须为全零；其他 CBO 可固定为零；保持至完成 |
| `ByteMask` | ZERO 可固定全 1，其余固定零；ZERO 整行写由 `SetValidWay` 覆盖最终 byte mask，不由普通单字 mask 决定 |
| `FlushCache / InvalidateCache / SelHPTW` | 本参考均为 0；FLUSH_ALL 与 CBO_FLUSH 不同 |
| `FlushStage / InvalidateFlushStage` | 正常操作均为 0；合法 kill 另见第 9 节 |
| `Stall` | 基本串行场景固定 0，表示无额外上游保持；cache 自己的 busy 由输出 `CacheStall` 处理 |
| `CacheBusAck / SelBusBeat / BeatCount / FetchBuffer` | 由 responder 独占驱动，CPU BFM 不得代发 ACK |

初始化沿用已有 BFM：reset 高电平覆盖三个 posedge，在随后 negedge 释放。
准备地址时同时令 `PAdr=addr`、`NextSet=addr[11:0]`、所有操作控制为零。
这样紧接 reset 时即使 `resetDelay` 还选择 PAdr，也仍读取正确 set。

**准备不能只等待一个时间间隔。** 必须经过一次 `CacheEn=1` 的 posedge，
确认该沿的 `CacheSetTag` 和 `CacheSetData` 都是目标 set。
当前 SRAM 在 posedge 锁存读地址，写入也在 posedge 生效；依据为
[cache.sv](../../src/cache/cache.sv) `:106-125`、
[ram1p1rwe.sv](../../src/generic/mem/ram1p1rwe.sv) `:74-93`、
[ram1p1rwbe.sv](../../src/generic/mem/ram1p1rwbe.sv) `:111-134`。

**完成资格：** 在请求至少经过一个作用 posedge 后，采样
`CacheStall === 0 && Stall === 0`，且正常请求没有 reset/FlushStage。
推荐使用现有 `mon_cb @(posedge clk)` 的 `input #1step`，取得该上升沿之前的稳定快照。
通过的这个 posedge 是完成/交接沿，随后 negedge 撤销旧 CMO。

**不能额外等待 `CacheCommitted==0`。** 当前 D-cache 在 ADDRESS_SETUP 时
`CacheCommitted=1`，但 `CacheStall=0`；父工程正是在这一阶段完成请求。
若一直保留 CMO 等待 committed 清零，FSM 返回 ACCESS 后会重新解释仍在引脚上的 CMO。

**CacheStall=1 不表示请求尚未起作用。** INVAL、clean FLUSH、无需写回 ZERO
可在首次 ACCESS 的 posedge 修改数组，尽管该周期 CacheStall 为 1。

## 3. 无写回路径：每个沿的职责

约定：N 是下降沿，P 是上升沿；N0 为 CBO 发射沿。clock 周期记为 T。
“PRE”表示 posedge 前的采样，“POST”表示该沿 NBA 更新完成后的观察。

| 时点 | BFM 引脚 | PRE 状态/条件 | 这个 posedge 的实际效果 |
| --- | --- | --- | --- |
| N-1 | 操作控制为 0；PAdr=A，NextSet=A | 准备当前地址 | 暂无 CBO |
| P-1 | 保持上述字段 | CacheEn=1，tag/data set=A | 完成 A 的有效 SRAM 读 |
| N0 | CMOpM=op，CacheRW=00，PAdr=A；可令 NextSet=B | 发射当前 M 请求 | 发布一次 begin |
| P0 | 保持 CMO 请求 | ACCESS，CacheStall=1 | INVAL/clean FLUSH 清 valid，或 ZERO 写整行；状态进入 ADDRESS_SETUP |
| N1 | 保持旧 CMO | ADDRESS_SETUP，CacheStall=0 | 正常场景等待下一个有效 posedge；可在此开始外部 Stall |
| P1 | 保持旧 CMO，Stall=0 | ADDRESS_SETUP，CacheStall=0，CacheCommitted=1 | BFM 确认完成；若 NextSet=B，则此沿实际读取 B 的 tag/data；FSM 回 ACCESS |
| N2 | CMOpM=0000 | 撤销旧请求 | 发布一次 done；可以同沿发射实际后继 LOAD B |
| P2 | PAdr=B，CacheRW=10 | B 的准备结果已有效 | 后继 LOAD 若预热命中，可在此沿完成 |

基准无写回 CBO 从 P0 到 P1 共采样 **2 个 posedge**。
这不是 ISA 固定延迟，而是当前 RTL、上述 BFM 相位和无外部保持下的实测/实现结果。
P1 后至 N2，旧 CMOpM 尚未撤销，组合控制可能重新变化；这半周期内没有新 posedge，
不能把电平变化当作第二次数组更新或第二次请求。

## 4. 有写回路径与 ACK 的确切位置

| 时点 | 状态与总线 | BFM / responder 的职责 |
| --- | --- | --- |
| P0 | ACCESS，CMOWriteback=1；POST 进入 WRITEBACK | CPU 保持 CMOpM/PAdr/WriteData 等全部请求字段 |
| N1 | WRITEBACK，CacheBusRW=01 | responder 接受一次请求，锁存旧 bus 地址与类型，选择 beat0 |
| N2… | WRITEBACK；beat service 与等待交替 | 实际服务时采集 ReadDataWord；仅服务的拍产生 beat_valid |
| ACK 之前 | CacheBusRW=01，CacheBusAck=0 | 保持请求归属；目标/victim 提供写回数据 |
| ACK 前的 negedge | 最后服务拍已采集；responder 拉高 ACK | 基准 ACK 与 beat7 service 同沿；last_delay>0 时 ACK 后移 |
| P_ACK | PRE 为 WRITEBACK，ACK=1；POST 为 ADDRESS_SETUP | CLEAN 清 dirty；FLUSH 清 dirty 和 valid；ZERO 安装零行 |
| P_READY（下一 posedge） | PRE 为 ADDRESS_SETUP，CacheStall=0，Stall=0 | 完成 CBO并真正读后继 set；不能在 P_ACK 就报告 CPU 完成 |
| 随后 negedge | 旧 CMOpM 撤销 | done、item_done、后继请求交接 |

当前 responder 无额外等待时，CBO 发射后的有效采样为 **11 个 posedge**。
其 `first_delay=f / beat_gap=g / last_delay=l` 对应：

```text
有写回 CBO 采样数 = 11 + f + 7*g + l + ADDRESS_SETUP 外部保持数
无写回 CBO 采样数 = 2 + ADDRESS_SETUP 外部保持数
```

这个公式只适用于本参考复用的 8-beat responder，不能当成 AHB/ISA 通用周期约束。
父工程真实 AHB 的等待取决于 HREADY；对应实现见父工程
`src/ebu/ahbcacheinterface.sv:53-61,112-114,125-128` 和
`src/ebu/buscachefsm.sv:118-166`：CacheBusAck 表示最后一个 data-phase beat 被接受。
提取工程的 BFM 只需遵守 line 接口，不能把 AHB address/data phase 的 beat 索引直接当 service 索引。

**ZERO dirty-victim 的 ACK 沿尤其重要：** ACK=1 会令 SelVictim/SetValid/SetDirty
用于安装新零行，`SelWriteback` 会撤销，`CacheBusAdr` 因而可切回目标 A。
旧写回地址必须来自 responder/monitor 已锁存的 metadata。
同理，基准最后服务 negedge 会先采集 beat7 数据再拉 ACK、撤销 SelBusBeat；
ACK 之后的 ReadDataWord 不能拿来倒推刚才的最后 beat。

**BeatCount 也不是 service 脉冲。** 现有 responder 服务后可能立即把 BeatCount
推进到下一 word；monitor 用 `tb_bus_beat_valid/index/data` 描述刚才实际服务的 beat。
等待期间即使 BeatCount 不变，也不能重复生成 BUS_BEAT。

## 5. 四种操作的全部路径

下面的 HLD/LD 是当前 DUT 的实际信号条件，用来解释 RTL 路径；Model 的
“目标 dirty”“独立 victim dirty”必须独立建立，不能直接采用这些信号当期望。

| 操作/前置状态 | 当前路径 | 数据/存储更新位置 |
| --- | --- | --- |
| INVAL hit clean / hit dirty / miss | ACCESS → ADDRESS_SETUP | P0：命中的目标清 valid；不写回；dirty 存储位不保证清零，失效后不再有有效 dirty 数据 |
| CLEAN miss | ACCESS → ADDRESS_SETUP | 无命中 way，无分配、无写回 |
| CLEAN hit 且 HLD=0 | ACCESS → ADDRESS_SETUP | 无写回，目标保留 |
| CLEAN hit 且 HLD=1 | ACCESS → WRITEBACK → ADDRESS_SETUP | P_ACK 清目标 dirty、保留 valid |
| FLUSH miss | ACCESS → ADDRESS_SETUP | 无命中 way，不分配，不写回 |
| FLUSH hit 且 HLD=0 | ACCESS → ADDRESS_SETUP | P0 清目标 valid |
| FLUSH hit 且 HLD=1 | ACCESS → WRITEBACK → ADDRESS_SETUP | P_ACK 清目标 dirty、valid |
| ZERO hit，目标 clean 或 dirty，victim 任意 | ACCESS → ADDRESS_SETUP | P0 在目标 hit way 写整行零，valid=1、dirty=1；无 WB/FETCH |
| ZERO miss，候选 way invalid | ACCESS → ADDRESS_SETUP | P0 在 first invalid way 建立零行；无 FETCH |
| ZERO miss，满组 victim clean | ACCESS → ADDRESS_SETUP | P0 替换 victim、建立零行；无 WB/FETCH |
| ZERO miss，满组 victim dirty | ACCESS → WRITEBACK → ADDRESS_SETUP | 写回旧 victim；P_ACK 在 victim way 安装新 tag 和整行零；无目标 FETCH |

ZERO 的整行更新依据：`cache.sv:182-186` 用零 WriteData 生成 512-bit LineWriteData；
`cacheway.sv:94-103` 的 SetValidWay 强制 FinalByteMask 全 1，并产生写使能；
不是依赖八次普通 STORE。随后八次 LOAD 读回是结果检查，不是 ZERO 驱动过程。

当前 `cacheway.sv:115` 为 `HitDirtyWay = Dirty & ValidWay`，没有和 HitWay 相与；
顶层 `HitLineDirty` 对四个 way 求或。因此 **clean 目标命中、同 set 其他行 dirty**
时 CLEAN/FLUSH 也可能进入 WRITEBACK，写回的是命中的目标行。
这是当前实现的路径观察，不能写成 ISA 要求，更不能让 driver 根据是否预测 dirty
选择保持不同的拍数。参考台专门记录了这两种路径，并检查其他 dirty 行的数据不被改动。

## 6. 可直接照写的串行 cpu_cbo 模板

模板采用现有 dc_if 的 negedge 驱动与 mon_cb 采样，参数必须包含操作和地址。
其正常入口假定 reset 已结束、上条请求已终结；取消/运行中 reset 需专用终结分支。
64 是当前项目有限服务下的 watchdog，不是期望完成拍数。

```systemverilog
task automatic cpu_cbo(input dc_op_e op, input dc_addr_t addr);
  logic [3:0] cmo;
  int unsigned waited;
  case (op)
    DC_OP_CBO_INVAL: cmo = 4'b0001;
    DC_OP_CBO_CLEAN: cmo = 4'b0010;
    DC_OP_CBO_FLUSH: cmo = 4'b0100;
    DC_OP_CBO_ZERO:  cmo = 4'b1000;
    default: $fatal(1, "cpu_cbo: invalid op=%0d", op);
  endcase

  @(negedge clk);
  CacheRW = 2'b00;
  CMOpM = 4'b0000;
  PAdr = addr;
  NextSet = addr[11:0];
  Stall = 1'b0;
  FlushStage = 1'b0;
  InvalidateFlushStage = 1'b0;
  FlushCache = 1'b0;
  InvalidateCache = 1'b0;
  SelHPTW = 1'b0;
  ByteMask = '0;
  WriteData = '0;

  @(mon_cb);
  if (mon_cb.reset !== 1'b0 ||
      mon_cb.tb_cache_en !== 1'b1 ||
      mon_cb.tb_tag_read_set !== set_index(addr) ||
      mon_cb.tb_data_read_set !== set_index(addr))
    $fatal(1, "cpu_cbo: target E read not ready");

  @(negedge clk);
  CMOpM = cmo;
  ByteMask = (op == DC_OP_CBO_ZERO) ? '1 : '0;
  tb_op = op;
  tb_op_begin_toggle = ~tb_op_begin_toggle;

  waited = 0;
  forever begin
    @(mon_cb);
    waited++;
    if (mon_cb.reset !== 1'b0 || mon_cb.FlushStage !== 1'b0)
      $fatal(1, "cpu_cbo: unexpected cancel/reset in normal profile");
    if (waited > 64)
      $fatal(1, "cpu_cbo: timeout op=%0d addr=%h", op, addr);
    if (mon_cb.CacheStall === 1'b0 && mon_cb.Stall === 1'b0)
      break;
  end

  @(negedge clk);
  tb_op_done_data = '0; // CBO has no CPU load result.
  tb_op_done_toggle = ~tb_op_done_toggle;
  CMOpM = 4'b0000;
  CacheRW = 2'b00;
  PAdr = '0;
  NextSet = '0;
  ByteMask = '0;
  WriteData = '0;
endtask
```

对应 driver 分派：

```systemverilog
DC_OP_CBO_INVAL, DC_OP_CBO_CLEAN,
DC_OP_CBO_FLUSH, DC_OP_CBO_ZERO: vif.cpu_cbo(req.op, req.addr);
```

不要只传 `DC_OP_CBO_*` 而省略地址。也不要用 `wait(!CacheStall)` 立即返回：
这样可能在刚发射、组合逻辑尚未反映新请求时误判；模板先经过一个实际采样 posedge。

原 `cpu_load/cpu_store` 的 negedge 完成轮询是已有串行约定；本参考采用 pre-posedge
采样是为了与 S3 的“真实读取后继”交接统一。两种相位不能在一个 CBO 链中混用，
否则可能在 ADDRESS_SETUP 重读之前就声称后继已准备好。上述模板保持串行安全，
不会改动既有 SV01 的驱动方法。

## 7. 紧接后继 LOAD 与外部 Stall

相邻 E/M 模式把模板中的 NextSet 改为真实后继 B 的低 12 bits；但它只是一项地址预告，
不能提前分配 B 的 op_id、领取第二个 sequencer item，或宣称 B 已完成读取。

在 CBO 完成的 P_READY 采样 `CacheEn=1` 且 tag/data read set 都等于 B，
随后 N_READY 同沿执行：旧 CMO done → 撤销 CMOpM → item_done → 新 LOAD B begin。
这样 B 在下一个 posedge 用的是刚完成的实际 SRAM 读结果，没有额外 E 准备周期。

本参考的全部 26 个 CBO 都紧接一个已预热的 LOAD：25 个为不同 set，1 个 ZERO
命中用同 set 的其他 dirty 行作后继。后继必须一拍命中并返回自己的图案。
若只能靠补一个 E setup 才返回正确，不能认为 H4/H5 时序窗口已经覆盖。

ADDRESS_SETUP 外部保持的合法流程：

1. 等 CBO 已作用，且在一个 negedge 观察到 CacheStall=0 的完成阶段。
2. 在这个 negedge 令 Stall=1，保持完整旧请求、NextSet 和写字段。
3. 覆盖约定的 1 或 3 个 posedge；不发布 done。此时 FSM 留在 ADDRESS_SETUP，
   CacheEn=1，可重复读取后继，但不会重复执行 CMO 数组写入或再次写回。
4. 在 negedge 释放 Stall；再经过一个 `CacheStall=0 && Stall=0` 的 posedge 后完成。

基本 CBO 模板不需要探测 CurrState；定向观察台可用只读状态核对保持确实发生在
ADDRESS_SETUP。现有 S3 的“ACCESS hit 的 stall_cycles”不能未经扩展直接用于 CBO。

## 8. monitor 与期望模型怎样使用这份时序

- request：使用实际 `CMOpM/CacheRW/PAdr` 与 begin 标记分配一次 CPU op_id。
- completion：使用上面约定的完成资格和锁存信息；CBO 无返回值，不能比较 ReadDataWord。
- bus begin：从实际请求接受时锁存 bus metadata；ACK 和 beat 都归该 bus_id。
- service：使用实际 beat_valid/index/data；不按持续 BeatCount 每拍重复产生事件。
- ACK → CPU done → 后继 CPU begin 的归属保持分离。
- 原 CPU 字段保持 SVA 的前件只有 CacheRW，未覆盖 CBO；接入 S4 时需明确扩展 CMOpM。
- 功能期望从独立 cache/内存状态及操作语义产生；不复制 CurrState、NextState、
  DUT HitLineDirty、VictimWay 或 NextLRU 作为预测答案。

## 9. 取消与复位的边界（正常模板之外）

正常时序中的“CacheStall 尚未解除”不等于“尚未有副作用”。

- E 地址预告被取消：CMOpM/CacheRW 从未发射，没有 CPU_REQUEST。
- 首个作用 posedge 前取消：在此前 negedge 同时设置 FlushStage，并保持至该沿。
  current cacheway 的 data/tag/valid 写使能及 dirty 更新均受 `~FlushStage` 抑制；
  FSM 该沿回 ACCESS。随后撤销 CMO，发布 CANCEL 而不是 COMPLETE。
- 对 INVAL、无需写回 ZERO、clean FLUSH，P0 已修改存储；到 N1 再发 kill
  无法撤销已发生的写入，不能要求 BFM/Model 把它当作从未执行。
- bus 已被接受或已有 service 后的普通 kill 不属于本参考的合法取消窗口。
  父工程 buscachefsm 自己有 Flush gating，简化 responder 不能自动等价于该系统约束。
- reset 可以终止等待，但 driver/responder/monitor 必须共同结束旧工作、隔离旧 epoch；
  已经写到 backing memory 的数据不能为了重启测试而清除。

以上边界由源码确定；本次动态参考台测量正常 CBO、相邻后继和 ADDRESS_SETUP 保持，
没有声称已经动态验收 S4 的 CANCEL/reset/epoch 功能。

## 10. 实测证据与复现

实测结果、源 manifest、逐命令 RC、断言和覆盖率信息见
[证据摘要](acceptance/cmo_timing_20261005/summary.json)。实际 VCD、PRE/POST 逐沿 CSV、
compile/elab/sim/URG 完整日志保留在宿主机 `out/cmo_timing_20261005_001/evidence/`。
所有波形图均从 VCS18 的实际 VCD 提取，采样周期表由同一次运行 CSV 生成。

独立参考台源码及可复现 runner 均在
[acceptance/cmo_timing_20261005](acceptance/cmo_timing_20261005/)。
它使用仓库原有 files.f 的 RTL 部分和配置，复用原 BFM 基础方法与 responder 协议；
采用独立命名的接口，不依赖正在编辑中的 dc_if/dc_driver，不修改生产 RTL。

```sh
# 宿主机导出新的源快照；不得覆盖历史目录。
python3 scripts/dcache/run.py --prepare /tmp/NEW_CMO_SNAPSHOT
# 同步到新 guest project 后，在 guest 内运行：
python tb/dcache/acceptance/cmo_timing_20261005/run_timing.py --out out/NEW_TIMING
```

运行器只使用 VCS18 绝对路径，先做 vlogan/vcs -ID 门禁，设置 VCS_USE_MALLOC=1、
VCS_TARGET_ARCH=linux64，清除 VCS_ARCH_OVERRIDE。URG 同时加载 design DB 和 run DB。


### 26 个实际测量窗口

| id | 场景 | 采样上升沿数 | CBO FETCH | WB | 服务 beat | ACK | 后继额外准备周期 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | `INVAL_MISS` | 2 | 0 | 0 | 0 | 0 | 0 |
| 2 | `INVAL_CLEAN` | 2 | 0 | 0 | 0 | 0 | 0 |
| 3 | `INVAL_DIRTY` | 2 | 0 | 0 | 0 | 0 | 0 |
| 4 | `CLEAN_MISS` | 2 | 0 | 0 | 0 | 0 | 0 |
| 5 | `CLEAN_CLEAN` | 2 | 0 | 0 | 0 | 0 | 0 |
| 6 | `CLEAN_DIRTY` | 11 | 0 | 1 | 8 | 1 | 0 |
| 7 | `FLUSH_MISS` | 2 | 0 | 0 | 0 | 0 | 0 |
| 8 | `FLUSH_CLEAN` | 2 | 0 | 0 | 0 | 0 | 0 |
| 9 | `FLUSH_DIRTY` | 11 | 0 | 1 | 8 | 1 | 0 |
| 10 | `ZERO_MISS_INVALID` | 2 | 0 | 0 | 0 | 0 | 0 |
| 11 | `ZERO_HIT_CLEAN` | 2 | 0 | 0 | 0 | 0 | 0 |
| 12 | `ZERO_HIT_DIRTY` | 2 | 0 | 0 | 0 | 0 | 0 |
| 13 | `ZERO_MISS_CLEAN_FULL` | 2 | 0 | 0 | 0 | 0 | 0 |
| 14 | `ZERO_MISS_DIRTY_FULL` | 11 | 0 | 1 | 8 | 1 | 0 |
| 15 | `ZERO_HIT_OTHER_DIRTY_SAME_SET_FOLLOWER` | 2 | 0 | 0 | 0 | 0 | 0 |
| 16 | `CLEAN_DIRTY_DELAY_212` | 22 | 0 | 1 | 8 | 1 | 0 |
| 17 | `FLUSH_DIRTY_DELAY_212` | 22 | 0 | 1 | 8 | 1 | 0 |
| 18 | `ZERO_MISS_DIRTY_DELAY_212` | 22 | 0 | 1 | 8 | 1 | 0 |
| 19 | `INVAL_HOLD_1` | 3 | 0 | 0 | 0 | 0 | 0 |
| 20 | `ZERO_HOLD_3` | 5 | 0 | 0 | 0 | 0 | 0 |
| 21 | `CLEAN_DIRTY_DELAY_HOLD_3` | 25 | 0 | 1 | 8 | 1 | 0 |
| 22 | `INVAL_MISS_OTHER_DIRTY` | 2 | 0 | 0 | 0 | 0 | 0 |
| 23 | `CLEAN_MISS_OTHER_DIRTY` | 2 | 0 | 0 | 0 | 0 | 0 |
| 24 | `FLUSH_MISS_OTHER_DIRTY` | 2 | 0 | 0 | 0 | 0 | 0 |
| 25 | `CLEAN_CLEAN_TARGET_OTHER_DIRTY` | 11 | 0 | 1 | 8 | 1 | 0 |
| 26 | `FLUSH_CLEAN_TARGET_OTHER_DIRTY` | 11 | 0 | 1 | 8 | 1 | 0 |

全运行：`cpu_req=cpu_done=209`、LOAD compare=167、FETCH=50、WB=9、WB beats=72、ACK=59、pending=0。
全部命令 RC=0；17 个 assertion property 中 13 个有 success、4 个不同 set H1 property 未覆盖，failure=0。
UVM 未实例化，UVM_ERROR/FATAL 为 N/A。正常 CBO/后继时序参考通过，不宣称 S4 UVM 验收。

`CMO_READY` stdout 中的 `state` 是读取当时的 NBA 后状态，而 `committed/tagset/dataset` 来自 mon_cb 的 PRE 快照；
精确分辨沿前和沿后，应使用 [cycles.csv](acceptance/cmo_timing_20261005/cycles.csv) 的 PRE/POST 两行。
PRE 与 VCD 的 `t-1 ps`、POST 与 VCD 的 `t` 已逐行核对关键状态/握手/读 set 字段。

### 从实际 VCD 提取的波形

- [03_inval_dirty](acceptance/cmo_timing_20261005/images/03_inval_dirty.png)
- [06_clean_dirty](acceptance/cmo_timing_20261005/images/06_clean_dirty.png)
- [09_flush_dirty](acceptance/cmo_timing_20261005/images/09_flush_dirty.png)
- [11_zero_hit_clean](acceptance/cmo_timing_20261005/images/11_zero_hit_clean.png)
- [14_zero_miss_dirty_full](acceptance/cmo_timing_20261005/images/14_zero_miss_dirty_full.png)
- [15_zero_hit_other_dirty_same_set_follower](acceptance/cmo_timing_20261005/images/15_zero_hit_other_dirty_same_set_follower.png)
- [17_flush_dirty_delay_212](acceptance/cmo_timing_20261005/images/17_flush_dirty_delay_212.png)
- [20_zero_hold_3](acceptance/cmo_timing_20261005/images/20_zero_hold_3.png)

原始 VCD：[cmo_timing.vcd](../../out/cmo_timing_20261005_001/evidence/runs/timing/cmo_timing.vcd)。
图中时间保持 simulator ps 单位；10 ps clock 是测试台的逻辑时间缩放，不表示器件工作频率。
