#!/usr/bin/env python3
"""Verifies that documentation claims match actual build artifacts, code
implementations, and workflow supply-chain invariants.

Prevents documentation drift:
  - Web Wasm claims require BOTH an explicit `flutter build web ... --wasm`
    command in CI AND (when `--web-build-dir` is passed in the `build web` job)
    an actual compiled `main.dart.wasm` artifact on disk.
  - MatrixRTC / MSC4143 `✅` claims require BOTH `livekit_client` in
    `pubspec.yaml` AND real native track rendering (`VideoTrackRenderer` /
    `Track`) inside `group_call_page.dart`.
  - Mutable `latest` links are rejected unless a `latest` snapshot job exists.
  - Local Markdown links across README/CONTRIBUTING/SECURITY/docs must exist.
  - External GitHub Actions must be pinned to 40-char commit SHAs.

Usage:
  python3 scripts/check-claims.py --require-pinned-actions
  python3 scripts/check-claims.py --web-build-dir app/build/web
  python3 scripts/check-claims.py --self-test
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

HEX_SHA40_RE = re.compile(r"^[0-9a-f]{40}$")
HEX_SHA64_RE = re.compile(r"^[0-9a-f]{64}$")
USES_RE = re.compile(r"^\s*-?\s*uses:\s*([^\s#]+)", re.MULTILINE)
MD_LINK_RE = re.compile(r"\[[^\]]*\]\(([^)]+)\)")
IMG_SRC_RE = re.compile(r'<img\b[^>]*\bsrc=["\']([^"\']+)["\']', re.IGNORECASE)
PUBSPEC_VERSION_RE = re.compile(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)(?:\+[0-9]+)?\s*$", re.MULTILINE)
APP_DET_VERSION_RE = re.compile(r"const\s+String\s+detVersion\s*=\s*['\"]([^'\"]+)['\"]\s*;")
CHANGELOG_TOP_VERSION_RE = re.compile(r"^##\s+\[([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)\]", re.MULTILINE)
FLUTTER_BUILD_WEB_RE = re.compile(r"flutter\s+build\s+web\b[^\n]*")
LIVEKIT_RENDER_RE = re.compile(
    r"package:livekit_client/|VideoTrackRenderer|RemoteVideoTrack|LocalVideoTrack"
)
EXPECTED_RELEASE_ASSETS = (
    "det-android-arm64.apk",
    "det-android-armeabi-v7a.apk",
    "det-android-x86_64.apk",
    "det-android.apk",
    "det-linux-x64.tar.gz",
    "det-windows-x64.zip",
    "det-web.zip",
    "SHA256SUMS",
)


def _has_dart2wasm_build_command(build_yml: str) -> bool:
    for match in FLUTTER_BUILD_WEB_RE.finditer(build_yml):
        cmd = match.group(0)
        if re.search(r"(^|\s)--wasm(\s|$)", cmd):
            return True
    return False


def check_web_wasm_claims(
    build_yml: str,
    readme: str,
    arch_doc: str,
    web_build_dir: pathlib.Path | None = None,
) -> list[str]:
    errors: list[str] = []
    if web_build_dir is not None:
        has_wasm_artifact = (web_build_dir / "main.dart.wasm").is_file()
        evidence = f"`{web_build_dir}/main.dart.wasm` is absent in built web bundle"
    else:
        has_wasm_artifact = _has_dart2wasm_build_command(build_yml)
        evidence = "build.yml does not invoke `flutter build web` with `--wasm`"

    if has_wasm_artifact:
        return errors

    for label, text in (("README.md", readme), ("docs/architecture.md", arch_doc)):
        if re.search(r"Web\s*\(Wasm\)", text, re.IGNORECASE):
            errors.append(f"{label}: advertises `Web (Wasm)` while {evidence}")
        if re.search(r"\bskwasm\b", text, re.IGNORECASE):
            errors.append(f"{label}: claims `skwasm` while {evidence}")
    return errors


def check_matrix_rtc_claims(
    pubspec: str,
    group_call_source: str,
    parity_doc: str,
    protocol_doc: str,
) -> list[str]:
    errors: list[str] = []
    has_livekit_dep = bool(re.search(r"^\s+livekit_client:", pubspec, re.MULTILINE))
    has_native_renderer = bool(LIVEKIT_RENDER_RE.search(group_call_source))
    if has_livekit_dep and has_native_renderer:
        return errors

    for label, text in (
        ("docs/cinny-parity.md", parity_doc),
        ("docs/protocol-support.md", protocol_doc),
    ):
        for idx, line in enumerate(text.splitlines(), start=1):
            if ("MatrixRTC" in line or "MSC4143" in line) and "| ✅ |" in line:
                errors.append(
                    f"{label}:{idx}: marks MatrixRTC/MSC4143 as ✅ without both `livekit_client` dependency and native track rendering in `group_call_page.dart` (must be 🟡)"
                )
    return errors


def check_latest_snapshot_claims(build_yml: str, readme: str) -> list[str]:
    errors: list[str] = []
    has_mutable_latest = "tag_name: latest" in build_yml
    if not has_mutable_latest and "/releases/tag/latest" in readme:
        errors.append(
            "README.md: links to `/releases/tag/latest` but build.yml no longer publishes a mutable `latest` snapshot"
        )
    return errors


def check_pinned_actions(workflow_text: str, label: str) -> list[str]:
    errors: list[str] = []
    for match in USES_RE.finditer(workflow_text):
        ref = match.group(1).strip()
        if ref.startswith("./") or ref.startswith("docker://"):
            continue
        if "@" not in ref:
            errors.append(f"{label}: action `{ref}` is missing a commit SHA pin")
            continue
        _, version = ref.rsplit("@", 1)
        if not HEX_SHA40_RE.match(version):
            errors.append(
                f"{label}: action `{ref}` must be pinned to a 40-char commit SHA (not `{version}`)"
            )
    return errors


def check_version_consistency(
    pubspec: str,
    app_dart: str,
    changelog: str,
    expected_tag: str | None = None,
) -> list[str]:
    errors: list[str] = []
    pub_m = PUBSPEC_VERSION_RE.search(pubspec)
    app_m = APP_DET_VERSION_RE.search(app_dart)
    chg_m = CHANGELOG_TOP_VERSION_RE.search(changelog)

    if not pub_m:
        errors.append("app/pubspec.yaml: missing semver `version:` field")
    if not app_m:
        errors.append("app/lib/app.dart: missing `const String detVersion = ...;`")
    if not chg_m:
        errors.append("CHANGELOG.md: missing top `## [X.Y.Z]` release heading")
    if errors:
        return errors

    pub_v = pub_m.group(1)
    app_v = app_m.group(1)
    chg_v = chg_m.group(1)
    if pub_v != app_v:
        errors.append(
            f"version mismatch: app/pubspec.yaml has `{pub_v}` but app/lib/app.dart `detVersion` has `{app_v}`"
        )
    if pub_v != chg_v:
        errors.append(
            f"version mismatch: app/pubspec.yaml has `{pub_v}` but top CHANGELOG.md heading is `[{chg_v}]`"
        )
    if expected_tag:
        clean_tag = expected_tag.strip()
        if clean_tag.startswith(("v", "V")):
            clean_tag = clean_tag[1:]
        if clean_tag != pub_v:
            errors.append(
                f"tag mismatch: git tag `{expected_tag}` does not match app/pubspec.yaml `{pub_v}`"
            )
    return errors


def check_release_assets(release_dir: pathlib.Path) -> list[str]:
    errors: list[str] = []
    if not release_dir.is_dir():
        return [f"release asset directory `{release_dir}` does not exist"]
    for name in EXPECTED_RELEASE_ASSETS:
        asset = release_dir / name
        if not asset.is_file():
            errors.append(f"release dir `{release_dir}` is missing `{name}`")
        elif asset.stat().st_size == 0:
            errors.append(f"release asset `{name}` is empty (0 bytes)")

    sums_file = release_dir / "SHA256SUMS"
    if sums_file.is_file():
        recorded: dict[str, str] = {}
        for idx, line in enumerate(sums_file.read_text(encoding="utf-8").splitlines(), start=1):
            stripped = line.strip()
            if not stripped:
                continue
            parts = stripped.split(None, 1)
            if len(parts) != 2 or not HEX_SHA64_RE.match(parts[0].lower()):
                errors.append(f"SHA256SUMS:{idx}: malformed checksum entry `{stripped}`")
                continue
            recorded[parts[1].lstrip("*")] = parts[0].lower()
        for name in EXPECTED_RELEASE_ASSETS:
            if name == "SHA256SUMS":
                continue
            if name not in recorded:
                errors.append(f"SHA256SUMS: missing checksum entry for `{name}`")
    return errors


def check_markdown_links(repo_root: pathlib.Path) -> list[str]:
    errors: list[str] = []
    md_files = [
        repo_root / "README.md",
        repo_root / "CONTRIBUTING.md",
        repo_root / "SECURITY.md",
        *sorted((repo_root / "docs").glob("*.md")),
    ]
    for md in md_files:
        if not md.exists():
            continue
        text = md.read_text(encoding="utf-8")
        targets = [m.group(1).strip() for m in MD_LINK_RE.finditer(text)]
        targets.extend(m.group(1).strip() for m in IMG_SRC_RE.finditer(text))
        for raw_target in targets:
            if not raw_target or raw_target.startswith(
                ("http://", "https://", "mailto:", "#")
            ):
                continue
            path_only = raw_target.split("#", 1)[0]
            if not path_only:
                continue
            resolved = (md.parent / path_only).resolve()
            if not resolved.exists():
                rel = md.relative_to(repo_root)
                errors.append(f"{rel}: broken local link `{raw_target}`")
    return errors


def run_self_test() -> int:
    import tempfile

    # Default `flutter build web --release` (even WITHOUT --no-wasm-dry-run)
    # still compiles JS, so claiming Web (Wasm) / skwasm MUST fail.
    assert check_web_wasm_claims("flutter build web --release", "Web (Wasm)", "") != []
    assert check_web_wasm_claims("flutter build web --release", "uses skwasm", "") != []
    assert check_web_wasm_claims("flutter build web --wasm --release", "Web (Wasm)", "") == []
    assert check_web_wasm_claims("flutter build web --no-wasm-dry-run", "Web CanvasKit", "") == []

    # Built artifact directory check: missing main.dart.wasm must reject Wasm claims
    with tempfile.TemporaryDirectory() as td:
        web_dir = pathlib.Path(td)
        (web_dir / "main.dart.js").write_text("// js", encoding="utf-8")
        assert check_web_wasm_claims("", "Web (Wasm)", "", web_build_dir=web_dir) != []
        (web_dir / "main.dart.wasm").write_bytes(b"\x00asm")
        assert check_web_wasm_claims("", "Web (Wasm)", "", web_build_dir=web_dir) == []

    # Adding `livekit_client:` to pubspec alone without track rendering MUST still fail
    assert (
        check_matrix_rtc_claims(
            "dependencies:\n  livekit_client: ^2.0.0\n",
            "launchUrl(elementCallUri);",
            "| MatrixRTC | ✅ |",
            "",
        )
        != []
    )
    assert (
        check_matrix_rtc_claims(
            "dependencies:\n  livekit_client: ^2.0.0\n",
            "import 'package:livekit_client/livekit_client.dart'; VideoTrackRenderer(track);",
            "| MatrixRTC | ✅ |",
            "",
        )
        == []
    )
    assert (
        check_matrix_rtc_claims(
            "dependencies:\n  matrix: ^19.0.0\n",
            "launchUrl(elementCallUri);",
            "| MatrixRTC | 🟡 |",
            "",
        )
        == []
    )

    assert check_pinned_actions("      - uses: actions/checkout@v7\n", "build.yml") != []
    assert (
        check_pinned_actions(
            "      - uses: actions/checkout@de0fac2e4500dabe0009e67214ff5f5447ce83dd # v7\n",
            "build.yml",
        )
        == []
    )

    # Version consistency gate (pubspec == detVersion == CHANGELOG == tag)
    assert (
        check_version_consistency(
            "version: 0.4.5+112\n",
            "const String detVersion = '0.4.5';\n",
            "## [0.4.5] - 2026-12-16\n",
            expected_tag="v0.4.5",
        )
        == []
    )
    assert (
        check_version_consistency(
            "version: 0.4.5+112\n",
            "const String detVersion = '0.4.4';\n",
            "## [0.4.5] - 2026-12-16\n",
        )
        != []
    )
    assert (
        check_version_consistency(
            "version: 0.4.5+112\n",
            "const String detVersion = '0.4.5';\n",
            "## [0.4.5] - 2026-12-16\n",
            expected_tag="v0.4.9",
        )
        != []
    )

    # Release asset completeness & SHA256SUMS gate
    with tempfile.TemporaryDirectory() as td:
        dist = pathlib.Path(td)
        assert check_release_assets(dist) != []
        sums_lines = []
        for name in EXPECTED_RELEASE_ASSETS:
            if name == "SHA256SUMS":
                continue
            (dist / name).write_bytes(b"payload")
            sums_lines.append(f"{'a' * 64}  {name}")
        (dist / "SHA256SUMS").write_text("\n".join(sums_lines) + "\n", encoding="utf-8")
        assert check_release_assets(dist) == []
        (dist / "det-web.zip").unlink()
        assert check_release_assets(dist) != []

    print("check-claims: self-test passed")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Verify doc claims against built artifacts, code, and workflows."
    )
    parser.add_argument("--root", default=".", help="Repository root path")
    parser.add_argument(
        "--web-build-dir",
        help="Path to built Flutter web bundle (verifies main.dart.wasm artifact on disk)",
    )
    parser.add_argument(
        "--release-dir",
        help="Path to staged release asset directory (verifies all expected artifacts and SHA256SUMS)",
    )
    parser.add_argument(
        "--tag",
        help="Optional release git tag (e.g. v0.4.5) to verify against pubspec.yaml, app.dart, and CHANGELOG.md",
    )
    parser.add_argument(
        "--require-pinned-actions",
        action="store_true",
        help="Fail if any workflow uses a non-SHA-pinned GitHub Action",
    )
    parser.add_argument("--self-test", action="store_true", help="Run internal unit self-tests")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    root = pathlib.Path(args.root).resolve()
    build_yml = (root / ".github/workflows/build.yml").read_text(encoding="utf-8")
    readme = (root / "README.md").read_text(encoding="utf-8")
    arch_doc = (root / "docs/architecture.md").read_text(encoding="utf-8")
    pubspec = (root / "app/pubspec.yaml").read_text(encoding="utf-8")
    app_dart = (root / "app/lib/app.dart").read_text(encoding="utf-8")
    changelog = (root / "CHANGELOG.md").read_text(encoding="utf-8")
    group_call_src = (
        root / "app/lib/features/chat/group_call_page.dart"
    ).read_text(encoding="utf-8")
    parity_doc = (root / "docs/cinny-parity.md").read_text(encoding="utf-8")
    protocol_doc = (root / "docs/protocol-support.md").read_text(encoding="utf-8")
    web_dir = pathlib.Path(args.web_build_dir).resolve() if args.web_build_dir else None
    release_dir = pathlib.Path(args.release_dir).resolve() if args.release_dir else None

    errors: list[str] = []
    errors.extend(
        check_version_consistency(
            pubspec, app_dart, changelog, expected_tag=args.tag
        )
    )
    errors.extend(
        check_web_wasm_claims(build_yml, readme, arch_doc, web_build_dir=web_dir)
    )
    errors.extend(
        check_matrix_rtc_claims(pubspec, group_call_src, parity_doc, protocol_doc)
    )
    errors.extend(check_latest_snapshot_claims(build_yml, readme))
    errors.extend(check_markdown_links(root))
    if release_dir is not None:
        errors.extend(check_release_assets(release_dir))
    if args.require_pinned_actions:
        for wf in sorted((root / ".github/workflows").glob("*.yml")):
            errors.extend(
                check_pinned_actions(
                    wf.read_text(encoding="utf-8"),
                    str(wf.relative_to(root)),
                )
            )

    if errors:
        print(
            f"ERROR: check-claims found {len(errors)} drift/integrity issue(s):",
            file=sys.stderr,
        )
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    scope = f"web bundle `{web_dir}`" if web_dir else "docs, code, links, and workflows"
    print(f"check-claims: clean ({scope} verified)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
