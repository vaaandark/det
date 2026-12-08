"""Subset Noto Sans SC to the characters a chat UI actually needs.

Usage: python subset_cjk.py <variable-font.ttf> <output-dir>
"""

import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont


def charset() -> str:
    chars = set()
    # GB2312 covers 6763 simplified hanzi plus the usual punctuation.
    for lead in range(0xB0, 0xF8):
        for trail in range(0xA1, 0xFF):
            try:
                chars.add(bytes([lead, trail]).decode("gb2312"))
            except UnicodeDecodeError:
                pass
    chars |= {chr(c) for c in range(0x20, 0x7F)}
    chars |= set("，。、；：？！“”‘’（）《》【】…—·～￥　°±×÷≈≠≤≥→←↑↓●○■□◆◇★☆")
    return "".join(sorted(chars))


def main() -> None:
    source = Path(sys.argv[1])
    out_dir = Path(sys.argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)
    text = charset()

    for weight in (400, 500, 600):
        font = TTFont(source)
        instance = instantiateVariableFont(font, {"wght": weight})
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
        print(f"{target} ({target.stat().st_size / 1024 / 1024:.1f} MiB)")


if __name__ == "__main__":
    main()
