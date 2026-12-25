#!/usr/bin/env python3
"""Write the license texts of the Rust crates that are in the app into one file.

Usage: rust_licenses.py OUTPUT_FILE
"""
import json
import pathlib
import platform
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
host = next(
    line.split()[1]
    for line in subprocess.check_output(["rustc", "-vV"], text=True, cwd=root).splitlines()
    if line.startswith("host:")
)
metadata = json.loads(
    subprocess.check_output(
        ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", host,
         "--manifest-path", str(root / "rust" / "Cargo.toml")],
        cwd=root,
    )
)
packages = {p["id"]: p for p in metadata["packages"]}
# Only what the library is built from: no build scripts' or tests' dependencies.
nodes = {n["id"]: n for n in metadata["resolve"]["nodes"]}
used, waiting = set(), [metadata["resolve"]["root"]]
while waiting:
    for dependency in nodes[waiting.pop()]["deps"]:
        if any(k["kind"] is None for k in dependency["dep_kinds"]) and dependency["pkg"] not in used:
            used.add(dependency["pkg"])
            waiting.append(dependency["pkg"])

parts = ["Rust crates in LandOfBooks and their licenses.\n"]
for package in sorted((packages[i] for i in used), key=lambda p: (p["name"], p["version"])):
    folder = pathlib.Path(package["manifest_path"]).parent
    parts.append(
        f"\n{'=' * 78}\n{package['name']} {package['version']} — {package['license'] or 'see files'}\n"
        f"https://crates.io/crates/{package['name']}/{package['version']}\n"
    )
    for file in sorted(folder.iterdir()):
        if file.is_file() and file.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE")):
            parts.append(f"\n--- {file.name}\n\n{file.read_text(encoding='utf-8', errors='replace')}")
pathlib.Path(sys.argv[1]).write_text("".join(parts), encoding="utf-8")
