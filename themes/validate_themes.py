#!/usr/bin/env python3
"""MiOSFlasher 主题市场校验器（CI 与本地共用）。

校验 themes/index.json 与每个主题目录的一致性：
- index.json 结构：version / themes 数组，id 唯一且为 slug
  （小写字母、数字、下划线，长度 ≤ 64）；
- 每个条目必填：id/name/author/description/version/size/sha256/
  crc32/preview/download/firmware/license；
- download 必须位于 themes/<id>/ 下且以 .ntm 结尾，preview 位于
  themes/<id>/ 下且为 PNG；
- .ntm 文件：NTM1 文件头、体积 ≤ 1,048,576 B、size/sha256/crc32
  与 index 条目逐项一致；
- preview.png：PNG 魔数、尺寸 854×480（仪表真实渲染帧）；
- themes/<id>/theme.json 必须与 index 条目逐字段一致；
- themes/ 下每个含 theme.json 的目录都必须在 index 中登记，
  反之亦然（不允许未登记目录或悬空条目）。

任一校验失败即以非零码退出并逐条打印原因。
用法：python3 themes/validate_themes.py [themes 目录，默认脚本所在目录]
"""
from __future__ import annotations

import hashlib
import json
import re
import struct
import sys
import zlib
from pathlib import Path

MAX_NTM_BYTES = 1_048_576
SLUG_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
CRC32_RE = re.compile(r"^0x[0-9a-f]{8}$")
REQUIRED_FIELDS = ("id", "name", "author", "description", "version",
                   "size", "sha256", "crc32", "preview", "download",
                   "firmware", "license")
PREVIEW_SIZE = (854, 480)

errors: list[str] = []


def err(msg: str) -> None:
    errors.append(msg)


def png_dimensions(data: bytes) -> tuple[int, int] | None:
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    if data[12:16] != b"IHDR":
        return None
    width, height = struct.unpack(">II", data[16:24])
    return width, height


def check_relative_path(theme_id: str, field: str, value: object) -> Path | None:
    if not isinstance(value, str) or not value:
        err(f"[{theme_id}] {field} 必须是非空相对路径字符串")
        return None
    if value.startswith("/") or "://" in value or "\\" in value:
        err(f"[{theme_id}] {field} 不允许绝对路径/URL/反斜杠: {value!r}")
        return None
    parts = value.split("/")
    if any(part in ("", ".", "..") for part in parts):
        err(f"[{theme_id}] {field} 含非法路径段: {value!r}")
        return None
    if parts[0] != theme_id:
        err(f"[{theme_id}] {field} 必须位于 themes/{theme_id}/ 下: {value!r}")
        return None
    return Path(*parts)


def validate_entry(root: Path, entry: object, seen_ids: set[str]) -> str | None:
    if not isinstance(entry, dict):
        err(f"index 条目必须是对象: {entry!r}")
        return None
    theme_id = entry.get("id")
    if not isinstance(theme_id, str) or not SLUG_RE.match(theme_id):
        err(f"条目 id 非法（需小写字母/数字/下划线，≤64）: {theme_id!r}")
        return None
    if theme_id in seen_ids:
        err(f"[{theme_id}] id 在 index 中重复")
        return theme_id
    seen_ids.add(theme_id)

    for field in REQUIRED_FIELDS:
        if field not in entry:
            err(f"[{theme_id}] 缺少必填字段 {field}")
    for field in ("name", "author", "description", "version", "firmware", "license"):
        value = entry.get(field)
        if not isinstance(value, str) or not value.strip():
            err(f"[{theme_id}] {field} 必须是非空字符串")
    size = entry.get("size")
    if not isinstance(size, int) or isinstance(size, bool) or size <= 0:
        err(f"[{theme_id}] size 必须是正整数: {size!r}")
        size = None
    sha256 = entry.get("sha256")
    if not isinstance(sha256, str) or not SHA256_RE.match(sha256):
        err(f"[{theme_id}] sha256 必须是 64 位小写十六进制: {sha256!r}")
        sha256 = None
    crc32 = entry.get("crc32")
    if not isinstance(crc32, str) or not CRC32_RE.match(crc32):
        err(f"[{theme_id}] crc32 必须是 0x + 8 位小写十六进制: {crc32!r}")
        crc32 = None

    download_rel = check_relative_path(theme_id, "download", entry.get("download"))
    preview_rel = check_relative_path(theme_id, "preview", entry.get("preview"))
    if download_rel is not None and not str(download_rel).endswith(".ntm"):
        err(f"[{theme_id}] download 必须以 .ntm 结尾: {entry.get('download')!r}")
        download_rel = None
    if preview_rel is not None and not str(preview_rel).endswith(".png"):
        err(f"[{theme_id}] preview 必须以 .png 结尾: {entry.get('preview')!r}")
        preview_rel = None

    if download_rel is not None:
        ntm_path = root / download_rel
        if not ntm_path.is_file():
            err(f"[{theme_id}] 下载文件不存在: themes/{download_rel}")
        else:
            data = ntm_path.read_bytes()
            if len(data) > MAX_NTM_BYTES:
                err(f"[{theme_id}] 主题包超过上限 {MAX_NTM_BYTES} B: {len(data)} B")
            if data[:4] != b"NTM1":
                err(f"[{theme_id}] 文件头不是 NTM1: themes/{download_rel}")
            if size is not None and size != len(data):
                err(f"[{theme_id}] size 与文件不一致: index={size} 实际={len(data)}")
            if sha256 is not None and hashlib.sha256(data).hexdigest() != sha256:
                err(f"[{theme_id}] sha256 与文件不一致")
            if crc32 is not None and "0x%08x" % (zlib.crc32(data) & 0xFFFFFFFF) != crc32:
                err(f"[{theme_id}] crc32 与文件不一致")

    if preview_rel is not None:
        preview_path = root / preview_rel
        if not preview_path.is_file():
            err(f"[{theme_id}] 预览图不存在: themes/{preview_rel}")
        else:
            dims = png_dimensions(preview_path.read_bytes())
            if dims is None:
                err(f"[{theme_id}] 预览图不是有效 PNG: themes/{preview_rel}")
            elif dims != PREVIEW_SIZE:
                err(f"[{theme_id}] 预览图尺寸须为 {PREVIEW_SIZE[0]}×{PREVIEW_SIZE[1]}（真实渲染帧）: 实际 {dims[0]}×{dims[1]}")

    theme_json_path = root / theme_id / "theme.json"
    if not theme_json_path.is_file():
        err(f"[{theme_id}] 缺少 themes/{theme_id}/theme.json")
    else:
        try:
            theme_json = json.loads(theme_json_path.read_text(encoding="utf-8"))
        except (ValueError, UnicodeDecodeError) as exc:
            err(f"[{theme_id}] theme.json 不是合法 JSON: {exc}")
        else:
            if theme_json != entry:
                err(f"[{theme_id}] theme.json 与 index 条目不一致（须逐字段相同）")
    return theme_id


def main() -> int:
    root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else Path(__file__).resolve().parent
    index_path = root / "index.json"
    if not index_path.is_file():
        print(f"FAIL: 缺少 {index_path}")
        return 1
    try:
        index = json.loads(index_path.read_text(encoding="utf-8"))
    except (ValueError, UnicodeDecodeError) as exc:
        print(f"FAIL: index.json 不是合法 JSON: {exc}")
        return 1
    if not isinstance(index, dict):
        print("FAIL: index.json 顶层必须是对象")
        return 1
    if index.get("version") != 1:
        err(f"index version 必须为 1: {index.get('version')!r}")
    themes = index.get("themes")
    if not isinstance(themes, list):
        print("FAIL: index themes 必须是数组")
        return 1

    seen_ids: set[str] = set()
    for entry in themes:
        validate_entry(root, entry, seen_ids)

    on_disk = {p.parent.name for p in root.glob("*/theme.json")}
    for orphan in sorted(on_disk - seen_ids):
        err(f"目录 themes/{orphan}/ 未在 index 中登记")
    for missing in sorted(seen_ids - on_disk):
        err(f"index 条目 {missing} 没有对应的 themes/{missing}/theme.json")

    if errors:
        print(f"FAIL: 主题市场校验未通过，共 {len(errors)} 个问题：")
        for message in errors:
            print(f"  - {message}")
        return 1
    print(f"OK: 主题市场校验通过（{len(seen_ids)} 个主题: {', '.join(sorted(seen_ids))}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
