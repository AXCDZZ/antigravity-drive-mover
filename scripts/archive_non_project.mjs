#!/usr/bin/env node
/**
 * Archive Antigravity non-project (outside-of-project) conversations by local date.
 * Requires Node.js >= 22.5 (built-in node:sqlite). Read-only on original data.
 * Usage: node archive_non_project.mjs <OutputDir> [zh|en]
 */
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { DatabaseSync } from 'node:sqlite';

const targetOutRoot = process.argv[2];
const lang = (process.argv[3] || 'zh').toLowerCase() === 'en' ? 'en' : 'zh';
const isEn = lang === 'en';

if (!targetOutRoot) {
  console.error('Usage: node archive_non_project.mjs <OutputNonProjectDir> [zh|en]');
  process.exit(1);
}

const agyBase = path.join(os.homedir(), '.gemini', 'antigravity');
const dbPath = path.join(agyBase, 'conversation_summaries.db');
const brainRoot = path.join(agyBase, 'brain');

if (!fs.existsSync(dbPath)) {
  console.error(isEn ? `Conversation index database not found: ${dbPath}` : `未找到会话索引数据库: ${dbPath}`);
  process.exit(1);
}

fs.mkdirSync(targetOutRoot, { recursive: true });
const db = new DatabaseSync(dbPath, { readOnly: true });

const rows = db.prepare(`
  SELECT conversation_id, title, preview, last_modified_time, step_count
  FROM conversation_summaries
  WHERE project_id = 'outside-of-project'
    AND (parent_conversation_id = '' OR parent_conversation_id IS NULL)
  ORDER BY last_modified_time ASC
`).all();

function sanitizeName(name) {
  return String(name || '')
    .replace(/[<>:"/\\|?*\x00-\x1f]/g, '_')
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/[. ]+$/, '')
    .slice(0, 60);
}

function formatLocalDateTime(raw) {
  const iso = String(raw || '').replace(' ', 'T').replace(/\.\d+(?=[+-Z])/, '');
  const d = new Date(iso);
  const dt = Number.isNaN(d.getTime()) ? new Date() : d;
  const pad = (n) => String(n).padStart(2, '0');
  const dateStr = `${dt.getFullYear()}-${pad(dt.getMonth() + 1)}-${pad(dt.getDate())}`;
  const timeStr = `${dateStr} ${pad(dt.getHours())}:${pad(dt.getMinutes())}:${pad(dt.getSeconds())}`;
  return { dateStr, timeStr };
}

function copyTree(srcDir, dstDir, filterFn) {
  let count = 0;
  let bytes = 0;
  if (!fs.existsSync(srcDir)) return { count, bytes };
  const walk = (curSrc, curDst) => {
    for (const e of fs.readdirSync(curSrc, { withFileTypes: true })) {
      const s = path.join(curSrc, e.name);
      const d = path.join(curDst, e.name);
      if (e.isDirectory()) {
        if (filterFn && !filterFn(e.name, true)) continue;
        walk(s, d);
      } else {
        if (filterFn && !filterFn(e.name, false)) continue;
        fs.mkdirSync(curDst, { recursive: true });
        fs.copyFileSync(s, d);
        count++;
        bytes += fs.statSync(s).size;
      }
    }
  };
  walk(srcDir, dstDir);
  return { count, bytes };
}

const usedDirs = new Set();
const entries = [];
let totalFiles = 0;
let totalBytes = 0;

for (const r of rows) {
  const { dateStr, timeStr } = formatLocalDateTime(r.last_modified_time);
  const rawTitle = String(r.title || '').trim();
  const fallbackTitle = isEn
    ? `untitled_${String(r.conversation_id).slice(0, 8)}`
    : `未命名会话_${String(r.conversation_id).slice(0, 8)}`;
  const baseName = rawTitle ? sanitizeName(rawTitle) : fallbackTitle;
  let dirName = baseName;
  let key = `${dateStr}/${dirName}`.toLowerCase();
  if (usedDirs.has(key)) {
    dirName = `${baseName}_${String(r.conversation_id).slice(0, 6)}`;
    key = `${dateStr}/${dirName}`.toLowerCase();
  }
  usedDirs.add(key);

  const targetDir = path.join(targetOutRoot, dateStr, dirName);
  fs.mkdirSync(targetDir, { recursive: true });

  const bDir = path.join(brainRoot, String(r.conversation_id));
  const outStats = { count: 0, bytes: 0 };
  let workStats = { count: 0, bytes: 0 };
  let upStats = { count: 0, bytes: 0 };

  if (fs.existsSync(bDir)) {
    for (const e of fs.readdirSync(bDir, { withFileTypes: true })) {
      if (e.isDirectory()) continue;
      if (/\.metadata\.json$|\.resolved(\.\d+)?$/.test(e.name)) continue;
      const dstDir = path.join(targetDir, 'outputs');
      fs.mkdirSync(dstDir, { recursive: true });
      const s = path.join(bDir, e.name);
      fs.copyFileSync(s, path.join(dstDir, e.name));
      outStats.count++;
      outStats.bytes += fs.statSync(s).size;
    }
    workStats = copyTree(
      path.join(bDir, 'scratch'),
      path.join(targetDir, 'work'),
      (name) => !/\.metadata\.json$|\.resolved(\.\d+)?$/.test(name)
    );
    upStats = copyTree(path.join(bDir, '.user_uploaded'), path.join(targetDir, 'uploads'));
  }

  const copied = outStats.count + workStats.count + upStats.count;
  const bytes = outStats.bytes + workStats.bytes + upStats.bytes;
  totalFiles += copied;
  totalBytes += bytes;

  const infoFile = isEn ? 'session-info.md' : '会话信息.md';
  const infoLines = isEn
    ? [
        `# ${rawTitle || 'Untitled Session'}`,
        '',
        `- **Last Active**: ${timeStr}`,
        `- **Conversation ID**: \`${r.conversation_id}\``,
        `- **Type**: Non-project chat (\`outside-of-project\`)`,
        `- **Steps**: ${r.step_count}`,
        `- **Archived Files**: \`outputs/\` ${outStats.count}, \`work/\` ${workStats.count}, \`uploads/\` ${upStats.count}`,
        ...(r.preview ? ['', '## Preview', '', String(r.preview).trim()] : []),
        ''
      ]
    : [
        `# ${rawTitle || '未命名会话'}`,
        '',
        `- **最后活跃时间**：${timeStr}`,
        `- **会话 ID**：\`${r.conversation_id}\``,
        `- **类型**：无项目对话（\`outside-of-project\`）`,
        `- **步骤数**：${r.step_count}`,
        `- **归档文件**：成品 \`outputs/\` ${outStats.count} 个、工作文件 \`work/\` ${workStats.count} 个、上传素材 \`uploads/\` ${upStats.count} 个`,
        ...(r.preview ? ['', '## 对话预览', '', String(r.preview).trim()] : []),
        ''
      ];
  fs.writeFileSync(path.join(targetDir, infoFile), infoLines.join('\n'), 'utf8');

  entries.push({
    date: dateStr,
    title: rawTitle || fallbackTitle,
    relPath: `${dateStr}/${dirName}`,
    files: copied,
    sizeMB: (bytes / 1024 / 1024).toFixed(2)
  });
}

db.close();

const indexFile = isEn ? 'INDEX.md' : '目录索引.md';
const indexLines = isEn
  ? [
      '# Antigravity Non-Project Chats Archive Index',
      '',
      `Archived **${entries.length}** non-project conversations (${totalFiles} files, ${(totalBytes / 1024 / 1024).toFixed(2)} MB total).`,
      '',
      '> Note: This is a read-only human-readable archive. Original Antigravity conversations are untouched.',
      '',
      '| Date | Topic | Files | Size (MB) | Folder |',
      '| :--- | :--- | :---: | :---: | :--- |',
      ...entries.slice().reverse().map((e) => `| ${e.date} | ${e.title.replace(/\|/g, '/')} | ${e.files} | ${e.sizeMB} | \`${e.relPath}\` |`),
      ''
    ]
  : [
      '# Antigravity 非项目聊天按日期归档索引',
      '',
      `共整理 **${entries.length}** 个历史无项目会话（共归档 ${totalFiles} 个文件，约 ${(totalBytes / 1024 / 1024).toFixed(2)} MB）。`,
      '',
      '> 说明：本目录为可读文件归档，不会修改或删除 Antigravity 原始聊天记录。',
      '',
      '| 日期 | 会话主题 | 归档文件数 | 体积 (MB) | 目录 |',
      '| :--- | :--- | :---: | :---: | :--- |',
      ...entries.slice().reverse().map((e) => `| ${e.date} | ${e.title.replace(/\|/g, '/')} | ${e.files} | ${e.sizeMB} | \`${e.relPath}\` |`),
      ''
    ];
fs.writeFileSync(path.join(targetOutRoot, indexFile), indexLines.join('\n'), 'utf8');

if (isEn) {
  console.log(`[Done] Archived ${entries.length} non-project conversations, ${totalFiles} files (${(totalBytes / 1024 / 1024).toFixed(2)} MB)`);
  console.log(`[Path] ${targetOutRoot}`);
} else {
  console.log(`[完成] 已按日期归档 ${entries.length} 个无项目会话，共复制 ${totalFiles} 个文件 (${(totalBytes / 1024 / 1024).toFixed(2)} MB)`);
  console.log(`[位置] ${targetOutRoot}`);
}
