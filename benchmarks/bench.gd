extends SceneTree

## Reproducible PeerUpdate 6-category benchmark suite for omnibuf-godot.
## Compares OmniBuf (GDExtension Native C++20 SIMD), OmniBuf (GDScript),
## Godot var_to_bytes, Protobuf (godobuf), and Godot JSON.

const PeerPb := preload("res://benchmarks/third_party/peer_pb.gd")

const SAMPLE_TAGS: Array = ["tier1", "ebgp", "eu-central", "ixp-de-cix"]
const SAMPLE_PREFIXES: Array = [167772160, 172032000, 3232235520, 2886729728, 134744072, 134743040]
const FNV_OFFSET: int = -3750763034362895579
const FNV_PRIME: int = 1099511628211

var _sink_var: Variant = null
var _sink_str: String = ""
var _sink_bytes: PackedByteArray = PackedByteArray()


func _init() -> void:
	var out_path: String = _resolve_output_path()
	var rc: int = _run_benchmarks(out_path)
	quit(rc)


func _resolve_output_path() -> String:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		if args[i] == "--out" or args[i] == "-o":
			return args[i + 1]
	return ProjectSettings.globalize_path("res://testdata/benchmarks.json")


func _run_benchmarks(out_path: String) -> int:
	if not ClassDB.class_exists("OmniBufNative"):
		printerr("OmniBufNative GDExtension not loaded; run `just build-ext` first")
		return 1

	var peer: Dictionary = _create_sample_peer()
	var pb_peer: RefCounted = _build_godobuf_peer(peer)

	var native_wire: PackedByteArray = OmniBufNative.encode_peer_update(peer)
	var omnibuf_wire: PackedByteArray = _encode_omnibuf_peer(peer)
	var pb_wire: PackedByteArray = pb_peer.to_bytes()
	var vtb_wire: PackedByteArray = var_to_bytes(peer)
	var json_wire: PackedByteArray = JSON.stringify(peer).to_utf8_buffer()

	if native_wire.size() != 366 or omnibuf_wire.size() != 366:
		printerr(
			(
				"Expected OmniBuf wire size 366B (native=%dB, gdscript=%dB)"
				% [native_wire.size(), omnibuf_wire.size()]
			)
		)
		return 1
	if native_wire != omnibuf_wire:
		printerr("Native and GDScript OmniBuf PeerUpdate wire bytes diverged")
		return 1

	# Pre-timing 11-field decode checksum parity across all 5 contenders
	var pb_decoded := PeerPb.PeerUpdate.new()
	var pb_err: int = pb_decoded.from_bytes(pb_wire)
	if pb_err != PeerPb.PB_ERR.NO_ERRORS:
		printerr("godobuf decode failed with code %d" % pb_err)
		return 1
	var cs_native: int = _checksum_peer(OmniBufNative.decode_peer_update(native_wire))
	var cs_omni: int = _checksum_peer(_decode_omnibuf_peer(omnibuf_wire))
	var cs_pb: int = _checksum_godobuf_peer(pb_decoded)
	var cs_vtb: int = _checksum_peer(bytes_to_var(vtb_wire) as Dictionary)
	var cs_json: int = _checksum_peer(
		JSON.parse_string(json_wire.get_string_from_utf8()) as Dictionary
	)
	if cs_native != cs_omni or cs_omni != cs_pb or cs_omni != cs_vtb or cs_omni != cs_json:
		printerr(
			(
				"Decode checksum mismatch: native=%d gd=%d godobuf=%d vtb=%d json=%d"
				% [cs_native, cs_omni, cs_pb, cs_vtb, cs_json]
			)
		)
		return 1

	# Pre-timing lookup_city and mutate_sequence parity checks
	if (
		OmniBufNative.opaque_get_nested_string(native_wire, 9, 3) != "Frankfurt"
		or _opaque_lookup_city(omnibuf_wire) != "Frankfurt"
		or pb_decoded.get_location().get_city() != "Frankfurt"
	):
		printerr("lookup_city parity check failed")
		return 1

	var nat_mut: PackedByteArray = OmniBufNative.opaque_splice_uint(
		native_wire, 11, OmniBufNative.opaque_get_uint(native_wire, 11) + 1
	)
	var gd_mut: PackedByteArray = _opaque_mutate_sequence(omnibuf_wire)
	var pb_mut: PackedByteArray = _godobuf_mutate_sequence(pb_wire)
	var pb_mut_check := PeerPb.PeerUpdate.new()
	pb_mut_check.from_bytes(pb_mut)
	if (
		int(OmniBufNative.decode_peer_update(nat_mut)["sequence"]) != 9876543211
		or int(_decode_omnibuf_peer(gd_mut)["sequence"]) != 9876543211
		or pb_mut_check.get_sequence() != 9876543211
	):
		printerr("mutate_sequence parity check failed")
		return 1

	# Category 5 fixture: >16 KiB nested sub-message and array element shifts
	var large_dc: String = "d".repeat(20480)
	var large_nb: String = "n".repeat(18432)
	var shift_peer: Dictionary = _create_large_nested_peer(large_dc, large_nb)
	var shift_pb_peer: RefCounted = _build_godobuf_peer(shift_peer)
	var shift_native_wire: PackedByteArray = OmniBufNative.encode_peer_update(shift_peer)
	var shift_omni_wire: PackedByteArray = _encode_omnibuf_peer(shift_peer)
	var shift_pb_wire: PackedByteArray = shift_pb_peer.to_bytes()
	var shift_vtb_wire: PackedByteArray = var_to_bytes(shift_peer)
	var shift_json_wire: PackedByteArray = JSON.stringify(shift_peer).to_utf8_buffer()

	# Category 6 fixture: 32 trailing neighbors, growing location.datacenter > 16 KiB
	var grown_dc: String = "g".repeat(20480)
	var grow_base: Dictionary = _create_32_neighbor_peer()
	var grow_pb_base: RefCounted = _build_godobuf_peer(grow_base)
	var grow_omni_wire: PackedByteArray = OmniBufNative.encode_peer_update(grow_base)
	var grow_pb_wire: PackedByteArray = grow_pb_base.to_bytes()
	var grow_vtb_wire: PackedByteArray = var_to_bytes(grow_base)
	var grow_json_wire: PackedByteArray = JSON.stringify(grow_base).to_utf8_buffer()

	var grown_nat_out: PackedByteArray = OmniBufNative.opaque_grow_nested_string(
		grow_omni_wire, 9, 2, grown_dc
	)
	var grown_omni_out: PackedByteArray = _opaque_grow_location_dc(grow_omni_wire, grown_dc)
	var grown_pb_out: PackedByteArray = _godobuf_grow_location_dc(grow_pb_wire, grown_dc)
	var grown_vtb_out: PackedByteArray = _vtb_grow_location_dc(grow_vtb_wire, grown_dc)
	var grown_json_out: PackedByteArray = _json_grow_location_dc(grow_json_wire, grown_dc)

	var grown_pb_check := PeerPb.PeerUpdate.new()
	grown_pb_check.from_bytes(grown_pb_out)
	if (
		_checksum_peer(OmniBufNative.decode_peer_update(grown_nat_out))
		!= _checksum_godobuf_peer(grown_pb_check)
	):
		printerr("Embedded growth parity verification failed")
		return 1

	var ver: Dictionary = Engine.get_version_info()
	var runtime_str: String = (
		"Godot %d.%d.%d (GDExtension C++20 SIMD + GDScript)"
		% [ver["major"], ver["minor"], ver["patch"]]
	)
	var platform: String = _normalized_platform()
	var arch: String = Engine.get_architecture_name()
	var cpu: String = _detect_cpu_model()

	print("OmniBuf Godot Benchmark Suite (%s, %s/%s, %s)" % [runtime_str, platform, arch, cpu])
	print(
		(
			"Wire sizes: OmniBuf=%dB, Protobuf (godobuf)=%dB, var_to_bytes=%dB, JSON=%dB\n"
			% [native_wire.size(), pb_wire.size(), vtb_wire.size(), json_wire.size()]
		)
	)

	var categories: Array = []

	categories.append(
		_measure_category(
			"encode",
			"Full Message Encode Speed",
			[
				{
					"name": "OmniBuf (GDExtension Native)",
					"wireBytes": native_wire.size(),
					"highlight": true,
					"baseline": true,
					"fn": func() -> void: _sink_bytes = OmniBufNative.encode_peer_update(peer),
				},
				{
					"name": "OmniBuf (GDScript)",
					"wireBytes": omnibuf_wire.size(),
					"highlight": true,
					"fn": func() -> void: _sink_bytes = _encode_omnibuf_peer(peer),
				},
				{
					"name": "Godot var_to_bytes",
					"wireBytes": vtb_wire.size(),
					"fn": func() -> void: _sink_bytes = var_to_bytes(peer),
				},
				{
					"name": "Protobuf (godobuf)",
					"wireBytes": pb_wire.size(),
					"fn": func() -> void: _sink_bytes = pb_peer.to_bytes(),
				},
				{
					"name": "Godot JSON",
					"wireBytes": json_wire.size(),
					"fn": func() -> void: _sink_bytes = JSON.stringify(peer).to_utf8_buffer(),
				},
			]
		)
	)

	categories.append(
		_measure_category(
			"decode",
			"Full Message Decode Speed",
			[
				{
					"name": "OmniBuf (GDExtension Native)",
					"highlight": true,
					"baseline": true,
					"fn": func() -> void: _sink_var = OmniBufNative.decode_peer_update(native_wire),
				},
				{
					"name": "OmniBuf (GDScript)",
					"highlight": true,
					"fn": func() -> void: _sink_var = _decode_omnibuf_peer(omnibuf_wire),
				},
				{
					"name": "Godot var_to_bytes",
					"fn": func() -> void: _sink_var = bytes_to_var(vtb_wire),
				},
				{
					"name": "Protobuf (godobuf)",
					"fn":
					func() -> void:
						var msg := PeerPb.PeerUpdate.new()
						msg.from_bytes(pb_wire)
						_sink_var = msg,
				},
				{
					"name": "Godot JSON",
					"fn":
					func() -> void: _sink_var = JSON.parse_string(json_wire.get_string_from_utf8()),
				},
			]
		)
	)

	categories.append(
		_measure_category(
			"lookup_city",
			"Read a Single Nested Field",
			[
				{
					"name": "OmniBuf (GDExtension Native)",
					"highlight": true,
					"baseline": true,
					"fn":
					func() -> void:
						_sink_str = OmniBufNative.opaque_get_nested_string(native_wire, 9, 3),
				},
				{
					"name": "OmniBuf (GDScript)",
					"highlight": true,
					"fn": func() -> void: _sink_str = _opaque_lookup_city(omnibuf_wire),
				},
				{
					"name": "Godot var_to_bytes",
					"fn":
					func() -> void:
						var d: Dictionary = bytes_to_var(vtb_wire) as Dictionary
						_sink_str = str((d["location"] as Dictionary)["city"]),
				},
				{
					"name": "Protobuf (godobuf)",
					"fn":
					func() -> void:
						var msg := PeerPb.PeerUpdate.new()
						msg.from_bytes(pb_wire)
						_sink_str = msg.get_location().get_city(),
				},
				{
					"name": "Godot JSON",
					"fn":
					func() -> void:
						var d: Dictionary = (
							JSON.parse_string(json_wire.get_string_from_utf8()) as Dictionary
						)
						_sink_str = str((d["location"] as Dictionary)["city"]),
				},
			]
		)
	)

	categories.append(
		_measure_category(
			"mutate_sequence",
			"Selective Single-Field Mutation",
			[
				{
					"name": "OmniBuf (GDExtension Native)",
					"highlight": true,
					"baseline": true,
					"fn":
					func() -> void:
						var cur: int = OmniBufNative.opaque_get_uint(native_wire, 11)
						_sink_bytes = OmniBufNative.opaque_splice_uint(native_wire, 11, cur + 1),
				},
				{
					"name": "OmniBuf (GDScript)",
					"highlight": true,
					"fn": func() -> void: _sink_bytes = _opaque_mutate_sequence(omnibuf_wire),
				},
				{
					"name": "Godot var_to_bytes",
					"fn":
					func() -> void:
						var d: Dictionary = bytes_to_var(vtb_wire) as Dictionary
						d["sequence"] = int(d["sequence"]) + 1
						_sink_bytes = var_to_bytes(d),
				},
				{
					"name": "Protobuf (godobuf)",
					"fn": func() -> void: _sink_bytes = _godobuf_mutate_sequence(pb_wire),
				},
				{
					"name": "Godot JSON",
					"fn":
					func() -> void:
						var d: Dictionary = (
							JSON.parse_string(json_wire.get_string_from_utf8()) as Dictionary
						)
						d["sequence"] = int(d["sequence"]) + 1
						_sink_bytes = JSON.stringify(d).to_utf8_buffer(),
				},
			]
		)
	)

	categories.append(
		_measure_category(
			"encode_nested_shift",
			"Large Embedded Message Encode",
			[
				{
					"name": "OmniBuf (GDExtension Native)",
					"wireBytes": shift_native_wire.size(),
					"highlight": true,
					"baseline": true,
					"fn":
					func() -> void: _sink_bytes = OmniBufNative.encode_peer_update(shift_peer),
				},
				{
					"name": "OmniBuf (GDScript)",
					"wireBytes": shift_omni_wire.size(),
					"highlight": true,
					"fn": func() -> void: _sink_bytes = _encode_omnibuf_peer(shift_peer),
				},
				{
					"name": "Godot var_to_bytes",
					"wireBytes": shift_vtb_wire.size(),
					"fn": func() -> void: _sink_bytes = var_to_bytes(shift_peer),
				},
				{
					"name": "Protobuf (godobuf)",
					"wireBytes": shift_pb_wire.size(),
					"fn": func() -> void: _sink_bytes = shift_pb_peer.to_bytes(),
				},
				{
					"name": "Godot JSON",
					"wireBytes": shift_json_wire.size(),
					"fn": func() -> void: _sink_bytes = JSON.stringify(shift_peer).to_utf8_buffer(),
				},
			]
		)
	)

	categories.append(
		_measure_category(
			"mutate_embedded_grow",
			"Embedded Message Growth",
			[
				{
					"name": "OmniBuf (GDExtension Native)",
					"wireBytes": grown_nat_out.size(),
					"highlight": true,
					"baseline": true,
					"fn":
					func() -> void:
						_sink_bytes = OmniBufNative.opaque_grow_nested_string(
							grow_omni_wire, 9, 2, grown_dc
						),
				},
				{
					"name": "OmniBuf (GDScript)",
					"wireBytes": grown_omni_out.size(),
					"highlight": true,
					"fn":
					func() -> void:
						_sink_bytes = _opaque_grow_location_dc(grow_omni_wire, grown_dc),
				},
				{
					"name": "Godot var_to_bytes",
					"wireBytes": grown_vtb_out.size(),
					"fn":
					func() -> void: _sink_bytes = _vtb_grow_location_dc(grow_vtb_wire, grown_dc),
				},
				{
					"name": "Protobuf (godobuf)",
					"wireBytes": grown_pb_out.size(),
					"fn":
					func() -> void: _sink_bytes = _godobuf_grow_location_dc(grow_pb_wire, grown_dc),
				},
				{
					"name": "Godot JSON",
					"wireBytes": grown_json_out.size(),
					"fn":
					func() -> void: _sink_bytes = _json_grow_location_dc(grow_json_wire, grown_dc),
				},
			]
		)
	)

	var report: Dictionary = {
		"language": "godot",
		"runtime": runtime_str,
		"platform": platform,
		"arch": arch,
		"cpu": cpu,
		"workload": "PeerUpdate",
		"categories": categories,
	}

	var dir_path: String = out_path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir_path)
	var file: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
	if file == null:
		printerr("Failed to open %s for writing" % out_path)
		return 1
	file.store_string(_format_report_json(report) + "\n")
	file.close()
	print("Wrote benchmark results to %s" % out_path)
	return 0


func _measure_category(id: String, title: String, specs: Array) -> Dictionary:
	var results: Array = []
	for spec in specs:
		var fn: Callable = spec["fn"]
		var ns_per_op: float = _time_callable(fn)
		var rounded_ns: int = maxi(1, int(round(ns_per_op)))
		var ops_per_sec: int = int(round(1_000_000_000.0 / ns_per_op))
		var row: Dictionary = {
			"name": spec["name"],
			"nsPerOp": rounded_ns,
			"opsPerSec": ops_per_sec,
		}
		if spec.has("wireBytes"):
			row["wireBytes"] = int(spec["wireBytes"])
		if spec.get("highlight", false):
			row["highlight"] = true
		if spec.get("baseline", false):
			row["baseline"] = true
		results.append(row)
	results.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return a["nsPerOp"] < b["nsPerOp"]
	)

	print("[%s] %s" % [id, title])
	for r in results:
		var wb: String = " (%dB)" % r["wireBytes"] if r.has("wireBytes") else ""
		print("  %-30s %8d ns/op  %9d ops/s%s" % [r["name"], r["nsPerOp"], r["opsPerSec"], wb])
	print("")
	return {"id": id, "title": title, "unit": "ns", "results": results}


func _time_callable(fn: Callable) -> float:
	for _i in range(10):
		fn.call()
	var probe_start: int = Time.get_ticks_usec()
	var probe_iters: int = 10
	for _i in range(probe_iters):
		fn.call()
	var probe_us: int = maxi(1, Time.get_ticks_usec() - probe_start)
	@warning_ignore("integer_division")
	var iters: int = clampi((150000 * probe_iters) / probe_us, 20, 100000)

	var best_ns: float = 1e18
	for _round in range(3):
		var start_us: int = Time.get_ticks_usec()
		for _i in range(iters):
			fn.call()
		var elapsed_us: int = maxi(1, Time.get_ticks_usec() - start_us)
		var ns_per_op: float = (float(elapsed_us) * 1000.0) / float(iters)
		if ns_per_op < best_ns:
			best_ns = ns_per_op
	return best_ns


func _normalized_platform() -> String:
	match OS.get_name():
		"macOS":
			return "darwin"
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			return "linux"
		"Windows":
			return "windows"
		_:
			return OS.get_name().to_lower()


func _detect_cpu_model() -> String:
	var proc: String = OS.get_processor_name().strip_edges()
	if not proc.is_empty():
		return proc
	return Engine.get_architecture_name()


func _format_report_json(report: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append("{")
	lines.append('  "language": %s,' % JSON.stringify(report["language"]))
	lines.append('  "runtime": %s,' % JSON.stringify(report["runtime"]))
	lines.append('  "platform": %s,' % JSON.stringify(report["platform"]))
	lines.append('  "arch": %s,' % JSON.stringify(report["arch"]))
	lines.append('  "cpu": %s,' % JSON.stringify(report["cpu"]))
	lines.append('  "workload": %s,' % JSON.stringify(report["workload"]))
	lines.append('  "categories": [')
	var cats: Array = report["categories"] as Array
	for ci in range(cats.size()):
		var cat: Dictionary = cats[ci]
		lines.append("    {")
		lines.append('      "id": %s,' % JSON.stringify(cat["id"]))
		lines.append('      "title": %s,' % JSON.stringify(cat["title"]))
		lines.append('      "unit": %s,' % JSON.stringify(cat["unit"]))
		lines.append('      "results": [')
		var rows: Array = cat["results"] as Array
		for ri in range(rows.size()):
			var row: Dictionary = rows[ri]
			lines.append("        {")
			var fields := PackedStringArray()
			fields.append('          "name": %s' % JSON.stringify(row["name"]))
			fields.append('          "nsPerOp": %d' % int(row["nsPerOp"]))
			fields.append('          "opsPerSec": %d' % int(row["opsPerSec"]))
			if row.has("wireBytes"):
				fields.append('          "wireBytes": %d' % int(row["wireBytes"]))
			if row.get("highlight", false):
				fields.append('          "highlight": true')
			if row.get("baseline", false):
				fields.append('          "baseline": true')
			for fi in range(fields.size()):
				var suffix: String = "," if fi + 1 < fields.size() else ""
				lines.append(fields[fi] + suffix)
			lines.append("        }" + ("," if ri + 1 < rows.size() else ""))
		lines.append("      ]")
		lines.append("    }" + ("," if ci + 1 < cats.size() else ""))
	lines.append("  ]")
	lines.append("}")
	return "\n".join(lines)


# ============================================================================
# Canonical PeerUpdate Fixtures & Parity Checksums
# ============================================================================


func _create_sample_peer() -> Dictionary:
	return {
		"asn": 64512,
		"router_id": "edge-rtr-fra01.core.backbone.net",
		"active": true,
		"uptime_sec": 1849203,
		"rssi_dbm": -62,
		"cpu_load": 0.42875,
		"tags": SAMPLE_TAGS.duplicate(),
		"prefixes": SAMPLE_PREFIXES.duplicate(),
		"location":
		{
			"region": "eu-central-1",
			"datacenter": "FRA-Equinix-FR5",
			"city": "Frankfurt",
			"rack": 42,
			"latitude": 50.1109,
			"longitude": 8.6821,
		},
		"neighbors":
		[
			{
				"peer_asn": 3356,
				"router": "ae0.fra1.level3.net",
				"latency_us": 850,
				"established": true,
			},
			{
				"peer_asn": 1299,
				"router": "ffm-b5-link.telia.net",
				"latency_us": 920,
				"established": true,
			},
			{
				"peer_asn": 174,
				"router": "be2040.ccr41.fra03.atlas.cogentco.com",
				"latency_us": 1120,
				"established": true,
			},
			{
				"peer_asn": 2914,
				"router": "ae-12.r24.frnkge08.de.bb.gin.ntt.net",
				"latency_us": 980,
				"established": false,
			},
		],
		"sequence": 9876543210,
	}


func _create_large_nested_peer(large_dc: String, large_nb: String) -> Dictionary:
	var p: Dictionary = _create_sample_peer()
	(p["location"] as Dictionary)["datacenter"] = large_dc
	((p["neighbors"] as Array)[0] as Dictionary)["router"] = large_nb
	return p


func _create_32_neighbor_peer() -> Dictionary:
	var p: Dictionary = _create_sample_peer()
	var seed_nbs: Array = p["neighbors"] as Array
	var expanded: Array = []
	for _rep in range(8):
		for nb in seed_nbs:
			expanded.append((nb as Dictionary).duplicate())
	p["neighbors"] = expanded
	return p


func _checksum_peer(m: Dictionary) -> int:
	var h: int = FNV_OFFSET
	h = _mix(h, int(m["asn"]))
	h = _mix_str(h, str(m["router_id"]))
	h = _mix(h, 1 if bool(m["active"]) else 0)
	h = _mix(h, int(m["uptime_sec"]))
	h = _mix(h, int(m["rssi_dbm"]))
	h = _mix(h, OmniBufWire.float64_bits(float(m["cpu_load"])))
	for t in m["tags"] as Array:
		h = _mix_str(h, str(t))
	for px in m["prefixes"] as Array:
		h = _mix(h, int(px))
	var loc: Dictionary = m["location"] as Dictionary
	h = _mix_str(h, str(loc["region"]))
	h = _mix_str(h, str(loc["datacenter"]))
	h = _mix_str(h, str(loc["city"]))
	h = _mix(h, int(loc["rack"]))
	h = _mix(h, OmniBufWire.float32_bits(float(loc["latitude"])))
	h = _mix(h, OmniBufWire.float32_bits(float(loc["longitude"])))
	for nb in m["neighbors"] as Array:
		var n: Dictionary = nb as Dictionary
		h = _mix(h, int(n["peer_asn"]))
		h = _mix_str(h, str(n["router"]))
		h = _mix(h, int(n["latency_us"]))
		h = _mix(h, 1 if bool(n["established"]) else 0)
	h = _mix(h, int(m["sequence"]))
	return h


func _checksum_godobuf_peer(m: RefCounted) -> int:
	var h: int = FNV_OFFSET
	h = _mix(h, m.get_asn())
	h = _mix_str(h, m.get_router_id())
	h = _mix(h, 1 if m.get_active() else 0)
	h = _mix(h, m.get_uptime_sec())
	h = _mix(h, m.get_rssi_dbm())
	h = _mix(h, OmniBufWire.float64_bits(m.get_cpu_load()))
	for t in m.get_tags():
		h = _mix_str(h, t)
	for px in m.get_prefixes():
		h = _mix(h, px)
	var loc: RefCounted = m.get_location()
	if loc != null:
		h = _mix_str(h, loc.get_region())
		h = _mix_str(h, loc.get_datacenter())
		h = _mix_str(h, loc.get_city())
		h = _mix(h, loc.get_rack())
		h = _mix(h, OmniBufWire.float32_bits(loc.get_latitude()))
		h = _mix(h, OmniBufWire.float32_bits(loc.get_longitude()))
	for n in m.get_neighbors():
		h = _mix(h, n.get_peer_asn())
		h = _mix_str(h, n.get_router())
		h = _mix(h, n.get_latency_us())
		h = _mix(h, 1 if n.get_established() else 0)
	h = _mix(h, m.get_sequence())
	return h


func _mix(h: int, v: int) -> int:
	return (h ^ v) * FNV_PRIME


func _mix_str(h: int, s: String) -> int:
	h = _mix(h, s.length())
	if not s.is_empty():
		h = _mix(h, s.unicode_at(0))
		h = _mix(h, s.unicode_at(s.length() - 1))
	return h


# ============================================================================
# Protobuf (godobuf) Helpers
# ============================================================================


func _build_godobuf_peer(d: Dictionary) -> RefCounted:
	var msg := PeerPb.PeerUpdate.new()
	msg.set_asn(int(d["asn"]))
	msg.set_router_id(str(d["router_id"]))
	msg.set_active(bool(d["active"]))
	msg.set_uptime_sec(int(d["uptime_sec"]))
	msg.set_rssi_dbm(int(d["rssi_dbm"]))
	msg.set_cpu_load(float(d["cpu_load"]))
	for t in d["tags"] as Array:
		msg.add_tags(str(t))
	for px in d["prefixes"] as Array:
		msg.add_prefixes(int(px))
	var loc_d: Dictionary = d["location"] as Dictionary
	var loc: RefCounted = msg.new_location()
	loc.set_region(str(loc_d["region"]))
	loc.set_datacenter(str(loc_d["datacenter"]))
	loc.set_city(str(loc_d["city"]))
	loc.set_rack(int(loc_d["rack"]))
	loc.set_latitude(float(loc_d["latitude"]))
	loc.set_longitude(float(loc_d["longitude"]))
	for nb_d in d["neighbors"] as Array:
		var nb_dict: Dictionary = nb_d as Dictionary
		var nb: RefCounted = msg.add_neighbors()
		nb.set_peer_asn(int(nb_dict["peer_asn"]))
		nb.set_router(str(nb_dict["router"]))
		nb.set_latency_us(int(nb_dict["latency_us"]))
		nb.set_established(bool(nb_dict["established"]))
	msg.set_sequence(int(d["sequence"]))
	return msg


func _godobuf_mutate_sequence(wire: PackedByteArray) -> PackedByteArray:
	var msg := PeerPb.PeerUpdate.new()
	msg.from_bytes(wire)
	msg.set_sequence(msg.get_sequence() + 1)
	return msg.to_bytes()


func _godobuf_grow_location_dc(wire: PackedByteArray, grown_dc: String) -> PackedByteArray:
	var msg := PeerPb.PeerUpdate.new()
	msg.from_bytes(wire)
	msg.get_location().set_datacenter(grown_dc)
	return msg.to_bytes()


# ============================================================================
# OmniBuf (GDScript) PeerUpdate Codec with Canonical Fast Path & SWAR ASCII
# ============================================================================


func _encode_omnibuf_peer(msg: Dictionary) -> PackedByteArray:
	var enc := OmniBufEncoder.new(512)
	enc.write_uint_field(1, int(msg["asn"]))
	enc.write_string_field(2, str(msg["router_id"]))
	enc.write_bool_field(3, bool(msg["active"]))
	enc.write_uint_field(4, int(msg["uptime_sec"]))
	enc.write_sint32_field(5, int(msg["rssi_dbm"]))
	enc.write_float64_field(6, float(msg["cpu_load"]))
	enc.write_string_array_field(7, msg["tags"] as Array)
	enc.write_uint_array_field(8, msg["prefixes"] as Array)

	var loc: Dictionary = msg["location"] as Dictionary
	enc.write_tag(9, OmniBufWire.WIRE_SUB_MSG)
	var l_slot: int = enc.reserve_len2()
	enc.write_string_field(1, str(loc["region"]))
	enc.write_string_field(2, str(loc["datacenter"]))
	enc.write_string_field(3, str(loc["city"]))
	enc.write_uint_field(4, int(loc["rack"]))
	enc.write_float32_field(5, float(loc["latitude"]))
	enc.write_float32_field(6, float(loc["longitude"]))
	enc.patch_len2(l_slot)

	var neighbors: Array = msg["neighbors"] as Array
	enc.write_tag(10, OmniBufWire.WIRE_ARRAY)
	var a_slot: int = enc.reserve_len2()
	enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
	enc.write_varint(neighbors.size())
	for nb in neighbors:
		var n: Dictionary = nb as Dictionary
		var n_slot: int = enc.reserve_len2()
		enc.write_uint_field(1, int(n["peer_asn"]))
		enc.write_string_field(2, str(n["router"]))
		enc.write_uint_field(3, int(n["latency_us"]))
		enc.write_bool_field(4, bool(n["established"]))
		enc.patch_len2(n_slot)
	enc.patch_len2(a_slot)

	enc.write_uint_field(11, int(msg["sequence"]))
	return enc.to_bytes()


## Go-style canonical ascending fast path with inline varint and 64-bit SWAR ASCII checks.
func _decode_omnibuf_peer(data: PackedByteArray) -> Dictionary:
	var n: int = data.size()
	var pos: int = 0
	var b0: int
	var asn: int = 0
	var router_id: String = ""
	var active: bool = false
	var uptime_sec: int = 0
	var rssi_dbm: int = 0
	var cpu_load: float = 0.0
	var tags: Array = []
	var prefixes: Array = []
	var loc: Dictionary = {
		"region": "",
		"datacenter": "",
		"city": "",
		"rack": 0,
		"latitude": 0.0,
		"longitude": 0.0,
	}
	var neighbors: Array = []
	var sequence: int = 0

	# Field #1: asn (tag 0x21 = (1<<4)|0 -> 16 -> (16<<1)|1 = 33)
	if pos < n and data[pos] == 0x21:
		pos += 1
		b0 = data[pos]
		if (b0 & 1) != 0:
			asn = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			asn = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			asn = data.decode_u32(pos) >> 3
			pos += 4
		else:
			return _decode_omnibuf_peer_fallback(data)

	# Field #2: router_id (tag 0x55 = ((2<<4)|10)<<1|1 = 85)
	if pos < n and data[pos] == 0x55:
		pos += 1
		b0 = data[pos]
		var rlen: int
		if (b0 & 1) != 0:
			rlen = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			rlen = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		else:
			return _decode_omnibuf_peer_fallback(data)
		if pos + rlen > n or not OmniBufWire.is_clean_ascii_swar(data, pos, pos + rlen):
			return _decode_omnibuf_peer_fallback(data)
		router_id = data.slice(pos, pos + rlen).get_string_from_utf8()
		pos += rlen

	# Field #3: active (bool false=0x65, true=0x67)
	if pos < n and (data[pos] & 0xFD) == 0x65:
		active = (data[pos] & 2) != 0
		pos += 1

	# Field #4: uptime_sec (tag 0x81)
	if pos < n and data[pos] == 0x81:
		pos += 1
		b0 = data[pos]
		if (b0 & 1) != 0:
			uptime_sec = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			uptime_sec = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			uptime_sec = data.decode_u32(pos) >> 3
			pos += 4
		elif b0 == 0:
			uptime_sec = data.decode_u64(pos + 1)
			pos += 9
		else:
			return _decode_omnibuf_peer_fallback(data)

	# Field #5: rssi_dbm (sint32, tag 0xA3)
	if pos < n and data[pos] == 0xA3:
		pos += 1
		b0 = data[pos]
		var u5: int
		if (b0 & 1) != 0:
			u5 = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			u5 = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		else:
			return _decode_omnibuf_peer_fallback(data)
		rssi_dbm = OmniBufWire.sign_extend_32(((u5 >> 1) & 0x7FFFFFFFFFFFFFFF) ^ -(u5 & 1))

	# Field #6: cpu_load (float64, tag 0xD3)
	if pos + 9 <= n and data[pos] == 0xD3:
		pos += 1
		cpu_load = data.decode_double(pos)
		pos += 8

	# Field #7: tags (WireArray<WireString>, tag 0xFB)
	if pos + 4 <= n and data[pos] == 0xFB:
		pos += 1
		b0 = data[pos]
		var tlen: int
		if (b0 & 1) != 0:
			tlen = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			tlen = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		else:
			return _decode_omnibuf_peer_fallback(data)
		var tend: int = pos + tlen
		if tend > n or data[pos] != OmniBufWire.WIRE_STRING:
			return _decode_omnibuf_peer_fallback(data)
		pos += 1
		b0 = data[pos]
		if (b0 & 1) == 0:
			return _decode_omnibuf_peer_fallback(data)
		var tcnt: int = b0 >> 1
		pos += 1
		if not OmniBufWire.is_clean_ascii_swar(data, pos, tend):
			return _decode_omnibuf_peer_fallback(data)
		tags.resize(tcnt)
		for i in range(tcnt):
			var sl: int = data[pos] >> 1
			pos += 1
			tags[i] = data.slice(pos, pos + sl).get_string_from_utf8()
			pos += sl
		if pos != tend:
			return _decode_omnibuf_peer_fallback(data)

	# Field #8: prefixes (WireArray<WireUint>, 2-byte tag 0x36 0x02)
	if pos + 5 <= n and data[pos] == 0x36 and data[pos + 1] == 0x02:
		pos += 2
		b0 = data[pos]
		var plen: int
		if (b0 & 1) != 0:
			plen = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			plen = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		else:
			return _decode_omnibuf_peer_fallback(data)
		var pend: int = pos + plen
		if pend > n or data[pos] != OmniBufWire.WIRE_UINT:
			return _decode_omnibuf_peer_fallback(data)
		pos += 1
		b0 = data[pos]
		if (b0 & 1) == 0:
			return _decode_omnibuf_peer_fallback(data)
		var pcnt: int = b0 >> 1
		pos += 1
		prefixes.resize(pcnt)
		for i in range(pcnt):
			b0 = data[pos]
			if (b0 & 1) != 0:
				prefixes[i] = b0 >> 1
				pos += 1
			elif (b0 & 2) != 0:
				prefixes[i] = (b0 | (data[pos + 1] << 8)) >> 2
				pos += 2
			elif (b0 & 4) != 0:
				prefixes[i] = data.decode_u32(pos) >> 3
				pos += 4
			elif b0 == 0:
				prefixes[i] = data.decode_u64(pos + 1) & 0xFFFFFFFF
				pos += 9
			else:
				return _decode_omnibuf_peer_fallback(data)
		if pos != pend:
			return _decode_omnibuf_peer_fallback(data)

	# Field #9: location (WireSubMsg, 2-byte tag 0x72 0x02)
	if pos + 4 <= n and data[pos] == 0x72 and data[pos + 1] == 0x02:
		pos += 2
		b0 = data[pos]
		var llen: int
		if (b0 & 1) != 0:
			llen = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			llen = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			llen = data.decode_u32(pos) >> 3
			pos += 4
		else:
			return _decode_omnibuf_peer_fallback(data)
		var lend: int = pos + llen
		if lend > n:
			return _decode_omnibuf_peer_fallback(data)
		if pos < lend and data[pos] == 0x35:
			pos += 1
			var s1: int = data[pos] >> 1
			pos += 1
			loc["region"] = data.slice(pos, pos + s1).get_string_from_utf8()
			pos += s1
		if pos < lend and data[pos] == 0x55:
			pos += 1
			var s2: int = data[pos] >> 1
			pos += 1
			loc["datacenter"] = data.slice(pos, pos + s2).get_string_from_utf8()
			pos += s2
		if pos < lend and data[pos] == 0x75:
			pos += 1
			var s3: int = data[pos] >> 1
			pos += 1
			loc["city"] = data.slice(pos, pos + s3).get_string_from_utf8()
			pos += s3
		if pos < lend and data[pos] == 0x81:
			pos += 1
			loc["rack"] = data[pos] >> 1
			pos += 1
		if pos + 5 <= lend and data[pos] == 0xB1:
			pos += 1
			loc["latitude"] = data.decode_float(pos)
			pos += 4
		if pos + 5 <= lend and data[pos] == 0xD1:
			pos += 1
			loc["longitude"] = data.decode_float(pos)
			pos += 4
		if pos != lend:
			return _decode_omnibuf_peer_fallback(data)

	# Field #10: neighbors (WireArray<WireSubMsg>, 2-byte tag 0xB6 0x02)
	if pos + 5 <= n and data[pos] == 0xB6 and data[pos + 1] == 0x02:
		pos += 2
		b0 = data[pos]
		var nlen: int
		if (b0 & 1) != 0:
			nlen = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			nlen = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			nlen = data.decode_u32(pos) >> 3
			pos += 4
		else:
			return _decode_omnibuf_peer_fallback(data)
		var nend: int = pos + nlen
		if nend > n or data[pos] != OmniBufWire.WIRE_SUB_MSG:
			return _decode_omnibuf_peer_fallback(data)
		pos += 1
		b0 = data[pos]
		if (b0 & 1) == 0:
			return _decode_omnibuf_peer_fallback(data)
		var ncnt: int = b0 >> 1
		pos += 1
		neighbors.resize(ncnt)
		for i in range(ncnt):
			b0 = data[pos]
			var elen: int
			if (b0 & 1) != 0:
				elen = b0 >> 1
				pos += 1
			elif (b0 & 2) != 0:
				elen = (b0 | (data[pos + 1] << 8)) >> 2
				pos += 2
			else:
				return _decode_omnibuf_peer_fallback(data)
			var eend: int = pos + elen
			var pasn: int = 0
			var rtr: String = ""
			var lat_us: int = 0
			var est: bool = false
			if pos < eend and data[pos] == 0x21:
				pos += 1
				b0 = data[pos]
				if (b0 & 1) != 0:
					pasn = b0 >> 1
					pos += 1
				elif (b0 & 2) != 0:
					pasn = (b0 | (data[pos + 1] << 8)) >> 2
					pos += 2
				else:
					return _decode_omnibuf_peer_fallback(data)
			if pos < eend and data[pos] == 0x55:
				pos += 1
				var rl: int = data[pos] >> 1
				pos += 1
				if not OmniBufWire.is_clean_ascii_swar(data, pos, pos + rl):
					return _decode_omnibuf_peer_fallback(data)
				rtr = data.slice(pos, pos + rl).get_string_from_utf8()
				pos += rl
			if pos < eend and data[pos] == 0x61:
				pos += 1
				b0 = data[pos]
				if (b0 & 1) != 0:
					lat_us = b0 >> 1
					pos += 1
				elif (b0 & 2) != 0:
					lat_us = (b0 | (data[pos + 1] << 8)) >> 2
					pos += 2
				else:
					return _decode_omnibuf_peer_fallback(data)
			if pos < eend and (data[pos] & 0xFD) == 0x85:
				est = (data[pos] & 2) != 0
				pos += 1
			if pos != eend:
				return _decode_omnibuf_peer_fallback(data)
			neighbors[i] = {
				"peer_asn": pasn, "router": rtr, "latency_us": lat_us, "established": est
			}
		if pos != nend:
			return _decode_omnibuf_peer_fallback(data)

	# Field #11: sequence (uint64, 2-byte tag 0xC2 0x02)
	if pos + 2 < n and data[pos] == 0xC2 and data[pos + 1] == 0x02:
		pos += 2
		b0 = data[pos]
		if (b0 & 1) != 0:
			sequence = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			sequence = (b0 | (data[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			sequence = data.decode_u32(pos) >> 3
			pos += 4
		elif b0 == 0 and pos + 9 <= n:
			sequence = data.decode_u64(pos + 1)
			pos += 9
		else:
			return _decode_omnibuf_peer_fallback(data)

	if pos != n:
		return _decode_omnibuf_peer_fallback(data)

	return {
		"asn": asn,
		"router_id": router_id,
		"active": active,
		"uptime_sec": uptime_sec,
		"rssi_dbm": rssi_dbm,
		"cpu_load": cpu_load,
		"tags": tags,
		"prefixes": prefixes,
		"location": loc,
		"neighbors": neighbors,
		"sequence": sequence,
	}


func _decode_omnibuf_peer_fallback(data: PackedByteArray) -> Dictionary:
	var dec := OmniBufDecoder.new(data)
	var msg: Dictionary = {
		"asn": 0,
		"router_id": "",
		"active": false,
		"uptime_sec": 0,
		"rssi_dbm": 0,
		"cpu_load": 0.0,
		"tags": [],
		"prefixes": [],
		"location":
		{
			"region": "",
			"datacenter": "",
			"city": "",
			"rack": 0,
			"latitude": 0.0,
			"longitude": 0.0,
		},
		"neighbors": [],
		"sequence": 0,
	}
	while dec.has_more():
		var tag: int = dec.read_tag()
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		match fnum:
			1:
				msg["asn"] = dec.read_uint32()
			2:
				msg["router_id"] = dec.read_string()
			3:
				msg["active"] = wt == OmniBufWire.WIRE_BOOL_TRUE
			4:
				msg["uptime_sec"] = dec.read_varint()
			5:
				msg["rssi_dbm"] = dec.read_sint32()
			6:
				msg["cpu_load"] = dec.read_float64()
			7:
				var t_len: int = dec.read_checked_length()
				var t_end: int = dec.pos + t_len
				var t_body: OmniBufDecoder = dec.sub_decoder(dec.pos, t_end)
				var t_hdr: Array = t_body.read_array_header()
				var tags: Array = msg["tags"] as Array
				for _i in range(t_hdr[1]):
					tags.append(t_body.read_string())
				dec.pos = t_end
			8:
				var p_len: int = dec.read_checked_length()
				var p_end: int = dec.pos + p_len
				var p_body: OmniBufDecoder = dec.sub_decoder(dec.pos, p_end)
				var p_hdr: Array = p_body.read_array_header()
				var prefixes: Array = msg["prefixes"] as Array
				for _i in range(p_hdr[1]):
					prefixes.append(p_body.read_uint32())
				dec.pos = p_end
			9:
				var l_len: int = dec.read_checked_length()
				var l_end: int = dec.pos + l_len
				var l_sub: OmniBufDecoder = dec.sub_decoder(dec.pos, l_end)
				var loc: Dictionary = msg["location"] as Dictionary
				while l_sub.has_more():
					var lt: int = l_sub.read_tag()
					match lt >> 4:
						1:
							loc["region"] = l_sub.read_string()
						2:
							loc["datacenter"] = l_sub.read_string()
						3:
							loc["city"] = l_sub.read_string()
						4:
							loc["rack"] = l_sub.read_uint32()
						5:
							loc["latitude"] = l_sub.read_float32()
						6:
							loc["longitude"] = l_sub.read_float32()
						_:
							l_sub.fast_skip_value(lt & 0x0F)
				dec.pos = l_end
			10:
				var n_len: int = dec.read_checked_length()
				var n_end: int = dec.pos + n_len
				var n_body: OmniBufDecoder = dec.sub_decoder(dec.pos, n_end)
				var n_hdr: Array = n_body.read_array_header()
				var neighbors: Array = msg["neighbors"] as Array
				for _i in range(n_hdr[1]):
					var e_len: int = n_body.read_checked_length()
					var e_end: int = n_body.pos + e_len
					var e_sub: OmniBufDecoder = n_body.sub_decoder(n_body.pos, e_end)
					var nb: Dictionary = {
						"peer_asn": 0, "router": "", "latency_us": 0, "established": false
					}
					while e_sub.has_more():
						var nt: int = e_sub.read_tag()
						match nt >> 4:
							1:
								nb["peer_asn"] = e_sub.read_uint32()
							2:
								nb["router"] = e_sub.read_string()
							3:
								nb["latency_us"] = e_sub.read_uint32()
							4:
								nb["established"] = (nt & 0x0F) == OmniBufWire.WIRE_BOOL_TRUE
							_:
								e_sub.fast_skip_value(nt & 0x0F)
					neighbors.append(nb)
					n_body.pos = e_end
				dec.pos = n_end
			11:
				msg["sequence"] = dec.read_varint()
			_:
				dec.fast_skip_value(wt)
	return msg


func _opaque_lookup_city(wire: PackedByteArray) -> String:
	return OmniBufOpaque.new(wire).get_nested_string(9, 3)


func _opaque_mutate_sequence(wire: PackedByteArray) -> PackedByteArray:
	var op := OmniBufOpaque.new(wire)
	op.set_uint(11, op.get_uint(11) + 1)
	return op.marshal(false).value as PackedByteArray


func _opaque_grow_location_dc(wire: PackedByteArray, grown_dc: String) -> PackedByteArray:
	var op := OmniBufOpaque.new(wire)
	var loc: OmniBufOpaque = op.get_submsg(9)
	loc.set_string(2, grown_dc)
	var new_loc_bytes: PackedByteArray = loc.marshal(false).value as PackedByteArray
	op.set_submsg_bytes(9, new_loc_bytes)
	return op.marshal(false).value as PackedByteArray


func _vtb_grow_location_dc(wire: PackedByteArray, grown_dc: String) -> PackedByteArray:
	var d: Dictionary = bytes_to_var(wire) as Dictionary
	(d["location"] as Dictionary)["datacenter"] = grown_dc
	return var_to_bytes(d)


func _json_grow_location_dc(wire: PackedByteArray, grown_dc: String) -> PackedByteArray:
	var d: Dictionary = JSON.parse_string(wire.get_string_from_utf8()) as Dictionary
	(d["location"] as Dictionary)["datacenter"] = grown_dc
	return JSON.stringify(d).to_utf8_buffer()
