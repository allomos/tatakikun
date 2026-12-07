**成果**：每份快照除了主线程 CPU，还记录整进程（或候选生成所在线程）的 CPU、缺页与运行状态，一份快照就能区分：主线程在等 CPU、在等设备换页、还是真的在算。

**完成条件**：复现一次组词阶段墙钟远大于 CPU 的慢键，快照指出属于哪一类；旧 CSV 仍可解析（format 递增）；自动测试覆盖新字段；正式发布构建仍排除诊断。

**备注**：来自本机 5 份快照的分析。组词阶段 969 ms 墙钟里只有 355 ms 是主线程 CPU；组字中的键 68% 的时间主线程不在跑，不在组字的键只有 15%。已排除两条：核心是纯 Swift、无锁无阻塞调用；对客用 App 的 IPC 已单独计在 marked_text 与 cursor，合计只占 76 ms。本机当时的状态指向机器本身缺内存：交换区 8.6 GB / 9.2 GB 已用、空闲物理内存约 109 MB（16 GB 机器）、12 亿次页重激活、WindowServer 占 54% CPU；输入法自身常驻只有 40 MB。所以最可能是换页与 CPU 争用。proc_pid_rusage 可给出进程 CPU、缺页、磁盘 I/O 与上下文切换，用来分类。承接 A02-agent121。

## Evidence

- 2026-12-07, claude/a02-token706: 2026-12-07 应批准人要求（会话指令「完成任务后发布一个新版本。并且在本地编译一个并安装。」）发布 GitHub release v0.6.18（tag v0.6.18，提交 2ba75c2；https://github.com/allomos/tatakikun/releases/tag/v0.6.18），资产 pkg+sha256、android.apk+sha256；本机已用 build/Tatakikun-0.6.18.pkg 安装并 kickstart，已装版本 0.6.18。发布与安装已完成，勿重复。
