"""Converts a TrueType font into a Sklo font module.

    pip install fonttools
    python tools/build_font.py Inter.ttf src/Fonts/InterRegular.luau --axis wght=400 opsz=14

Needs Python 3.14 or newer for compression.zstd.

Binary layout, little endian:
    u16 unitsPerEm, i16 ascent, i16 descent, i16 lineGap, i16 yMax, i16 yMin,
    u16 glyphCount, u32 kernCount
    glyphCount * { u32 codepoint, u16 advance, u32 outlineOffset }   (glyph 0 is the fallback)
    kernCount  * { u16 left, u16 right, i16 adjustment }
    outlines: u8 contours, then per contour u16 points and { i16 x * 2 + onCurve, i16 y }
"""

import argparse
import base64
import struct
from compression import zstd

from fontTools.pens.basePen import DecomposingPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

CHARSETS = {
    "latin": [(0x20, 0x7E), (0xA0, 0xFF), (0x100, 0x17F)],
    "cyrillic": [(0x400, 0x45F), (0x490, 0x491)],
    "symbols": [
        (0x2010, 0x2015), (0x2018, 0x201E), (0x2020, 0x2022), (0x2026, 0x2026), (0x2030, 0x2030),
        (0x2039, 0x203A), (0x20AC, 0x20AC), (0x20B4, 0x20B4), (0x2116, 0x2116), (0x2122, 0x2122),
        (0x2190, 0x2193), (0x2212, 0x2212), (0x221E, 0x221E), (0x2248, 0x2248), (0x2260, 0x2265),
        (0x25CF, 0x25CF), (0x2605, 0x2606), (0x2713, 0x2713),
    ],
}


class ContourPen(DecomposingPen):
    """Collects raw quadratic contours as [(x, y, onCurve)]."""

    def __init__(self, glyph_set):
        super().__init__(glyph_set)
        self.contours = []

    def moveTo(self, pt):
        self.contours.append([(*pt, 1)])

    def lineTo(self, pt):
        self.contours[-1].append((*pt, 1))

    def qCurveTo(self, *points):
        if points[-1] is None:
            self.contours.append([(*p, 0) for p in points[:-1]])
            return
        self.contours[-1].extend((*p, 0) for p in points[:-1])
        self.contours[-1].append((*points[-1], 1))

    def curveTo(self, *_):
        raise SystemExit("Cubic (CFF) outlines are not supported; use a TrueType build of the font")

    def closePath(self):
        contour = self.contours[-1]
        if len(contour) > 1 and contour[0] == contour[-1]:
            contour.pop()

    endPath = closePath


def kerning(font, names):
    """Horizontal pair adjustments from the GPOS kern feature."""
    pairs = {}
    if "GPOS" not in font:
        return pairs
    table = font["GPOS"].table
    lookups = []
    for record in table.FeatureList.FeatureRecord:
        if record.FeatureTag == "kern":
            for index in record.Feature.LookupListIndex:
                if index not in lookups:
                    lookups.append(index)
    for index in lookups:
        handled = {}
        for subtable in table.LookupList.Lookup[index].SubTable:
            if subtable.LookupType == 9:
                subtable = subtable.ExtSubTable
            if subtable.LookupType != 2:
                continue
            coverage = subtable.Coverage.glyphs
            if subtable.Format == 1:
                for left, pair_set in zip(coverage, subtable.PairSet):
                    if left not in names:
                        continue
                    for value in pair_set.PairValueRecord:
                        if value.SecondGlyph in names and value.Value1:
                            handled.setdefault((left, value.SecondGlyph), value.Value1.XAdvance or 0)
            else:
                covered = [g for g in coverage if g in names]
                for left in covered:
                    row = subtable.Class1Record[subtable.ClassDef1.classDefs.get(left, 0)].Class2Record
                    for right in names:
                        value = row[subtable.ClassDef2.classDefs.get(right, 0)].Value1
                        handled.setdefault((left, right), getattr(value, "XAdvance", 0) or 0)
        for pair, value in handled.items():
            pairs[pair] = pairs.get(pair, 0) + value
    return pairs


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("source")
    parser.add_argument("output")
    parser.add_argument("--axis", nargs="*", default=[], help="variable font location, e.g. wght=600 opsz=32")
    parser.add_argument("--charset", nargs="*", default=["latin", "cyrillic", "symbols"], choices=CHARSETS)
    parser.add_argument("--min-kern", type=float, default=0.006, help="ignore kerning below this many em")
    args = parser.parse_args()

    font = TTFont(args.source)
    if args.axis:
        location = {name: float(value) for name, value in (axis.split("=") for axis in args.axis)}
        font = instancer.instantiateVariableFont(font, location)

    cmap, glyph_set = font.getBestCmap(), font.getGlyphSet()
    units, metrics = font["head"].unitsPerEm, font["hmtx"]
    glyphs = [(0, ".notdef")]
    for name in args.charset:
        for first, last in CHARSETS[name]:
            glyphs += [(code, cmap[code]) for code in range(first, last + 1) if code in cmap]

    outlines, records, y_max, y_min = bytearray(), bytearray(), 0, 0
    for code, name in glyphs:
        pen = ContourPen(glyph_set)
        glyph_set[name].draw(pen)
        contours = [c for c in pen.contours if len(c) > 1]
        records += struct.pack("<IHI", code, round(metrics[name][0]), len(outlines))
        outlines += struct.pack("<B", len(contours))
        for contour in contours:
            outlines += struct.pack("<H", len(contour))
            for x, y, on in contour:
                x, y = round(x), round(y)
                outlines += struct.pack("<hh", x * 2 + on, y)
                y_max, y_min = max(y_max, y), min(y_min, y)

    index_of = {}
    for index, (_, name) in enumerate(glyphs):
        index_of.setdefault(name, []).append(index)
    # Sorted by glyph index so the runtime can binary-search the packed table.
    pairs = sorted(
        (i, j, round(value))
        for (left, right), value in kerning(font, set(index_of)).items()
        if abs(value) >= args.min_kern * units
        for i in index_of[left]
        for j in index_of[right]
    )
    kern_count = len(pairs)
    kern = b"".join(struct.pack("<HHh", *pair) for pair in pairs)

    hhea = font["hhea"]
    header = struct.pack(
        "<HhhhhhHI", units, hhea.ascent, hhea.descent, hhea.lineGap, y_max, y_min, len(glyphs), kern_count
    )
    packed = base64.b64encode(zstd.compress(header + records + kern + outlines, level=19)).decode()
    if len(packed) > 199_000:
        raise SystemExit(f"{len(packed)} characters is over Roblox's script size limit; use a smaller charset")

    name = font["name"].getDebugName(4) or args.source
    copyright_notice = (font["name"].getDebugName(0) or "").replace("\n", " ")
    with open(args.output, "w") as file:
        file.write(f"-- {name} ({' '.join(args.axis) or 'default'}). {copyright_notice}\n")
        file.write("-- SIL Open Font License 1.1, see OFL.txt. Generated by tools/build_font.py.\n")
        file.write(f'return "{packed}"\n')
    print(f"{args.output}: {len(glyphs)} glyphs, {kern_count} kerning pairs, {len(packed) / 1000:.0f} KB")


if __name__ == "__main__":
    main()
