# Agent 工作约定

## 项目定位

这是 CVW D-cache 验证平台项目，当前 `tb/dcache/` 下的 UVM 验证环境已完成 S1B/S2/S3 验收，下一阶段是 S4 CMO/合法 kill。

GitHub 目标仓库：

```text
https://github.com/thypled/cvw-cache-verification.git
```

默认分支：`main`

## 最高优先级：仿真器版本约束

- 本项目的编译、展开、仿真、覆盖率和调试只允许使用 VCS/Verdi `O-2018.09-SP2`（VCS18）。
- 绝对禁止使用 VCS `V-2023.12-SP2` 或任何其他 VCS 2023 工具处理本项目，即使 VCS 2023 已出现在客户机的默认 `PATH` 或 `~/.bashrc` 中。
- 自动化必须使用 VCS18 的绝对安装路径 `/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2`，并在运行前通过 `vlogan -ID`、`vcs -ID` 的版本门禁确认实际版本；版本不是 `O-2018.09-SP2` 时立即停止。
- VCS18 的 `vlogan`、`vcs`、`simv` 和 `urg` 运行环境必须设置 `VCS_USE_MALLOC=1`，清除 `VCS_ARCH_OVERRIDE`，并遵循 VCS18 所需的 `synopsys_sim.setup`、UVM DPI 和 compile/elaboration 分阶段适配。

## VCS 虚拟机操作记录

这些信息于 2026-09-22 实机验证有效，后续 regression 优先复用，不再重复猜测 VM 入口。

- VMware VMX：`/Users/apple/Migration/D-drive-full/w1465/VCS-CentOS7-VM/VCS-CentOS7.vmx`，VM 名 `VCS-CentOS7`。
- 宿主机 VMware Fusion 已安装在 `/Applications/VMware Fusion.app`。若 `vmrun list` 显示 0 台，优先用下列方式打开 VMX，再用 `vmrun list` 确认 VM 持续运行：

  ```bash
  open -a '/Applications/VMware Fusion.app' \
    '/Users/apple/Migration/D-drive-full/w1465/VCS-CentOS7-VM/VCS-CentOS7.vmx'
  '/Applications/VMware Fusion.app/Contents/Library/vmrun' list
  ```

- Guest 固定地址为 `192.168.2.128`，用户为 `vcs`，SSH 私钥路径为 `/Users/apple/Migration/D-drive-full/w1465/VCS-CentOS7-VM/ssh/codex_vcs_vm_ed25519`。不要把私钥内容写入仓库或日志。

  ```bash
  ssh -i /Users/apple/Migration/D-drive-full/w1465/VCS-CentOS7-VM/ssh/codex_vcs_vm_ed25519 \
    vcs@192.168.2.128
  ```

- VM 恢复后 DHCP 可能已分配地址但 SSH 尚未就绪；先检查 `/var/db/vmware/vmnet-dhcpd-vmnet8.leases`、`arp -n 192.168.2.128` 和 TCP 22，不要盲目重建网络。
- Guest 中必须用下列环境。除了清除 `VCS_ARCH_OVERRIDE`，还要设置 `VCS_TARGET_ARCH=linux64`；否则 VCS18 的旧版 `getsimarch` 可能误选 `linux`而找不到 `linux/bin/vcs1`。

  ```bash
  export VCS_HOME=/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2
  export SCL_HOME=/home/vcs/synopsys_apps/scl/2021.03
  export VCS_USE_MALLOC=1
  unset VCS_ARCH_OVERRIDE
  export VCS_TARGET_ARCH=linux64
  export LM_LICENSE_FILE=27000@localhost.localdomain
  export SNPSLMD_LICENSE_FILE=27000@localhost.localdomain
  export PATH="$VCS_HOME/bin:$SCL_HOME/linux64/bin:/home/vcs/bin:$PATH"
  "$VCS_HOME/bin/vlogan" -ID
  "$VCS_HOME/bin/vcs" -ID
  ```

- VM 从 suspend/关机状态恢复后，Synopsys license daemon 不一定自动运行。若 elaboration 报 `Cannot connect to the license server`，先检查 `lmgrd/snpslmd`，再以 `vcs` 用户启动既有 license 服务：

  ```bash
  ps -ef | grep -E 'lmgrd|snpslmd' | grep -v grep
  "$SCL_HOME/linux64/bin/lmgrd" -c "$SCL_HOME/Synopsys.dat" \
    -l "$SCL_HOME/lmgrd.log"
  "$SCL_HOME/linux64/bin/lmutil" lmstat -c 27000@localhost.localdomain
  ```

- 不要在历史 guest 构建目录上原地覆盖来声称新 PASS。每轮使用独立 guest project/build 目录，同步当前工作树的 `src/`、`tb/` 和必要项目文件，排除 `.git`、旧 `out/` 和无关日志。例如本轮使用 `/home/vcs/projects/cache_extracted_vcs18_20260922`。
- 构建及每个 run 都要保留版本门禁、compile/elaboration 日志、process RC、UVM 错误计数、`DC_SUMMARY`、assertion 结果和 coverage 路径；最终摘要 append 到 `tb/dcache/DEBUG_LOG.md`。
- VCS18 的 `vlogan` 不接受 `-cm`，会警告并忽略该选项；coverage 在 `vcs` elaboration 阶段加 `-cm line+cond+fsm+tgl+branch+assert`，每个 `simv` run 用独立 `-cm_dir`。`urg` 合并时必须同时传入 elaboration 的 design DB 和各 run 的 test DB，例如 `urg -dir elab.vdb run1.vdb run2.vdb ...`；只合并 run DB 时，`urg` 可能仍返回 0，但日志会报 `Design Not Loaded Yet`，这种报告不能采信。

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

当前已确认的 LOAD/STORE、dirty eviction/refetch、FLUSH_ALL 以及 06A～06E 已有实现。
S3 于 2026-10-03 完成：16 个 H1/H2/PLRU 配置、pipeline sanity、S2 底座、SV01 双边
轨迹，以及两个隔离 RTL mutation 的 SVA 检出。范围与实际源快照/当前门禁重判方式
见 `tb/dcache/S3_REPORT.md`。H2 独立检查 LRUMemory hit 更新，不用 DUT NextLRU 作期望。
S1B 已完成 2026-09-22 VCS18 动态验收：36 个正常 runs 通过、2 个 checker 负例按预期检出。证据与源快照 manifest 见 `tb/dcache/DEBUG_LOG.md`；不得将该 PASS 自动套用到后续修改。S2 也已完成统一入口复现及 SV01 双边对照，证据见 `tb/dcache/S2_ACCEPTANCE.md`。下一阶段为 S4。

- 活动入口、计数期望、剩余差异与交接要求见 [tb/dcache/README.md](tb/dcache/README.md)。
- 固定等待和 drain 见 [1B06_AB.md](tb/dcache/1B06_AB.md)，功能覆盖见 [1B06_D.md](tb/dcache/1B06_D.md)。
- `gap_cycles` 默认 0；已有场景保持串行安全调度。相邻 E/M、有限 Stall 已由 S3 的 opt-in profile 验收；CMO/kill 归 S4。
- 06E 两个默认关闭的最小注入入口已分别检出通过；正常/负例的日志和 coverage 必须保持隔离。
- 后续修改继续遵循上述分层、ownership 和 VCS18 规则，并保持独立提交。

## 统一回归入口

- Linux guest 内使用 `python scripts/dcache/run.py --suite acceptance --out out/<新目录>`；其他 suite 和宿主机快照同步命令见 `scripts/dcache/README.md`。
- `acceptance` 为 36 正例、2 checker 负例和 SV01 双边对照；每轮使用独立源快照和新输出目录。
- PASS 以 `status.json`、逐 run 判定及 source manifest 为准；正常/负例 VDB 隔离，URG 必须同时加载 design DB。
