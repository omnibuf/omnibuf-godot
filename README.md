# omnibuf-godot

<p align="left">
  <img src="./addons/omnibuf/icon.svg" alt="OmniBuf for Godot" width="72" height="72" />
</p>

[![CI](https://github.com/omnibuf/omnibuf-godot/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/omnibuf/omnibuf-godot/actions/workflows/ci.yml?query=branch%3Amain)
[![GitHub Release](https://img.shields.io/github/v/release/omnibuf/omnibuf-godot)](https://github.com/omnibuf/omnibuf-godot/releases/latest)
[![OmniBuf Spec: v1 DRAFT-1](https://img.shields.io/badge/OmniBuf%20Spec-v1%20DRAFT--1-FF4F18)](https://omnibuf.com/spec)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](./LICENSE)
[![Website](https://img.shields.io/badge/website-omnibuf.com-111111?style=flat&labelColor=111111&color=D4FF33)](https://omnibuf.com)

Godot 4 addon, pure GDScript runtime, and C++20 SIMD GDExtension for the [OmniBuf v1 DRAFT-1 wire format](https://omnibuf.com/spec).

## Install

Download the latest `omnibuf-godot-v*.zip` archive from GitHub Releases (or the Godot Asset Library) and extract `addons/omnibuf/` into your Godot 4 project. Enable **OmniBuf** under **Project -> Project Settings -> Plugins**.

Enabling the plugin registers the `.obuf` `ResourceFormatSaver`, `ResourceFormatLoader`, and `EditorInspectorPlugin` automatically. Release archives ship prebuilt C++20 SIMD `OmniBufNative` GDExtension binaries for macOS (universal `arm64`/`x86_64`), Linux (`x86_64`/`arm64`), and Windows (`x86_64`) via `addons/omnibuf/omnibuf.gdextension`. Build from source at any time with `just build-ext`, or create an AssetLib archive locally with `just pack-addon`.

## Quick usage

```gdscript
# Encode a typed binary packet with single-pass container backpatching
var enc := OmniBufEncoder.new()
enc.write_uint_field(1, 64512)
enc.write_string_field(2, "edge-rtr-fra01")
enc.write_bool_field(3, true)
var wire: PackedByteArray = enc.to_bytes()

# Lazy header-hop read and in-place field splice
var view := OmniBufOpaque.new(wire)
var router: String = view.get_string(2)
view.set_uint(1, 65001)
var updated: PackedByteArray = view.marshal(true).value

# Inspect any OmniBuf packet without a schema
var json_res: OmniBufWire.Result = OmniBufBlind.decode_blind_json(updated)
print(json_res.value)
```

### Saving `.obuf` resources and Godot math types

```gdscript
var save_data := {
	"hero": "Ada",
	"level": 12,
	"spawn": Vector3(1.0, 2.0, 3.0),
	"rotation": Quaternion.IDENTITY,
	"tint": Color(0.25, 0.5, 0.75, 1.0),
}
var pkt: OmniBufPacket = OmniBufPacket.from_dictionary(save_data).value
ResourceSaver.save(pkt, "user://slot1.obuf")

var loaded: OmniBufPacket = ResourceLoader.load("user://slot1.obuf") as OmniBufPacket
var restored: Dictionary = loaded.to_dictionary().value
```

### Native C++20 SIMD acceleration (`OmniBufNative`)

```gdscript
var wire: PackedByteArray = OmniBufNative.encode_dict({"city": "Frankfurt", "rank": 42})
var city: String = OmniBufNative.opaque_get_nested_string(peer_wire, 9, 3)
var patched: PackedByteArray = OmniBufNative.opaque_splice_uint(peer_wire, 11, 9876543211)
var json: String = OmniBufNative.decode_blind_json(wire)
```

## Runtime components

- `addons/omnibuf/omnibuf_wire.gd`: Wire types, TZCNT Prefix-Varint helpers, 64-bit SWAR ASCII + strict UTF-8 validation, ZigZag math, unsigned 64-bit decimal formatting, and `SchemaMeta`.
- `addons/omnibuf/omnibuf_encoder.gd`: Single-pass binary encoder with 2-byte/4-byte container backpatching, `Field #0` metadata, and canonical UTF-8 byte-order map sorting.
- `addons/omnibuf/omnibuf_decoder.gd`: Bounds-checked decoder enforcing `MaxNestingDepth = 32`, canonical `0x00`/`0x01` collection booleans, mandatory `WireExtended` subtypes, and trailing-byte rejection on empty containers.
- `addons/omnibuf/omnibuf_blind.gd`: `decode_blind` and `decode_blind_json` with retroactive `Field #0` name resolution and canonical float/UTF-8 JSON output.
- `addons/omnibuf/omnibuf_opaque.gd`: `OmniBufOpaque` lazy packet view for `O(fields)` header-hop lookups and in-place field splicing.
- `addons/omnibuf/omnibuf_variant.gd`: Helpers for Godot `Variant`, `Dictionary`, `Vector2`, `Vector3`, `Vector4`, `Quaternion`, `Color`, and `Transform3D`.
- `addons/omnibuf/obuf_resource*.gd` and `obuf_inspector_plugin.gd`: `.obuf` `ResourceFormatSaver`, `ResourceFormatLoader`, and editor packet inspector.
- `gdextension/` + `addons/omnibuf/omnibuf.gdextension`: Zero-dependency C++20 GDExtension wrapping `omnibuf-cpp` with ARM64 NEON and x86-64 AVX2/SSE2 SIMD. See [gdextension/README.md](./gdextension/README.md).
- `dotnet/`: Godot .NET (C#) integration notes and `OmniVector2` / `OmniVector3` / `OmniQuaternion` / `OmniColor` converters compatible with [`omnibuf-cs`](https://github.com/omnibuf/omnibuf-cs). See [dotnet/README.md](./dotnet/README.md).

## Development

Tool versions live in `mise.toml`. Run the full verification gate locally:

```bash
mise install
just install
just ci
```

Reproduce the 6-category `PeerUpdate` benchmark suite (`testdata/benchmarks.json`):

```bash
just bench
```

## License

Apache-2.0. See [LICENSE](./LICENSE).
