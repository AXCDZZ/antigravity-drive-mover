"""Isolated Windows integration tests. Python 3.12+, standard library only.

The checked-out scripts are copied to a disposable kit. Every child gets a fresh
fake profile. Use a second local NTFS volume for end-to-end tests. With the
explicit --mock-volume flag only, a single drive is allowed for hosted runners.
"""
import argparse
import contextlib
import hashlib
import os
from pathlib import Path
import secrets
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
import time
import traceback

ROOT = Path(__file__).resolve().parents[1]
DRIVER = ROOT / "tests" / "driver.ps1"
PS5 = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
CASES = {}
CID = "a3e60000-cafe-40fd-91bc-cafe12345678"
OTHER = "a3e60000-cafe-40fd-91bc-cafe12345679"
REPARSE = stat.FILE_ATTRIBUTE_REPARSE_POINT


def test(fn):
    CASES[fn.__name__] = fn
    return fn


def plain(path):
    if not path.is_absolute() or len(path.drive) != 2:
        raise ValueError("Local absolute sandbox parent required")
    for p in (path, *path.parents):
        if (p.name.lower() in {".gemini", ".antigravity-drive-mover", ".."}
                or p.lstat().st_file_attributes & REPARSE or not p.is_dir()):
            raise ValueError(f"Unsafe sandbox path: {p}")


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
    return path


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def sample_db(path, value="latest"):
    path.parent.mkdir(parents=True, exist_ok=True)
    with contextlib.closing(sqlite3.connect(path)) as db:
        db.execute("CREATE TABLE records (value TEXT)")
        db.execute("INSERT INTO records VALUES (?)", (value,))
        db.commit()
    return path


def summary_db(path, rows=None, wal=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    if rows is None:
        rows = [(CID, "outside-of-project", "", "topic", "private hint", "2026-10-01T12:00:00Z", 7)]
    origin = path.with_suffix(".builder") if wal else path
    with contextlib.closing(sqlite3.connect(origin)) as db:
        if wal:
            db.execute("PRAGMA journal_mode=WAL")
            db.execute("PRAGMA wal_autocheckpoint=0")
        db.execute("""CREATE TABLE conversation_summaries (
            conversation_id TEXT, project_id TEXT, parent_conversation_id TEXT,
            title TEXT, preview TEXT, last_modified_time TEXT, step_count INTEGER)""")
        db.executemany("INSERT INTO conversation_summaries VALUES (?,?,?,?,?,?,?)", rows)
        db.commit()
        if wal:
            for suffix in ("", "-wal"):
                shutil.copyfile(str(origin) + suffix, str(path) + suffix)
    if wal:
        origin.unlink()


@contextlib.contextmanager
def disposable(parent, name, token):
    plain(parent)
    base = parent / ("adm-" + name + "-" + token)
    base.mkdir()
    plain(base)
    identity = base.stat().st_ino
    marker = write(base / ".fixture", token)
    try:
        yield base
    finally:
        plain(base)
        if (base.parent != parent or base.name != "adm-" + name + "-" + token
                or base.stat().st_ino != identity or marker.lstat().st_file_attributes & REPARSE
                or marker.read_text() != token):
            raise RuntimeError("Fixture identity changed. Cleanup refused.")
        # Python >= 3.12 on Windows removes a junction itself, never its target.
        shutil.rmtree(base)


class Lab:
    def __init__(self, src, dst, token, args):
        self.src = src
        self.dst = dst
        self.kit = dst / "kit"
        self.user = src / "profile #1"
        self.data = self.user / ".gemini/antigravity"
        self.state = self.user / ".antigravity-drive-mover"
        self.out = dst / "目标 #2"
        self.data.mkdir(parents=True)
        self.host = str(PS5 if args.engine == "winps" else shutil.which("pwsh") or "")
        if not self.host:
            raise RuntimeError("PowerShell 7 missing")
        self.env = os.environ.copy()
        for key in ("OneDrive", "OneDriveCommercial", "OneDriveConsumer", "PYTHONHOME", "PYTHONPATH"):
            self.env.pop(key, None)
        self.env.update({
            "ADM_SRC": str(src), "ADM_DST": str(dst), "ADM_TOKEN": token,
            "USERPROFILE": str(self.user), "HOME": str(self.user),
            "HOMEDRIVE": self.user.drive, "HOMEPATH": str(self.user)[2:],
            "LOCALAPPDATA": str(src / "local"), "APPDATA": str(src / "roaming"),
            "TEMP": str(src / "temp"), "TMP": str(src / "temp"),
            "POWERSHELL_TELEMETRY_OPTOUT": "1", "POWERSHELL_UPDATECHECK": "Off",
            "PSModuleAnalysisCachePath": str(src / "cache.dat"),
        })
        for k in ("LOCALAPPDATA", "APPDATA", "TEMP"):
            Path(self.env[k]).mkdir(exist_ok=True)
        for sub in ("scripts", "templates"):
            plain(ROOT / sub)
            for source in (ROOT / sub).iterdir():
                if not source.is_file() or source.suffix not in {".ps1", ".cs", ".md", ".py", ".mjs"}:
                    continue
                if source.lstat().st_file_attributes & REPARSE:
                    raise RuntimeError("Unexpected link in kit")
                write(self.kit / sub / source.name, source.read_bytes())
        for source in ROOT.glob("*.bat"):
            write(self.kit / source.name, source.read_bytes())
        if args.mock_volume and src.drive.lower() == dst.drive.lower():
            # Never modify the checkout. Only the volume identity is faked.
            path = self.kit / "scripts/common.ps1"
            before = b"Volume=Get-PlainId $drive.Name;"
            after = (b"Volume=$(if (Test-Within $full $env:ADM_DST) {'fixture-target'} "
                     b"else {Get-PlainId $drive.Name});")
            content = path.read_bytes()
            assert content.count(before) == 1
            path.write_bytes(content.replace(before, after))
        self.verbose = args.verbose

    def seed(self):
        write(self.data / "brain/笔记.txt", "NEW")
        (self.data / "brain/empty").mkdir()
        sample_db(self.data / "conversations/live.db")
        write(self.data / "scratch/work.bin", b"\x00\xff")
        self.frozen = digest(self.data / "conversations/live.db")

    def launch(self, cmd, *, env=None, expect=0, data=""):
        result = subprocess.run(cmd, input=data.encode("utf-8"), stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, cwd=self.kit, timeout=150,
                                env=self.env if env is None else env)
        out = result.stdout.decode("utf-8", errors="replace")
        if self.verbose:
            print(out)
        if result.returncode != expect:
            raise AssertionError(f"Unexpected exit code {result.returncode}, wanted {expect}\n{out}")
        return out

    def run(self, scenario, *, target=None, expect=0, answers="", lang="en"):
        dest = target or self.out
        cmd = [self.host, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(DRIVER),
               "-Scenario", scenario, "-Language", lang]
        return self.launch(cmd, env={**self.env, "ADM_ANSWERS": answers, "ADM_OUTPUT": str(dest)}, expect=expect)

    def phase(self, name):
        import json
        frame = json.loads((self.state / "transaction.json").read_text("utf-8"))
        assert hashlib.sha256(frame["body"].encode()).hexdigest() == frame["sha256"]
        tx = json.loads(frame["body"])
        assert tx["Phase"] == name, tx["Phase"]
        assert tx["Source"] == str(self.data) and tx["User"]
        return tx

    def pool(self, tx):
        return self.out / "_antigravity_data" / tx["Id"]

    def check_live(self, tx):
        for name in ("brain", "conversations", "scratch"):
            link = self.data / name
            assert link.is_junction() and link.resolve() == self.pool(tx) / "live" / name
        assert digest(self.data / "conversations/live.db") == self.frozen

    def check_original(self):
        for name in ("brain", "conversations", "scratch"):
            assert (self.data / name).is_dir() and not (self.data / name).is_junction()
        assert (self.data / "brain/笔记.txt").read_bytes() == b"NEW"
        assert digest(self.data / "conversations/live.db") == self.frozen


@test
def round_trip(lab):
    lab.seed()
    lab.run("plan")
    assert not lab.state.exists() and not lab.out.exists()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    lab.check_live(tx)
    assert (lab.data / "brain/empty").is_dir()
    write(lab.data / "brain/笔记.txt", "AFTER")
    write(lab.data / "conversations/new.pb", "new session")
    lab.run("save", answers="SAVE|CHANGED|YES")
    tx = lab.phase("Archived")
    vault = lab.pool(tx) / ("originals-" + tx["VaultRun"])
    assert (vault / "brain/笔记.txt").read_bytes() == b"NEW"
    assert digest(vault / "conversations/live.db") == lab.frozen
    assert not list(lab.data.glob("*.bak_adm_*"))
    lab.run("return", answers="RETURN")
    lab.phase("Returned")
    for name in ("brain", "conversations", "scratch"):
        assert not (lab.data / name).is_junction() and (lab.data / name).is_dir()
    assert (lab.data / "brain/笔记.txt").read_bytes() == b"AFTER"
    assert (lab.data / "conversations/new.pb").read_text() == "new session"
    assert (lab.pool(tx) / "live/conversations/new.pb").read_text() == "new session"
    assert digest(lab.data / "conversations/live.db") == lab.frozen
    assert not list(lab.data.glob("*.adm_link_*"))


def change_kit(lab, snippet, replacement, script="transaction.ps1"):
    """Inject a one-shot test interruption into the disposable kit, never the checkout."""
    path = lab.kit / "scripts" / script
    code = path.read_text(encoding="utf-8-sig")
    assert code.count(snippet) == 1, snippet
    path.write_text(code.replace(snippet, replacement), encoding="utf-8-sig")
    return lambda: path.write_bytes((ROOT / "scripts" / script).read_bytes())


def junction(link, destination):
    import _winapi
    assert not os.path.lexists(link)
    for folder in (link.parent, destination):
        base = next(p for p in (folder, *folder.parents) if p.name.startswith(("adm-src-", "adm-dst-")))
        plain(base)
        assert (base / ".fixture").read_text() == base.name[8:]
        plain_inner = folder
        while plain_inner != base:
            assert not plain_inner.lstat().st_file_attributes & REPARSE
            plain_inner = plain_inner.parent
    _winapi.CreateJunction(str(destination), str(link))
    assert link.is_junction()


def interrupted_copy(lab):
    lab.seed()
    snippet = 'Write-EventNote "$($Tx.Id) $Mode $($d.Name) verified"'
    restore = change_kit(lab, snippet, snippet + "\n        [Environment]::Exit(71)")
    lab.run("move", answers="MOVE", expect=71)
    restore()
    lab.check_original()
    tx = lab.phase("Copying")
    done = lab.pool(tx) / "live/brain/笔记.txt"
    assert done.read_bytes() == b"NEW"
    return done


@test
def resume_copy(lab):
    done = interrupted_copy(lab)
    ino = done.stat().st_ino
    log = lab.run("resume", answers="RESUME")
    assert "verified and reused 1" in log
    assert done.stat().st_ino == ino
    lab.check_live(lab.phase("Active"))


@test
def stale_stage(lab):
    done = interrupted_copy(lab)
    old = done.stat()
    write(done, "OLD")
    os.utime(done, ns=(old.st_atime_ns, old.st_mtime_ns))
    reason = lab.run("resume", answers="RESUME", expect=1)
    assert "Unexpected file in private staging" in reason
    lab.check_original()
    lab.run("resume", answers="CANCEL")
    lab.phase("Cancelled")
    assert done.read_text() == "OLD"
    lab.run("move", answers="MOVE")
    lab.check_live(lab.phase("Active"))
    assert done.read_text() == "OLD"


@test
def changed_source(lab):
    done = interrupted_copy(lab)
    write(lab.data / "brain/笔记.txt", "TWO")
    assert "Manifest mismatch" in lab.run("resume", answers="RESUME", expect=1)
    lab.run("resume", answers="CANCEL")
    assert not (lab.data / "brain").is_junction() and done.read_text() == "NEW"
    assert (lab.data / "brain/笔记.txt").read_text() == "TWO"


@test
def interrupted_switch(lab):
    lab.seed()
    cut = "try { [DriveMover.Disk]::Move($p.Link,$p.Source) }\n                catch {\n                    if ($d.OldId"
    restore = change_kit(lab, cut, "if ($d.Name -eq 'conversations') {[Environment]::Exit(72)}\n                " + cut)
    lab.run("move", answers="MOVE", expect=72)
    restore()
    tx = lab.phase("Switching")
    assert (lab.data / "brain").is_junction() and not os.path.lexists(lab.data / "conversations")
    assert digest(lab.data / ("conversations.bak_adm_" + tx["Id"]) / "live.db") == lab.frozen
    lab.run("resume", answers="RESUME")
    lab.check_live(lab.phase("Active"))


@test
def compensate(lab):
    lab.seed()
    cut = "try { [DriveMover.Disk]::Move($p.Link,$p.Source) }\n                catch {\n                    if ($d.OldId"
    restore = change_kit(lab, cut, cut.replace("try { ", "try { if ($d.Name -eq 'conversations') {throw 'fixture: switch'}; "))
    assert "fixture: switch" in lab.run("move", answers="MOVE", expect=1)
    restore()
    lab.check_original()
    lab.phase("Switching")
    write(lab.data / "scratch/new.txt", "after error")
    lab.run("resume", answers="CANCEL")
    lab.phase("Cancelled")
    assert not list(lab.data.glob("*.adm_link_*")) and not list(lab.data.glob("*.bak_adm_*"))
    assert (lab.data / "scratch/new.txt").read_text() == "after error"


@test
def interrupted_return(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    write(lab.data / "brain/new", "after switch")
    cut = "try { [DriveMover.Disk]::Move($p.Return,$p.Source) }"
    restore = change_kit(lab, cut, "if ($d.Name -eq 'conversations') {[Environment]::Exit(73)}\n                " + cut)
    lab.run("return", answers="RETURN", expect=73)
    restore()
    lab.phase("Returning")
    lab.run("resume", answers="RESUME")
    lab.phase("Returned")
    lab.check_original()
    assert (lab.data / "brain/new").read_text() == "after switch"
    assert (lab.pool(tx) / "live/brain/new").read_text() == "after switch"
    assert (lab.data / ("brain.bak_adm_" + tx["Id"]) / "笔记.txt").read_text() == "NEW"
    lab.run("move", answers="MOVE")
    nxt = lab.phase("Active")
    assert nxt["Id"] != tx["Id"] and (lab.pool(nxt) / "live/brain/new").read_text() == "after switch"


@test
def interrupted_retirement(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    cut = "[DriveMover.Disk]::Retire($p.Backup,$d.OldId,$archive)"
    restore = change_kit(lab, cut, cut + "\n        [Environment]::Exit(74)")
    lab.run("save", answers="SAVE|YES", expect=74)
    restore()
    tx = lab.phase("Retiring")
    assert not (lab.data / ("brain.bak_adm_" + tx["Id"])).exists()
    assert (lab.data / ("conversations.bak_adm_" + tx["Id"])).exists()
    assert "Cleanup started" in lab.run("resume", answers="CANCEL", expect=1)
    lab.run("resume", answers="RESUME|YES")
    lab.check_live(lab.phase("Archived"))
    assert not list(lab.data.glob("*.bak_adm_*"))
    assert digest(lab.pool(tx) / ("originals-" + tx["VaultRun"]) / "conversations/live.db") == lab.frozen


@test
def gates(lab):
    lab.seed()
    lab.run("guard")
    for cmd, message in (("running", "quit Antigravity"), ("server", "quit Antigravity"),
                         ("cim-fail", "Process inspection failed"), ("low", "Not enough free space"),
                         ):
        log = lab.run(cmd, expect=1)
        assert message in log, (cmd, log)
    assert not lab.state.exists() and not lab.out.exists()


@test
def access(lab):
    lab.seed()
    for cmd, message in (("deny", "Deny ACL"), ("lock", "[32]")):
        log = lab.run(cmd, expect=1)
        assert message in log, (cmd, log)
    assert not lab.out.exists() and not (lab.state / "transaction.json").exists()
    lab.check_original()


@test
def redirected(lab):
    lab.seed()
    hidden = lab.dst / "hidden"
    hidden.mkdir()
    junction(lab.out, hidden)
    assert "reparse" in lab.run("plan", target=lab.out / "nested", expect=1)
    assert not list(hidden.iterdir())
    junction(lab.data / "brain/linked", hidden)
    assert "reparse" in lab.run("plan", target=lab.dst / "good", expect=1)
    lab.check_original()


@test
def literal(lab):
    lab.out = lab.dst / "x & 100%USERPROFILE% ! # [1]"
    lab.seed()
    f = lab.data / "brain/笔记.txt"
    write(Path(str(f) + ":memo"), "named")
    write(lab.data / "brain/zero", b"")
    deep = Path("brain") / ("x" * 70) / ("y" * 70) / ("z" * 70) / "长.txt"
    write(lab.data / deep, "long name")
    lab.run("move", answers="MOVE", lang="zh")
    tx = lab.phase("Active")
    lab.check_live(tx)
    live = lab.pool(tx) / "live"
    assert (live / deep).read_text() == "long name"
    assert Path(str(live / "brain/笔记.txt") + ":memo").read_text() == "named"
    assert (live / "brain/zero").stat().st_size == 0
    lab.run("save", answers="SAVE|YES")
    tx = lab.phase("Archived")
    snap = lab.pool(tx) / ("originals-" + tx["VaultRun"])
    assert Path(str(snap / "brain/笔记.txt") + ":memo").read_text() == "named"


@test
def reject_legacy(lab):
    lab.seed()
    write(lab.out / "_反重力底层数据/brain/笔记.txt", "OLD")
    assert "Unregistered data" in lab.run("move", expect=1)
    assert (lab.out / "_反重力底层数据/brain/笔记.txt").read_text() == "OLD"
    backup = write(lab.data / "brain.bak_before_drive_move/only", "keep")
    assert "Backup or partial" in lab.run("plan", target=lab.dst / "fresh", expect=1)
    assert "Unknown or legacy" in lab.run("save", expect=1)
    assert "No registered live move" in lab.run("return", expect=1)
    assert backup.read_text() == "keep"
    lab.check_original()


@test
def blocked_content(lab):
    lab.seed()
    extra = lab.data / "scratch/twin"
    os.link(lab.data / "brain/笔记.txt", extra)
    assert "Hard link" in lab.run("plan", expect=1)
    extra.unlink()
    hot = write(lab.data / "conversations/live.db-journal", "busy")
    log = lab.run("move", answers="MOVE", expect=1)
    assert "rollback journal" in log and hot.read_text() == "busy", log
    lab.check_original()
    lab.run("resume", answers="CANCEL")
    hot.unlink()
    db = lab.data / "conversations/live.db"
    write(db, db.read_bytes()[:180])
    log = lab.run("move", answers="MOVE", expect=1)
    assert "SQLite" in log and not (lab.data / "brain").is_junction(), log
    assert not list(lab.data.glob("*.bak_adm_*")) and db.stat().st_size == 180


@test
def missing_folder(lab):
    assert "No supported App" in lab.run("plan", expect=1)
    write(lab.data / "brain/file", "test")
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    assert not tx["Dirs"][1]["OldId"]
    write(lab.data / "scratch/new", "created later")
    assert "Nothing to move" in lab.run("move")
    old = digest(lab.state / "settings.json")
    assert "before changing drives" in lab.run("move", target=lab.dst / "other", expect=1)
    assert digest(lab.state / "settings.json") == old
    lab.run("return", answers="RETURN")
    lab.phase("Returned")
    assert all(not (lab.data / f).is_junction() for f in ("brain", "conversations", "scratch"))
    assert (lab.data / "scratch/new").read_text() == "created later"


@test
def wrong_link(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    foreign = lab.dst / "unmanaged"
    write(foreign / "test", "untouched")
    original = lab.data / "brain"
    original.rename(lab.data / "saved-junction")
    junction(original, foreign)
    assert "Junction target mismatch" in lab.run("save", expect=1)
    assert "Junction target mismatch" in lab.run("return", expect=1)
    assert "Total unknown" in lab.run("health")
    assert original.is_junction() and (foreign / "test").read_text() == "untouched"
    assert (lab.data / ("brain.bak_adm_" + tx["Id"]) / "笔记.txt").read_text() == "NEW"


@test
def tamper(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    snapshot = lab.data / ("brain.bak_adm_" + tx["Id"]) / "笔记.txt"
    write(snapshot, "CHG")
    assert "Manifest mismatch" in lab.run("save", expect=1)
    write(snapshot, "NEW")
    journal = lab.state / "transaction.json"
    write(journal, journal.read_bytes().replace(b"Active", b"Saving"))
    for cmd in ("save", "return", "resume"):
        assert "Journal checksum" in lab.run(cmd, expect=1)
    assert snapshot.read_text() == "NEW" and (lab.data / "brain").is_junction()


@test
def changed_at_prompt(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    snap = lab.data / ("brain.bak_adm_" + tx["Id"]) / "笔记.txt"
    cut = "    Assert-LiveSet $Tx -Frozen\n    foreach($d in $Tx.Dirs) {"
    restore = change_kit(lab, cut, '    [IO.File]::WriteAllText("$script:AgyDataRoot\\brain\\new","late")\n' + cut)
    assert "Manifest mismatch" in lab.run("save", answers="SAVE|YES", expect=1)
    restore()
    assert snap.read_text() == "NEW" and (lab.data / "brain/new").read_text() == "late"
    tx = lab.phase("Saving")
    saved = lab.pool(tx) / ("originals-" + tx["VaultRun"]) / "brain/笔记.txt"
    write(saved, "BAD")
    assert "Unexpected file" in lab.run("resume", answers="RESUME", expect=1)
    lab.run("resume", answers="CANCEL")
    lab.phase("Active")
    assert snap.read_text() == "NEW" and saved.read_text() == "BAD"


@test
def rule(lab):
    path = lab.user / ".gemini/config/rules/project-storage-custom-drive.md"
    write(path, b"user preference")
    lab.out = lab.dst / "新项目 #1 & 100%"
    assert "Cancelled" in lab.run("rule", answers="NO", expect=1)
    assert path.read_bytes() == b"user preference"
    lab.run("rule", answers="INSTALL", lang="zh")
    header, body = path.read_text(encoding="utf-8").split("---\n")[1:]
    assert 'trigger: always_on' in header and "\\" not in header
    assert str(lab.out) in body and "{{ROOT_DIR}}" not in body
    assert not lab.out.exists()
    saved = path.read_bytes()
    assert "同一规则" in lab.run("rule", lang="zh") and saved == path.read_bytes()
    assert len(list(path.parent.glob("*.bak_adm_*"))) == 1
    write(path, "user edits")
    assert "No unmodified" in lab.run("undo", expect=1) and path.read_bytes() == b"user edits"
    write(path, saved)
    lab.run("undo", answers="UNDO")
    assert path.read_bytes() == b"user preference"


@test
def rule_en(lab):
    path = lab.user / ".gemini/config/rules/project-storage-custom-drive.md"
    lab.run("rule", answers="INSTALL")
    assert "Storage preferences" in path.read_text(encoding="utf-8")
    lab.run("undo", answers="UNDO")
    assert not path.exists() and len(list(path.parent.glob("*.disabled_*"))) == 1
    redirected = lab.dst / "foreign"
    redirected.mkdir()
    path.parent.rename(path.parent.with_name("previous"))
    junction(path.parent, redirected)
    assert "reparse" in lab.run("rule", expect=1)
    assert not list(redirected.iterdir())


@test
def menu(lab):
    lab.seed()
    output = lab.run("menu", answers="L|1||0", lang="zh")
    assert "只读体检" in output and "Read-only inspection" in output
    assert "Logical size" in output and "Invalid option" not in output, output
    assert not lab.state.exists()
    assert "Cancelled" in lab.run("menu", answers="8|Q||0")
    assert not lab.state.exists()
    lab.run("menu", answers=f"8|{lab.out}|SET||0")
    assert (lab.state / "settings.json").exists() and not lab.out.exists()
    lab.check_original()


@test
def launcher(lab):
    # No menu action is selected. Check both GitHub source ZIP and CRLF checkouts.
    cmd = Path(os.environ["SystemRoot"]) / "System32/cmd.exe"
    for file, marker in (("点我启动_反重力迁盘助手.bat", "只读体检"),
                         ("Start_Antigravity_Drive_Mover.bat", "Inspect paths")):
        bat = lab.kit / file
        lf = bat.read_bytes().replace(b"\r\n", b"\n")
        for data in (lf, lf.replace(b"\n", b"\r\n")):
            bat.write_bytes(data)
            text = lab.launch([str(cmd), "/d", "/c", str(bat)], data="0\r\n")
            assert marker in text and text.count("[0]") == 1, text
            assert "not recognized" not in text and "不是内部" not in text and "�" not in text, text
    assert not lab.state.exists()


def db_snapshot(lab):
    return {p.name: (digest(p), p.stat().st_mtime_ns)
            for p in lab.data.glob("conversation_summaries.db*")}


def artifacts(lab):
    root = lab.data / "brain" / CID
    write(root / "result.md", "output")
    write(root / "scratch/a/work.md", "work")
    write(root / "scratch/a/skip.resolved.1", "skip")
    write(root / "secret.metadata.json", "skip")
    write(root / ".user_uploaded/photo.jpg", "personal")
    write(root / ".system_generated/logs/transcript.jsonl", "sensitive")
    return root


@test
def offline_export(lab):
    db = lab.data / "conversation_summaries.db"
    summary_db(db, wal=True)
    artifacts(lab)
    before = db_snapshot(lab)
    assert len(before) == 2 and not Path(str(db) + "-shm").exists()
    assert "1 sessions" in lab.run("export")
    parent = lab.out / "non-project-chats"
    first, = list(parent.glob("export-*"))
    info, = list(first.rglob("session-info.md"))
    assert (first / "INDEX.md").exists()
    assert "private hint" not in info.read_text("utf-8")
    assert (info.parent / "outputs/result.md").read_text() == "output"
    assert (info.parent / "work/a/work.md").read_text() == "work"
    assert not (info.parent / "uploads").exists()
    assert len([f for f in first.rglob("*") if f.is_file()]) == 4
    assert db_snapshot(lab) == before
    write(info, "manual edits")
    lab.run("full-export", lang="zh")
    second, = [p for p in parent.glob("export-*") if p != first]
    info2, = list(second.rglob("session-info.md"))
    assert "private hint" in info2.read_text("utf-8")
    assert (info2.parent / "uploads/photo.jpg").read_text() == "personal"
    assert db_snapshot(lab) == before and info.read_text() == "manual edits"
    assert not list(lab.state.glob("sql-*")) and not list(parent.glob(".partial-*"))


@test
def export_titles(lab):
    none = "outside-of-project"
    stamp = "2026-04-12T03:20:01.123456789Z"
    ids = [CID, OTHER, CID[:-2] + "80", CID[:-2] + "81"]
    same = "同名 [link](https://example.invalid) #&| !"
    rows = [(cid, none, "", same, "hint", stamp, 1) for cid in ids[:2]]
    rows.extend([(ids[2], none, None, "...", None, "not a date", 2),
                 (ids[3], none, "", "CON.txt", "", stamp, 3),
                 ("ignored", "project", "", "project", "", stamp, 1),
                 ("ignored", none, CID, "sub session", "", stamp, 1)])
    summary_db(lab.data / "conversation_summaries.db", rows)
    for cid in ids:
        write(lab.data / "brain" / cid / "result.md", cid)
    lab.run("export")
    first, = (lab.out / "non-project-chats").glob("export-*")
    files = list(first.rglob("session-info.md"))
    assert len(files) == len(ids)
    for f in files:
        cid = f.parent.name[-36:]
        assert cid in ids and (f.parent / "outputs/result.md").read_text() == cid
    assert (first / "unknown-date" / ("untitled - " + ids[2])).is_dir()
    assert any(p.parent.name.startswith("_CON") for p in files)
    raw = (first / "INDEX.md").read_text(encoding="utf-8")
    assert "[link](https" not in raw and "sub session" not in raw
    import re
    from urllib.parse import unquote
    links = re.findall(r"\]\(([^)]+/session-info\.md)\)", raw)
    assert len(links) == len(ids) and all((first / unquote(url)).is_file() for url in links)


@test
def export_boundaries(lab):
    db = lab.data / "conversation_summaries.db"
    sample_db(db)
    user = write(lab.out / "non-project-chats/INDEX.md", "handwritten")
    assert "Unsupported conversation" in lab.run("export", expect=1)
    assert user.read_text() == "handwritten"
    db.unlink()
    summary_db(db)
    root = artifacts(lab)
    foreign = lab.dst / "other"
    write(foreign / "preserve.txt", "preserve")
    junction(root / "scratch/link", foreign)
    assert "reparse" in lab.run("export", expect=1)
    (root / "scratch/link").rmdir()
    user.parent.rename(lab.out / "previous")
    junction(user.parent, foreign)
    assert "reparse" in lab.run("export", expect=1)
    assert list(foreign.iterdir()) == [foreign / "preserve.txt"]
    assert "Choose a separate workspace" in lab.run("export", target=lab.out / "_antigravity_data", expect=1)


@test
def export_managed(lab):
    lab.seed()
    db = lab.data / "conversation_summaries.db"
    summary_db(db)
    artifacts(lab)
    before = db_snapshot(lab)
    lab.run("move", answers="MOVE")
    lab.check_live(lab.phase("Active"))
    output = lab.run("menu", answers="3|||EXPORT||0")
    assert "Export complete" in output, output
    info, = list((lab.out / "non-project-chats").rglob("session-info.md"))
    assert (info.parent / "outputs/result.md").read_text() == "output"
    assert db_snapshot(lab) == before


@test
def export_clients(lab):
    summary_db(lab.data / "conversation_summaries.db", wal=True)
    artifacts(lab)
    before = db_snapshot(lab)
    # Python and Node invoke powershell.exe. Provide the process stub inside
    # this fixture only, so no real application process is inspected.
    change_kit(lab, "function Get-RunningAgyProcesses {",
               "function Get-RunningAgyProcesses {\n    return", "common.ps1")
    for ext, cmd in (("py", [sys.executable, "-I", "-B"]), ("mjs", [shutil.which("node")])):
        if not cmd[0]:
            raise RuntimeError("Node required for the legacy CLI adapter test")
        script = lab.kit / "scripts" / ("archive_non_project." + ext)
        dest = lab.dst / ("legacy adapters #" + ext)
        lab.launch(cmd + [str(script), str(dest), "en"])
        run, = dest.glob("export-*")
        assert (run / "INDEX.md").is_file() and db_snapshot(lab) == before


@test
def safety_checks(lab):
    lab.seed()
    lab.out.mkdir()
    log = lab.run("blocked-target", expect=1)
    assert "[5]" in log and "CheckDirectoryAccess" in log, log
    assert not lab.state.exists() and not list(lab.out.iterdir())
    lab.check_original()
    log = lab.run("plan")
    assert "Read-only preflight complete" in log and not lab.state.exists()
    assert "Cancelled" in lab.run("move", answers="move", expect=1)
    assert not (lab.state / "settings.json").exists() and not list(lab.out.iterdir())
    lab.check_original()


@test
def db_collision(lab):
    lab.seed()
    actual = lab.data / "conversations/live.db"
    other = sample_db(lab.out / "_antigravity_data/conversations/live.db", "staler")
    stamp = actual.stat().st_mtime_ns
    os.utime(other, ns=(stamp, stamp))
    assert other.stat().st_size == actual.stat().st_size
    assert other.stat().st_mtime_ns == stamp and digest(other) != lab.frozen
    other_sha = digest(other)
    assert "Unregistered data" in lab.run("move", expect=1)
    assert digest(other) == other_sha
    lab.check_original()
    lab.out = lab.dst / "fresh"
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    lab.check_live(tx)
    lab.run("private", target=lab.pool(tx))
    previous = lab.data / ("conversations.bak_adm_" + tx["Id"]) / "live.db"
    with contextlib.closing(sqlite3.connect(actual)) as con:
        con.execute("UPDATE records SET value='edited'")
        con.commit()
    changed = digest(actual)
    assert changed != lab.frozen and digest(previous) == lab.frozen
    lab.run("return", answers="RETURN")
    assert digest(actual) == changed and digest(previous) == lab.frozen
    with contextlib.closing(sqlite3.connect(actual)) as con:
        assert con.execute("SELECT value FROM records").fetchone() == ("edited",)
    assert digest(other) == other_sha


@test
def snapshot_refusals(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    snapshot = lab.data / ("brain.bak_adm_" + tx["Id"])
    snap = snapshot / "笔记.txt"
    assert "writer.lock" in lab.run("busy", expect=1)
    old = lab.data / "brain/笔记.txt"
    old.rename(lab.dst / "withdrawn")
    assert "Empty live data" in lab.run("save", answers="SAVE", expect=1)
    lab.run("resume", answers="CANCEL")
    lab.phase("Active")
    assert snap.read_text() == "NEW" and not old.exists()
    write(old, "NOW")
    snap.chmod(stat.S_IREAD)
    try:
        assert "Read-only file" in lab.run("save", expect=1)
    finally:
        snap.chmod(stat.S_IREAD | stat.S_IWRITE)
    assert "Cancelled" in lab.run("save", answers="SAVE|CHANGED|yes", expect=1)
    assert snap.read_text() == "NEW"
    lab.run("resume", answers="RESUME|CHANGED|YES")
    assert not snapshot.exists() and old.read_text() == "NOW"
    lab.phase("Archived")


@test
def empty_and_disconnected(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    live = lab.pool(tx) / "live"
    offline = lab.pool(tx) / "unavailable"
    live.rename(offline)
    assert "Total unknown" in lab.run("health")
    assert "Unexpected prompt" not in lab.run("save", expect=1)
    assert "Unexpected prompt" not in lab.run("return", expect=1)
    assert digest(offline / "conversations/live.db") == lab.frozen
    assert len(list(lab.data.glob("*.bak_adm_*"))) == 3
    offline.rename(live)
    lab.check_live(tx)
    assert "Verified junction" in lab.run("health")


@test
def many_files_wal(lab):
    root = lab.data / "brain" / CID
    manifest = {}
    for i in range(512):
        key = f"层 {i % 8}/记录 {i}.txt"
        manifest[key] = digest(write(root / key, f"entry {i}"))
    db = lab.data / "conversations/messages.db"
    summary_db(db, wal=True)
    tag = digest(db)
    wal = Path(str(db) + "-wal")
    wal_hash = digest(wal)
    msg = lab.run("move", answers="MOVE")
    assert "SQLite snapshots passed 1" in msg, msg
    assert digest(db) == tag and digest(wal) == wal_hash
    assert not Path(str(db) + "-shm").exists()
    assert all(digest(root / key) == value for key, value in manifest.items())
    copy = lab.dst / "audit.db"
    shutil.copyfile(db, copy)
    shutil.copyfile(wal, str(copy) + "-wal")
    with contextlib.closing(sqlite3.connect(copy)) as con:
        assert con.execute("SELECT title FROM conversation_summaries").fetchone() == ("topic",)


@test
def switch_cancel(lab):
    lab.seed()
    cut = "try { [DriveMover.Disk]::Move($p.Link,$p.Source) }\n                catch {\n                    if ($d.OldId"
    restore = change_kit(lab, cut, "if ($d.Name -eq 'conversations') {[Environment]::Exit(75)}\n                " + cut)
    lab.run("move", answers="MOVE", expect=75)
    restore()
    tx = lab.phase("Switching")
    assert "resolve the pending" in lab.run("move", target=lab.dst / "other", expect=1)
    lab.run("resume", answers="CANCEL")
    lab.phase("Cancelled")
    lab.check_original()
    assert not list(lab.data.glob("*.adm_link_*")) and not list(lab.data.glob("*.bak_adm_*"))
    assert digest(lab.pool(tx) / "live/conversations/live.db") == lab.frozen


@test
def inspect_legacy(lab):
    lab.seed()
    previous = lab.dst / "legacy [root] #100%/brain"
    previous.parent.mkdir()
    (lab.data / "brain").rename(lab.data / "brain.bak_before_drive_move")
    write(previous / "new", "latest")
    junction(lab.data / "brain", previous)
    text = lab.run("health")
    assert "Recorded path" in text and str(previous) in text and "status unknown" in text, text
    assert not lab.state.exists()
    previous.rename(lab.dst / "disconnected")
    text = lab.run("health")
    assert "Recorded path" in text and "Legacy backup" in text, text
    assert not lab.state.exists() and (lab.data / "brain").is_junction()


@test
def link_identity(lab):
    lab.seed()
    lab.out = lab.dst / "private %path% [a]"
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    lab.check_live(tx)
    actual = lab.pool(tx) / "live/brain"
    # Same destination, different junction identity. A matching string is insufficient.
    link = lab.data / "brain"
    link.rename(lab.data / "real-link")
    junction(link, actual)
    assert "Junction not registered" in lab.run("return", expect=1)
    assert "Junction not registered" in lab.run("save", expect=1)
    assert (lab.data / ("brain.bak_adm_" + tx["Id"]) / "笔记.txt").read_text() == "NEW"


@test
def guard_nested_backup(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    snap = lab.data / ("brain.bak_adm_" + tx["Id"])
    canary = write(lab.dst / "elsewhere/keep", "safe")
    nested = snap / "unexpected"
    junction(nested, canary.parent)
    assert "reparse" in lab.run("save", expect=1)
    assert canary.read_text() == "safe" and nested.is_junction()
    nested.rmdir()
    assert "Cancelled" in lab.run("save", answers="SAVE|NO", expect=1)
    assert snap.exists() and lab.phase("Saving")
    lab.run("resume", answers="CANCEL")
    write(lab.data / "brain/笔记.txt", "updated")
    lab.run("return", answers="RETURN")
    lab.phase("Returned")
    assert (lab.data / "brain/笔记.txt").read_text() == "updated"
    assert (snap / "笔记.txt").read_text() == "NEW"
    assert canary.read_text() == "safe"


@test
def partial_wal(lab):
    lab.seed()
    write(lab.data / "conversations/missing.sqlite-wal", "not a standalone database")
    assert "Orphan database log" in lab.run("move", answers="MOVE", expect=1)
    lab.check_original()
    assert lab.phase("Copying")
    lab.run("resume", answers="CANCEL")
    assert lab.phase("Cancelled")


@test
def missing_journal(lab):
    lab.seed()
    lab.run("move", answers="MOVE")
    tx = lab.phase("Active")
    journal = lab.state / "transaction.json"
    assert journal.with_suffix(".json.prev").is_file()
    journal.rename(lab.state / "missing-current")
    log = lab.run("resume", expect=1)
    assert "Journal missing" in log and not journal.exists(), log
    assert "Journal missing" in lab.run("return", expect=1)
    assert "Journal missing" in lab.run("save", expect=1)
    lab.check_live(tx)
    assert len(list(lab.data.glob("*.bak_adm_*"))) == 3


def main():
    if os.name != "nt" or sys.version_info < (3, 12) or sys.flags.optimize:
        raise SystemExit("Windows + Python 3.12 or newer with assertions required")
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source-parent", type=Path, default=Path(tempfile.gettempdir()))
    p.add_argument("--target-parent", type=Path, default=ROOT / "tests")
    p.add_argument("--engine", choices=["winps", "pwsh"], default="winps")
    p.add_argument("--mock-volume", action="store_true")
    p.add_argument("--verbose", action="store_true")
    p.add_argument("--only", nargs="+", choices=list(CASES))
    args = p.parse_args()
    a, b = args.source_parent.absolute(), args.target_parent.absolute()
    plain(a)
    plain(b)
    a, b = a.resolve(strict=True), b.resolve(strict=True)
    plain(ROOT)
    single = a.drive.lower() == b.drive.lower()
    if single and not args.mock_volume:
        p.error("Choose different drives or specify --mock-volume for single-drive CI")
    print(args.engine, "simulated target identity" if single else "two volumes", flush=True)
    failures = []
    selected = args.only or list(CASES)
    for name in selected:
        start = time.monotonic()
        token = secrets.token_hex(8)
        try:
            with disposable(a, "src", token) as src, disposable(b, "dst", token) as dst:
                CASES[name](Lab(src, dst, token, args))
        except Exception:
            traceback.print_exc()
            failures.append(name)
            print("FAIL", name, flush=True)
        else:
            print("PASS", name, f"{time.monotonic() - start:.1f}s", flush=True)
    print(f"{len(selected)-len(failures)}/{len(selected)} passed")
    if failures:
        raise SystemExit("Failed: " + ", ".join(failures))


if __name__ == "__main__":
    main()
