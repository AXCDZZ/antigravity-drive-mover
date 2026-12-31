# 恢复、验证与维护

[English recovery notes](#recovery-and-verification) · [开发者检查](#developer-checks)

## 已有旧版联接

如果 v1.0.0 已经迁过数据，请先保留现状。旧版的回滚使用迁移前快照，之后新增的内容可能只在目标盘上。重复向同一目录迁移或清理备份有覆盖唯一版本的风险。

1. 保存工作并退出所有相关进程。运行新版 `[1]`，记录三个入口是否是普通目录、联接或缺失。未登记联接只显示其记录的本地路径，工具不会进入该目标。
2. 分开备份 App 根目录、每个联接实际指向的目录和所有 `.bak_before_drive_move`。不要只复制联接本身。保留 `conversation_summaries.db` 与同目录的日志文件。不要合并两个同名库，也不要依赖大小和修改日期挑选“新版”。
3. 若已执行旧版回滚，请额外保留另一块盘的 `_反重力底层数据` 或 `_antigravity_data`。核对哪份含有最新内容。归属或版本不明时先停止写入，再寻求熟悉 NTFS 和应用数据的人员协助。新版没有自动认领旧版本的入口。

## 当前版本的中断处理

将工具放在独立目录。恢复依赖同一 Windows 账号、原来的磁盘、目录身份，以及 `%USERPROFILE%\.antigravity-drive-mover\transaction.json`。请保留整个状态目录与所有数据副本。日志只记录事务号和操作阶段，但设置、事务文件、截图和导出可能带私人路径。求助时请隐去用户名、会话编号和内容。

| 看到的状态 | 建议操作 |
| --- | --- |
| Copying / ReturnCopy | 复制中断。确认源数据未变并给目标盘留出空间。用 `[9] → RESUME` 逐文件核验续传。未完成的单个文件重新复制。 |
| Switching / Returning | 不要打开客户端或自行填补缺失目录。先接回原盘，再用 `[9]`。工具会核对暂存、备份、联接与身份，尝试完成或按 `CANCEL` 撤销切换。 |
| Active | 工作数据位于目标盘，原快照仍在源盘。用 `[6]` 回迁**当前**数据。 |
| Saving | 源盘快照还在。可继续核验并另行确认移除，或 `CANCEL` 保留工作副本。 |
| Retiring | 已开始逐文件清理源盘快照。接回目标盘、关闭应用、保留已核验的转存副本。只可用 `RESUME` 重新检查和确认。 |
| Archived | 工作数据和原快照均在目标盘。`[6]` 仍可复制当前版本回源盘。 |
| Returned / Cancelled | 回迁或取消已完成。旧快照、目标副本和中断残留均可能保留。工具不会自动清空这些目录。 |
| 校验失败、目标丢失、异常写入、主记录损坏 | 停止操作。不要自行把 `.prev` 覆盖到主记录。保存残存数据并从独立备份排查。工具无法重建丢失的唯一副本。 |

文件夹切换逐个发生，Windows 不会把三个目录作为一个原子操作。发生故障后，只有两边清单、卷和目录身份能被确认时才尝试补偿。日志摘要用于发现损坏，不能对抗同账号的恶意改写。不要在其他进程仍写入时运行。

## 数据范围与限制

- 只迁 App 的三个目录。不同产品的数据位置见 [Google Hooks](https://antigravity.google/docs/hooks/)。[CLI 会话管理](https://antigravity.google/docs/cli/conversations/) 与本工具独立。全局偏好规则安装在 `%USERPROFILE%\.gemini\config\rules\project-storage-custom-drive.md`，作用范围见 [Google Rules](https://antigravity.google/docs/rules/)。
- 目标使用 `_antigravity_data\<事务编号>\live`，原快照转存到同级 `originals-<编号>`。中断时可能留下 `partial`、`.adm-prepare-…` 或 `return-…`。工具保留不确定内容，空间不足时不自动删除。
- SHA-256 清单覆盖相对路径、条目类型、空目录、主文件和文件命名流。它不重建硬链接关系、目录时间戳、压缩状态、稀疏布局、所有者、原 ACL 或事务型文件系统语义。拒绝已识别的不支持情形。即使单个文件支持长路径，PowerShell、应用程序和 SQLite 仍可能有路径限制，请优先使用短总目录。
- 目标卷按当前用户可用空间、簇取整、数据库临时空间及至少 128 MiB 或约 5% 的较大预留值检查。清理和回迁前再次检查。其他程序仍可消耗可用空间。容量估计不代表最终释放量。
- 针对 `conversations` 中扩展名为 `.db`、`.sqlite`、`.sqlite3` 且能识别文件头的 SQLite 库，只在临时副本使用 [quick_check](https://www.sqlite.org/pragma.html#pragma_quick_check)。有 [WAL](https://sqlite.org/wal.html) 时将其一并复制到临时目录，不借用源端的共享内存文件。未知格式仅做文件校验。逻辑关联、加密、账号可用性和应用级读取仍需在客户端核对。
- 导出依赖 App 根目录本地索引的兼容表结构，选择 `outside-of-project` 顶层会话。只导出顶层产物、`scratch` 及可选上传目录，跳过内部生成日志。不会转换完整聊天记录。多个快照会分别占空间。不要运行导出内容里来源不明的脚本。

## Recovery and verification

**Legacy moves.** Avoid old cleanup or rollback commands. With all writers closed, inspect with `[1]`. Preserve the App root, the true targets of all junctions, the root index and sidecars, and every `.bak_before_drive_move` folder independently. After an old rollback, recent work may exist only in `_antigravity_data` or `_反重力底层数据`. Never merge conflicting databases based on size or date. Unknown links are inspection-only. Get help if ownership or freshness is unclear.

**Interrupted moves.** Keep the App closed. Reconnect the original volumes using the same drive letters and Windows user. Preserve all copies and `%USERPROFILE%\.antigravity-drive-mover\`. Use `[9]`. During Copying or ReturnCopy, RESUME rechecks files and copies the missing ones. During Switching or Returning, RESUME or CANCEL requires consistent directory identities and inventories. During Saving, CANCEL retains copies. During Retiring, only RESUME is available. Active and Archived both support returning current data with `[6]`. After Returned or Cancelled, extra copies may remain.

**If anything is uncertain**, stop writing. Keep partial files, the journal and its previous generation. Do not rename the previous journal into place or recreate missing directories manually. The three changes are separate operations. A journal checksum detects corruption but cannot prevent malicious changes under your account. A missing drive or an inconsistent set of files may require manual recovery from a separate backup.

**Limits.** Allow cluster rounding, temporary room for the largest database and its WAL, and at least 128 MiB or about 5% in reserve, whichever is greater. File verification covers relative names, types, empty directories, contents and named file streams. Original ACLs, ownership, directory timestamps, sparse allocation and compression are outside the guarantee. Keep paths short for older hosts. Only recognized SQLite databases with supported extensions in `conversations` receive an offline quick check. Verify actual sessions in the client. Exports depend on the local summary schema and contain private material. Redact paths and IDs in support requests.

## Developer checks

Use Windows, Python 3.12+ with assertions enabled, both PowerShell hosts and Node for the legacy adapter case. The test runner creates unique marked profile and destination directories. It copies the scripts into a disposable kit, replaces process discovery with fixtures and injects failures only inside that kit. Use ordinary, existing, non-redirected sandbox parents outside application profiles.

```powershell
python -I -B -X utf8 tests/run.py --engine winps --source-parent C:\TestSpace --target-parent E:\TestSpace
python -I -B -X utf8 tests/run.py --engine pwsh --source-parent C:\TestSpace --target-parent E:\TestSpace
```

Use `--only` with test names to run affected scenarios. On a single-volume runner, `--mock-volume` simulates only the destination volume identity in the disposable kit. This mode cannot establish physical cross-volume compatibility. The native filesystem, junction, SQLite, lock and ACL operations still run against temporary files.

For a read-only plan on a profile you intend to inspect, the script entry point accepts `-CheckOnly` and `-TargetRoot`. Scripts without this switch may write state or data. The legacy Python and Node export adapters take an output directory and optional language, and use the same offline PowerShell reader with previews and uploads disabled.

Run `python -I -B -X utf8 tools/build_zip.py` in a clean checkout for a local allowlisted package and SHA-256 file. The builder refuses to overwrite an existing package. Pull requests and version tags run Windows checks. The release job requires successful checks and a new version tag matching the tested commit. It does not update an existing release.
