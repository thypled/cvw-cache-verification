# Agent 工作约定

## 项目定位

这是 CVW D-cache 验证平台项目，当前工作重点是 `tb/dcache/` 下的 UVM 验证环境和 1B 阶段建设。

GitHub 目标仓库：

```text
https://github.com/thypled/cvw-cache-verification.git
```

默认分支：`main`

## Git 默认行为

- 完成用户要求的代码修改后，默认创建清晰的 commit，并 push 到上述仓库的 `main`。
- push 前确认当前操作针对的是 `cvw-cache-verification`，不要误用外层 `openhwgroup/cvw` 仓库。
- 先检查 `git status` 和远端 HEAD；只提交本次任务涉及的文件，保留其他已有修改。
- 不使用 force push、`git reset --hard` 或覆盖远端历史的操作。
- 如果远端出现并发提交或非 fast-forward，先报告并处理历史关系，不直接强推。
- commit message 使用简洁、可检索的英文，例如：`1B-01: add monitor transaction ownership`。

## 修改和验证要求

- 用户限定“只改某些文件”时，严格遵守文件边界。
- 修改 SystemVerilog 后，优先使用 `tb/dcache/files.f` 和项目现有脚本进行编译/仿真验证。
- 如果当前环境没有可用的 SV/UVM 编译器，必须明确说明未完成完整编译，只报告已完成的静态检查。
- 不要为了验证方便修改 DUT 行为或扩大测试范围。
- 完成一个阶段后先汇报修改内容、验证结果和 commit/push 结果，再进入下一阶段。

## 验证架构约束

- `dc_monitor` 描述实际从 DUT interface 观察到的 raw event。
- `dc_event` 是统一事件信封；无关字段可以不填，不要把 Model 的 `expected_*`、hit/victim 预测信息塞进 raw event。
- CPU context 和 bus context 分开锁存；`op_id` 与 `bus_id` 由 monitor 根据实际观察到的事务分配。
- BUS ACK 必须使用已锁存的 bus metadata，不能用 ACK 当拍的 `CacheBusAdr` 代替旧事务地址。
- `BUS_BEAT` 只有在存在明确的“本拍实际 service/advance”标记后才能产生；不能仅凭持续的 `BeatCount` 每周期重复采样。
- 保持 SV01 行为不变，除非用户明确要求改变行为或测试协议。
- prediction/Model、actual monitor event、scoreboard 检查三者保持分离。

## 当前阶段提示

1B-01 已完成语言层和 monitor ownership 基础：

- `dc_cfg_pkg.sv`：地址类型、地址 helper、BUS_WRITEBACK/BUS_BEAT event kind。
- `dc_item.sv`：`wdata`、`mask`、`gap_cycles`。
- `dc_event.sv`：`wdata`、`mask`、`op_id`、`bus_id`、`beat_index`、`line`。
- `dc_monitor.sv`：CPU/bus context、事务 ID、FETCH/WRITEBACK 分类、锁存式 ACK 归属。

后续实现 STORE、writeback beat、bus responder 或 Model 时，继续遵循上述分层和 ownership 规则，并在每个小步骤后保持可回溯的独立提交。
