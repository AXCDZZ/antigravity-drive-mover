"""Compatibility entry point. Exports summaries to a new private directory."""
import argparse
import os
from pathlib import Path
import subprocess


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("output")
    p.add_argument("lang", choices=("zh", "en"), nargs="?", default="zh")
    args = p.parse_args()
    if os.name != "nt" or not args.output.strip():
        p.error("Windows and a local output directory are required")
    host = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    script = Path(__file__).with_name("archive_wrapper.ps1")
    return subprocess.call([str(host), "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                            "-File", str(script), "-OutputDir", args.output, "-Lang", args.lang])


if __name__ == "__main__":
    raise SystemExit(main())
