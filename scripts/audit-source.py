#!/usr/bin/env python3
"""Scan only the files eligible for publication and the current Git history."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def scan(directory, label, *args):
    report = directory / (label + ".json")
    # The findings file stays inside a private temp directory. Never print secrets.
    result = subprocess.run(
        ["gitleaks", *args, "--redact=100", "--exit-code=42",
         "--report-path", str(report)], cwd=ROOT,
    )
    if result.returncode not in (0, 42):
        raise SystemExit(f"Gitleaks failed for {label}: {result.returncode}")
    if result.returncode == 0 and not report.exists():
        return 0
    findings = json.loads(report.read_text(encoding="utf-8"))
    for item in findings:
        path = Path(item["File"])
        if path.is_relative_to(directory / "source"):
            path = path.relative_to(directory / "source")
        print(label, item["RuleID"], path, item["StartLine"])
    return len(findings)


def main():
    if not shutil.which("gitleaks"):
        raise SystemExit("Install Gitleaks 8.19+ and add it to PATH.")
    if git("ls-files", "--unmerged"):
        raise SystemExit("Resolve merge conflicts before auditing.")
    paths = git("ls-files", "--cached", "--others", "--exclude-standard", "-z")
    with tempfile.TemporaryDirectory(prefix="xl-audit-") as temp:
        directory = Path(temp)
        snapshot = directory / "source"
        snapshot.mkdir()
        for raw in set(paths.split(b"\0")) - {b""}:
            name = os.fsdecode(raw)
            source = ROOT / name
            if source.is_symlink() or not source.resolve().is_relative_to(ROOT):
                raise SystemExit(f"Inspect symlink before publication: {name}")
            if not source.exists():
                continue
            target = snapshot / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
        current = scan(directory, "working-tree", "dir", str(snapshot))
        history = scan(directory, "history", "git", ".", "--log-opts=HEAD")
    print(f"Review required: {current} working-tree, {history} history findings")
    return int(bool(current or history))


if __name__ == "__main__":
    raise SystemExit(main())
