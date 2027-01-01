#!/usr/bin/env python3
"""Writes the tables that Puyvim.Core.Chars needs, from the Unicode and codec data of Python and two files of unicode.org.

Run it in packages/core, then `puy fmt`.
"""
import unicodedata as u
import urllib.request


def ranges(test):
    found, start = [], None
    for code in range(0x110001):
        hit = code < 0x110000 and test(code)
        if hit and start is None:
            start = code
        elif not hit and start is not None:
            found.append((start, code - 1))
            start = None
    return found


def combining(code):
    if code in (0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF) or 0x1160 <= code <= 0x11FF:
        return True
    return u.category(chr(code)) in ("Mn", "Me")


def wide(code):
    if combining(code):
        return False
    return u.east_asian_width(chr(code)) in "WF" and (u.category(chr(code)) != "Cn" or code >= 0x20000)


def ambiguous(code):
    category = u.category(chr(code))
    return u.east_asian_width(chr(code)) == "A" and not combining(code) and category not in ("Co", "Cn", "Cf") and code >= 0xA1


def read_emoji_file(name, mark):
    """The code points at the start of the lines that have the mark."""
    url = f"https://www.unicode.org/Public/{u.unidata_version}/ucd/emoji/{name}"
    found = set()
    with urllib.request.urlopen(url) as answer:
        for line in answer.read().decode("utf-8").splitlines():
            words = line.split("#")[0].replace(";", " ").split()
            if mark in words:
                first, _, last = words[0].partition("..")
                found.update(range(int(first, 16), int(last or first, 16) + 1))
    return found


emoji_styles = read_emoji_file("emoji-variation-sequences.txt", "FE0F")
skin_tone_bases = read_emoji_file("emoji-data.txt", "Emoji_Modifier_Base")


def emoji_style(code):
    return code in emoji_styles and not wide(code)


def constant(name, values):
    flat = [f"${v:X}" for pair in values for v in pair]
    lines = [", ".join(flat[i:i + 12]) for i in range(0, len(flat), 12)]
    return f"  {name}: array[0..{len(flat) - 1}] of Integer = (\n    " + ",\n    ".join(lines) + "\n  );\n"


with open("src/Puyvim/Core/Chars/WidthTables.pas", "w") as f:
    f.write("unit Puyvim.Core.Chars.WidthTables;\n\n")
    f.write(f"// Written by tools/make_tables.py from Unicode {u.unidata_version}. Pairs of the first and the last code point.\n\n")
    f.write("interface\n\nconst\n")
    f.write(constant("CombiningRanges", ranges(combining)))
    f.write(constant("WideRanges", ranges(wide)))
    f.write(constant("AmbiguousRanges", ranges(ambiguous)))
    f.write(constant("EmojiStyleRanges", ranges(emoji_style)))
    f.write(constant("SkinToneBaseRanges", ranges(lambda code: code in skin_tone_bases)))
    f.write("\nimplementation\n\nend.\n")


def table(path, codec, leads, trails, prefix=b""):
    """One line for each lead byte: the characters of the trail bytes in order, `?` where there is none."""
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        for lead in leads:
            row = ""
            for trail in trails:
                try:
                    char = (prefix + bytes([lead, trail])).decode(codec)
                except UnicodeDecodeError:
                    char = "?"
                row += char if len(char) == 1 and ord(char) < 0x10000 else "?"
            f.write(row + "\n")


table("resources/encodings/cp932.txt", "cp932", range(0x81, 0xFD), range(0x40, 0xFD))
table("resources/encodings/euc-jp.txt", "euc_jp", range(0xA1, 0xFF), range(0xA1, 0xFF))
table("resources/encodings/euc-jp-3.txt", "euc_jp", range(0xA1, 0xFF), range(0xA1, 0xFF), b"\x8f")
