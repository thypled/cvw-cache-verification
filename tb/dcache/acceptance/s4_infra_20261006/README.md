# S4 infrastructure 仿真证据

2026-10-06。**本记录是 infrastructure 交付，不是完整 S4 验收。**
正式 sequence/test、SVA、COV 和 DUT 没有修改。用户允许的临时检查只保存在 ignored `out/`。

| 组 | 本次实际运行 | 结果 |
| --- | --- | --- |
| 旧 acceptance | 36 正例、2 个 06E checker 自测、SV01 双边轨迹 | PASS；正例 0 UVM_ERROR/FATAL；自测按预期检出（1、7 个指定 UVM_ERROR）；两边 6 条轨迹一致 |
| S3 | 16 H1/H2/PLRU 配置 + pipeline sanity | 17/17 PASS；14 个目标 cover 均命中 |
| 临时 infrastructure fixture | 12 个独立 UVM runs，使用当前完整 env/driver/monitor/Model/SCB/responder | 12/12 PASS；96 请求 = 83 COMPLETE + 7 KILL + 6 RESET 终结 |
| 既有 CBO 时序场景 | 原有 26 个场景保持不变，替换为当前 driver 与 responder | 26/26 PASS；每例拍数和总线计数与旧参考相同；26 个立即后继均无准备 bubble |

所有组分别通过 `vlogan -ID`、`vcs -ID` 的 O-2018.09-SP2_Full64 门禁。
compile/elab/sim/URG 的命令 RC 均为 0。设置 VCS_USE_MALLOC=1、VCS_TARGET_ARCH=linux64，
清除 VCS_ARCH_OVERRIDE，沿用现有 runner 的独立 work library、UVM DPI 和分阶段编译。
URG 同时加载 design DB 与对应 run DB，正常/负例覆盖保持隔离。

acceptance GROUP=89.88%，13 项旧断言义务均有真实成功且无失败。
S3 的 13 项旧断言义务和 14 个目标 cover 也全部通过。
全局 ASSERT 分数仍按实际报告保存（acceptance 44.25%、S3 46.90%），不改写为 100%。
没有新增 S4 SVA 或功能覆盖，不能把这些旧义务宣称为 S4 覆盖收敛。

## 临时检查的实际计数

| 临时模式 | CPU 请求/完成 | kill/reset 终结 | FETCH/WB | WB beats/ACK | LOAD/整行比较 |
| --- | --- | --- | --- | --- | --- |
| serial | 22/22 | 0/0 | 4/2 | 16/6 | 14/2 |
| handoff | 15/15 | 0/0 | 5/2 | 16/7 | 9/2 |
| e_cancel | 5/5 | 0/0 | 3/0 | 0/3 | 5/0 |
| kill | 18/11 | 7/0 | 2/1 | 8/3 | 9/1 |
| reset_idle | 7/7 | 0/0 | 4/1 | 8/5 | 4/1 |
| reset_e_idle | 4/4 | 0/0 | 3/0 | 0/3 | 4/0 |
| reset_fetch | 2/1 | 0/1 | 2/0 | 0/1 | 1/0 |
| reset_wb_partial | 4/3 | 0/1 | 2/1 | 3/2 | 2/0 |
| reset_wb_last | 4/3 | 0/1 | 2/1 | 8/2 | 2/0 |
| reset_ack | 4/3 | 0/1 | 2/1 | 8/3 | 2/1 |
| reset_flush | 7/6 | 0/1 | 4/2 | 11/5 | 4/1 |
| reset_pipe | 4/3 | 0/1 | 3/0 | 0/3 | 3/0 |

每个正常 run 的 UVM_ERROR/FATAL=0、assertion failure=0，CPU/bus pending 和两类计划队列均为 0；
env 的 responder/monitor/driver idle 与独立外部内存一致性检查均通过。
总计 36 FETCH、11 WB、78 WB 服务拍、43 ACK、59 LOAD 比较、8 完整 WB 整行比较。
4 个 bus 被 reset 终止，其中 3 个为 WB；8 次运行中 reset，启动 reset 不计入。

partial WB（3 拍）、八拍后等待 ACK、FLUSH_ALL 已 ACK 一行再终止另一行，均保留原整行提交规则。
ACK 已被观察到后的 reset 保留已提交内存；未 ACK 传输的内存更新被丢弃。
E promise 在活跃 M 和等待下一 item 两种位置的 reset 后都可清除，下一请求能重新驱动。

## 源码与产物

Source manifest SHA-256：`57b111d459e8e3c3d4af3ed3c8c501374df61a6196de6f28a2c6e72865b16890`；Git base 为 `8f51010`。
[source.json](source.json) 保存实际编译源码的逐文件 hash/行数；[commands.json](commands.json)
保存精确工具 argv、cwd、RC、日志路径；[results.json](results.json) 保存逐例 verdict/计数。
[coverage.json](coverage.json) 和 [summary.json](summary.json) 保存正式 runner 的门禁结果。
源码快照含用户已有的 COV 注释及 monitor 标题注释；这两块用户改动未纳入本次提交。

Guest 项目：`/home/vcs/projects/cvw_s4_infra_20261006_005`。
输出目录：`out/acceptance_001`、`out/s3_001`、`out/infra_probe_001`、`out/cmo_driver_001`。
完整 VDB 保留在 guest；本机的日志、报告、16 个 VCD、两个 SV01 trace、临时驱动源码及源快照保存在
`out/s4_infra_20261006_001/`，入口为 `index.json`。
临时 fixture SV SHA-256：`0339748fa1e56c7221e2de065ba8525ecca8c95b36472092b53ae2fd1960d7e9`。

较早的 001/002/004 源快照在审查补齐期间被替代，不作为完成证据。
003 快照记录了 E-only 取消后的 responder 半周期误接收问题及 S3 sanity 的同类数据错误；
另有宿主机睡眠导致的 license/network 失败。它们均未计作 PASS。
修复没有更改测试预期、Model 数据规则、SVA 或 DUT；最终 005 的上述全部组重新仿真通过。

## 保留的设计差异

26-case 时序参考包含已知的 clean-target/other-dirty 额外 WB，它核对当前 RTL 的既有时序，
不实例化 Model/SCB。临时 UVM fixture 使用独立 Model 的基本语义并避免该未定案组合。
ZERO hit 的 PLRU 与同组其他 dirty 引起的额外 WB 仍保留原独立检查，不通过改 Model 消化。
满组 ZERO hit 后的替换政策、正式四路组合、H3～H5/kill 的新断言与覆盖及机制突变验收由后续 S4 处理。
