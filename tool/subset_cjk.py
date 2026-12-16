"""Subset Noto Sans SC to the characters a chat UI actually needs.

Usage: python subset_cjk.py <variable-font.ttf> <output-dir>
"""

import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont


def charset(repo_root: Path | None = None) -> str:
    chars = set()
    # GB2312 Level-1 (rows 16-55 -> 0xB0..0xD7, 3,755 most common simplified
    # hanzi, covering 99.9%+ of everyday Chinese text) keeps the bundled font
    # ~1.1 MiB raw (~0.65 MiB gzip) instead of 2.2 MiB; rarer characters fall
    # back cleanly to OS/browser CJK fonts.
    for lead in range(0xB0, 0xD8):
        max_trail = 0xFA if lead == 0xD7 else 0xFF
        for trail in range(0xA1, max_trail):
            try:
                chars.add(bytes([lead, trail]).decode("gb2312"))
            except UnicodeDecodeError:
                pass
    chars |= {chr(c) for c in range(0x20, 0x7F)}
    chars |= set("，。、；：？！“”‘’（）《》【】…—·～￥　°±×÷≈≠≤≥→←↑↓●○■□◆◇★☆")
    # Guarantee every glyph used in det's own Chinese UI localization is included.
    if repo_root is not None:
        arb = repo_root / "app/lib/l10n/app_zh.arb"
        if arb.is_file():
            chars |= set(arb.read_text(encoding="utf-8"))
    return "".join(sorted(chars))


def main() -> None:
    source = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    repo_root = Path(__file__).resolve().parent.parent
    text = charset(repo_root)

    for weight in (400,):
        font = TTFont(source)
        instance = (
            instantiateVariableFont(font, {"wght": weight})
            if "fvar" in font
            else font
        )
        options = subset.Options()
        options.layout_features = ["*"]
        options.name_IDs = ["*"]
        options.notdef_outline = True
        subsetter = subset.Subsetter(options=options)
        subsetter.populate(text=text)
        subsetter.subset(instance)
        target = out_dir / f"NotoSansSC-{weight}.ttf"
        instance.recalcTimestamp = False
        instance.save(target)
        print(f"{target} ({target.stat().st_size / 1024 / 1024:.2f} MiB)")


if __name__ == "__main__":
    main()
