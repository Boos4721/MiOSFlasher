#!/usr/bin/env python3
"""Upstream asset manifest helper for assets.json (single source of truth).

Used by both CI workflows:
  - build-ipa.yml:      fetch verified assets from the upstream APK
  - sync-upstream.yml:  detect a new upstream Release, update assets.json + fixtures

Only the Python standard library is used (available on GitHub macOS runners).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

USER_AGENT = "MiOSFlasher-assets-sync"
APK_ASSET_PREFIX = "assets/"
ASSET_EXTENSIONS = {".bin", ".ntm"}


def die(message: str) -> None:
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def load_manifest(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        die(f"无法读取 manifest {path}: {exc}")


def write_manifest(path: Path, manifest: dict) -> None:
    path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def upstream_download_url(manifest: dict) -> str:
    upstream = manifest["upstream"]
    return (
        f"https://github.com/{upstream['repository']}/releases/download/"
        f"{upstream['release']}/{upstream['apkAsset']}"
    )


def github_token() -> str:
    return os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""


def download(url: str, dest: Path) -> None:
    headers = {"User-Agent": USER_AGENT}
    if "api.github.com" in url and github_token():
        headers["Authorization"] = f"Bearer {github_token()}"
        headers["Accept"] = "application/vnd.github+json"
    request = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=300) as response, dest.open("wb") as handle:
            shutil.copyfileobj(response, handle)
    except urllib.error.URLError as exc:
        die(f"下载失败 {url}: {exc}")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def infer_role(name: str, previous_role: str | None) -> str:
    if previous_role:
        return previous_role
    lower = name.lower()
    if lower.endswith(".ntm"):
        return "theme"
    if "stock" in lower or "rollback" in lower:
        return "rollback"
    return "firmware"


def discover_apk_assets(apk: zipfile.ZipFile) -> dict[str, bytes]:
    found: dict[str, bytes] = {}
    for info in apk.infolist():
        if info.is_dir() or not info.filename.startswith(APK_ASSET_PREFIX):
            continue
        name = Path(info.filename).name
        if Path(name).suffix.lower() not in ASSET_EXTENSIONS:
            continue
        if name in found:
            die(f"上游 APK 中存在重名资产: {info.filename}")
        found[name] = apk.read(info)
    if not found:
        die("上游 APK 的 assets/ 下没有找到 .bin / .ntm 资产")
    return found


def write_output_value(path: str | None, key: str, value: str) -> None:
    line = f"{key}={value}"
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(line + "\n")
    else:
        print(line)


def markdown_table(manifest: dict) -> str:
    lines = [
        "| Asset | Role | Size | SHA-256 |",
        "| --- | --- | ---: | --- |",
    ]
    for asset in manifest["assets"]:
        lines.append(
            f"| `{asset['name']}` | {asset['role']} | {asset['size']:,} B | `{asset['sha256']}` |"
        )
    return "\n".join(lines)


def sync_build_number_to_github_env() -> None:
    """Derive APP_VERSION/BUILD_NUMBER from project.yml for later CI steps.

    project.yml (MARKETING_VERSION/CURRENT_PROJECT_VERSION) is the single
    source of truth for version and build number; the workflow-level
    APP_VERSION/BUILD_NUMBER env values are only fallback defaults. Writing
    GITHUB_ENV here (first repo script step in build-ipa.yml) keeps IPA
    names, verification and update.json in sync automatically when the
    version/build bumps, with no workflow edit needed.
    """
    github_env = os.environ.get("GITHUB_ENV")
    if not github_env:
        return
    project_yml = Path("project.yml")
    if not project_yml.is_file():
        return
    text = project_yml.read_text(encoding="utf-8")
    version_match = re.search(r'MARKETING_VERSION:\s*"([^"]+)"', text)
    if not version_match:
        die("project.yml 未找到 MARKETING_VERSION")
    build_match = re.search(r'CURRENT_PROJECT_VERSION:\s*"(\d+)"', text)
    if not build_match:
        die("project.yml 未找到 CURRENT_PROJECT_VERSION")
    app_version = version_match.group(1)
    build_number = build_match.group(1)
    with open(github_env, "a", encoding="utf-8") as handle:
        handle.write(f"APP_VERSION={app_version}\n")
        handle.write(f"BUILD_NUMBER={build_number}\n")
    print(f"APP_VERSION/BUILD_NUMBER 已从 project.yml 同步为 {app_version}/{build_number}")


def cmd_fetch(args: argparse.Namespace) -> None:
    sync_build_number_to_github_env()
    manifest = load_manifest(Path(args.manifest))
    assets_dir = Path(args.assets_dir)
    fixtures_dir = Path(args.fixtures_dir) if args.fixtures_dir else None
    assets_dir.mkdir(parents=True, exist_ok=True)
    if fixtures_dir:
        fixtures_dir.mkdir(parents=True, exist_ok=True)

    url = upstream_download_url(manifest)
    print(f"下载上游 {manifest['upstream']['release']} APK: {url}")
    with tempfile.TemporaryDirectory() as tmp:
        apk_path = Path(tmp) / manifest["upstream"]["apkAsset"]
        download(url, apk_path)
        with zipfile.ZipFile(apk_path) as apk:
            names = set(apk.namelist())
            for asset in manifest["assets"]:
                entry = f"{APK_ASSET_PREFIX}{asset['name']}"
                if entry not in names:
                    die(f"上游 APK 缺少 {entry}")
                data = apk.read(entry)
                if len(data) != asset["size"]:
                    die(f"{asset['name']} 大小不符: APK {len(data)} B != assets.json {asset['size']} B")
                digest = sha256_hex(data)
                if digest.lower() != asset["sha256"].lower():
                    die(f"{asset['name']} SHA-256 不符: APK {digest} != assets.json {asset['sha256']}")
                (assets_dir / asset["name"]).write_bytes(data)
                if fixtures_dir:
                    (fixtures_dir / asset["name"]).write_bytes(data)
    print(f"已校验并写入 {len(manifest['assets'])} 个资产（来源 {manifest['upstream']['release']}）")


def cmd_latest(args: argparse.Namespace) -> None:
    manifest = load_manifest(Path(args.manifest))
    upstream = manifest["upstream"]
    api = f"https://api.github.com/repos/{upstream['repository']}/releases/latest"
    headers = {"User-Agent": USER_AGENT, "Accept": "application/vnd.github+json"}
    if github_token():
        headers["Authorization"] = f"Bearer {github_token()}"
    request = urllib.request.Request(api, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            release = json.loads(response.read().decode("utf-8"))
    except urllib.error.URLError as exc:
        die(f"查询上游最新 Release 失败: {exc}")

    tag = release.get("tag_name", "")
    if not tag:
        die("上游最新 Release 缺少 tag_name")
    apk_assets = [
        item for item in release.get("assets", [])
        if item.get("name", "").lower().endswith(".apk")
    ]
    if not apk_assets:
        die(f"上游 Release {tag} 没有 .apk 资产")

    def pick(assets: list[dict]) -> dict:
        expected = f"miosflasher_{tag}.apk"
        for item in assets:
            if item["name"] == expected:
                return item
        for item in assets:
            if tag and tag in item["name"]:
                return item
        return assets[0]

    apk = pick(apk_assets)
    changed = tag != upstream["release"]
    write_output_value(args.github_output, "tag", tag)
    write_output_value(args.github_output, "apk_asset", apk["name"])
    write_output_value(args.github_output, "apk_url", apk["browser_download_url"])
    write_output_value(args.github_output, "changed", "true" if changed else "false")
    print(f"上游最新 Release: {tag} | 当前 manifest: {upstream['release']} | changed={changed}")


def cmd_update(args: argparse.Namespace) -> None:
    manifest_path = Path(args.manifest)
    manifest = load_manifest(manifest_path)
    previous = {asset["name"]: asset for asset in manifest["assets"]}
    assets_dir = Path(args.assets_dir)
    fixtures_dir = Path(args.fixtures_dir) if args.fixtures_dir else None
    assets_dir.mkdir(parents=True, exist_ok=True)
    if fixtures_dir:
        fixtures_dir.mkdir(parents=True, exist_ok=True)

    url = args.apk_url or (
        f"https://github.com/{manifest['upstream']['repository']}/releases/download/"
        f"{args.tag}/{args.apk_asset}"
    )
    print(f"下载上游 {args.tag} APK: {url}")
    with tempfile.TemporaryDirectory() as tmp:
        apk_path = Path(tmp) / args.apk_asset
        download(url, apk_path)
        with zipfile.ZipFile(apk_path) as apk:
            discovered = discover_apk_assets(apk)

    missing = sorted(set(previous) - set(discovered))
    if missing:
        die("上游 APK 缺少 assets.json 中已有的资产（不会自动删除）: " + ", ".join(missing))

    ordered_names = [asset["name"] for asset in manifest["assets"] if asset["name"] in discovered]
    ordered_names += sorted(set(discovered) - set(ordered_names))

    new_assets = []
    for name in ordered_names:
        data = discovered[name]
        (assets_dir / name).write_bytes(data)
        if fixtures_dir:
            (fixtures_dir / name).write_bytes(data)
        new_assets.append({
            "name": name,
            "role": infer_role(name, previous.get(name, {}).get("role")),
            "size": len(data),
            "sha256": sha256_hex(data),
        })

    manifest["upstream"]["release"] = args.tag
    manifest["upstream"]["apkAsset"] = args.apk_asset
    manifest["assets"] = new_assets
    write_manifest(manifest_path, manifest)

    summary = (
        f"### Upstream assets synced\n\n"
        f"- Repository: `{manifest['upstream']['repository']}`\n"
        f"- Release: `{args.tag}` (`{args.apk_asset}`)\n"
        f"- Manifest: `{manifest_path}`\n\n"
        + markdown_table(manifest)
        + "\n"
    )
    if args.summary_file:
        Path(args.summary_file).write_text(summary, encoding="utf-8")
    print(summary)


def cmd_release_notes(args: argparse.Namespace) -> None:
    manifest = load_manifest(Path(args.manifest))
    upstream = manifest["upstream"]
    version = upstream["release"].lstrip("v")
    # docs/ was removed (2026-12-23); CI notes are generated here, so the
    # anti-resale line and force-update markers must live in the generator
    # or update.json loses minBuild/minVersion (build58 CI incident).
    print("闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。")
    print("min-build: 50")
    print("min-version: 1.6.3-build3")
    print()
    print(f"## MiOSFlasher {version} (upstream {upstream['release']})")
    print()
    if version == "1.7.1":
        print("同步上游 v1.7.1 固件与内置主题（build76），并包含 build74/75 隐藏 DIS 通用刷入：")
        print()
        print("- 智能续航 v2：电池安时锚定，长期稳态电耗与冬夏温降解耦，启用后全局接管内置 UI 与外置主题续航显示。")
        print("- 新增「跳过开机动画」开关（掉电记忆）；新增长按滚轮 1 秒第 3 路快捷键与上电 1600ms 防误触。")
        print("- 内置 xiaomi_os.ntm / eva_system01.ntm 更新，bmw_id8 / ktm_track_big 不变；无破坏性变更、无新增 EXT 寄存器，四主题无需重新打包。")
        print("- ⚠️ 更新主题前先切回内置或删除旧槽位，重新上传不会覆盖正在启用的旧主题槽位。")
        print()
    elif version == "1.7.0":
        print("同步上游 v1.7.0 固件与内置主题（build68）：")
        print()
        print("- 车把自定义快捷键独立短按（<1s）/长按（≥1s）配置并掉电保存：长按默认开关 25 码限速模式，短按新增「切换仪表主题」与「主题自定义」；按键事件经 EXT292..296 开放给主题（确切子分配上游未公开，模拟器默认无事件、可注入）。")
        print("- 内置小米澎湃 OS · 光域全量版 xiaomi_os.ntm 更新：SU7 Ultra「赛道测速」弹射秒表（0-25/50/75/100）、四栏功率/电压卡、真实行驶平均能耗 EXT290/291（Wh/km，模拟器 EXT290 按 Wh/km 供给）。EVA/BMW/KTM 内置主题与 v1.6.5 字节相同。")
        print("- AP 0x91->0x94 扩展读 DIS 总压/电流更稳定；待机/切主题主页槽位复位。无破坏性变更，旧 .ntm 主题无需重打包。")
        print("- 🏁 赛道测速入口：仪表「设置 → 车辆控制 → 自定义快捷键」把短按切到「主题自定义」，驻车按一下自定义键；无自定义键车型走「设置 → 仪表设置 → 赛道测速 ULTRA」。")
        print("- ⚠️ 更新主题前先切回内置或删除旧槽位，重新上传不会覆盖正在启用的旧主题槽位。")
        print()
    print(
        "Bundled firmware/theme assets from "
        f"[{upstream['repository']}](https://github.com/{upstream['repository']}) "
        f"release `{upstream['release']}` (`{upstream['apkAsset']}`):"
    )
    print()
    print(markdown_table(manifest))
    print()
    print("资产校验清单以仓库根目录 `assets.json` 为唯一来源。")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    fetch = subparsers.add_parser("fetch", help="download APK and verify/extract manifest assets")
    fetch.add_argument("--manifest", default="assets.json")
    fetch.add_argument("--assets-dir", default="App/Resources")
    fetch.add_argument("--fixtures-dir")
    fetch.set_defaults(func=cmd_fetch)

    latest = subparsers.add_parser("latest", help="resolve the latest upstream release")
    latest.add_argument("--manifest", default="assets.json")
    latest.add_argument("--github-output")
    latest.set_defaults(func=cmd_latest)

    update = subparsers.add_parser("update", help="update assets.json and fixtures from an APK")
    update.add_argument("--manifest", default="assets.json")
    update.add_argument("--tag", required=True)
    update.add_argument("--apk-asset", required=True)
    update.add_argument("--apk-url")
    update.add_argument("--assets-dir", default="App/Resources")
    update.add_argument("--fixtures-dir")
    update.add_argument("--summary-file")
    update.set_defaults(func=cmd_update)

    notes = subparsers.add_parser("release-notes", help="print release notes from assets.json")
    notes.add_argument("--manifest", default="assets.json")
    notes.set_defaults(func=cmd_release_notes)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
