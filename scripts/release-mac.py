#!/usr/bin/env python3
"""MiOSFlasher Mac 一键直传发布（CI 只做构建/测试，Release 走这里）。

给定版本号 + build 号与已构建的 adhoc-hotspot / unsigned 两个 IPA
（或自动从 adhoc<build>/、out<build>/ 里找），生成 Release 说明与
update.json（调用 .github/scripts/update_manifest.py），用 gh 直传
GitHub Release，并核实远端资产大小与 update.json 内容。

幂等：Release 已存在时不重复创建，只补传缺失/大小不一致的资产，
标题/说明与本次参数不一致时同步更新；重复运行结果一致。

用法示例：
  python3 scripts/release-mac.py --version 1.6.5 --build 59 \
      --changelog "MiOSFlasher v1.6.5 build59：……"

  python3 scripts/release-mac.py --version 1.6.5 --build 59 \
      --adhoc adhoc59/MiOSFlasher-1.6.5-build59-adhoc-hotspot.ipa \
      --unsigned out59/MiOSFlasher-1.6.5-build59-unsigned.ipa \
      --notes-file /tmp/changelog.md --dry-run

--dry-run 只做本地校验并打印计划（说明、update.json、将执行的 gh
命令），不调用 gh、不写 out<build>/update.json、不发布任何东西。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DEFAULT_REPO = "Boos4721/MiOSFlasher"
ANTI_RESALE_LINE = "闲鱼倒卖狗死全家：本软件免费开源，禁止倒卖。"
MIN_BUILD = 50
MIN_VERSION = "1.6.3-build3"
# 只取消可能覆盖 Release 资产的构建工作流；同 tag 的其他 CI 不动。
CANCEL_WORKFLOW_NAMES = {"Build unsigned IPA"}
ACTIVE_RUN_STATUSES = {"queued", "in_progress", "waiting", "requested", "pending"}
VERSION_RE = re.compile(r"^\d+(?:\.\d+){0,3}$")
TAG_RE = re.compile(r"^v(\d+(?:\.\d+){0,3})-build(\d+)$")


def die(message: str) -> None:
    print(f"错误：{message}", file=sys.stderr)
    raise SystemExit(1)


def info(message: str) -> None:
    print(message, flush=True)


def find_gh() -> str | None:
    # Mac 上 gh 在 /opt/homebrew/bin，非交互 ssh 的 PATH 里常常没有。
    search_path = os.pathsep.join(
        [os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin"]
    )
    return shutil.which("gh", path=search_path)


def run(cmd: list[str], *, check: bool = True, capture: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(cmd, text=True, capture_output=capture)
    if check and result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip()
        die(f"命令失败（{result.returncode}）：{' '.join(cmd)}\n{detail}")
    return result


def resolve_version_build(args: argparse.Namespace) -> tuple[str, int, str]:
    version, build = args.version, args.build
    if args.tag:
        match = TAG_RE.match(args.tag.strip())
        if not match:
            die(f"无法解析 --tag（期望 v<版本>-build<N>）：{args.tag}")
        tag_version, tag_build = match.group(1), int(match.group(2))
        if version and version != tag_version:
            die(f"--version {version} 与 --tag {args.tag} 不一致")
        if build is not None and build != tag_build:
            die(f"--build {build} 与 --tag {args.tag} 不一致")
        version, build = tag_version, tag_build
    if not version or build is None:
        die("需要 --version 与 --build（或直接给 --tag v<版本>-build<N>）")
    if not VERSION_RE.match(version):
        die(f"版本号格式不对（期望点分数字，如 1.6.5）：{version}")
    if build < 1:
        die(f"build 号必须为正整数：{build}")
    return version, build, f"v{version}-build{build}"


def expected_ipa_names(version: str, build: int) -> tuple[str, str]:
    return (
        f"MiOSFlasher-{version}-build{build}-adhoc-hotspot.ipa",
        f"MiOSFlasher-{version}-build{build}-unsigned.ipa",
    )


def find_ipa(repo_root: Path, build: int, kind: str, expected_name: str) -> Path:
    """kind: 'adhoc' -> adhoc<build>/，'unsigned' -> out<build>/。优先精确文件名，
    否则取目录里最新的 .ipa（随后由文件名校验把关，名字不对直接报错）。"""
    directory = repo_root / (f"adhoc{build}" if kind == "adhoc" else f"out{build}")
    exact = directory / expected_name
    if exact.is_file():
        return exact
    if directory.is_dir():
        candidates = sorted(
            directory.glob("*.ipa"), key=lambda p: p.stat().st_mtime, reverse=True
        )
        if candidates:
            return candidates[0]
    die(
        f"找不到 {kind} IPA：{exact} 不存在，{directory}/ 里也没有 .ipa；"
        f"请先构建，或用 --{kind} 显式指定路径"
    )
    raise AssertionError  # unreachable


def resolve_ipas(
    args: argparse.Namespace, repo_root: Path, version: str, build: int
) -> tuple[Path, Path]:
    adhoc_name, unsigned_name = expected_ipa_names(version, build)
    adhoc = (
        Path(args.adhoc).expanduser()
        if args.adhoc
        else find_ipa(repo_root, build, "adhoc", adhoc_name)
    )
    unsigned = (
        Path(args.unsigned).expanduser()
        if args.unsigned
        else find_ipa(repo_root, build, "unsigned", unsigned_name)
    )
    for label, path, expected in (
        ("adhoc", adhoc, adhoc_name),
        ("unsigned", unsigned, unsigned_name),
    ):
        if not path.is_file():
            die(f"{label} IPA 不存在：{path}")
        if path.name != expected:
            die(
                f"{label} IPA 文件名应为 {expected}，实际是 {path.name}；"
                "应用内更新按约定名找资产，名字不对不能发布"
            )
        if path.stat().st_size <= 0:
            die(f"{label} IPA 是空文件：{path}")
    if adhoc.resolve() == unsigned.resolve():
        die("adhoc 与 unsigned 指向同一个文件")
    return adhoc, unsigned


def build_notes(changelog: str) -> str:
    """说明首行固定防倒卖文案 + 强制更新标记（min-build/min-version，
    绝不写 [force]：只有低于 1.6.3 build3 才强制，见 README）。"""
    if "[force]" in changelog.lower():
        die("变更说明里不许出现 [force]（当前策略只对低于 1.6.3 build3 强制更新）")
    kept: list[str] = []
    for raw in changelog.splitlines():
        line = raw.strip()
        if line == ANTI_RESALE_LINE or line.startswith("闲鱼倒卖狗死全家"):
            continue  # 首行由脚本统一生成，避免重复
        if line.lower().startswith("min-build"):
            if line.replace(" ", "") != f"min-build:{MIN_BUILD}":
                die(f"变更说明里的标记与发布策略冲突：{line}（应为 min-build: {MIN_BUILD}）")
            continue
        if line.lower().startswith("min-version"):
            if line.replace(" ", "") != f"min-version:{MIN_VERSION}":
                die(f"变更说明里的标记与发布策略冲突：{line}（应为 min-version: {MIN_VERSION}）")
            continue
        kept.append(raw.rstrip())
    body = "\n".join(kept).strip()
    if not body:
        die("变更说明为空：用 --changelog 或 --notes-file 传入本次变更")
    return (
        f"{ANTI_RESALE_LINE}\n"
        f"min-build: {MIN_BUILD}\n"
        f"min-version: {MIN_VERSION}\n"
        f"\n{body}\n"
    )


def generate_manifest(
    repo_root: Path,
    tag: str,
    version: str,
    build: int,
    notes: str,
    adhoc: Path,
    unsigned: Path,
    repo: str,
    work_dir: Path,
) -> tuple[Path, dict]:
    """复用 .github/scripts/update_manifest.py 生成 update.json 并校验字段。"""
    script = repo_root / ".github" / "scripts" / "update_manifest.py"
    if not script.is_file():
        die(f"找不到 {script}（--repo-root 指错了？）")
    notes_file = work_dir / "release-notes.md"
    notes_file.write_text(notes, encoding="utf-8")
    out_file = work_dir / "update.json"
    run(
        [
            sys.executable,
            str(script),
            "generate",
            "--tag", tag,
            "--version", version,
            "--build", str(build),
            "--notes-file", str(notes_file),
            "--out", str(out_file),
            "--asset", str(adhoc),
            "--asset", str(unsigned),
            "--repo", repo,
        ]
    )
    manifest = json.loads(out_file.read_text(encoding="utf-8"))
    problems = []
    if manifest.get("versionName") != version or manifest.get("versionCode") != build:
        problems.append(f"versionName/versionCode={manifest.get('versionName')}/{manifest.get('versionCode')}")
    if manifest.get("tag") != tag:
        problems.append(f"tag={manifest.get('tag')}")
    if manifest.get("minBuild") != MIN_BUILD:
        problems.append(f"minBuild={manifest.get('minBuild')}（应为 {MIN_BUILD}）")
    if manifest.get("forceUpdate") is not False:
        problems.append(f"forceUpdate={manifest.get('forceUpdate')}（应为 false）")
    if manifest.get("minVersionName") != "1.6.3" or manifest.get("minVersionBuild") != 3:
        problems.append(
            f"minVersion={manifest.get('minVersionName')}-build{manifest.get('minVersionBuild')}（应为 {MIN_VERSION}）"
        )
    asset_names = {a.get("name") for a in manifest.get("assets", [])}
    if asset_names != {adhoc.name, unsigned.name}:
        problems.append(f"assets={sorted(asset_names)}")
    if problems:
        die("生成的 update.json 校验不过：" + "；".join(problems))
    return out_file, manifest


def cancel_queued_ci(gh: str, repo: str, tag: str) -> None:
    """取消同 tag 排队/运行中的 Build IPA CI，防止它随后覆盖 Mac 直传的
    Release 资产。找不到或查询失败只警告，不中断发布（发布后还会核实）。"""
    result = run(
        [
            gh, "run", "list", "--repo", repo, "--branch", tag, "--limit", "50",
            "--json", "databaseId,status,headBranch,workflowName",
        ],
        check=False,
    )
    if result.returncode != 0:
        info(f"警告：查询同 tag CI 失败，跳过取消（发布后仍会核实资产）：{(result.stderr or '').strip()}")
        return
    try:
        runs = json.loads(result.stdout or "[]")
    except json.JSONDecodeError:
        info("警告：gh run list 输出无法解析，跳过取消 CI")
        return
    targets = [
        r for r in runs
        if r.get("headBranch") == tag
        and r.get("status") in ACTIVE_RUN_STATUSES
        and r.get("workflowName") in CANCEL_WORKFLOW_NAMES
    ]
    if not targets:
        info(f"同 tag（{tag}）没有排队/运行中的 Build IPA CI，无需取消")
        return
    for r in targets:
        run_id = r.get("databaseId")
        cancel = run([gh, "run", "cancel", str(run_id), "--repo", repo], check=False)
        if cancel.returncode == 0:
            info(f"已取消同 tag CI run {run_id}（{r.get('workflowName')}，原状态 {r.get('status')}）")
        else:
            info(f"警告：取消 CI run {run_id} 失败：{(cancel.stderr or cancel.stdout or '').strip()}")


def fetch_release(gh: str, repo: str, tag: str) -> dict | None:
    result = run(
        [
            gh, "release", "view", tag, "--repo", repo,
            "--json", "tagName,name,body,isDraft,isPrerelease,url,assets",
        ],
        check=False,
    )
    if result.returncode != 0:
        if "not found" in (result.stderr or "").lower():
            return None
        die(f"查询 Release {tag} 失败：{(result.stderr or result.stdout or '').strip()}")
    return json.loads(result.stdout)


def remote_tag_exists(gh: str, repo: str, tag: str) -> bool | None:
    result = run(
        [gh, "api", f"repos/{repo}/git/ref/tags/{tag}", "--jq", ".ref"],
        check=False,
    )
    if result.returncode == 0:
        return True
    if "404" in (result.stderr or "") or "not found" in (result.stderr or "").lower():
        return False
    return None


def git_head(repo_root: Path) -> str | None:
    result = subprocess.run(
        ["git", "-C", str(repo_root), "rev-parse", "HEAD"],
        text=True, capture_output=True,
    )
    return result.stdout.strip() if result.returncode == 0 else None


def verify_release(
    gh: str,
    repo: str,
    tag: str,
    title: str,
    notes: str,
    local_assets: dict[str, Path],
    manifest: dict,
    work_dir: Path,
) -> list[str]:
    """核实远端 Release：标题/说明首行与标记、资产齐全且大小与本地一致、
    update.json 下载回来与本地生成内容完全一致。返回问题列表（空=通过）。"""
    problems: list[str] = []
    release = fetch_release(gh, repo, tag)
    if release is None:
        return [f"Release {tag} 不存在"]
    if release.get("isDraft"):
        problems.append("Release 还是草稿（draft）")
    if release.get("name") != title:
        problems.append(f"标题不一致：远端「{release.get('name')}」≠「{title}」")
    body = release.get("body") or ""
    if body.strip() != notes.strip():
        problems.append("Release 说明与本次生成的不一致")
    if not body.startswith("闲鱼倒卖狗死全家"):
        problems.append("Release 说明首行不是防倒卖文案")
    if "[force]" in body.lower():
        problems.append("Release 说明里出现了 [force]")
    remote_assets = {a.get("name"): a for a in release.get("assets", [])}
    for name, path in sorted(local_assets.items()):
        remote = remote_assets.get(name)
        if remote is None:
            problems.append(f"缺少资产 {name}")
        elif remote.get("size") != path.stat().st_size:
            problems.append(
                f"资产 {name} 大小不一致：远端 {remote.get('size')} ≠ 本地 {path.stat().st_size}"
            )
    extra = sorted(set(remote_assets) - set(local_assets))
    if extra:
        info(f"提示：Release 里还有本次未管理的资产（不删除）：{', '.join(extra)}")
    if "update.json" in remote_assets:
        download_dir = Path(tempfile.mkdtemp(prefix="verify-update-", dir=work_dir))
        result = run(
            [
                gh, "release", "download", tag, "--repo", repo,
                "--pattern", "update.json", "--dir", str(download_dir),
            ],
            check=False,
        )
        downloaded = download_dir / "update.json"
        if result.returncode != 0 or not downloaded.is_file():
            problems.append(f"下载远端 update.json 核实失败：{(result.stderr or '').strip()}")
        else:
            try:
                remote_manifest = json.loads(downloaded.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as exc:
                problems.append(f"远端 update.json 解析失败：{exc}")
            else:
                if remote_manifest != manifest:
                    problems.append("远端 update.json 内容与本地生成的不一致")
    return problems


def main() -> None:
    parser = argparse.ArgumentParser(
        description="MiOSFlasher Mac 一键直传发布（gh release create/upload + 核实）"
    )
    parser.add_argument("--version", help="版本号，如 1.6.5")
    parser.add_argument("--build", type=int, help="build 号，如 59（只增不减）")
    parser.add_argument("--tag", help="可选：v<版本>-build<N>，与 --version/--build 二选一或互相校验")
    parser.add_argument("--adhoc", help="adhoc-hotspot IPA 路径（默认自动找 adhoc<build>/）")
    parser.add_argument("--unsigned", help="unsigned IPA 路径（默认自动找 out<build>/）")
    parser.add_argument("--changelog", "--notes", dest="changelog", help="本次变更说明文本")
    parser.add_argument("--notes-file", help="从文件读变更说明（与 --changelog 二选一）")
    parser.add_argument("--title", help="Release 标题（默认 MiOSFlasher v<版本> build<N>）")
    parser.add_argument("--repo", default=DEFAULT_REPO, help=f"GitHub 仓库（默认 {DEFAULT_REPO}）")
    parser.add_argument(
        "--repo-root",
        help="仓库根目录（默认脚本所在仓库；自动找 IPA 与 update_manifest.py 都相对它）",
    )
    parser.add_argument("--target", help="新建 tag 指向的 commit（默认当前 HEAD；tag 已存在则忽略）")
    parser.add_argument(
        "--update-json-out",
        help="update.json 落盘位置（默认 out<build>/update.json；--dry-run 不落盘）",
    )
    parser.add_argument("--dry-run", action="store_true", help="只打印计划，不调用 gh、不发布")
    args = parser.parse_args()

    version, build, tag = resolve_version_build(args)
    title = args.title or f"MiOSFlasher v{version} build{build}"
    repo_root = (
        Path(args.repo_root).expanduser().resolve()
        if args.repo_root
        else Path(__file__).resolve().parent.parent
    )
    if args.changelog and args.notes_file:
        die("--changelog 与 --notes-file 只能给一个")
    if args.notes_file:
        notes_path = Path(args.notes_file).expanduser()
        if not notes_path.is_file():
            die(f"找不到变更说明文件：{notes_path}")
        changelog = notes_path.read_text(encoding="utf-8")
    elif args.changelog:
        changelog = args.changelog
    else:
        die("需要 --changelog 或 --notes-file 传入本次变更说明")

    adhoc, unsigned = resolve_ipas(args, repo_root, version, build)
    notes = build_notes(changelog)

    with tempfile.TemporaryDirectory(prefix="miosflasher-release-") as tmp:
        work_dir = Path(tmp)
        manifest_file, manifest = generate_manifest(
            repo_root, tag, version, build, notes, adhoc, unsigned, args.repo, work_dir
        )
        update_json_out = (
            Path(args.update_json_out).expanduser()
            if args.update_json_out
            else repo_root / f"out{build}" / "update.json"
        )
        local_assets = {
            adhoc.name: adhoc,
            unsigned.name: unsigned,
            "update.json": manifest_file,
        }

        info(f"Release：{title}（tag {tag}，仓库 {args.repo}）")
        for asset in manifest["assets"]:
            info(f"  {asset['name']}  {asset['size']} B  sha256 {asset['sha256']}")
        info(f"  update.json  {manifest_file.stat().st_size} B"
             f"（minBuild={manifest['minBuild']}，forceUpdate={manifest['forceUpdate']}，"
             f"minVersion={manifest['minVersionName']}-build{manifest['minVersionBuild']}）")
        info("Release 说明：")
        info(notes.rstrip())

        if args.dry_run:
            info("\n[dry-run] 计划（不执行）：")
            info(f"  1. 取消同 tag 排队/运行中的 Build IPA CI：gh run list --repo {args.repo} --branch {tag} … 后 gh run cancel <id>（找不到不报错）")
            info(f"  2. 写 {update_json_out}")
            info(f"  3. gh release view {tag} 判断是否已存在：")
            info(f"     - 不存在：gh release create {tag} <adhoc> <unsigned> update.json --repo {args.repo} --title \"{title}\" --notes-file <说明> [--target <HEAD>]")
            info("     - 已存在：不重复创建，gh release edit 同步标题/说明，缺失或大小不一致的资产 gh release upload --clobber 补传")
            info("  4. 再次取消同 tag CI，核实远端资产大小、下载 update.json 与本地逐字段比对；不一致则补传后复核")
            info("[dry-run] 未调用 gh、未发布、未写 update.json。去掉 --dry-run 即正式直传。")
            return

        gh = find_gh()
        if not gh:
            die("找不到 gh（已查 PATH、/opt/homebrew/bin、/usr/local/bin），请先 brew install gh 并 gh auth login")
        auth = run([gh, "auth", "status"], check=False)
        if auth.returncode != 0:
            die(f"gh 未登录或登录失效，请先 gh auth login：{(auth.stderr or auth.stdout or '').strip()}")

        update_json_out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(manifest_file, update_json_out)
        info(f"已写 {update_json_out}")
        local_assets["update.json"] = update_json_out

        cancel_queued_ci(gh, args.repo, tag)

        notes_file = work_dir / "release-notes.md"  # generate_manifest 已写入
        release = fetch_release(gh, args.repo, tag)
        if release is None:
            cmd = [
                gh, "release", "create", tag,
                str(adhoc), str(unsigned), str(update_json_out),
                "--repo", args.repo,
                "--title", title,
                "--notes-file", str(notes_file),
            ]
            tag_exists = remote_tag_exists(gh, args.repo, tag)
            if tag_exists is False:
                target = args.target or git_head(repo_root)
                if target:
                    cmd += ["--target", target]
                    info(f"远端尚无 tag {tag}，将以 {target} 新建（该 commit 须已推送）")
            elif tag_exists is None:
                info(f"警告：无法确认远端 tag {tag} 是否存在，按 gh 默认目标创建")
            info(f"创建 Release {tag} 并直传 3 个资产……")
            run(cmd, capture=False)
        else:
            info(f"Release {tag} 已存在，幂等补传（不重复创建）")
            edit_cmd = [gh, "release", "edit", tag, "--repo", args.repo]
            needs_edit = False
            if release.get("name") != title:
                edit_cmd += ["--title", title]
                needs_edit = True
            if (release.get("body") or "").strip() != notes.strip():
                edit_cmd += ["--notes-file", str(notes_file)]
                needs_edit = True
            if release.get("isDraft"):
                edit_cmd += ["--draft=false"]
                needs_edit = True
            if needs_edit:
                run(edit_cmd)
                info("已同步 Release 标题/说明")
            remote_assets = {a.get("name"): a for a in release.get("assets", [])}
            to_upload = [
                path for name, path in sorted(local_assets.items())
                if name not in remote_assets
                or remote_assets[name].get("size") != path.stat().st_size
            ]
            if to_upload:
                info("补传资产：" + ", ".join(p.name for p in to_upload))
                run(
                    [gh, "release", "upload", tag, *[str(p) for p in to_upload],
                     "--repo", args.repo, "--clobber"],
                    capture=False,
                )
            else:
                info("远端资产已齐全且大小一致，无需补传")

        cancel_queued_ci(gh, args.repo, tag)

        problems = verify_release(
            gh, args.repo, tag, title, notes, local_assets, manifest, work_dir
        )
        if problems:
            info("首次核实未通过，补传全部资产后复核：" + "；".join(problems))
            run(
                [gh, "release", "upload", tag,
                 str(adhoc), str(unsigned), str(update_json_out),
                 "--repo", args.repo, "--clobber"],
                capture=False,
            )
            # 说明/标题类问题靠 edit 修复，资产类靠上面的补传。
            run(
                [gh, "release", "edit", tag, "--repo", args.repo,
                 "--title", title, "--notes-file", str(notes_file), "--draft=false"]
            )
            problems = verify_release(
                gh, args.repo, tag, title, notes, local_assets, manifest, work_dir
            )
        if problems:
            die("发布后核实仍未通过：" + "；".join(problems))

        release = fetch_release(gh, args.repo, tag)
        info(f"发布完成并核实通过：{release.get('url') if release else tag}")
        for name, path in sorted(local_assets.items()):
            info(f"  {name}  {path.stat().st_size} B")


if __name__ == "__main__":
    main()
