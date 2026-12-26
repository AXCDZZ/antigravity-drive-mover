# Antigravity Drive Mover · 反重力迁盘与会话整理助手

**简体中文** | [English README](./README_EN.md) | [记事本详细说明 (ZH)](./使用说明.txt) | [Notepad User Guide (EN)](./USER_GUIDE_EN.txt)

> **👉 小白一键下载（不用找 Code 按钮）：[点这里直接下载最新压缩包 `antigravity-drive-mover.zip`](https://github.com/AXCDZZ/antigravity-drive-mover/releases/latest/download/antigravity-drive-mover.zip)**  
> （下载解压后，中文双击 `点我启动_反重力迁盘助手.bat`，英文双击 `Start_Antigravity_Drive_Mover.bat`；如打不开也可点右侧 **Releases** 或[备用源码包](https://github.com/AXCDZZ/antigravity-drive-mover/archive/refs/heads/main.zip)）

面向 Windows 用户的 **Google Antigravity** 一键迁盘、空间体检、无项目对话按日期归档与自动落盘规则工具。  
**中英双语双入口 · 无需管理员权限 · 核心功能零依赖双击即用 · 全程校验 + 备份 + 一键回滚。**

---

## 为什么需要这个工具？

默认情况下，Google Antigravity 会把所有历史对话数据库（`conversations`）、会话截图/日志/临时产物（`brain`）和草稿目录（`scratch`）全部塞在 C 盘的 `%USERPROFILE%\.gemini\antigravity\` 里——**哪怕你的项目建在 D/E 盘，聊天记录和缓存依然在不断吃掉 C 盘空间**。

网上常见的手动 `mklink` 教程存在三大坑：
1. 没关干净后台的 `language_server.exe`，直接剪切容易把 SQLite 对话库（WAL 模式）搞坏；
2. 粗暴迁移整个 `.gemini` 文件夹，容易导致插件、配置或软件更新出错；
3. 只迁了底层 UUID 数据库，平时无项目聊天的文件产物还是不好按日期找。

本工具把「**底层无损迁盘**」和「**人看的项目/日期目录结构**」一次打通：

```text
<你指定的盘符>\Antigravity项目\
├── 非项目聊天\                       ← 历史 & 未来无项目对话按日期自动归档
│   ├── 目录索引.md                   ← 一张表检索所有无项目历史对话
│   ├── 2026-12-26\<会话主题>\        ← 包含 会话信息.md / outputs / work / uploads
│   └── ...
├── <项目名称A>\                      ← 以后新建的正式项目自动建在这里
├── <项目名称B>\
├── _cache\                           ← 大体积依赖与缓存目录
└── _反重力底层数据\                  ← 承载原 C 盘的 brain / conversations / scratch
                                        (C 盘原处留 NTFS 目录联接，软件完全无感)
```

---

## 小白 3 步快速上手

1. 点击右上角 **Code -> Download ZIP** 下载并解压（或 `git clone`）。
2. 按你的语言双击启动（菜单里按 **`L`** 也可随时切中/英文）：
   - 中文用户双击：**`点我启动_反重力迁盘助手.bat`**（详细步骤也可看记事本版 [使用说明.txt](./使用说明.txt)）
   - English users double-click: **`Start_Antigravity_Drive_Mover.bat`** (see [USER_GUIDE_EN.txt](./USER_GUIDE_EN.txt))
3. 在菜单里按顺序操作即可：
   - 先按 **`1`** 体检：查看 C 盘占用情况，工具会自动推荐剩余空间最大的非系统 NTFS 盘。
   - 按 **`2`** 迁盘：自由选定目标盘（回车用推荐盘 / 敲盘符如 `D`、`E` / 输路径 / 按 `G` 弹窗选文件夹），退出反重力（也可输入 `K` 由工具代关残留进程）后自动完成复制、双重校验、备份与联接。
   - 重开 Antigravity 确认历史对话都在后，按 **`5`** 清理 C 盘旧备份即可释放 C 盘空间。
   - （可选）按 **`3`** 把历史无项目对话按日期归档；按 **`4`** 安装自动落盘全局规则；按 **`7`** 在桌面建总目录快捷方式。

---

## 全部功能一览

| 编号 | 功能 | 说明 |
| :---: | :--- | :--- |
| `[1]` | **一键体检（只读）** | 统计 `brain` / `conversations` / `scratch` 体积、检查迁移状态、列出各硬盘剩余空间并推荐目标盘 |
| `[2]` | **安全迁盘到指定盘** | 支持自由指定任意本地盘/目录；自动拦截运行中进程（支持按 `K` 协助关闭）；`robocopy` 完整复制 + 文件数与字节数双重校验；原目录先改名备份，再建 `mklink /J` |
| `[3]` | **无项目对话按日期归档** | 只读解析 `conversation_summaries.db`，把历史 `outside-of-project` 会话按 `YYYY-MM-DD/<主题>/` 导出可读归档与总索引（自动适配 Node 22.5+ 或 Python 3 双引擎） |
| `[4]` | **一键安装自动落盘规则** | 自动生成对应语言规则并写入 `~/.gemini/config/rules/project-storage-custom-drive.md`（覆盖前自动备份旧文件） |
| `[5]` | **安全清理 C 盘旧备份** | 严格校验联接生效且目标盘完好、且用户输入大写 `YES` 后才清理，安全释放 C 盘空间 |
| `[6]` | **一键无损回滚** | 反悔药：安全移除目录联接（强制 `cmd /c rmdir` 绝不删目标盘数据），秒恢复 C 盘原目录 |
| `[7]` | **桌面快捷方式 & 打开目录** | 在桌面生成总目录快捷方式并打开资源管理器 |
| `[8]` | **更改目标盘/总目录** | 随时重设本地记住的目标路径（存放在 `config.local.json`，已被 `.gitignore` 忽略） |
| `[L]` | **中/英文实时切换** | 菜单界面、规则模板与归档文档格式一键切换中文 / English |

---

## 安全机制与防坑设计

- **只动数据目录，不碰程序和配置**：仅迁移 `brain`、`conversations`、`scratch`，不动 `plugin_bin`、`daemon`、`mcp`、`config` 与 `AppData`。
- **精准进程拦截**：同时检测 `Antigravity.exe` 和 `language_server.exe`，杜绝 SQLite WAL 数据库损坏。
- **无需管理员权限**：采用 NTFS 目录联接（`mklink /J`），普通用户权限即可运行，不弹 UAC。
- **先核验、先备份、绝不直接删原件**：复制后严格比对总文件数和总字节数；原目录先改名为 `*.bak_before_drive_move`，确认无误再清理。
- **回滚安全隔离**：移除联接强制使用 `cmd /c rmdir`，杜绝误删目标盘真实文件。
- **防环与磁盘校验**：禁止把目标目录选在原数据目录内部；选到移动盘或非 NTFS 分区会提前告警。
- **纯本地零联网**：所有脚本均为明文，零网络请求、零遥测。

---

## 常见问题（FAQ）

**Q：AI 自己不也能帮我写脚本迁移吗？那这个项目还有什么意义？**  
A：**省额度 + 更稳妥！**
- **省 Token 额度**：让 AI 从头帮你查目录、写迁盘/校验/回滚/按日期归档脚本并反复调试，动辄烧掉大量模型额度；直接下载这个不到 50 KB 的现成工具，**零额度消耗，双击 3 分钟搞定**。
- **AI 没法“关掉自己”迁库**：迁移 `conversations` / `brain` 必须彻底退出 Antigravity 和后台 `language_server.exe`，AI 运行在客户端里关不掉自己，最终仍需要外部独立脚本来执行。
- **提前趟平实测暗坑**：AI 临时现写的脚本容易踩 PowerShell 5.1 中文编码乱码、漏查 `language_server.exe` 锁死 WAL 数据库、或回滚时误删目录联接真实目标文件等坑；本工具已把这些安全护栏全部内置并实测通过。

**Q：支持哪些 Windows 版本？需要装环境吗？**  
A：支持 Windows 10 / 11（自带 PowerShell 5.1 或 PowerShell 7+ 均可）。**迁盘、体检、装规则、清备份、回滚全部零依赖**；仅功能 `[3]`（按日期归档历史无项目对话）需要本机已装 Node.js 22.5+ 或 Python 3 任意其一。

**Q：迁完之后，Antigravity 升级版本会失效吗？**  
A：不会。升级程序替换的是 `AppData\Local\Programs\antigravity`，`~/.gemini/antigravity` 下的目录联接会一直保持有效。

**Q：为什么刚按 `[2]` 迁完，C 盘空间还没立刻变大？**  
A：因为原目录先改名留作了备份（`*.bak_before_drive_move`）。请你先重开 Antigravity 确认历史对话都正常，再回菜单按 **`[5]`** 清理旧备份即可释放空间。

---

## 目录结构

```text
antigravity-drive-mover/
├── 点我启动_反重力迁盘助手.bat                  # 中文版双击入口
├── Start_Antigravity_Drive_Mover.bat           # English double-click launcher
├── 使用说明.txt                                # 中文小白详尽记事本说明
├── USER_GUIDE_EN.txt                           # Detailed English Notepad user guide
├── README.md / README_EN.md                    # 中英文 GitHub 说明文档
├── scripts/
│   ├── common.ps1                              # 磁盘扫描、选盘、进程拦截、双语与日志
│   ├── menu.ps1                                # 主控交互菜单
│   ├── migrate.ps1                             # 安全迁移核心脚本
│   ├── rollback.ps1                            # 一键无损回滚脚本
│   ├── cleanup.ps1                             # 安全清理 C 盘备份脚本
│   ├── install_rule.ps1                        # 全局自动落盘规则安装脚本
│   ├── archive_wrapper.ps1                     # Node/Python 双引擎自动检测封装
│   ├── archive_non_project.mjs                 # Node.js 22.5+ 归档引擎
│   └── archive_non_project.py                  # Python 3 标准库归档引擎
├── templates/
│   ├── project-storage-rule.zh.template.md     # 中文全局规则模板
│   └── project-storage-rule.en.template.md     # English global rule template
└── LICENSE                                     # MIT License
```

## License

[MIT](./LICENSE)
