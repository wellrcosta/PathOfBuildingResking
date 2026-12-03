#!/usr/bin/env python3
"""Builds assets/fonts/Inter-*.ttf, the reskin's UI fonts, from Inter's release files.

The host's TrueType renderer does not apply OpenType features, so Inter's tabular figures
(tnum) are made the default digits: numbers keep their width when values change. The fonts
are then cut down to the Latin, punctuation and symbol ranges the UI uses.

Needs fontTools (pip install fonttools).
Usage: scripts/gen_ui_fonts.py <dir with Inter-Regular.ttf and Inter-SemiBold.ttf>
"""

import sys
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

WEIGHTS = ["Regular", "SemiBold"]
UNICODES = (
    "U+0020-024F,U+02B0-036F,U+2000-206F,U+20A0-20CF,U+2100-23FF,"
    "U+25A0-25FF,U+2600-26FF,U+2700-27BF"
)


def tabular_digits(font):
    """Points the cmap's default figures at their tnum alternates."""
    gsub = font["GSUB"].table
    mapping = {}
    for record in gsub.FeatureList.FeatureRecord:
        if record.FeatureTag != "tnum":
            continue
        for index in record.Feature.LookupListIndex:
            for table in gsub.LookupList.Lookup[index].SubTable:
                table = getattr(table, "ExtSubTable", table)
                mapping.update(getattr(table, "mapping", None) or {})
    for cmap in font["cmap"].tables:
        for code, glyph in list(cmap.cmap.items()):
            if glyph in mapping:
                cmap.cmap[code] = mapping[glyph]


def main():
    source = Path(sys.argv[1])
    target = Path(__file__).resolve().parent.parent / "assets" / "fonts"
    for weight in WEIGHTS:
        font = TTFont(source / f"Inter-{weight}.ttf")
        tabular_digits(font)
        options = subset.Options()
        options.layout_features = []
        subsetter = subset.Subsetter(options)
        subsetter.populate(unicodes=subset.parse_unicodes(UNICODES))
        subsetter.subset(font)
        font.save(target / f"Inter-{weight}.ttf")
        print("wrote", target / f"Inter-{weight}.ttf")


if __name__ == "__main__":
    main()
