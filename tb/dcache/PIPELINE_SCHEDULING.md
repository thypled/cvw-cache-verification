# S3-01 E/M 调度接口

2026-09-27 的改写当时只做静态检查。2026-10-03 已用 VCS18 完成 scheduling sanity、
H1/H2 定向配置及底座回归，动态证据见 [S3 报告](S3_REPORT.md)，不是复用旧 S2 PASS。

## item 契约

`pipelined=0`（默认）仍调用原 `dc_if.cpu_load/cpu_store/cpu_flush_all`。
所有现有 sequence 无需修改；`gap_cycles` 的默认值仍为 0。

设置 `pipelined=1` 后支持 LOAD/STORE。当前 item 为 M；`e_preview_valid=1`
和 `e_preview_addr` 表示下一实际 item 的完整地址。最后一个 item 必须关闭 preview。
下一 item 必须仍使用流水 profile，且完整地址与预备地址一致（不仅比较 set/低 12 位）。
E 预备不产生 CPU_REQUEST，不分配 op_id，不调用 Model，不预先领取第二个 item。
当前 M 实际完成后才调用 `item_done()`，再领取下一 item。

`stall_cycles` 默认为 0，支持 0～3 个外部保持周期，只允许已准备的 ACCESS hit。
保持期间 M/E 引脚不变；在 negedge 释放后，必须再经过一个允许前进的 posedge
才能退休。它独立于 CacheStall 和 responder delay，且计入原 64-cycle watchdog。
preview 要求 `gap_cycles=0`；无 preview 的 item 可以使用额外 gap。
流水 profile 不支持 FLUSH_ALL；可在链结束后使用原串行入口。

## 边沿和交接

| 时点 | 行为 |
| --- | --- |
| 首次/重新准备的 negedge | M 空闲，NextSet 放当前请求地址 |
| 准备 posedge | 通过只读 CacheEn/CacheSetTag/CacheSetData 确认实际有效读边沿 |
| 发射 negedge | 晋升为 M，发布 begin，NextSet 放后继 E 地址 |
| 完成 posedge 的 input #1step | 同时采样旧 M 的 ready、Stall 和返回数据；记录该边沿的实际 E 读资格 |
| 随后 negedge | 发布旧 done，撤销旧 M；item_done 后可在同一 negedge 晋升后继 M |
| 后续 monitor posedge | 使用锁存的旧数据/ownership 发布旧完成，再发布新请求 |

LOAD 后继需要 tag/data 两者都经过实际 enabled read；STORE 后继只需 tag。
STORE→STORE 时 data SRAM 仍服务当前写，因此不能误称下一 LOAD 已准备。
STORE→LOAD 始终保留结构冒险准备 bubble。预读未就绪或后继 item 延迟到达时，
显式重新走准备流程；延迟期间旧 CacheRW 已撤销，不会重复写入/退休。
地址不符、错误 profile 或链尾遗留 preview 报错。

monitor 从同一 `mon_cb` 快照读取字段，按旧 bus beat/ACK → 旧 CPU_COMPLETE →
新 CPU_REQUEST → 新 bus begin 发布。旧 ACK 使用锁存 bus 地址/ID；ACK→FETCH
交接不把旧 ACK 再发给新 bus。每个事件仍是独立对象；Model/SCB/event 结构不变。

## 已动态验收的 sanity

```sh
python scripts/dcache/run.py --suite single --test dc_pipeline_sanity_test \
  --out out/pipeline_sanity_001
```

该 sanity 已纳入 `--suite s3` 并通过 VCS18 动态门禁。沿用版本门禁、独立 snapshot/output
和证据格式；`acceptance` 的原场景矩阵保持不变。

配方包含异 set 连续 LOAD、同/异 set 连续 STORE、部分 byte mask、STORE→LOAD bubble、
1/3-cycle 外部保持、cold LOAD refill 后继交接、延迟后继以及无 preview 的 gap。
先用原 BFM 预热两行并写入不同数据，读回均由原独立 Model/SCB 检查。

预期计数（由操作清单确定，非仿真结果）：CPU request/done=20、STORE=5、LOAD compare=15、
FETCH/ACK=3、FLUSH/WB/beat/WB compare=0。流水 request=16、相邻交接=8、
重新准备=8、外部保持采样=4；链尾与 SCB/responder 必须排空。

H1/H2 SVA、配方、mutation 与目标覆盖已完成，见 S3 报告。生产 RTL 未修改；CMO/kill 归 S4。
