#!/usr/bin/env python3
"""Validate, build, tag, and publish an AutoLoot GitHub Release.

Typical flow:
    1. Bump the visible version in README.md / CHANGELOG.md / meta.lsx.
    2. Commit (the .githooks/post-commit hook pushes main automatically).
    3. Run: python tools/publish_github.py [--divine <Divine.exe>]

What it does:
    - derives <version> from README.md ("Current public version: **X.Y**");
    - runs tools/validate.py (full binary check) and tools/build_pak.py;
    - packages build/release/AutoLoot-<version>.7z (pak + README.md);
    - ensures main is pushed and the tag v<version> points at HEAD;
    - waits for the "Validate Mod" CI workflow to turn green on HEAD;
    - creates the GitHub Release and uploads the 7z asset;
    - downloads the public asset back and verifies size + SHA256.

GitHub token is read from `git credential fill` (GCM); it is never printed.
Assets and build outputs stay under build/ (ignored by Git).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_localization import UUID, resolve_divine  # noqa: E402

REPO = "Hron-4ik/AutoLoot"
API = "https://api.github.com"
PAK_NAME = f"AutoLoot_{UUID}.pak"
PAK_PATH = os.path.join(ROOT, "build", PAK_NAME)
README_PATH = os.path.join(ROOT, "README.md")
CHANGELOG_PATH = os.path.join(ROOT, "CHANGELOG.md")
DEFAULT_SEVENZIP = r"C:\Program Files\7-Zip\7z.exe"
CI_WORKFLOW = "Validate Mod"


def run(cmd: list[str], cwd: str = ROOT, check: bool = True, capture: bool = True):
    proc = subprocess.run(
        cmd,
        cwd=cwd,
        text=True,
        encoding="utf-8",
        errors="replace",
        capture_output=capture,
    )
    if check and proc.returncode != 0:
        if capture:
            sys.stderr.write(proc.stdout or "")
            sys.stderr.write(proc.stderr or "")
        raise SystemExit(f"Command failed ({proc.returncode}): {' '.join(cmd)}")
    return proc


def git(*args: str, check: bool = True) -> str:
    return run(["git", *args], check=check).stdout.strip()


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def detect_version() -> str:
    with open(README_PATH, "r", encoding="utf-8") as handle:
        text = handle.read()
    match = re.search(r"Current public version:\s*\*\*([0-9]+(?:\.[0-9]+)*)\*\*", text)
    if not match:
        raise SystemExit(
            "Could not find 'Current public version: **X.Y**' in README.md"
        )
    return match.group(1)


def changelog_body(version: str) -> str:
    if not os.path.isfile(CHANGELOG_PATH):
        return ""
    with open(CHANGELOG_PATH, "r", encoding="utf-8") as handle:
        text = handle.read()
    match = re.search(
        rf"^##\s+{re.escape(version)}\s*$\n*(.*?)(?=^##\s|\Z)",
        text,
        flags=re.MULTILINE | re.DOTALL,
    )
    if not match:
        return ""
    return match.group(1).strip()


def get_token() -> str:
    proc = subprocess.run(
        ["git", "credential", "fill"],
        cwd=ROOT,
        input="protocol=https\nhost=github.com\n\n",
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        raise SystemExit(
            "git credential fill failed; configure a GitHub credential helper first"
        )
    for line in proc.stdout.splitlines():
        if line.startswith("password="):
            token = line[len("password=") :].strip()
            if token:
                return token
    raise SystemExit("No GitHub password/token found in git credential fill output")


def api_request(
    token: str,
    method: str,
    url: str,
    payload: dict | None = None,
    raw_body: bytes | None = None,
    content_type: str | None = None,
):
    headers = {
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "AutoLoot-release-script",
    }
    if content_type:
        headers["Content-Type"] = content_type
    data = None
    if raw_body is not None:
        data = raw_body
    elif payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers.setdefault("Content-Type", "application/json")
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            body = resp.read()
            return resp.status, (json.loads(body) if body else None)
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        return exc.code, body


def resolve_sevenzip(explicit: str | None) -> str:
    candidates = [explicit] if explicit else []
    candidates += [
        DEFAULT_SEVENZIP,
        shutil.which("7z"),
        shutil.which("7zz"),
        shutil.which("7za"),
    ]
    for path in candidates:
        if path and os.path.isfile(path):
            return path
    raise SystemExit("7-Zip not found; pass --sevenzip <path-to-7z.exe>")


def resolve_divine_release(explicit: str | None) -> str:
    divine = resolve_divine(explicit)
    if divine and os.path.isfile(divine):
        return divine
    candidates = [
        os.path.expanduser(r"~\Downloads\lsLib\Tools\Divine.exe"),
        r"D:\Truehard\tools\LsLib\Tools\Divine.exe",
    ]
    for path in candidates:
        if os.path.isfile(path):
            return path
    raise SystemExit(
        "Divine.exe not found; pass --divine, set DIVINE_EXE, or put it on PATH"
    )


def ensure_clean_tracked_tree() -> None:
    dirty = git("status", "--porcelain", "--untracked-files=no")
    if dirty:
        raise SystemExit(
            "Tracked files have uncommitted changes; commit first (auto-push hook pushes main):\n"
            + dirty
        )


def tag_exists_locally(tag: str) -> bool:
    return (
        run(
            ["git", "rev-parse", "--verify", "--quiet", f"refs/tags/{tag}"], check=False
        ).returncode
        == 0
    )


def remote_tag_sha(tag: str) -> str:
    out = git("ls-remote", "--tags", "origin", f"refs/tags/{tag}")
    if not out:
        return ""
    return out.split()[0]


def wait_for_ci(token: str, sha: str, timeout: float) -> None:
    end = time.time() + timeout
    last_state = "no run yet"
    while time.time() < end:
        status, data = api_request(
            token,
            "GET",
            f"{API}/repos/{REPO}/actions/runs?head_sha={sha}&per_page=20",
        )
        if status == 200 and isinstance(data, dict):
            runs = [
                r for r in data.get("workflow_runs", []) if r.get("name") == CI_WORKFLOW
            ]
            if runs:
                run_info = sorted(runs, key=lambda r: r.get("created_at", ""))[-1]
                state = f"{run_info.get('status')}/{run_info.get('conclusion')}"
                if state != last_state:
                    print(f"CI: {state} ({run_info.get('html_url')})")
                    last_state = state
                if run_info.get("status") == "completed":
                    if run_info.get("conclusion") == "success":
                        return
                    raise SystemExit(
                        f"CI workflow '{CI_WORKFLOW}' failed: {run_info.get('html_url')}"
                    )
        time.sleep(8)
    raise SystemExit(
        f"Timed out waiting for CI on {sha[:12]} (last state: {last_state})"
    )


def release_body(
    version: str, pak_size: int, pak_sha: str, archive_name: str, archive_sha: str
) -> str:
    notes = changelog_body(version)
    parts: list[str] = []
    if notes:
        parts.append(notes)
    parts.append(
        "\n".join(
            [
                "## Package",
                f"- Asset: `{archive_name}` (SHA256 `{archive_sha}`)",
                f"- `{PAK_NAME}`: {pak_size} bytes (SHA256 `{pak_sha}`)",
            ]
        )
    )
    return f"AutoLoot {version}\n\n" + "\n\n".join(parts)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "--version", default=None, help="version override (default: from README.md)"
    )
    parser.add_argument("--divine", default=None, help="path to LSLib Divine.exe")
    parser.add_argument("--sevenzip", default=None, help="path to 7z.exe")
    parser.add_argument("--skip-wait", action="store_true", help="do not wait for CI")
    parser.add_argument(
        "--ci-timeout", type=float, default=900.0, help="CI wait timeout in seconds"
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="validate/build/package and print the plan; no git push, tag, or release",
    )
    args = parser.parse_args(argv)

    os.chdir(ROOT)
    version = args.version or detect_version()
    tag = f"v{version}"
    archive_name = f"AutoLoot-{version}.7z"
    archive_path = os.path.join(ROOT, "build", "release", archive_name)
    print(f"Version: {version} (tag {tag})")

    ensure_clean_tracked_tree()
    sha = git("rev-parse", "HEAD")
    print(f"HEAD:    {sha}")

    divine = resolve_divine_release(args.divine)
    print(f"Divine:  {divine}")

    run(
        [
            sys.executable,
            os.path.join(ROOT, "tools", "validate.py"),
            "--divine",
            divine,
        ],
        capture=False,
    )
    run(
        [
            sys.executable,
            os.path.join(ROOT, "tools", "build_pak.py"),
            "--divine",
            divine,
            "--skip-validate",
        ],
        capture=False,
    )

    sevenzip = resolve_sevenzip(args.sevenzip)
    os.makedirs(os.path.dirname(archive_path), exist_ok=True)
    tmp_archive = archive_path + ".tmp.7z"
    if os.path.exists(tmp_archive):
        os.remove(tmp_archive)
    proc = run(
        [sevenzip, "a", "-t7z", "-mx=9", tmp_archive, PAK_PATH, README_PATH],
        check=False,
        capture=True,
    )
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout or "")
        sys.stderr.write(proc.stderr or "")
        raise SystemExit("7-Zip failed to create the release archive")
    os.replace(tmp_archive, archive_path)

    pak_size = os.path.getsize(PAK_PATH)
    pak_sha = sha256_file(PAK_PATH)
    archive_size = os.path.getsize(archive_path)
    archive_sha = sha256_file(archive_path)
    print(f"PAK:     {PAK_PATH} ({pak_size} bytes, SHA256 {pak_sha})")
    print(f"Archive: {archive_path} ({archive_size} bytes, SHA256 {archive_sha})")

    if args.dry_run:
        print("Dry run: skipping git push, tag, CI wait, and GitHub Release.")
        return 0

    # Ensure main and tag are on the remote at HEAD.
    branch = git("symbolic-ref", "--quiet", "--short", "HEAD", check=False)
    if branch != "main":
        raise SystemExit(
            f"Release must be cut from main (current branch: {branch or 'detached'})"
        )
    run(["git", "push", "origin", "main"], capture=False)
    local_tag_sha = (
        git("rev-parse", f"refs/tags/{tag}") if tag_exists_locally(tag) else ""
    )
    if local_tag_sha and local_tag_sha != sha:
        raise SystemExit(
            f"Tag {tag} already points to {local_tag_sha[:12]}, not HEAD {sha[:12]}"
        )
    if not local_tag_sha:
        run(["git", "tag", tag, sha], capture=False)
    if remote_tag_sha(tag) != sha:
        run(["git", "push", "origin", f"refs/tags/{tag}"], capture=False)
        remote_sha = remote_tag_sha(tag)
        if remote_sha != sha:
            raise SystemExit(
                f"Remote tag {tag} is {remote_sha[:12]}, expected {sha[:12]}"
            )

    token = get_token()

    if not args.skip_wait:
        wait_for_ci(token, sha, args.ci_timeout)

    status, existing = api_request(
        token, "GET", f"{API}/repos/{REPO}/releases/tags/{tag}"
    )
    release = None
    if status == 200 and isinstance(existing, dict):
        release = existing
        print(f"Release {tag} already exists: {release.get('html_url')}")
    elif status != 404:
        raise SystemExit(
            f"Unexpected GitHub API response while checking release: {status} {existing}"
        )
    else:
        body = release_body(version, pak_size, pak_sha, archive_name, archive_sha)
        status, created = api_request(
            token,
            "POST",
            f"{API}/repos/{REPO}/releases",
            payload={
                "tag_name": tag,
                "target_commitish": sha,
                "name": f"AutoLoot {version}",
                "body": body,
                "draft": False,
                "prerelease": False,
            },
        )
        if status != 201:
            raise SystemExit(f"Failed to create release: HTTP {status} {created}")
        release = created
        print(f"Created release: {release.get('html_url')}")

    release_id = release["id"]
    status, assets = api_request(
        token, "GET", f"{API}/repos/{REPO}/releases/{release_id}/assets?per_page=100"
    )
    if status != 200 or not isinstance(assets, list):
        raise SystemExit(f"Failed to list release assets: HTTP {status} {assets}")
    existing_asset = next((a for a in assets if a.get("name") == archive_name), None)
    if existing_asset is None:
        with open(archive_path, "rb") as handle:
            raw = handle.read()
        status, uploaded = api_request(
            token,
            "POST",
            f"https://uploads.github.com/repos/{REPO}/releases/{release_id}/assets?name={urllib.parse.quote(archive_name)}",
            raw_body=raw,
            content_type="application/octet-stream",
        )
        if status != 201:
            raise SystemExit(f"Failed to upload asset: HTTP {status} {uploaded}")
        print(f"Uploaded asset: {uploaded.get('browser_download_url')}")
    elif existing_asset.get("size") != archive_size:
        raise SystemExit(
            f"Release asset {archive_name} already exists with size {existing_asset.get('size')}, "
            f"expected {archive_size}; refusing to overwrite"
        )
    else:
        print(f"Asset already present: {existing_asset.get('browser_download_url')}")

    # Public verification: fetch release page and download the asset.
    req = urllib.request.Request(
        release["html_url"], headers={"User-Agent": "AutoLoot-release-script"}
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        if resp.status != 200:
            raise SystemExit(f"Public release page returned HTTP {resp.status}")

    status, latest_assets = api_request(
        token, "GET", f"{API}/repos/{REPO}/releases/{release_id}/assets?per_page=100"
    )
    asset_info = next((a for a in latest_assets if a.get("name") == archive_name), None)
    if not asset_info:
        raise SystemExit("Uploaded asset is not listed on the release")
    download_url = asset_info["browser_download_url"]
    fd, tmp_download = tempfile.mkstemp(prefix="autoloot-release-", suffix=".7z")
    os.close(fd)
    try:
        with (
            urllib.request.urlopen(
                urllib.request.Request(
                    download_url, headers={"User-Agent": "AutoLoot-release-script"}
                ),
                timeout=120,
            ) as resp,
            open(tmp_download, "wb") as out,
        ):
            shutil.copyfileobj(resp, out)
        downloaded_size = os.path.getsize(tmp_download)
        downloaded_sha = sha256_file(tmp_download)
    finally:
        if os.path.exists(tmp_download):
            os.remove(tmp_download)
    if downloaded_size != archive_size or downloaded_sha != archive_sha:
        raise SystemExit(
            f"Downloaded asset mismatch: size {downloaded_size}/{archive_size}, "
            f"SHA256 {downloaded_sha}/{archive_sha}"
        )
    print(
        f"Verified public asset: {download_url} ({downloaded_size} bytes, SHA256 {downloaded_sha})"
    )
    print(f"Release URL: {release['html_url']}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
