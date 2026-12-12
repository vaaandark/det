#!/usr/bin/env python3
"""Parse Flutter LCOV coverage, emit per-layer reports, and enforce CI gates.

Excludes generated localization files and non-VM conditional platform stubs
(`*_web.dart`, `*_stub.dart`, `main.dart`) so coverage reflects testable
application code accurately.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
import tempfile
from collections import defaultdict
from dataclasses import dataclass


EXCLUDED_PATTERNS = (
    re.compile(r"(^|/)l10n/app_localizations.*\.dart$"),
    re.compile(r"_web\.dart$"),
    re.compile(r"_stub\.dart$"),
    re.compile(r"(^|/)main\.dart$"),
)


@dataclass
class FileCoverage:
    path: str
    found: int = 0
    hit: int = 0

    @property
    def pct(self) -> float:
        return (self.hit / self.found * 100.0) if self.found else 100.0


def normalize_path(raw: str) -> str:
    norm = raw.replace("\\", "/")
    marker = "/lib/"
    if marker in norm:
        return norm.split(marker, 1)[1]
    if norm.startswith("lib/"):
        return norm[4:]
    return norm


def is_excluded(rel_path: str) -> bool:
    return any(p.search(rel_path) for p in EXCLUDED_PATTERNS)


def layer_of(rel_path: str) -> str:
    parts = rel_path.split("/")
    if len(parts) == 1:
        return "app"
    if parts[0] == "features" and len(parts) >= 2:
        return f"features/{parts[1]}"
    return parts[0]


def parse_lcov(lcov_path: str) -> tuple[list[FileCoverage], int]:
    files: dict[str, FileCoverage] = {}
    excluded = 0
    current: FileCoverage | None = None
    seen_da: dict[str, dict[int, int]] = {}

    with open(lcov_path, "r", encoding="utf-8") as fh:
        for raw_line in fh:
            line = raw_line.strip()
            if line.startswith("SF:"):
                rel = normalize_path(line[3:])
                if is_excluded(rel):
                    excluded += 1
                    current = None
                else:
                    current = files.setdefault(rel, FileCoverage(path=rel))
                    seen_da.setdefault(rel, {})
            elif line.startswith("DA:") and current is not None:
                parts = line[3:].split(",")
                if len(parts) >= 2:
                    ln = int(parts[0])
                    hits = int(parts[1])
                    da_map = seen_da[current.path]
                    da_map[ln] = max(da_map.get(ln, 0), hits)
            elif line == "end_of_record":
                current = None

    result: list[FileCoverage] = []
    for rel, fc in sorted(files.items()):
        da_map = seen_da[rel]
        fc.found = len(da_map)
        fc.hit = sum(1 for v in da_map.values() if v > 0)
        if fc.found > 0:
            result.append(fc)
    return result, excluded


def summarize(files: list[FileCoverage]) -> tuple[dict[str, FileCoverage], FileCoverage]:
    layers: dict[str, FileCoverage] = {}
    overall = FileCoverage(path="TOTAL")
    for fc in files:
        layer = layer_of(fc.path)
        agg = layers.setdefault(layer, FileCoverage(path=layer))
        agg.found += fc.found
        agg.hit += fc.hit
        overall.found += fc.found
        overall.hit += fc.hit
    return layers, overall


def format_markdown(
    layers: dict[str, FileCoverage],
    overall: FileCoverage,
    files: list[FileCoverage],
    excluded_count: int,
    module_gates: list[tuple[str, float]] | None = None,
) -> str:
    lines = [
        "## det Test Coverage Report",
        "",
        f"Measured **{len(files)}** source files ({excluded_count} generated/platform-stub records excluded).",
        "",
        "| Layer | Covered Lines | Total Lines | Coverage |",
        "| --- | ---: | ---: | ---: |",
    ]
    for name in sorted(layers.keys()):
        agg = layers[name]
        lines.append(f"| `{name}` | {agg.hit} | {agg.found} | **{agg.pct:.1f}%** |")
    lines.append(
        f"| **TOTAL** | **{overall.hit}** | **{overall.found}** | **{overall.pct:.1f}%** |"
    )

    if module_gates:
        by_path = {f.path: f for f in files}
        lines.extend(
            [
                "",
                "### Critical Module Coverage Gates (Crypto / Sync / Updater / Outbox)",
                "",
                "| Module | Covered / Total | Coverage | Floor | Status |",
                "| --- | ---: | ---: | ---: | :---: |",
            ]
        )
        for mod_path, min_pct in module_gates:
            fc = by_path.get(mod_path)
            if fc is None:
                lines.append(f"| `{mod_path}` | missing | 0.0% | {min_pct:.1f}% | FAIL |")
            else:
                status = "PASS" if fc.pct >= min_pct else "FAIL"
                lines.append(
                    f"| `{mod_path}` | {fc.hit} / {fc.found} | **{fc.pct:.1f}%** | {min_pct:.1f}% | {status} |"
                )

    lowest = sorted(
        [f for f in files if f.found >= 50],
        key=lambda f: (f.pct, -f.found),
    )[:15]
    if lowest:
        lines.extend(
            [
                "",
                "### Lowest-Covered Modules (>= 50 executable lines)",
                "",
                "| Module | Covered / Total | Coverage |",
                "| --- | ---: | ---: |",
            ]
        )
        for fc in lowest:
            lines.append(f"| `{fc.path}` | {fc.hit} / {fc.found} | {fc.pct:.1f}% |")
    lines.append("")
    return "\n".join(lines)


def parse_module_gates(raw_specs: list[str]) -> list[tuple[str, float]]:
    gates: list[tuple[str, float]] = []
    for spec in raw_specs:
        if "=" not in spec:
            raise ValueError(f"Invalid --min-module spec '{spec}' (expected path=percent)")
        path, pct_str = spec.split("=", 1)
        gates.append((normalize_path(path.strip()), float(pct_str.strip())))
    return gates


def run_self_test() -> int:
    sample = """\
SF:lib/core/sliding_sync.dart
DA:1,1
DA:2,1
DA:3,0
DA:4,2
end_of_record
SF:lib/ui/format.dart
DA:10,1
DA:11,1
end_of_record
SF:lib/l10n/app_localizations_en.dart
DA:1,0
end_of_record
SF:lib/core/push_service_stub.dart
DA:1,0
end_of_record
"""
    with tempfile.NamedTemporaryFile("w", suffix=".info", delete=False) as tf:
        tf.write(sample)
        tmp = tf.name
    try:
        files, excluded = parse_lcov(tmp)
        assert excluded == 2, f"Expected 2 excluded, got {excluded}"
        layers, overall = summarize(files)
        assert layers["core"].hit == 3 and layers["core"].found == 4
        assert layers["ui"].hit == 2 and layers["ui"].found == 2
        assert overall.hit == 5 and overall.found == 6
        md = format_markdown(
            layers,
            overall,
            files,
            excluded,
            module_gates=[("core/sliding_sync.dart", 70.0)],
        )
        assert "83.3%" in md
        assert "Critical Module Coverage Gates" in md
        assert "core/sliding_sync.dart" in md
        assert parse_module_gates(["lib/core/app_lock.dart=70"]) == [("core/app_lock.dart", 70.0)]
        print("check-coverage.py self-test: PASSED")
        return 0
    finally:
        os.unlink(tmp)


def main() -> int:
    parser = argparse.ArgumentParser(description="Analyze LCOV coverage and enforce thresholds")
    parser.add_argument("--lcov", default="app/coverage/lcov.info", help="Path to lcov.info")
    parser.add_argument("--min-overall", type=float, default=0.0, help="Minimum overall line coverage percent")
    parser.add_argument("--min-core", type=float, default=0.0, help="Minimum core/ line coverage percent")
    parser.add_argument("--min-ui", type=float, default=0.0, help="Minimum ui/ line coverage percent")
    parser.add_argument(
        "--min-module",
        action="append",
        default=[],
        help="Critical per-file coverage floor formatted as path=percent (repeatable)",
    )
    parser.add_argument("--self-test", action="store_true", help="Run built-in unit self-test")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not os.path.exists(args.lcov):
        print(f"ERROR: coverage file not found: {args.lcov}", file=sys.stderr)
        return 2

    module_gates = parse_module_gates(args.min_module)
    files, excluded = parse_lcov(args.lcov)
    layers, overall = summarize(files)
    md = format_markdown(layers, overall, files, excluded, module_gates=module_gates)
    print(md)

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with open(summary_path, "a", encoding="utf-8") as sf:
            sf.write(md + "\n")

    failures: list[str] = []
    if overall.pct < args.min_overall:
        failures.append(f"overall {overall.pct:.1f}% < {args.min_overall:.1f}%")
    core_cov = layers.get("core")
    if core_cov and core_cov.pct < args.min_core:
        failures.append(f"core {core_cov.pct:.1f}% < {args.min_core:.1f}%")
    ui_cov = layers.get("ui")
    if ui_cov and ui_cov.pct < args.min_ui:
        failures.append(f"ui {ui_cov.pct:.1f}% < {args.min_ui:.1f}%")

    by_path = {f.path: f for f in files}
    for mod_path, min_pct in module_gates:
        fc = by_path.get(mod_path)
        if fc is None:
            failures.append(f"{mod_path} missing from LCOV (min {min_pct:.1f}%)")
        elif fc.pct < min_pct:
            failures.append(f"{mod_path} {fc.pct:.1f}% < {min_pct:.1f}%")

    if failures:
        print("COVERAGE GATE FAILED: " + ", ".join(failures), file=sys.stderr)
        return 1

    print(
        f"COVERAGE GATE PASSED: overall={overall.pct:.1f}% "
        f"(min {args.min_overall:.1f}%), "
        f"core={(core_cov.pct if core_cov else 0):.1f}% (min {args.min_core:.1f}%), "
        f"ui={(ui_cov.pct if ui_cov else 0):.1f}% (min {args.min_ui:.1f}%)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
