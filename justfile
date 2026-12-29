# List available recipes
default:
    @just --list

# Compile the C++20 SIMD GDExtension into addons/omnibuf/bin/
build-ext:
    cmake -S gdextension -B gdextension/build -DCMAKE_BUILD_TYPE=Release
    cmake --build gdextension/build --config Release

# Sync Python gdtoolkit environment, build native GDExtension, and prime Godot's class cache
install: build-ext
    uv sync --no-install-project
    godot --headless --path . --import

# Package a clean Godot Asset Library ZIP (addons/omnibuf/, bin/, icon.svg, LICENSE, README.md)
pack-addon version="":
    #!/usr/bin/env bash
    set -euo pipefail
    VERSION="{{ version }}"
    if [[ -z "$VERSION" ]]; then
        VERSION="$(python3 -c 'import pathlib, re; m = re.search(r"^version=\"([^\"]+)\"$", pathlib.Path("addons/omnibuf/plugin.cfg").read_text(), re.M); print(m.group(1) if m else "0.1.0")')"
    fi
    OUT="dist/omnibuf-godot-${VERSION}.zip"
    mkdir -p dist
    rm -f "$OUT"
    python3 - "$OUT" <<'PY'
    import pathlib, sys, zipfile

    out_path = pathlib.Path(sys.argv[1])
    addon_dir = pathlib.Path("addons/omnibuf")
    bin_exts = {".dylib", ".so", ".dll"}

    with zipfile.ZipFile(out_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for top_file in ("LICENSE", "README.md"):
            p = pathlib.Path(top_file)
            if p.is_file():
                zf.write(p, arcname=top_file)
                zf.write(p, arcname=f"addons/omnibuf/{top_file}")

        for p in sorted(addon_dir.rglob("*")):
            if not p.is_file():
                continue
            rel = p.relative_to(addon_dir)
            if p.name == ".DS_Store" or p.suffix in {".uid", ".import"}:
                continue
            if rel.parts[0] == "bin":
                if p.suffix not in bin_exts:
                    continue
            zf.write(p, arcname=f"addons/omnibuf/{rel.as_posix()}")

    print(f"Packed {out_path} ({out_path.stat().st_size} bytes)")
    PY

# Run the headless GDScript + GDExtension unit test suite
test: build-ext
    godot --headless --path . --script res://tests/run_tests.gd

# Run the cross-language conformance suite (Tier 3 Struct + Tier 4 Blind)
conformance:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ -n "${CONFORMANCE_RUNNER:-}" ]]; then
        RUNNER="$CONFORMANCE_RUNNER"
    elif [[ -x "../omnibuf-go/bin/conformance-runner" ]]; then
        RUNNER="../omnibuf-go/bin/conformance-runner"
    elif command -v conformance-runner >/dev/null 2>&1; then
        RUNNER="conformance-runner"
    elif command -v go >/dev/null 2>&1; then
        exec go run github.com/omnibuf/omnibuf-go/cmd/conformance-runner@v0.2.17 -tier blind,struct ./conformance/conformance-godot
    else
        echo "conformance-runner binary not found; set CONFORMANCE_RUNNER or install conformance-runner" >&2
        exit 1
    fi
    "$RUNNER" -tier blind,struct ./conformance/conformance-godot

# Run the PeerUpdate benchmark suite and write testdata/benchmarks.json
bench: build-ext
    godot --headless --path . --script res://benchmarks/bench.gd

# Format all GDScript files with gdformat (excluding third-party generated benchmarks/third_party/)
fmt:
    uv run --no-project --with gdtoolkit gdformat addons tests conformance benchmarks/bench.gd

# Verify GDScript formatting with zero changes permitted
fmt-check:
    uv run --no-project --with gdtoolkit gdformat --check addons tests conformance benchmarks/bench.gd

# Lint all GDScript files with gdlint
lint:
    uv run --no-project --with gdtoolkit gdlint addons tests conformance benchmarks/bench.gd

# Full CI gate: formatting check, gdlint, native GDExtension build, unit tests, and conformance
ci: fmt-check lint build-ext test conformance
