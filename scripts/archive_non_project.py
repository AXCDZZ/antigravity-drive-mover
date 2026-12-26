#!/usr/bin/env python3
"""
Archive Antigravity non-project (outside-of-project) conversations by local date.
Uses Python 3 standard library only (zero third-party dependencies). Read-only on original data.
Usage: python archive_non_project.py <OutputNonProjectDir> [zh|en]
"""
import os
import re
import shutil
import sqlite3
import sys
from datetime import datetime


def sanitize_name(name: str) -> str:
    cleaned = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", str(name or ""))
    cleaned = re.sub(r"\s+", " ", cleaned).strip().rstrip(". ")
    return cleaned[:60]


def format_local_dt(raw: str):
    txt = str(raw or "").strip()
    try:
        txt = txt.replace(" ", "T")
        txt = re.sub(r"\.(\d{6})\d+", r".\1", txt)
        if txt.endswith("Z"):
            txt = txt[:-1] + "+00:00"
        dt = datetime.fromisoformat(txt).astimezone()
    except Exception:
        dt = datetime.now().astimezone()
    return dt.strftime("%Y-%m-%d"), dt.strftime("%Y-%m-%d %H:%M:%S")


def copy_tree(src_dir: str, dst_dir: str, skip_meta: bool = False):
    count = 0
    total_bytes = 0
    if not os.path.isdir(src_dir):
        return count, total_bytes
    for root, _, files in os.walk(src_dir):
        rel = os.path.relpath(root, src_dir)
        cur_dst = dst_dir if rel == "." else os.path.join(dst_dir, rel)
        for fn in files:
            if skip_meta and re.search(r"\.metadata\.json$|\.resolved(\.\d+)?$", fn):
                continue
            os.makedirs(cur_dst, exist_ok=True)
            s = os.path.join(root, fn)
            d = os.path.join(cur_dst, fn)
            shutil.copy2(s, d)
            count += 1
            total_bytes += os.path.getsize(s)
    return count, total_bytes


def main():
    if len(sys.argv) < 2 or not sys.argv[1].strip():
        print("Usage: python archive_non_project.py <OutputNonProjectDir> [zh|en]", file=sys.stderr)
        sys.exit(1)

    target_out_root = sys.argv[1].strip()
    lang = sys.argv[2].strip().lower() if len(sys.argv) >= 3 else "zh"
    is_en = lang == "en"

    agy_base = os.path.join(os.path.expanduser("~"), ".gemini", "antigravity")
    db_path = os.path.join(agy_base, "conversation_summaries.db")
    brain_root = os.path.join(agy_base, "brain")

    if not os.path.isfile(db_path):
        msg = f"Conversation index database not found: {db_path}" if is_en else f"未找到会话索引数据库: {db_path}"
        print(msg, file=sys.stderr)
        sys.exit(1)

    os.makedirs(target_out_root, exist_ok=True)
    uri = f"file:{db_path}?mode=ro"
    conn = sqlite3.connect(uri, uri=True)
    cur = conn.cursor()
    rows = cur.execute(
        """
        SELECT conversation_id, title, preview, last_modified_time, step_count
        FROM conversation_summaries
        WHERE project_id = 'outside-of-project'
          AND (parent_conversation_id = '' OR parent_conversation_id IS NULL)
        ORDER BY last_modified_time ASC
        """
    ).fetchall()
    conn.close()

    used_dirs = set()
    entries = []
    total_files = 0
    total_bytes = 0

    for cid, title, preview, last_mod, step_count in rows:
        date_str, time_str = format_local_dt(last_mod)
        raw_title = (title or "").strip()
        fallback = f"untitled_{str(cid)[:8]}" if is_en else f"未命名会话_{str(cid)[:8]}"
        base_name = sanitize_name(raw_title) if raw_title else fallback
        dir_name = base_name
        key = f"{date_str}/{dir_name}".lower()
        if key in used_dirs:
            dir_name = f"{base_name}_{str(cid)[:6]}"
            key = f"{date_str}/{dir_name}".lower()
        used_dirs.add(key)

        target_dir = os.path.join(target_out_root, date_str, dir_name)
        os.makedirs(target_dir, exist_ok=True)

        b_dir = os.path.join(brain_root, str(cid))
        out_cnt, out_bytes = 0, 0
        work_cnt, work_bytes = 0, 0
        up_cnt, up_bytes = 0, 0

        if os.path.isdir(b_dir):
            for entry in os.scandir(b_dir):
                if entry.is_dir():
                    continue
                if re.search(r"\.metadata\.json$|\.resolved(\.\d+)?$", entry.name):
                    continue
                dst_out = os.path.join(target_dir, "outputs")
                os.makedirs(dst_out, exist_ok=True)
                shutil.copy2(entry.path, os.path.join(dst_out, entry.name))
                out_cnt += 1
                out_bytes += os.path.getsize(entry.path)

            work_cnt, work_bytes = copy_tree(
                os.path.join(b_dir, "scratch"),
                os.path.join(target_dir, "work"),
                skip_meta=True,
            )
            up_cnt, up_bytes = copy_tree(
                os.path.join(b_dir, ".user_uploaded"),
                os.path.join(target_dir, "uploads"),
                skip_meta=False,
            )

        copied = out_cnt + work_cnt + up_cnt
        nbytes = out_bytes + work_bytes + up_bytes
        total_files += copied
        total_bytes += nbytes

        info_file = "session-info.md" if is_en else "会话信息.md"
        if is_en:
            lines = [
                f"# {raw_title or 'Untitled Session'}",
                "",
                f"- **Last Active**: {time_str}",
                f"- **Conversation ID**: `{cid}`",
                "- **Type**: Non-project chat (`outside-of-project`)",
                f"- **Steps**: {step_count}",
                f"- **Archived Files**: `outputs/` {out_cnt}, `work/` {work_cnt}, `uploads/` {up_cnt}",
            ]
            if preview and str(preview).strip():
                lines.extend(["", "## Preview", "", str(preview).strip()])
        else:
            lines = [
                f"# {raw_title or '未命名会话'}",
                "",
                f"- **最后活跃时间**：{time_str}",
                f"- **会话 ID**：`{cid}`",
                "- **类型**：无项目对话（`outside-of-project`）",
                f"- **步骤数**：{step_count}",
                f"- **归档文件**：成品 `outputs/` {out_cnt} 个、工作文件 `work/` {work_cnt} 个、上传素材 `uploads/` {up_cnt} 个",
            ]
            if preview and str(preview).strip():
                lines.extend(["", "## 对话预览", "", str(preview).strip()])
        lines.append("")

        with open(os.path.join(target_dir, info_file), "w", encoding="utf-8") as f:
            f.write("\n".join(lines))

        entries.append(
            {
                "date": date_str,
                "title": raw_title or fallback,
                "rel": f"{date_str}/{dir_name}",
                "files": copied,
                "size_mb": f"{nbytes / 1024 / 1024:.2f}",
            }
        )

    index_file = "INDEX.md" if is_en else "目录索引.md"
    if is_en:
        idx_lines = [
            "# Antigravity Non-Project Chats Archive Index",
            "",
            f"Archived **{len(entries)}** non-project conversations ({total_files} files, {total_bytes / 1024 / 1024:.2f} MB total).",
            "",
            "> Note: This is a read-only human-readable archive. Original Antigravity conversations are untouched.",
            "",
            "| Date | Topic | Files | Size (MB) | Folder |",
            "| :--- | :--- | :---: | :---: | :--- |",
        ]
    else:
        idx_lines = [
            "# Antigravity 非项目聊天按日期归档索引",
            "",
            f"共整理 **{len(entries)}** 个历史无项目会话（共归档 {total_files} 个文件，约 {total_bytes / 1024 / 1024:.2f} MB）。",
            "",
            "> 说明：本目录为可读文件归档，不会修改或删除 Antigravity 原始聊天记录。",
            "",
            "| 日期 | 会话主题 | 归档文件数 | 体积 (MB) | 目录 |",
            "| :--- | :--- | :---: | :---: | :--- |",
        ]

    for e in reversed(entries):
        safe_title = e["title"].replace("|", "/")
        idx_lines.append(
            f"| {e['date']} | {safe_title} | {e['files']} | {e['size_mb']} | `{e['rel']}` |"
        )
    idx_lines.append("")

    with open(os.path.join(target_out_root, index_file), "w", encoding="utf-8") as f:
        f.write("\n".join(idx_lines))

    if is_en:
        print(f"[Done] Archived {len(entries)} non-project conversations, {total_files} files ({total_bytes / 1024 / 1024:.2f} MB)")
        print(f"[Path] {target_out_root}")
    else:
        print(f"[完成] 已按日期归档 {len(entries)} 个无项目会话，共复制 {total_files} 个文件 ({total_bytes / 1024 / 1024:.2f} MB)")
        print(f"[位置] {target_out_root}")


if __name__ == "__main__":
    main()
