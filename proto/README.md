# Vendored ZMK Studio protos

The `.proto` files in `proto/zmk/` are a verbatim copy of the message
definitions this client speaks. They are vendored so that **regenerating the
Swift messages never needs the network** and so that the pin is a commit, never
a branch tip that can move underneath a build.

| | |
| --- | --- |
| Upstream | `danielsvane/zmk-studio-messages` (the `@customkeyboards` fork the Temper firmware builds) |
| Branch the pin came from | `customkeyboards` |
| Commit | `d06625ce4a13e72d949f987b765145acafd9e15b` |
| Include root | `proto/zmk` — the protos import each other by bare name (`import "keymap.proto"`), so `protoc -I proto/zmk` is required |
| License | MIT (upstream `LICENSE`); the notice is reproduced in [`NOTICE`](../NOTICE) |

## What is vendored, and what is not

The six `.proto` files are byte-identical to the upstream tree at the pinned
commit — the git blob hashes below match `git ls-tree` on that commit, so the
copy can be checked without trusting this README:

| File | git blob |
| --- | --- |
| `behaviors.proto` | `4beb3d016db07fdd961bc0f963088e39af32224a` |
| `combos.proto` | `1287e71141a8cd8104c6376afbdf20629e08966d` |
| `core.proto` | `d8b940f10e127141f28813b91b8645d1d66dd366` |
| `keymap.proto` | `103bbf7543cb58680e6816c42773923bb0dbb0bd` |
| `meta.proto` | `c3dc0bfafbcfda62d0261104a59ac2ce2e6b72fb` |
| `studio.proto` | `5b67639c980657761315dc541f6b23dce7354485` |

Verify with:

```sh
git clone https://github.com/danielsvane/zmk-studio-messages.git
git -C zmk-studio-messages ls-tree \
    d06625ce4a13e72d949f987b765145acafd9e15b proto/zmk/
```

The upstream `*.options.in` sidecars are **not** vendored: they are nanopb
(firmware-side) static-allocation options that `protoc` never reads. The
Swift generator sees the same message definitions either way.

## Regenerating the Swift messages

```sh
./scripts/proto-codegen.sh           # rewrites Sources/Tempered/Protocol/Generated
./scripts/proto-codegen.sh --check   # fails if the committed output is stale
```

The script header records the pin, the required `protoc-gen-swift` version
(1.41.0, matching the SwiftProtobuf runtime `project.yml` pins), and the
determinism guarantee. The generated `.pb.swift` files are committed; they carry
a `DO NOT EDIT` header and must not be hand-edited.

To move the pin: update the files here, the commit hash and blob hashes in this
table, the pin in the script header, and regenerate in the same commit.
