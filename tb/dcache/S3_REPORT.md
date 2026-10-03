# S3 H1/H2 验收报告

日期：2026-10-03。**S3 在本项目既定单元验证范围内完成，下一阶段为 S4。**
生产 RTL 未修改；历史机制只在独立快照中突变。本文和 [PDF 报告](../../output/pdf/s3_h1_h2_report.pdf)
使用同一份 [证据摘要](acceptance/s3_20261003/summary.json)。

## 结论与证据范围

| 验证组成 | 结果 |
|---|---|
| S3 定向配置 | 16/16，零 UVM/SVA 错误 |
| E/M 调度 sanity | 1/1，实际预读/交接/STORE-LOAD bubble/有限保持通过 |
| S2 底座 | 36 正例零错误；2 checker 负例按预期检出 |
| SV01 双边对照 | 原 SV 与 UVM 共 2 次执行，6 条轨迹一致 |
| 隔离 RTL 突变 | H1/H2 各以相同刺激被指定 SVA 检出 |
| S3 必达覆盖 | 14/14 非空：四 way × 三类 dirty 窗口；S/T hit-history 更新 |
| parser 静态验证 | 13 个单元测试通过；全部实际日志用当前门禁重判 |

动态编译和运行对应正常源快照与两份突变源快照。后续 Python 门禁修订没有改动 SV，
重判逐文件确认当前 SV/SVH/VH/filelist 与已编译源字节完全一致。原始 verdict 保留；
[基线重判](acceptance/s3_20261003/baseline_recheck.json)和
[S3 重判](acceptance/s3_20261003/s3_recheck.json)明确标记“已有 EDA 日志的当前门禁判定”，不冒充新一次仿真。

本结论是固定四路 cache 的合法局部时序与历史机制 mutation 验收，
不是完整旧 CPU/SoC 历史版本复现。CMO/kill、HPTW 集成与全 set 覆盖收敛仍属于后续阶段。

历史修复依据：[H1 8a4868ac](https://github.com/openhwgroup/cvw/commit/8a4868ac57e79c4b06b083dde0e8f3b854c7422f)、[H2 3137fd7d](https://github.com/openhwgroup/cvw/commit/3137fd7db207472d09ff44bf455f43c831d10a61)。

## H1：dirty 同组更新旁路

[dc_sva.sv](infrastructure/dc_sva.sv) 中的同组断言在 N+1 采样点核对 N 的 NBA 更新：

```systemverilog
(CacheEn && (SetDirtyWay || ClearDirtyWay) && !FlushStage &&
 CacheSetData == CacheSetTag)
|=> Dirty == $past(SetDirtyWay);
```

异组读检查只在读源 dirty 位已知时比较该读组的旧值，防止无条件写旁路污染另一组。
四路 EQ/NEQ 配方通过真实 LOAD 填满 S/T，随后 STORE 指定 S way，使用真实 E follower，
由独立模型确定访问历史下的 dirty victim，再检查整行 WB 和 refetch 的字节数据。

### 正常版：数组和读结果同时置脏

![H1 normal](acceptance/s3_20261003/images/s3_h1_normal.png)

H1_EQ_w0：STORE word3 地址 0x1058、mask=0x59。1095 ps 写/读组均为 S=1，
SetDirtyWay=1；dirty_s bit0 与 Dirty way0 均变成 1，1096 ps post-NBA 记录确认。
下一采样点断言通过。四个 way 的同组置脏、清脏，以及异组已知读对照均有 cover 证据。

### 突变版：数组置脏，但读结果仍为 0

![H1 mutation](acceptance/s3_20261003/images/s3_h1_mutation.png)

突变只关闭 **设置 dirty 时的同组新值旁路**，保留清 dirty 路径，避免初始化 X 抢先终止。
1095 ps 数组已为 1，但读结果为 0；1105 ps `S3_H1_DIRTY_FORWARD` 检出。
这次检出发生在真实 clean-to-dirty 窗口。首次“同时去掉设置/清零旁路”的试跑在首次 refill
清零时就因旧值 X 检出，不计入验收；两份合法突变的源码/patch 哈希单独归档。

## H2：独立检查写入的 PLRU 历史

[dc_lru_sva.sv](infrastructure/dc_lru_sva.sv) 不读取 DUT CurrLRU/NextLRU 作为期望：

```systemverilog
(CacheEn && LRUWriteEn && !SetValid && PAdr == s && $onehot(HitWay))
|=> LRUMemory[s] == touch4($past(LRUMemory[s]), $past(HitWay));
```

`touch4()` 直接表达 root/left/right 的四路树更新：只修改实际命中路径，保留未访问子树。
另一个 storage-hold property 检查每个未获准写入的 set 保持。
普通 hit 是内容检查范围；allocation/write-line 由 SetValid 排除，reset/有效 invalidate 豁免。
CurrLRU 合法旁路变化不被误报；读地址选哪条 mux 不是独立期望的输入。

### 正常版：S 的 left=1 被保留

![H2 normal](acceptance/s3_20261003/images/s3_h2_normal.png)

S 预先按 0,1,2,3,0 命中得到 110；T 按 0,1,2,3,1 得到 100。
M LOAD 0x4040（S way3）、E 预备 0x3080，保持三拍。
1635 ps CurrLRU 可合法变为 010，存储 S 仍为 110；1665 ps 释放时存储 S 写成 010。
**010 指向下一 victim way1。** 后续真实 follower、S/T 替换和 refetch 全由独立 Model/SCB 核对。

### 突变版：T 的 left=0 被带入 S

![H2 mutation](acceptance/s3_20261003/images/s3_h2_mutation.png)

独立快照只移除 LRU 选择中的 Stall 项。保持期间 CurrLRU 装入 T=100，
1665 ps 用“S way3 + T 历史”写入 S=000。独立期望是 touch4(110,way3)=010。
1675 ps `S3_H2_LRU_WRITE` 检出，早于后续新 miss/错误总线地址。

## 最终矩阵与计数

| case | bus delay | CPU | FETCH | WB | LOAD/WB compare | 结果 |
|---|---|---:|---:|---:|---|---|
| H1_EQ_w0 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_EQ_w1 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_EQ_w2 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_EQ_w3 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_NEQ_w0 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_NEQ_w1 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_NEQ_w2 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H1_NEQ_w3 | 0,0,0 | 14 | 10 | 1 | 13/1 | PASS |
| H2_CONTROL | 0,0,0 | 32 | 12 | 4 | 24/4 | PASS |
| H2_SAME | 0,0,0 | 32 | 12 | 4 | 24/4 | PASS |
| H2_DIFF_1 | 0,0,0 | 32 | 12 | 4 | 24/4 | PASS |
| H2_DIFF_3 | 0,0,0 | 32 | 12 | 4 | 24/4 | PASS |
| H2_SWAP | 0,0,0 | 32 | 12 | 4 | 24/4 | PASS |
| PLRU_DISTINGUISH | 0,0,0 | 15 | 6 | 2 | 11/2 | PASS |
| H1_EQ_w0 | 2,1,2 | 14 | 10 | 1 | 13/1 | PASS |
| H2_DIFF_3 | 2,1,2 | 32 | 12 | 4 | 24/4 | PASS |
| PIPELINE_SANITY | 0,0,0 | 20 | 3 | 0 | 15/0 | PASS |

H1 每例的 STORE/ACK 为 1/11；H2 每例为 8/16；PLRU 区分例为 4/8。
全部正常 run 的 CPU request/done 一致，pending/plan 为 0，responder idle，独立外部内存一致。
PLRU_DISTINGUISH 的第一笔真实 dirty WB 在 840 ps 请求地址 0x3040（way2）；
同一历史的 true LRU 会选择 way1，避免用“真 LRU”错判 tree-PLRU。

## 覆盖门禁与阶段退出

全局 ASSERT/代码覆盖总分不是正确性结论。新增 64 个 set 的历史 assertion/cover
把未访问 set 纳入分母，全局 ASSERT 因此不能与旧 100% 分母直接比较。
当前基线门禁保留原有义务：13 条原 assertion 逐条真实成功、5 个 cover 非零、
GROUP >=89.88%，并始终要求全局 assertion failures=0。S3 另要求 14 个目标 cover 全部命中。
未访问组的 hit cover 是 S5 覆盖工作，不能假称全实例覆盖已收敛。

基线 GROUP 实测为 89.88%；S3 全局 ASSERT/GROUP 为 46.9/37.5%。
原始基线在全部 runs 成功后因旧全局 ASSERT 分数门禁判 FAIL；该原始记录保留，
按原 assertion 清单的当前重判 PASS，SV01 双边对照单独实际运行通过。

## 重跑与产物

Linux guest 中使用新输出目录：

```sh
python scripts/dcache/run.py --suite s3 --wave --out out/NEW_S3
python scripts/dcache/run.py --suite acceptance --out out/NEW_BASELINE
python scripts/dcache/run.py --suite single --test dc_s3_h1_test \
  --case H1_EQ_w0 --wave --out out/NEW_H1
```

宿主机 `--prepare NEW_DIR --mutation h1|h2` 导出独立突变；guest 的
`--suite s3-mutation --mutation h1|h2 --wave` 只接受匹配的突变源 manifest。
正常、RTL mutation 与旧 checker-fault 的 VDB/日志隔离，URG 同时加载 design DB 与 run DB。

| 源快照 | manifest SHA-256 |
|---|---|
| 正常 | `d2b1b5138bff6509291b119498f460c3731f4f7c921e086caf6bcf731e2d817b` |
| H1 mutation | `8302cd6cfc2883a197c639a7b7697b4189f9974386d0845ac5cbd96abf8b4904` |
| H2 mutation | `34ad05e02cc29377a65eb950d0c840d94a333bfd379a88c0ba791f5723c44977` |

入库证据在 [acceptance/s3_20261003](acceptance/s3_20261003/summary.json)：
逐 run 结果、实际命令/RC、版本门禁、source manifest、coverage、两份突变 patch/日志、
四张真实 VCD 特征图和 CSV/JSON 窗口。完整 VCD/VDB/build 在宿主机 `out/s3_close_20261003_002`
及两个 `out/s3_close_20261003_mut_h*_002`；四份 VCD 压缩包在
`out/s3_close_20261003_002/S3_VCD_evidence.zip`。

**阶段交接：S3 已完成；进入 S4 前仍需用户指定下一项工作。**
