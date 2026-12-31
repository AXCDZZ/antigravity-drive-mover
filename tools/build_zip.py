"""Build a Windows-ready ZIP from an explicit list. Never publish from this script."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
NAME = "antigravity-drive-mover"
FILES = (
    "LICENSE", "README.md", "README_EN.md", "使用说明.txt", "USER_GUIDE_EN.txt",
    "点我启动_反重力迁盘助手.bat", "Start_Antigravity_Drive_Mover.bat",
    "docs/SAFETY.md",
    "templates/project-storage-rule.zh.template.md", "templates/project-storage-rule.en.template.md",
    "scripts/common.ps1", "scripts/menu.ps1", "scripts/health.ps1", "scripts/transaction.ps1",
    "scripts/migrate.ps1", "scripts/rollback.ps1", "scripts/cleanup.ps1", "scripts/recovery.ps1",
    "scripts/Storage.cs", "scripts/Sqlite.cs", "scripts/install_rule.ps1",
    "scripts/archive_wrapper.ps1", "scripts/archive_non_project.mjs", "scripts/archive_non_project.py",
)


def packed_bytes(name):
    path = ROOT / name
    if path.resolve(strict=True) != path or not path.is_file():
        raise ValueError(f"Unexpected package path {name}")
    text = path.read_bytes().decode("utf-8-sig").replace("\r\n", "\n")
    if path.suffix in {".bat", ".txt", ".ps1"}:
        text = text.replace("\n", "\r\n")
    if path.suffix == ".bat":
        return text.encode("ascii")
    return text.encode("utf-8-sig" if path.suffix in {".ps1", ".txt"} else "utf-8")


def main():
    folder = ROOT / "dist"
    folder.mkdir(exist_ok=True)
    if folder.resolve(strict=True) != folder:
        raise ValueError("Refusing redirected output")
    archive = folder / (NAME + ".zip")
    signature = folder / (NAME + ".zip.sha256")
    if archive.exists() or signature.exists():
        raise FileExistsError("Choose a fresh checkout. Refusing to replace an existing package.")
    files = {f"{NAME}/{name}": packed_bytes(name) for name in FILES}
    with ZipFile(archive, "x") as z:
        for name, data in files.items():
            entry = ZipInfo(name, date_time=(2026, 12, 31, 0, 0, 0))
            entry.create_system = 0
            entry.external_attr = 32
            z.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(archive) as z:
        if z.testzip() or z.namelist() != list(files) or any(z.read(k) != v for k, v in files.items()):
            raise RuntimeError("Package verification failed")
    checksum = sha256(archive.read_bytes()).hexdigest()
    with signature.open("x", encoding="ascii", newline="\n") as f:
        f.write(f"{checksum}  {archive.name}\n")
    print(f"Verified {len(files)} files, SHA256 {checksum}")


if __name__ == "__main__":
    main()
