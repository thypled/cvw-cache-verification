# S2 工程整理与验收

## 范围和入口

S2 复用已验收 S1B：固定 64 sets × 4 ways × 64 B、64-bit word、56-bit PA，
仅使用 VCS `O-2018.09-SP2`。没有修改 DUT、Model/SCB 语义或已有场景配方。
相邻 E/M、外部 Stall、CMO、合法 kill 和全实例覆盖收敛仍归 S3～S5。

统一入口及可直接复制的 host/guest 命令见
[runner 使用说明](../../scripts/dcache/README.md)。
`acceptance` = 36 正常 runs + 2 checker 负例 + 2 个独立 SV01 对照 runs。
对照使用只读 bind probe，不进入正常回归 filelist 或正常 coverage 合并。

## 环境与交接复核

| 检查项 | 源码与复核结果 |
| --- | --- |
| 固定参数与 vif | `dc_cfg_pkg` 定义固定几何，`dc_top` 使用同一参数；`run_test()` 前发布 vif，test/driver/monitor/responder 均检查 get 成功 |
| 组件连接 | agent 连接 driver seq_item_port 到 sequencer；env 将 monitor 的同一 raw-event 流分别连接到 SCB/COV |
| 事件归属 | CPU/bus context 分开保存，op_id/bus_id 由 monitor 分配；ACK 使用锁存 bus 地址，WB beat 只按 responder 的实际 service 标记发布 |
| 预测独立性 | Model 自有 expected_mem；responder 自有 backing_mem；Model 不读取 DUT victim/dirty/data；env 只比较两份外部内存，不反向修补预测 |
| 配置生效 | test 在 end_of_elaboration 读取 delay/fault；COV 在 start_of_simulation 采样最终延迟，runner 核对日志中的有效配置 |
| 生命周期 | 8 个 test 都先 raise objection，再 reset/sequence，wait_for_drain 后 drop；结束还检查 responder idle 和外部内存 |
| 超时和结束 | LOAD/STORE 64 cycles，FLUSH 8192，drain 64；DC_SUMMARY 核对所有 CPU/bus/比较计数及 pending/plan；runner 补 wall timeout、进程/UVM/SVA 结果检查 |
| 活动源清单 | `files.f` 和 package include 闭包覆盖正常平台 32 个 SV 文件；runner 自动复核闭包并导出逐文件物理行数/哈希。只读对照 probe 单独编译 |
| S1B 证据 | 直接引用 DEBUG_LOG 的 2026-09-22 completion regression，不把 2026-09-12/17 的较早构建冒充当前验收 |
| S1A 证据 | 既有 DEBUG_LOG 缺少两侧轨迹，本阶段补最小 SV01 对照；相同两次 0x48 LOAD、初始化、零额外等待，比较读值、FETCH/ACK、整行数据及相对周期 |

## 判定器检查

`python scripts/dcache/test_checks.py` 包含正常矩阵完整性、正例错误拒绝、
负例注入/指定 checker 检出、URG 不完整报告拒绝四组测试。
它覆盖 RC=0 但缺报告、CPU 完成/比较计数错误、pending 非零、额外 UVM/SVA 错误、
配置不符、错误注入对象，以及 URG `Design Not Loaded Yet` 等容易误报 PASS 的情况。
另用 2026-09-22 的真实 SV01 正例和两个负例日志检查了解析兼容性。

## 验收记录

**S2 已于 2026-09-22 完成验收，S2-01～04 全部关闭，剩余工作为 0。**

| 验收项 | 结果 |
| --- | --- |
| VCS18 双版本门禁、UVM/design 编译、展开 | 全部 RC=0 |
| 正常矩阵 | 36/36 PASS；RC=0，UVM_ERROR/FATAL=0，SVA failures=0，计数匹配、pending/plan 清零 |
| checker 自测 | 2/2 按预期检出；expected_byte 1 error，drop_wb_beat 7 errors，均无 fatal |
| SV01 双边对照 | 2 个独立运行通过，6 条有序事件完全一致；两次读值、FETCH/ACK 地址、ACK 整行数据及相对周期匹配 |
| 正常 coverage | URG RC=0、无错误诊断，合并 36 tests；ASSERT=100%，GROUP=89.88%，5/5 关键 cover 命中 |
| 活动源清单 | 32 个普通 UVM SV 文件，4014 物理行（含现有未提交注释）；单独的 bind probe 不计入平台文件数 |
| 判定器验证 | host Python 3 / guest Python 2.7 的 4 组测试通过；下载的 38 份运行日志再由同一判定器离线复核通过 |

本轮源快照为 `1c655ae` 基线加本次 runner/probe 和保留的未提交注释，
实际 manifest SHA-256：`496d0c0b4cee02b0b283a96585d805f67a583d0cd555847506b85d3dbfc36c43`。
运行前后 manifest 一致；后续归档文档不计入这个源码摘要。
用户已有 dc_monitor/dc_cov 注释修改不纳入本次代码提交，但它们的运行字节哈希已记录。

仓库内可审阅证据：

- [总判定](acceptance/s2_20260922/status.json)、[逐 run 结果](acceptance/s2_20260922/results.json)、[矩阵](acceptance/s2_20260922/matrix.json)。
- [源码快照](acceptance/s2_20260922/source.json)、[执行命令与 RC](acceptance/s2_20260922/commands.json)、[活动源清单](acceptance/s2_20260922/active_sources.tsv)。
- [coverage 判定](acceptance/s2_20260922/coverage.json)、[dashboard](acceptance/s2_20260922/dashboard.txt)、[assertion/cover 报告](acceptance/s2_20260922/asserts.txt)。
- [SV01 对照判定](acceptance/s2_20260922/equivalence.json)、[SV 轨迹](acceptance/s2_20260922/sv.trace)、[UVM 轨迹](acceptance/s2_20260922/uvm.trace)。

完整 guest 构建、原始日志和 VDB：

```text
/home/vcs/projects/cache_extracted_s2_20260922_001/out/s2_acceptance_001
```

宿主机本仓库的 `out/s2_acceptance_20260922/` 保存原始日志和完整 HTML/text
报告副本（不入库）；VDB 保留在 guest。开发阶段第一次 SV01 展开遇到许可证服务
重启导致的 `Feature removed during lmreread`，失败目录保留在
`/home/vcs/projects/cache_extracted_s2_dev01/out/equiv01`；服务恢复后使用新目录重跑。
这属于流程环境事件，没有发现 RTL/TB 行为缺陷，也未改 DUT 或旧测试协议。

下一步为 S3 的 H1/H2 bug 复现，直接复用当前入口、单用例复跑和证据格式。
