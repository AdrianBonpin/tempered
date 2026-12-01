# Vendored Temper firmware layout source

`temper.dtsi` is a verbatim copy of the Temper shield's devicetree fragment —
the declaration of the Physical Layout this client ships in the bundle. It is
vendored for the same reasons the protos under [`proto/`](../proto/README.md)
are: **regenerating the bundled layout never needs the network**, and the pin is
a commit rather than a branch tip that can move underneath a build.

| | |
| --- | --- |
| Upstream | `AdrianBonpin/temper-case-and-config` (the Temper firmware) |
| Branch the pin came from | `prod` |
| Commit | `f7b1b4f109fd01c37d68036bd844f8741dc9507f` |
| Path upstream | `boards/shields/temper/temper.dtsi` |
| git blob | `ed964142eb5e6e48c59cd0b080f5828e003ee423` |
| Declared layout node | `physical_layout0`, `display-name = "Default Layout"` |
| Key count | 36 (`matrix_transform0` is a 10×4 matrix with a 36-entry `RC()` map) |

## Verify the copy without trusting this README

The vendored file's blob hash matches `git ls-tree` on the pinned commit, so the
copy can be checked against upstream:

```sh
git clone https://github.com/AdrianBonpin/temper-case-and-config.git
git -C temper-case-and-config ls-tree \
    f7b1b4f109fd01c37d68036bd844f8741dc9507f boards/shields/temper/temper.dtsi
# 100644 blob ed964142eb5e6e48c59cd0b080f5828e003ee423	boards/shields/temper/temper.dtsi
git hash-object firmware/temper.dtsi   # in this repository, same hash
```

## What is vendored, and what is not

Only `temper.dtsi`. It is the file that declares the Physical Layout, so it is
the whole input the generator needs; nothing else from the firmware tree is read
at generation time or at build time, and there is no dependency on a sibling
checkout. The file is **read, never edited** here — it is the source of truth
for the geometry, and a change to it belongs upstream first.

The `kscan0` node and the OLED node in the same file are carried verbatim
because the copy is byte-identical, not because the generator reads them: it
takes the `physical_layout0` node's `display-name` and `keys` array and ignores
the rest. Positions in the emitted layout are the order of the `keys` array;
`matrix_transform0`'s `RC()` map is only used as a cross-check that the layout
and the matrix still describe the same number of keys.

## Regenerating the bundled layout

```sh
./scripts/layout-codegen.sh           # rewrites Sources/Tempered/Device/Generated/TemperLayout.swift
./scripts/layout-codegen.sh --check   # fails if the committed output is stale
```

The script header records the pin, the format it reads and the determinism
guarantee; `scripts/layout_codegen.py` is the parser/emitter, and
`Tests/TemperedTests/TemperLayoutTests.swift` pins hand-derived geometry so a
silent misparse shows up as a test failure rather than as a wrong keycap.

`--check` runs in [`scripts/check.sh`](../scripts/check.sh) and in CI, so a
vendored-source edit without a regeneration is a red build, not a stale bundle.

To move the pin: replace `firmware/temper.dtsi`, update the commit and blob
hash in this table and the pin in `scripts/layout-codegen.sh`, then regenerate
in the same commit.
