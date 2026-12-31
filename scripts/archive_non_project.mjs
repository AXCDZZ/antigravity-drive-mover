// Compatibility entry point. Both legacy CLIs share the Windows offline reader.
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const [out, lang = 'zh'] = process.argv.slice(2);
if (process.platform !== 'win32' || !out?.trim() || !['zh', 'en'].includes(lang) || process.argv.length > 4) {
  console.error('Windows usage: node archive_non_project.mjs <output-directory> [zh|en]');
  process.exit(2);
}
const host = join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
const script = fileURLToPath(new URL('./archive_wrapper.ps1', import.meta.url));
const result = spawnSync(host, [
  '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
  '-File', script, '-OutputDir', out, '-Lang', lang,
], { stdio: 'inherit', shell: false });
if (result.error) console.error(result.error.message);
process.exitCode = result.status ?? 1;
