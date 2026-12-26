# Antigravity Drive Mover

[简体中文 README](./README.md) | **English** | [Notepad User Guide (EN)](./USER_GUIDE_EN.txt) | [记事本说明 (ZH)](./使用说明.txt)

> **👉 Direct Download (No Git needed): [Download Latest `antigravity-drive-mover.zip`](https://github.com/AXCDZZ/antigravity-drive-mover/releases/latest/download/antigravity-drive-mover.zip)**  
> (Extract and double-click `Start_Antigravity_Drive_Mover.bat` for English or `点我启动_反重力迁盘助手.bat` for Chinese; mirror: [main branch ZIP](https://github.com/AXCDZZ/antigravity-drive-mover/archive/refs/heads/main.zip))

A safe, beginner-friendly **bilingual (EN / ZH)** Windows toolkit to relocate **Google Antigravity** session data (`brain`, `conversations`, `scratch`) off the `C:` drive to any local drive you choose, archive non-project conversations by date, and install an automatic custom-drive storage rule.

**Dual EN/ZH Launchers · No Admin Rights Needed · Zero Dependencies for Core Migration · Verified Copy, Backup & One-Click Rollback.**

---

## Why Use This?

By default, Google Antigravity stores all conversation databases (`conversations`), session screenshots/logs/artifacts (`brain`), and scratch directories (`scratch`) inside `%USERPROFILE%\.gemini\antigravity\` on `C:` — even when your projects live on `D:` or `E:`.

This toolkit relocates those growing directories safely and organizes your custom drive cleanly:

```text
<YourDrive>\AntigravityProjects\
├── non-project-chats\           ← Past & future non-project chats organized by date
│   ├── INDEX.md                 ← Searchable index of all archived non-project chats
│   ├── 2026-12-26\<Topic>\      ← session-info.md / outputs / work / uploads
│   └── ...
├── <Project-A>\                 ← Future standalone projects default here
├── <Project-B>\
├── _cache\                      ← Heavy dependencies & caches stay off C:
└── _antigravity_data\           ← Actual storage for brain / conversations / scratch
                                   (NTFS Directory Junctions remain on C:, 100% transparent)
```

---

## Quick Start (3 Steps)

1. Download ZIP (or `git clone`) and extract anywhere.
2. Double-click the launcher for your preferred language (or press **`L`** inside the menu anytime):
   - English: **`Start_Antigravity_Drive_Mover.bat`** (full Notepad guide: [USER_GUIDE_EN.txt](./USER_GUIDE_EN.txt))
   - 中文：**`点我启动_反重力迁盘助手.bat`** (记事本说明: [使用说明.txt](./使用说明.txt))
3. Follow the menu:
   - Press **`[1]`** for a read-only **Health Check** (auto-recommends the largest non-system NTFS drive).
   - Press **`[2]`** to **Migrate** to any drive/folder (press Enter for recommended, type a drive letter like `D`/`E`, enter a path, or press `G` for the Windows Folder Picker). Quit Antigravity (or type `K` to let the tool close lingering processes safely).
   - Reopen Antigravity and verify your past chats load normally, then press **`[5]`** to delete the old `C:` backups and reclaim disk space.
   - *(Optional)* Press **`[3]`** to archive past non-project chats by date, **`[4]`** to install the auto-storage global rule, and **`[7]`** to create a Desktop shortcut.

---

## Menu Features

| Option | Feature | Description |
| :---: | :--- | :--- |
| `[1]` | **Health Check (Read-Only)** | Shows `brain`/`conversations`/`scratch` sizes, active links, local drive free space & running processes |
| `[2]` | **Migrate to Target Drive** | Relocates session data to any chosen drive with process guard, `robocopy` + exact file/byte verification, backup rename & `mklink /J` |
| `[3]` | **Archive Non-Project Chats** | Read-only export of `outside-of-project` history by `YYYY-MM-DD/<Topic>/` + `INDEX.md` (auto-uses Node.js 22.5+ or Python 3) |
| `[4]` | **Install Auto-Storage Rule** | Writes `~/.gemini/config/rules/project-storage-custom-drive.md` for your chosen drive (backs up existing rule first) |
| `[5]` | **Clean C: Migration Backups** | Deletes `*.bak_before_drive_move` only after verifying live junctions and uppercase `YES` confirmation |
| `[6]` | **One-Click Lossless Rollback** | Safely removes junctions via `cmd /c rmdir` (never deletes target data) and restores original `C:` folders |
| `[7]` | **Desktop Shortcut** | Creates a Desktop shortcut to your target root folder and opens Explorer |
| `[8]` | **Change Target Drive** | Updates saved target folder in `config.local.json` (git-ignored) |
| `[L]` | **Switch Language** | Toggle between English and Simplified Chinese instantly |

---

## Safety Guarantees

- **Data-only relocation**: Moves only `brain`, `conversations`, and `scratch`; leaves app binaries, plugins, MCP configs, and `AppData` untouched.
- **Process lock guard**: Detects both `Antigravity.exe` and `language_server.exe` to prevent SQLite WAL corruption.
- **No Administrator privileges required**: Uses NTFS Directory Junctions (`mklink /J`).
- **Verify & backup first**: Strictly checks file count and total bytes before switching; original `C:` folders are renamed as backups instead of deleted.
- **Safe rollback**: Uses `cmd /c rmdir` on junctions so target files are never deleted.
- **100% local & offline**: Plain-text open-source scripts with zero network calls or telemetry.

## FAQ

**Q: Can't the AI just write a migration script for me? Why use this toolkit?**  
A: **Save your quota & skip the pitfalls!**
- **Zero quota burned**: Asking an AI to inspect directories, write migration/verification/rollback/archiver scripts, and debug edge cases eats a huge chunk of tokens. Download this ~50 KB ready-to-run toolkit and finish in 3 minutes with **zero quota used**.
- **An AI inside Antigravity cannot quit itself**: Relocating `conversations` / `brain` safely requires fully exiting Antigravity and `language_server.exe` first, which always needs an external standalone script.
- **Battle-tested guardrails**: One-off AI-generated scripts frequently hit Windows PowerShell 5.1 encoding bugs, miss `language_server.exe` SQLite WAL locks, or accidentally delete target data when removing junctions. All of these are already handled and verified here.

## License

[MIT](./LICENSE)
