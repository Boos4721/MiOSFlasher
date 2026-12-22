#!/usr/bin/env python3
"""Generate/backfill the `update.json` release manifest.

The manifest is uploaded as a release asset alongside the two IPAs and is the
preferred source of SHA-256 digests for the in-app update checker. It mirrors
the Swift `AppUpdateManifest` parser in `Packages/MiOSFlasherCore`.

Only the Python standard library is used (available on GitHub runners).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

TAG_RE = re.compile(r"^v?(\d+(?:\.\d+){0,3})-build(\d+)$")
SUMMARY_LINE_LIMIT = 6


def die(message: str) -> None:
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def parse_tag(tag: str) -> tuple[str, int]:
    match = TAG_RE.match(tag.strip())
    if not match:
        die(f"无法解析 tag（期望 v<版本>-build<N>）: {tag}")
    version = match.group(1)
    build = int(match.group(2))
    if build < 1 or len(str(build)) > 9:
        die(f"非法 build 号: {tag}")
    return version, build


def normalize_marker_line(raw: str) -> str:
    line = raw.strip()
    while line and line[0] in "#>*+-•\t ":
        line = line[1:]
    while line and line[-1] in "*_` \t":
        line = line[:-1]
    if line.startswith("`"):
        line = line[1:]
    return line.strip()


def parse_min_build(line: str) -> int | None:
    lower = line.lower()
    if not lower.startswith("min-build"):
        return None
    rest = line[len("min-build"):].lstrip(" \t")
    if not rest or rest[0] not in ":：":
        return None
    digits = rest[1:].strip()
    if not digits or len(digits) > 9 or not digits.isdigit():
        return None
    return int(digits)


def parse_min_version(line: str) -> tuple[str, int] | None:
    lower = line.lower()
    if not lower.startswith("min-version"):
        return None
    rest = line[len("min-version"):].lstrip(" \t")
    if not rest or rest[0] not in ":：":
        return None
    token = rest[1:].strip()
    if token.startswith("v"):
        token = token[1:]
    match = re.fullmatch(r"(\d+(?:\.\d+){0,3})(?:-build(\d+))?", token)
    if not match:
        return None
    return match.group(1), int(match.group(2) or 0)


def version_key(name: str, build: int) -> tuple[tuple[int, ...], int]:
    return tuple(int(part) for part in name.split(".")), build


def parse_markers(notes: str) -> tuple[int, bool, str | None, int]:
    minimum = 0
    forced = False
    min_version_name: str | None = None
    min_version_build = 0
    for raw in notes.splitlines():
        line = normalize_marker_line(raw)
        if not line:
            continue
        if "[force]" in line.lower():
            forced = True
        value = parse_min_build(line)
        if value is not None:
            minimum = max(minimum, value)
        version_value = parse_min_version(line)
        if version_value is not None:
            name, build = version_value
            if min_version_name is None or version_key(name, build) > version_key(min_version_name, min_version_build):
                min_version_name, min_version_build = name, build
    return minimum, forced, min_version_name, min_version_build


def is_rule(line: str) -> bool:
    stripped = line.replace(" ", "")
    return len(stripped) >= 3 and all(ch in "-*_=" for ch in stripped)


def is_marker_line(raw: str) -> bool:
    line = normalize_marker_line(raw)
    if not line:
        return False
    return "[force]" in line.lower() or parse_min_build(line) is not None or parse_min_version(line) is not None


def summarize_notes(notes: str, max_lines: int = SUMMARY_LINE_LIMIT) -> str:
    result: list[str] = []
    for raw in notes.splitlines():
        if len(result) >= max_lines:
            break
        if is_marker_line(raw):
            continue
        trimmed = raw.strip()
        if not trimmed or trimmed.startswith("|") or is_rule(trimmed):
            continue
        line = trimmed.lstrip("#").strip()
        if not line:
            continue
        result.append(line)
    return "\n".join(result)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def generate(args: argparse.Namespace) -> None:
    version, build = parse_tag(args.tag)
    if args.version:
        version = args.version
    if args.build is not None:
        build = int(args.build)
    canonical_tag = args.tag if args.tag.startswith("v") else f"v{args.tag}"
    if canonical_tag != f"v{version}-build{build}":
        die(f"版本/构建号与 tag 不一致: {version} build{build} vs {args.tag}")

    notes_text = ""
    if args.notes_file:
        notes_path = Path(args.notes_file)
        if notes_path.exists():
            notes_text = notes_path.read_text(encoding="utf-8")
        else:
            die(f"找不到 notes 文件: {notes_path}")

    asset_paths = [Path(p) for p in args.asset or []]
    if not asset_paths:
        die("至少需要一个 --asset IPA 文件")
    for path in asset_paths:
        if not path.is_file():
            die(f"找不到资产文件: {path}")

    assets = []
    for path in sorted(asset_paths, key=lambda p: p.name):
        name = path.name
        if not name.lower().endswith(".ipa"):
            die(f"资产不是 IPA: {name}")
        size = path.stat().st_size
        assets.append({
            "name": name,
            "size": size,
            "sha256": sha256_file(path),
            "downloadURL": f"https://github.com/{args.repo}/releases/download/{canonical_tag}/{name}",
        })

    min_build, force_update, min_version_name, min_version_build = parse_markers(notes_text)
    if force_update:
        # [force]：最低版本 = 本版本，低于它的全部强制更新（版本感知，旧 build 号更大也触发）。
        min_build = max(min_build, build)
        if min_version_name is None or version_key(version, build) > version_key(min_version_name, min_version_build):
            min_version_name, min_version_build = version, build
    manifest = {
        "versionName": version,
        "versionCode": build,
        "tag": canonical_tag,
        "releaseNotes": summarize_notes(notes_text),
        "minBuild": min_build,
        "forceUpdate": force_update,
        # 远程最低版本（热配置）：低于 minVersionName/minVersionBuild 启动强制更新弹窗不可关闭。
        "minVersionName": min_version_name,
        "minVersionBuild": min_version_build,
        "assets": assets,
        # 远程公告热更新：新版启动弹窗优先显示此文案；旧版靠 releaseNotes 首行同文案。
        "announcement": "本软件免费开源，禁止倒卖。闲鱼倒卖狗死全家。",
    }
    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, ensure_ascii=False, indent=2))


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate update.json release manifest")
    sub = parser.add_subparsers(dest="command", required=True)
    gen = sub.add_parser("generate", help="Generate update.json from IPA files and release notes")
    gen.add_argument("--tag", required=True, help="Release tag (v<version>-build<N>)")
    gen.add_argument("--version", help="Override versionName (must match tag)")
    gen.add_argument("--build", type=int, help="Override build number (must match tag)")
    gen.add_argument("--notes-file", help="Release notes markdown file")
    gen.add_argument("--out", required=True, help="Output update.json path")
    gen.add_argument("--asset", action="append", help="IPA file path (repeatable)")
    gen.add_argument("--repo", default="Boos4721/MiOSFlasher")
    gen.set_defaults(func=generate)
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
