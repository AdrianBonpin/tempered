#!/usr/bin/env python3
"""Parse the vendored Temper devicetree and emit the bundled Physical Layout.

Invoked by `scripts/layout-codegen.sh`, which owns the pin and the usage text.
Reads a Zephyr `.dtsi` fragment and writes the Swift source that carries the
declared Physical Layout into the app bundle.

What it reads
-------------
The `physical_layout0` node of a `compatible = "zmk,physical-layout"` node:
its `display-name`, and its `keys` array of `<&key_physical_attrs w h x y r rx ry>`
cells (ZMK's Zephyr `key_physical_attrs` binding). Geometry is centi-units —
100 is one key unit — and rotations are centi-degrees, exactly as the protocol
reports them.

What it deliberately tolerates, because the real file contains it
-----------------------------------------------------------------
* C block comments and `//` line comments, including the column legend that
  sits between `keys` and its `=` (`keys  //   w h x y rot rx ry`).
* Preprocessor lines (`#include <physical_layouts.dtsi>`).
* Parenthesised devicetree expressions, which the source uses for the thumb-row
  rotations: `(-3000)` and `(-1500)`. C's unary minus in a devicetree cell is a
  syntax error, so Zephyr files parenthesise a negative; a parser that ignores
  parentheses reads `3000` and silently mirrors the two rotated keys.
* Hex cells, should a future edit write one.

What it refuses to do
---------------------
Guess. A missing node, a missing `display-name`, a `keys` array that is not
seven numbers per key, a key whose width/height is not positive, or a
`matrix_transform` whose `RC()` map and `keys` array disagree on the key count
all exit non-zero with a message naming the problem. Silence is the one failure
mode that must not exist here: the whole point of the staleness check is that a
real source edit is loud.

The emitter is a pure function of its input — no timestamps, no absolute paths,
no host-dependent ordering — so regenerating a clean tree is byte-identical.
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass

NODE_LABEL = "physical_layout0"
NODE_COMPATIBLE = "zmk,physical-layout"
ATTRS_REF = "key_physical_attrs"

#: `<&key_physical_attrs w h x y r rx ry>` — the field names, in source order.
ATTR_FIELDS = ("w", "h", "x", "y", "r", "rx", "ry")

#: One devicetree cell value: `100`, `-1500`, `0x10`, or a parenthesised C
#: expression such as `(-3000)` / `(- 3000)`, which ZMK's dtsi uses where C's
#: unary minus would otherwise make the cell unreadable. Matched as a unit so a
#: space inside the parentheses does not turn one value into two.
CELL_TOKEN = re.compile(
    r"\(\s*[+-]?\s*(?:0[xX][0-9a-fA-F]+|\d+)\s*\)"  # (-3000), (- 3000)
    r"|[+-]?(?:0[xX][0-9a-fA-F]+|\d+)"  # 100, -1500, 0x10
)

#: The Swift properties those fields set on `Zmk_Keymap_KeyPhysicalAttrs`.
ATTR_PROPERTIES = {
    "w": "width",
    "h": "height",
    "x": "x",
    "y": "y",
    "r": "r",
    "rx": "rx",
    "ry": "ry",
}

#: Centi-unit floor for `w`/`h`: a key covering less than one hundredth of a key
#: unit is a typo, and ZMK never range-checks it.
MIN_KEY_SIZE = 1


class LayoutError(Exception):
    """A source file this generator will not transcribe."""


@dataclass(frozen=True)
class Key:
    """One `key_physical_attrs` cell, in the order the dtsi declares it."""

    w: int
    h: int
    x: int
    y: int
    r: int
    rx: int
    ry: int


@dataclass(frozen=True)
class Layout:
    name: str
    keys: tuple[Key, ...]


# --------------------------------------------------------------------------
# Reading devicetree
# --------------------------------------------------------------------------


def strip_comments(text: str) -> str:
    """Blank out `/* */` and `//` comments, preserving line numbering."""
    out: list[str] = []
    index = 0
    length = len(text)
    while index < length:
        if text.startswith("/*", index):
            end = text.find("*/", index + 2)
            if end < 0:
                raise LayoutError(
                    f"unterminated block comment at line {line_of(text, index)}"
                )
            out.append("\n" * text.count("\n", index, end + 2))
            index = end + 2
        elif text.startswith("//", index):
            end = text.find("\n", index)
            index = length if end < 0 else end
            out.append(" ")
        elif text[index] == '"':
            # Strings carry no structure we need, but a brace or a comment
            # marker inside one must not confuse the scanners below.
            end = index + 1
            while end < length and text[end] != '"':
                end += 2 if text[end] == "\\" else 1
            out.append(text[index : end + 1])
            index = end + 1
        else:
            out.append(text[index])
            index += 1
    return "".join(out)


def strip_preprocessor(text: str) -> str:
    """Drop `#include`/`#define` lines; they are not devicetree structure."""
    return re.sub(r"(?m)^[ \t]*#[^\n]*", "", text)


def line_of(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def find_node_body(text: str, label: str) -> tuple[str, int]:
    """Return the body of `<label>: <node> { ... }` and the line it starts on."""
    pattern = re.compile(
        r"(?m)^[ \t]*" + re.escape(label) + r"[ \t]*:[ \t]*[A-Za-z0-9_-]+[ \t]*\{"
    )
    match = pattern.search(text)
    if match is None:
        raise LayoutError(
            f"no '{label}: <node> {{' declaration found — has the layout node "
            f"been renamed or moved?"
        )

    start = match.end() - 1
    depth = 0
    index = start
    length = len(text)
    while index < length:
        character = text[index]
        if character == '"':
            index += 1
            while index < length and text[index] != '"':
                index += 2 if text[index] == "\\" else 1
        elif character == "{":
            depth += 1
        elif character == "}":
            depth -= 1
            if depth == 0:
                return text[start + 1 : index], line_of(text, match.start())
        index += 1

    raise LayoutError(
        f"the '{label}' node opened at line {line_of(text, match.start())} is "
        f"never closed — unbalanced braces"
    )


def find_property(body: str, name: str) -> re.Match[str]:
    """Find `<name> = value;`, tolerating whitespace and a stripped comment."""
    match = re.search(
        r"(?<![A-Za-z0-9_-])" + re.escape(name) + r"(?![A-Za-z0-9_-])\s*=\s*", body
    )
    if match is None:
        raise LayoutError(f"the layout node has no '{name}' property")
    return match


def parse_cell_number(token: str, context: str) -> int:
    """Parse one devicetree cell: `100`, `(-3000)`, `(- 3000)`, `0x10`."""
    original = token
    token = token.strip()
    while token.startswith("(") and token.endswith(")"):
        token = token[1:-1].strip()
    token = token.replace(" ", "")
    if not token:
        raise LayoutError(f"{context}: empty cell where a number was expected")
    try:
        return int(token, 0)
    except ValueError:
        raise LayoutError(
            f"{context}: cannot read '{original}' as a number — the cell is not "
            f"an integer devicetree expression this generator understands"
        ) from None


def cell_tokens(text: str, context: str) -> list[str]:
    """Split one cell's values, keeping parenthesised expressions whole."""
    tokens = CELL_TOKEN.findall(text)
    leftover = CELL_TOKEN.sub("", text).strip()
    if leftover:
        raise LayoutError(
            f"{context}: unexpected '{leftover}' where devicetree cell values "
            f"were expected"
        )
    return tokens


def parse_layout(text: str) -> Layout:
    stripped = strip_preprocessor(strip_comments(text))
    body, node_line = find_node_body(stripped, NODE_LABEL)

    if NODE_COMPATIBLE not in body:
        raise LayoutError(
            f"the '{NODE_LABEL}' node at line {node_line} is not "
            f"compatible = \"{NODE_COMPATIBLE}\" — refusing to read geometry "
            f"from a node that is not a Physical Layout"
        )

    name_match = re.search(r'display-name\s*=\s*"([^"]*)"', body)
    if name_match is None:
        raise LayoutError(
            f"the '{NODE_LABEL}' node at line {node_line} has no display-name; "
            f"the bundled layout is named after it"
        )
    name = name_match.group(1)

    keys_start = find_property(body, "keys").end()
    if not body.startswith("<", keys_start):
        raise LayoutError(
            f"the 'keys' property at line {node_line} is not a <...> cell array"
        )
    keys_end = re.compile(r">\s*;").search(body, keys_start)
    if keys_end is None:
        raise LayoutError(
            "the 'keys' property is never terminated with '>;' — is the array "
            "truncated?"
        )
    # From the array's opening '<' through the closing '>' of '>;', so the first
    # and last cells keep their delimiters.
    array = body[keys_start : keys_end.end()]

    cells = list(re.finditer(r"<&" + re.escape(ATTRS_REF) + r"([^>]*)>", array))
    if not cells:
        raise LayoutError(
            f"the 'keys' array carries no '<&{ATTRS_REF} ...>' cells — the "
            f"layout declares no keys"
        )

    keys: list[Key] = []
    for position, cell in enumerate(cells):
        context = f"key {position}"
        tokens = cell_tokens(cell.group(1), context)
        if len(tokens) != len(ATTR_FIELDS):
            raise LayoutError(
                f"{context}: <&{ATTRS_REF}> takes {len(ATTR_FIELDS)} values "
                f"({' '.join(ATTR_FIELDS)}), found {len(tokens)}: "
                f"'{' '.join(tokens)}'"
            )
        values = {
            field: parse_cell_number(token, f"{context} ({field})")
            for field, token in zip(ATTR_FIELDS, tokens)
        }
        if values["w"] < MIN_KEY_SIZE or values["h"] < MIN_KEY_SIZE:
            raise LayoutError(
                f"{context}: non-positive key size "
                f"({values['w']}×{values['h']}) — w and h are required and "
                f"positive on the wire"
            )
        keys.append(Key(**values))

    declared_positions = len(re.findall(r"\bRC\(", stripped))
    if declared_positions and declared_positions != len(keys):
        raise LayoutError(
            f"matrix_transform declares {declared_positions} RC() positions but "
            f"the layout declares {len(keys)} keys — the matrix and the Physical "
            f"Layout no longer describe the same keyboard"
        )

    return Layout(name=name, keys=tuple(keys))


# --------------------------------------------------------------------------
# Emitting Swift
# --------------------------------------------------------------------------


def swift_string(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def render(layout: Layout, *, repo: str, commit: str, path: str, source: str) -> str:
    count = len(layout.keys)
    rotated = [index for index, key in enumerate(layout.keys) if key.r != 0]

    lines: list[str] = []
    add = lines.append

    add("// DO NOT EDIT.")
    add("// swift-format-ignore-file")
    add("// swiftlint:disable all")
    add("//")
    add("// Generated by scripts/layout-codegen.sh from the vendored Temper")
    add("// devicetree. Regenerate with `./scripts/layout-codegen.sh`;")
    add("// `./scripts/layout-codegen.sh --check` fails when this file and the")
    add("// vendored source disagree, and runs in scripts/check.sh and CI.")
    add("//")
    add(f"// vendored  {source}")
    add(f"// upstream  {repo}")
    add(f"// commit    {commit}")
    add(f"// path      {path}")
    add(f'// node      {NODE_LABEL} ({swift_string(layout.name)}), {count} keys')
    add("")
    add("import SwiftProtobuf")
    add("")
    add("/// The Temper Physical Layout, transcribed from the firmware's declared")
    add(f"/// `{NODE_LABEL}` node into the shape the ZMK Studio protocol reports")
    add("/// (`zmk.keymap.PhysicalLayout`), so the bundled geometry and the geometry")
    add("/// a connected keyboard sends are the same type and can be compared.")
    add("///")
    add("/// Geometry is in centi-units, exactly as on the wire: 100 is one key unit,")
    add("/// so `x: 893` is 8.93 units from the origin. Rotations are centi-degrees")
    add("/// (`r: 1500` is 15°), and `rx`/`ry` are the rotation origin in centi-units,")
    add("/// which the rotated keys carry explicitly rather than inheriting.")
    add("enum TemperLayout {")
    add(f"    /// `display-name` of the firmware's `{NODE_LABEL}` node.")
    add(f"    static let name = {swift_string(layout.name)}")
    add("")
    add("    /// The declared Physical Layout, ready to compare against what a")
    add("    /// keyboard reports or to hand to the canvas.")
    add("    static let physicalLayout: Zmk_Keymap_PhysicalLayout = .with {")
    add("        $0.name = name")
    add("        $0.keys = keys")
    add("    }")
    add("")
    add("    /// One entry per key position, in the order the dtsi declares them.")
    add("    ///")
    add("    /// Each row transcribes one `<&key_physical_attrs w h x y r rx ry>`")
    add("    /// cell, labelled with the dtsi's field names; the trailing comment is")
    add("    /// the key's position index.")
    if rotated:
        add("    ///")
        add("    /// Rotated keys (r ≠ 0): " + ", ".join(str(i) for i in rotated) + ".")
    add("    static let keys: [Zmk_Keymap_KeyPhysicalAttrs] = [")
    for index, key in enumerate(layout.keys):
        fields = ", ".join(
            f"{field}: {getattr(key, field):>5}" for field in ATTR_FIELDS
        )
        add(f"        key({fields}),  // {index:>2}")
    add("    ]")
    add("")
    add("    /// Builds one protocol key from a dtsi cell, naming the source order")
    add("    /// (`w h x y r rx ry`) rather than the protocol's field numbers.")
    add("    private static func key(")
    add("        w: Int32, h: Int32, x: Int32, y: Int32,")
    add("        r: Int32, rx: Int32, ry: Int32")
    add("    ) -> Zmk_Keymap_KeyPhysicalAttrs {")
    add("        var attrs = Zmk_Keymap_KeyPhysicalAttrs()")
    for field in ATTR_FIELDS:
        add(f"        attrs.{ATTR_PROPERTIES[field]} = {field}")
    add("        return attrs")
    add("    }")
    add("}")
    add("")

    return "\n".join(lines)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Emit the bundled Temper Physical Layout from the vendored dtsi.",
        add_help=True,
    )
    parser.add_argument("--source", required=True, help="vendored .dtsi to read")
    parser.add_argument("--repo", required=True, help="upstream repository slug")
    parser.add_argument("--commit", required=True, help="pinned upstream commit")
    parser.add_argument("--path", required=True, help="the file's upstream path")
    args = parser.parse_args(argv)

    try:
        with open(args.source, "r", encoding="utf-8") as handle:
            text = handle.read()
    except OSError as error:
        print(f"error: cannot read {args.source}: {error}", file=sys.stderr)
        return 1

    try:
        layout = parse_layout(text)
    except LayoutError as error:
        print(f"error: {args.source}: {error}", file=sys.stderr)
        return 1

    source = "firmware/" + args.source.rsplit("/", 1)[-1]
    sys.stdout.write(
        render(
            layout,
            repo=args.repo,
            commit=args.commit,
            path=args.path,
            source=source,
        )
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
