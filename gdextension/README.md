# Native C++20 SIMD GDExtension (`OmniBufNative`)

This GDExtension compiles directly against Godot 4's C ABI (`gdextension/include/gdextension_interface.h`) and header-only [`omnibuf-cpp`](https://github.com/omnibuf/omnibuf-cpp) (`gdextension/include/omnibuf/`) with ARM64 NEON and x86-64 AVX2/SSE2 SIMD acceleration. Zero external `godot-cpp` download is required.

## Build

```bash
just build-ext
```

Or invoke CMake directly:

```bash
cmake -S gdextension -B gdextension/build -DCMAKE_BUILD_TYPE=Release
cmake --build gdextension/build --config Release
```

The shared library installs into `addons/omnibuf/bin/` and loads automatically through `addons/omnibuf/omnibuf.gdextension`.

## Exposed GDScript API (`OmniBufNative`)

- `OmniBufNative.encode_peer_update(peer: Dictionary) -> PackedByteArray`
- `OmniBufNative.decode_peer_update(packet: PackedByteArray) -> Dictionary`
- `OmniBufNative.encode_dict(dict: Dictionary) -> PackedByteArray`
- `OmniBufNative.decode_dict(packet: PackedByteArray) -> Dictionary`
- `OmniBufNative.opaque_get_nested_string(packet: PackedByteArray, submsg_field: int, inner_field: int) -> String`
- `OmniBufNative.opaque_get_uint(packet: PackedByteArray, field_number: int) -> int`
- `OmniBufNative.opaque_splice_uint(packet: PackedByteArray, field_number: int, value: int) -> PackedByteArray`
- `OmniBufNative.opaque_splice_field(packet: PackedByteArray, field_number: int, encoded_field: PackedByteArray) -> PackedByteArray`
- `OmniBufNative.opaque_grow_nested_string(packet: PackedByteArray, submsg_field: int, inner_field: int, value: String) -> PackedByteArray`
- `OmniBufNative.decode_blind_json(packet: PackedByteArray) -> String`
- `OmniBufNative.validate(packet: PackedByteArray) -> bool`
