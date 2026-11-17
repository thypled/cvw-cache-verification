#!/usr/bin/env python3
"""Create a fresh, hashed build input directory for one RTL variant."""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("destination", type=Path)
    parser.add_argument("--variant", choices=("fixed", "old"), required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    destination = args.destination.resolve()
    destination.mkdir(parents=True)

    shutil.copytree(root / "src", destination / "src")
    platform = destination / "Prototyping"
    for folder in ("rtl", "sim", "constraints", "scripts", "cases"):
        shutil.copytree(root / "Prototyping" / folder, platform / folder,
                        ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
    if args.variant == "old":
        cache = destination / "src/cache/cache.sv"
        text = cache.read_text()
        fixed = "assign HitLineDirty = |(HitDirtyWay & HitWay);"
        if text.count(fixed) != 1:
            raise SystemExit("Expected exactly one known CMO fix in the input source")
        cache.write_text(text.replace(fixed, "assign HitLineDirty = |HitDirtyWay;"))

    subprocess.run([sys.executable, str(platform / "cases/generate.py"),
                    str(destination / "generated")], check=True)
    files = {str(path.relative_to(destination)): hashlib.sha256(path.read_bytes()).hexdigest()
             for path in sorted(destination.rglob("*")) if path.is_file()}
    manifest = {"variant": args.variant, "files": files,
                "git_head": subprocess.check_output(["git", "rev-parse", "HEAD"],
                                                    cwd=root, text=True).strip()}
    canonical = json.dumps(manifest, sort_keys=True).encode()
    digest = hashlib.sha256(canonical).hexdigest()
    manifest["manifest_sha256"] = digest
    manifest["build_id"] = digest[:8]
    (destination / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(manifest["build_id"])


if __name__ == "__main__":
    main()
