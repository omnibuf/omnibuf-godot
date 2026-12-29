# AGENTS.md

Repository instructions for AI coding agents working in `omnibuf-godot`.

## Toolchain Setup

Tool versions are pinned in `mise.toml`:
- `aqua:godotengine/godot = "4.7.2-stable"`
- `cmake = "4.5.2"`
- `just = "1.60.0"`
- `python = "3.14.11"`
- `uv = "0.14.0"`

Formatting and linting use `gdtoolkit` (`gdformat` and `gdlint`) via `uv`. Build the native C++20 SIMD GDExtension and prime the Godot script class cache before running headless scripts:

```bash
mise install
just install
```

## Repository Layout

- `addons/omnibuf/`: Pure GDScript OmniBuf v1 DRAFT-1 runtime, `.obuf` `ResourceFormatSaver`/`ResourceFormatLoader`, `EditorInspectorPlugin`, `icon.svg`, and `omnibuf.gdextension` manifest.
- `gdextension/`: Standalone C++20 SIMD GDExtension (`OmniBufNative`) built directly against `gdextension_interface.h` and bundled `omnibuf-cpp` headers with ARM64 NEON and x86-64 AVX2/SSE2 SIMD.
- `.github/workflows/release.yml`: Tag-triggered release workflow verifying `just ci`, building the 4-platform GDExtension matrix (Linux `x86_64`/`arm64`, macOS universal `arm64+x86_64`, Windows `x86_64`), and publishing the Godot AssetLib ZIP (`just pack-addon`) with SHA-256 `checksums.txt`.
- `tests/run_tests.gd`: Headless Godot 4 unit test runner covering wire invariants, strict UTF-8, containers, `Opaque` splicing, `Variant`/math roundtrips, `.obuf` persistence, and `OmniBufNative` GDExtension parity.
- `conformance/`: Binary-safe stdin/stdout bridge (`conformance-godot`, `adapter.py`) driving `conformance_godot.gd` inside headless Godot against `conformance-runner -tier blind,struct`.
- `benchmarks/bench.gd`: Reproducible `PeerUpdate` 6-category benchmark suite comparing `OmniBuf (GDExtension Native)`, `OmniBuf (GDScript)`, `Godot var_to_bytes`, `Protobuf (godobuf)`, and `Godot JSON`, writing `testdata/benchmarks.json`. Third-party `godobuf`-generated benchmark fixtures live under `benchmarks/third_party/` so `addons/omnibuf/` stays zero-dependency.
- `dotnet/`: Godot .NET (C#) math converters for `Vector2`, `Vector3`, `Quaternion`, and `Color`.

## Wire Format Invariants

Every change to `addons/omnibuf/` or `gdextension/` must preserve these wire rules:

1. TZCNT Prefix-Varints accept non-minimal encodings and reject reserved markers where `(b & 0x07) == 0 && b != 0`.
2. Strings enforce strict UTF-8 validation in `OmniBufWire.validate_utf8` (with 64-bit SWAR ASCII fast path) and `omnibuf-cpp` SIMD validators. Overlong sequences, UTF-16 surrogates (`U+D800..U+DFFF`), and code points above `U+10FFFF` fail decoding. Valid UTF-8 strings containing embedded NUL bytes (`0x00`) are preserved via `OmniBufWire.RawUtf8`.
3. `WireArray` and `WireMap` containers enforce `MAX_NESTING_DEPTH = 32` (`depth + 1` at the container header, `depth + 2` for inner `WireSubMsg` elements) and reject trailing bytes even when `count == 0`.
4. `WireBool` inside arrays and maps requires canonical `0x00` or `0x01` element bytes.
5. `WireExtended` (`15`) requires a mandatory 1-byte subtype header (`ByteLen >= 1`). Empty `WireArray(WireExtended)` and `WireMap(key, WireExtended)` containers with `count == 0` decode cleanly.
6. `Field #0` (`SchemaMeta`) requires `WireSubMsg` (`12`). `OmniBufBlind` decodes into numeric-keyed trees before applying `Field #0` names so trailing and concatenated metadata blocks retroactively name earlier fields.

## Required Verification Gate

Run formatting and full CI checks after every edit:

```bash
just fmt
just ci
```

`just ci` executes `gdformat --check`, `gdlint`, `just build-ext`, headless unit tests (`tests/run_tests.gd`), and the cross-language conformance runner (`-tier blind,struct`, 482/482 cases, 0 skipped, 0 failed).

## Documentation & Copy Style

- Never use em-dashes anywhere in GDScript comments, C++/C# comments, commit messages, or Markdown files.
- Keep inline comments crisp and omit trailing periods on 2-3 word comments.
- Mix short 5-9 word sentences with longer technical explanations.
