# Antigravity Drive Mover

[简体中文](README.md) · [Windows user guide](USER_GUIDE_EN.txt) · [Safety and recovery](docs/SAFETY.md#recovery-and-verification)

Move three **Antigravity App** data folders to a second local NTFS volume on Windows. Directory junctions keep their original paths working. Inspect disk usage, resume an interrupted operation, bring current files back, or export non-project session summaries and artifacts. The tool runs as your current user and never kills processes.

> **Already using v1.0.0 or a manual junction?** Keep the original snapshots, links and destination intact. Avoid cleanup and rollback in the old package. The old rollback can make recent work disappear from the active view. Start with `[1]` to inspect recorded paths. This version leaves unregistered links and snapshots alone. See [legacy guidance](docs/SAFETY.md#recovery-and-verification).

**[Download the current main branch ZIP](https://github.com/AXCDZZ/antigravity-drive-mover/archive/refs/heads/main.zip)**. This is the 1.1 development tree. The [v1.0.0 release](https://github.com/AXCDZZ/antigravity-drive-mover/releases/tag/v1.0.0) predates these safeguards. Extract everything into a new folder. Review the scripts, follow your organization's execution policies and double-click `Start_Antigravity_Drive_Mover.bat` or `点我启动_反重力迁盘助手.bat`.

## First move

1. **Back up independently.** Save your work, exit the App, tray process, related IDE and CLI. Back up the App profile and any already relocated content. Confirm the backup is readable. Keep the app closed, both drives online and the computer powered throughout the move.
2. **Inspect with `[1]`, plan with `[2]`.** Select a folder on a different fixed NTFS volume such as `E:\AntigravityProjects`. Enter a drive letter, absolute path or `?` to browse. Review the locations, free space and snapshots before typing `MOVE`. If a check fails, avoid creating empty replacements.
3. **Verify in the App.** Open recent and older sessions, attachments and drafts. Create a test session and check it again after restarting. **The original files still occupy space on the source drive.**
4. **To reclaim space**, close the App and confirm a separate backup exists. Select `[5]` and type `SAVE` to copy the original snapshots to the destination. Review any changes before acknowledging with `CHANGED` if prompted, followed by `YES`. Press Enter to stop before confirmation. Use `[9]` for a pending operation.

Moving needs space for the live tree. Offloading usually needs room for another full copy. Allow extra space for the largest conversation database and WAL, cluster rounding and a reserve. **Two copies on one drive cannot protect against drive failure.**

## Menu

| Key | Operation |
| --- | --- |
| `[1]` Inspect | Read-only paths, logical sizes, file counts, drives and known processes. Inaccessible or broken locations show as unknown. |
| `[2]` Move | Stage and verify all folders before switching paths one at a time. Never merge into old data. The plan flags missing folders. |
| `[3]` Export | Query an offline copy of a compatible local index. Each run creates a fresh `non-project-chats\export-…\INDEX.md`. Includes plaintext titles, IDs, top-level outputs and work files. Previews and uploads are opt-in. Treat exports as private. |
| `[4]` Storage rule | Review the text and type `INSTALL` to install. Use `UNDO` for an unchanged managed rule. This global preference can affect App, IDE and CLI. It grants no access and cannot guarantee placement. |
| `[5]` Offload | Copy, verify and separately confirm removal of registered source snapshots only. |
| `[6]` Return | Type `RETURN` to bring **current** data back, reflecting additions, edits and deletions since the move. Destination copies and any previous snapshots stay intact. Available even after offloading. |
| `[7]` Shortcut | Type `LINK` to create a desktop shortcut to an existing workspace. Existing shortcuts stay intact. |
| `[8]` Default | Type `SET` to change the suggested workspace. Existing data and installed rules stay where they are. |
| `[9]` Recover | Keep the app closed and reconnect the original volume. Type `RESUME` to recheck and continue or `CANCEL` to attempt to undo a pending switch. Once snapshot removal starts, only resumption is available. |
| `L` / `0` | Change language / exit. Both languages share the same storage layout. |

## Scope and limits

- Windows 10/11 with Windows PowerShell 5.1 or PowerShell 7, local script and `Add-Type` support and Windows `winsqlite3.dll`. End users need neither Python nor Node. Launchers set the execution policy only for the new PowerShell process.
- Only `brain`, `conversations` and `scratch` under `%USERPROFILE%\.gemini\antigravity\` are moved. The root session index stays put. Installation files, account settings, project folders, cloud history and separate IDE/CLI profiles are excluded. See Google's [directory documentation](https://antigravity.google/docs/hooks/) and [changelog](https://antigravity.google/docs/changelog/).
- Live data resides at `<workspace>\_antigravity_data\<transaction-id>\live`. Do not disconnect the drive, reassign the letter, rename the folder or delete it while in use.
- Verification includes relative paths, empty directories, lengths and SHA-256 over file contents and named NTFS file streams. Recognized SQLite conversation databases undergo offline `quick_check`. Verify actual sessions in the App. Private schemas can change.
- Network, same-volume and removable destinations, redirected ancestors, nested links, multiply linked files, EFS, offline placeholders, deny rules and directory streams are unsupported. Avoid synced storage. New private directories grant access to the current user, administrators and SYSTEM. Custom ACLs are not cloned.
- Keep `%USERPROFILE%\.antigravity-drive-mover\` intact. It holds the recovery journal. For interruptions and drive issues, read the [recovery guide](docs/SAFETY.md#recovery-and-verification).

Key scenarios were checked as a standard user on Windows 10 across two NTFS volumes with synthetic profiles and SQLite fixtures. Windows 11, real client builds and custom data roots need separate verification. Independent project, unaffiliated with Google. No background service, telemetry or automatic upload.

[Testing and packaging](docs/SAFETY.md#developer-checks) · [MIT license](LICENSE)
