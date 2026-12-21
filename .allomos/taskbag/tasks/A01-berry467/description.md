**Outcome.** 发布一个新版本 v0.6.19：在 GitHub 上发布 Release，并在本地制作安装器（.pkg）完成安装，新输入法在本机运行。

**Done means.**
- GitHub 上有 v0.6.19 的 Release，附 macOS 安装包。
- 本地用 `scripts/make-installer.sh` 制作的安装器已安装，`~/Library/Input Methods/Tatakikun.app` 是 v0.6.19 且能运行。
- 版本号已在代码里升到 0.6.19。

**Notes.**
- 来源：批准者 2026-12-21 的请求。发布（Release）需要批准者批准——本任务即为其批准记录。
- 当前本机运行的是 v0.6.18 Diagnostics build 3（诊断快照，A02-agent121）；发布版本按项目笔记的安装流程安装，备份规则见 project-notes 的 Running。

## Evidence

- 2026-12-21, claude/fork: v0.6.19 release published: https://github.com/allomos/tatakikun/releases/tag/v0.6.19 (tag v0.6.19 on commit 6848d5d). Assets: Tatakikun-0.6.19.pkg, .pkg.sha256, Tatakikun-0.6.19-android.apk, .apk.sha256. Installed locally from the downloaded release: sha256 OK, installer succeeded, installed version reads 0.6.19, Tatakikun running after launchctl kickstart.
