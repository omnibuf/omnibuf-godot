extends SceneTree

## Comprehensive headless Godot 4 test suite for addons/omnibuf.

var _passed: int = 0
var _failed: int = 0
var _failures: PackedStringArray = PackedStringArray()


func _init() -> void:
	_run_test("varint_boundaries_and_reserved", _test_varint_boundaries_and_reserved)
	_run_test("zigzag_and_fixed_scalars", _test_zigzag_and_fixed_scalars)
	_run_test("strict_utf8_validation", _test_strict_utf8_validation)
	_run_test("container_backpatching_and_shift", _test_container_backpatching_and_shift)
	_run_test("deterministic_map_utf8_order", _test_deterministic_map_utf8_order)
	_run_test("max_nesting_depth_32", _test_max_nesting_depth_32)
	_run_test("collection_bool_and_trailing_bytes", _test_collection_bool_and_trailing_bytes)
	_run_test("wire_extended_subtype_rules", _test_wire_extended_subtype_rules)
	_run_test("field0_trailing_and_merge", _test_field0_trailing_and_merge)
	_run_test("opaque_lookup_and_splicing", _test_opaque_lookup_and_splicing)
	_run_test("variant_and_math_roundtrips", _test_variant_and_math_roundtrips)
	_run_test("obuf_resource_save_and_load", _test_obuf_resource_save_and_load)
	_run_test("gdextension_native_simd_codec", _test_gdextension_native_simd_codec)
	_run_test("security_and_edge_regressions", _test_security_and_edge_regressions)

	print(
		(
			"\nOmniBuf Godot Unit Tests: %d passed, %d failed (out of %d tests)"
			% [_passed, _failed, _passed + _failed]
		)
	)
	if _failed > 0:
		for msg in _failures:
			printerr("  FAIL: " + msg)
		quit(1)
	else:
		quit(0)


func _run_test(name: String, fn: Callable) -> void:
	var before_fail: int = _failed
	fn.call()
	if _failed == before_fail:
		_passed += 1
		print("  [PASS] " + name)


func _assert_true(cond: bool, msg: String) -> void:
	if not cond:
		_failed += 1
		_failures.append(msg)


func _assert_eq(got: Variant, want: Variant, msg: String) -> void:
	if got != want:
		_failed += 1
		_failures.append("%s (got=%s, want=%s)" % [msg, str(got), str(want)])


func _test_varint_boundaries_and_reserved() -> void:
	var cases: Array = [
		[0, 1],
		[1, 1],
		[127, 1],
		[128, 2],
		[16383, 2],
		[16384, 4],
		[536870911, 4],
		[536870912, 9],
		[OmniBufWire.INT64_MAX, 9],
		[-1, 9],
		[OmniBufWire.INT64_MIN, 9],
	]
	for item in cases:
		var val: int = item[0]
		var want_len: int = item[1]
		var enc := OmniBufEncoder.new(16)
		enc.write_varint(val)
		var wire: PackedByteArray = enc.to_bytes()
		_assert_eq(wire.size(), want_len, "varint length for %d" % val)
		var dec := OmniBufDecoder.new(wire)
		var got: int = dec.read_varint()
		_assert_true(not dec.has_error(), "varint decode error for %d: %s" % [val, dec.error])
		_assert_eq(got, val, "varint roundtrip for %d" % val)

	# Non-minimal 2-byte and 9-byte encodings of 0 must be accepted
	var non_min_2 := PackedByteArray([0x02, 0x00])
	var dec2 := OmniBufDecoder.new(non_min_2)
	_assert_eq(dec2.read_varint(), 0, "non-minimal 2-byte varint(0)")
	_assert_true(not dec2.has_error(), "non-minimal 2-byte varint should succeed")

	var non_min_9 := PackedByteArray([0x00, 0x2A, 0, 0, 0, 0, 0, 0, 0])
	var dec9 := OmniBufDecoder.new(non_min_9)
	_assert_eq(dec9.read_varint(), 42, "non-minimal 9-byte varint(42)")
	_assert_true(not dec9.has_error(), "non-minimal 9-byte varint should succeed")

	# All 31 reserved markers (b & 0x07) == 0 && b != 0 must be rejected
	for b in range(8, 256, 8):
		var bad := PackedByteArray([b, 0, 0, 0, 0, 0, 0, 0, 0])
		var dec_bad := OmniBufDecoder.new(bad)
		dec_bad.read_varint()
		_assert_true(dec_bad.has_error(), "reserved marker 0x%02x must fail" % b)

	# Unsigned 64-bit decimal formatting
	_assert_eq(OmniBufWire.uint64_to_decimal(-1), "18446744073709551615", "uint64 max decimal")
	_assert_eq(
		OmniBufWire.uint64_to_decimal(OmniBufWire.INT64_MIN),
		"9223372036854775808",
		"uint64 2^63 decimal"
	)


func _test_zigzag_and_fixed_scalars() -> void:
	var sint_vals: Array = [
		0, 1, -1, 2, -2, 2147483647, -2147483648, OmniBufWire.INT64_MAX, OmniBufWire.INT64_MIN
	]
	for v in sint_vals:
		var z: int = OmniBufWire.zigzag_encode(v)
		_assert_eq(OmniBufWire.zigzag_decode(z), v, "zigzag roundtrip for %d" % v)

	var enc := OmniBufEncoder.new(64)
	enc.write_fixed32(0xDEADBEEF)
	enc.write_fixed64((0xCAFEBABE << 32) | 0xDEADBEEF)
	enc.write_sfixed32(-123456789)
	enc.write_sfixed64(-987654321012345)
	enc.write_float32(-12.5)
	enc.write_float64(-0.0)
	var dec := OmniBufDecoder.new(enc.to_bytes())
	_assert_eq(dec.read_fixed32(), 0xDEADBEEF, "fixed32")
	_assert_eq(dec.read_fixed64(), (0xCAFEBABE << 32) | 0xDEADBEEF, "fixed64")
	_assert_eq(dec.read_sfixed32(), -123456789, "sfixed32")
	_assert_eq(dec.read_sfixed64(), -987654321012345, "sfixed64")
	_assert_eq(dec.read_float32(), -12.5, "float32")
	var nz: float = dec.read_float64()
	_assert_true(OmniBufWire.is_neg_zero(nz), "negative zero float64 must preserve sign bit")
	_assert_true(not dec.has_error(), "fixed scalar decode should succeed")


func _test_strict_utf8_validation() -> void:
	var valid_cases: Array = [
		"hello world".to_utf8_buffer(),
		"日本語 🚀 مرحبا".to_utf8_buffer(),
		PackedByteArray([0x61, 0x00, 0x62]),
	]
	for buf in valid_cases:
		var st: int = OmniBufWire.validate_utf8(buf, 0, buf.size())
		_assert_true(st != OmniBufWire.UTF8_INVALID, "valid UTF-8 rejected")

	var invalid_cases: Array = [
		PackedByteArray([0xC0, 0xAF]),
		PackedByteArray([0xE0, 0x80, 0xAF]),
		PackedByteArray([0xED, 0xA0, 0x80]),
		PackedByteArray([0xED, 0xBF, 0xBF]),
		PackedByteArray([0xF4, 0x90, 0x80, 0x80]),
		PackedByteArray([0x80]),
		PackedByteArray([0xC2]),
		PackedByteArray([0xE2, 0x82]),
		PackedByteArray([0xF0, 0x9F, 0x98]),
	]
	for bad in invalid_cases:
		var st: int = OmniBufWire.validate_utf8(bad, 0, bad.size())
		_assert_eq(st, OmniBufWire.UTF8_INVALID, "invalid UTF-8 must be rejected")


func _test_container_backpatching_and_shift() -> void:
	var big_str: String = "x".repeat(20000)
	var enc := OmniBufEncoder.new(64)
	enc.write_tag(1, OmniBufWire.WIRE_SUB_MSG)
	var slot: int = enc.reserve_len2()
	enc.write_string_field(1, big_str)
	enc.patch_len2(slot)
	var wire: PackedByteArray = enc.to_bytes()
	var res: OmniBufWire.Result = OmniBufBlind.decode_blind(wire)
	_assert_true(res.ok, "20 KiB backpatched submsg blind decode failed: %s" % res.error)
	var root: Dictionary = res.value as Dictionary
	var inner: Dictionary = root["field_1"] as Dictionary
	_assert_eq((inner["field_1"] as String).length(), 20000, "20 KiB inner string length")


func _test_deterministic_map_utf8_order() -> void:
	var enc := OmniBufEncoder.new(128)
	(
		enc
		. write_string_uint_map_field(
			1,
			{
				"🚀_astral": 1,
				"！_bmp_ff01": 2,
				"alpha": 3,
			}
		)
	)
	var wire: PackedByteArray = enc.to_bytes()
	var json_res: OmniBufWire.Result = OmniBufBlind.decode_blind_json(wire)
	_assert_true(json_res.ok, "map blind json failed: %s" % json_res.error)
	var js: String = json_res.value as String
	var idx_alpha: int = js.find("alpha")
	var idx_ff01: int = js.find("！_bmp_ff01")
	var idx_astral: int = js.find("🚀_astral")
	_assert_true(
		idx_alpha >= 0 and idx_alpha < idx_ff01 and idx_ff01 < idx_astral,
		"map keys must sort in canonical UTF-8 byte order: " + js
	)


func _test_max_nesting_depth_32() -> void:
	# Build depth-32 nested submessages (valid) and depth-33 (must fail)
	var valid_wire := PackedByteArray()
	for _i in range(32):
		var enc := OmniBufEncoder.new(valid_wire.size() + 8)
		enc.write_submsg_bytes_field(1, valid_wire)
		valid_wire = enc.to_bytes()
	var ok_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(valid_wire)
	_assert_true(ok_res.ok, "depth 32 must be valid: %s" % ok_res.error)

	var too_deep_enc := OmniBufEncoder.new(valid_wire.size() + 8)
	too_deep_enc.write_submsg_bytes_field(1, valid_wire)
	var fail_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(too_deep_enc.to_bytes())
	_assert_true(not fail_res.ok, "depth 33 must fail MaxNestingDepth=32")


func _test_collection_bool_and_trailing_bytes() -> void:
	# Canonical bools 0x00 / 0x01 accepted; 0x02 rejected
	var good_arr := OmniBufEncoder.new(16)
	good_arr.write_tag(1, OmniBufWire.WIRE_ARRAY)
	var slot: int = good_arr.reserve_len2()
	good_arr.write_byte(OmniBufWire.WIRE_BOOL_FALSE)
	good_arr.write_varint(2)
	good_arr.write_byte(0)
	good_arr.write_byte(1)
	good_arr.patch_len2(slot)
	var ok_res: OmniBufWire.Result = OmniBufBlind.decode_blind(good_arr.to_bytes())
	_assert_true(ok_res.ok, "valid bool array failed: %s" % ok_res.error)
	_assert_eq((ok_res.value as Dictionary)["field_1"], [false, true], "bool array values")

	var bad_bool := OmniBufEncoder.new(16)
	bad_bool.write_tag(1, OmniBufWire.WIRE_ARRAY)
	var bslot: int = bad_bool.reserve_len2()
	bad_bool.write_byte(OmniBufWire.WIRE_BOOL_FALSE)
	bad_bool.write_varint(1)
	bad_bool.write_byte(2)
	bad_bool.patch_len2(bslot)
	var bad_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(bad_bool.to_bytes())
	_assert_true(not bad_res.ok, "non-canonical bool 0x02 in array must fail")

	# Trailing bytes when count == 0 must be rejected
	var trailing_arr := OmniBufEncoder.new(16)
	trailing_arr.write_tag(1, OmniBufWire.WIRE_ARRAY)
	var tslot: int = trailing_arr.reserve_len2()
	trailing_arr.write_byte(OmniBufWire.WIRE_UINT)
	trailing_arr.write_varint(0)
	trailing_arr.write_byte(0xFF)
	trailing_arr.patch_len2(tslot)
	var trail_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(trailing_arr.to_bytes())
	_assert_true(not trail_res.ok, "empty array with trailing byte must fail")


func _test_wire_extended_subtype_rules() -> void:
	# ByteLen == 0 must fail
	var empty_ext := OmniBufEncoder.new(8)
	empty_ext.write_tag(1, OmniBufWire.WIRE_EXTENDED)
	empty_ext.write_varint(0)
	var res_bad: OmniBufWire.Result = OmniBufDecoder.validate_packet(empty_ext.to_bytes())
	_assert_true(not res_bad.ok, "WireExtended with 0 bytes must fail")

	# ByteLen >= 1 passes structural validation
	var valid_ext := OmniBufEncoder.new(8)
	valid_ext.write_tag(1, OmniBufWire.WIRE_EXTENDED)
	valid_ext.write_extended(0x42, PackedByteArray([1, 2, 3]))
	var res_ok: OmniBufWire.Result = OmniBufDecoder.validate_packet(valid_ext.to_bytes())
	_assert_true(res_ok.ok, "WireExtended with subtype byte must validate: %s" % res_ok.error)


func _test_field0_trailing_and_merge() -> void:
	# Write data fields first, then trailing Field #0 SchemaMeta
	var enc := OmniBufEncoder.new(128)
	enc.write_uint_field(1, 42)
	enc.write_string_field(2, "frankfurt")
	var meta := OmniBufWire.SchemaMeta.new("Peer", {1: "asn", 2: "city"})
	enc.write_field0(meta)
	var json_res: OmniBufWire.Result = OmniBufBlind.decode_blind_json(enc.to_bytes())
	_assert_true(json_res.ok, "trailing Field #0 blind json failed: %s" % json_res.error)
	_assert_eq(
		json_res.value,
		'{"asn":42,"city":"frankfurt"}',
		"trailing Field #0 must retroactively name earlier fields"
	)


func _test_opaque_lookup_and_splicing() -> void:
	var sub_enc := OmniBufEncoder.new(32)
	sub_enc.write_string_field(3, "Frankfurt")
	var enc := OmniBufEncoder.new(128)
	enc.write_uint_field(1, 64512)
	enc.write_string_field(2, "rtr-01")
	enc.write_bool_field(3, true)
	enc.write_submsg_bytes_field(9, sub_enc.to_bytes())
	enc.write_uint_field(11, 100)
	var orig: PackedByteArray = enc.to_bytes()
	var orig_copy: PackedByteArray = orig.duplicate()

	var op := OmniBufOpaque.new(orig)
	_assert_eq(op.get_uint(1), 64512, "opaque get_uint")
	_assert_eq(op.get_string(2), "rtr-01", "opaque get_string")
	_assert_eq(op.get_bool(3), true, "opaque get_bool")
	_assert_eq(op.get_submsg(9).get_string(3), "Frankfurt", "opaque nested get_string")
	_assert_eq(op.get_uint(11), 100, "opaque get_uint sequence")

	op.set_uint(11, 9876543210)
	op.set_string(2, "router-grown-".repeat(20))
	op.clear_field(3)
	op.set_sint(5, -62)
	var spliced_res: OmniBufWire.Result = op.marshal(true)
	_assert_true(spliced_res.ok, "opaque splice failed: %s" % spliced_res.error)
	_assert_eq(orig, orig_copy, "original raw_bytes must remain unmutated")

	var op2 := OmniBufOpaque.new(spliced_res.value as PackedByteArray)
	_assert_eq(op2.get_uint(1), 64512, "untouched field #1 preserved")
	_assert_eq(op2.get_string(2), "router-grown-".repeat(20), "grown string spliced")
	_assert_eq(op2.get_bool(3, false), false, "deleted field #3 removed")
	_assert_eq(op2.get_sint(5), -62, "inserted field #5 present")
	_assert_eq(op2.get_submsg(9).get_string(3), "Frankfurt", "untouched submsg preserved")
	_assert_eq(op2.get_uint(11), 9876543210, "spliced sequence updated")


func _test_variant_and_math_roundtrips() -> void:
	var v2 := Vector2(1.5, -2.25)
	var v3 := Vector3(10.0, 20.5, -30.25)
	var v4 := Vector4(1.0, 2.0, 3.0, 4.0)
	var q := Quaternion(0.0, 0.70710677, 0.0, 0.70710677)
	var col := Color(0.25, 0.5, 0.75, 1.0)
	var xform := Transform3D(Basis.from_euler(Vector3(0.2, 0.4, 0.6)), Vector3(5.0, -3.0, 12.5))

	var payload: Dictionary = {
		"name": "PlayerOne",
		"hp": 100,
		"alive": true,
		"nothing": null,
		"score": 9876.5,
		"raw": PackedByteArray([0xDE, 0xAD, 0xBE, 0xEF]),
		"pos2": v2,
		"pos3": v3,
		"vec4": v4,
		"rot": q,
		"tint": col,
		"xform": xform,
		"inventory": ["sword", 42, Vector2(3.0, 4.0)],
		"nested": {"guild": "omnibuf", "rank": 7},
	}

	var enc_res: OmniBufWire.Result = OmniBufVariant.encode_dictionary(payload)
	_assert_true(enc_res.ok, "encode_dictionary failed: %s" % enc_res.error)
	var dec_res: OmniBufWire.Result = OmniBufVariant.decode_dictionary(
		enc_res.value as PackedByteArray
	)
	_assert_true(dec_res.ok, "decode_dictionary failed: %s" % dec_res.error)
	var got: Dictionary = dec_res.value as Dictionary
	_assert_eq(got["name"], "PlayerOne", "variant string")
	_assert_eq(got["hp"], 100, "variant int")
	_assert_eq(got["alive"], true, "variant bool")
	_assert_eq(got["nothing"], null, "variant null")
	_assert_eq(got["score"], 9876.5, "variant float")
	_assert_eq(got["raw"], PackedByteArray([0xDE, 0xAD, 0xBE, 0xEF]), "variant bytes")
	_assert_eq(got["pos2"], v2, "variant Vector2")
	_assert_eq(got["pos3"], v3, "variant Vector3")
	_assert_eq(got["vec4"], v4, "variant Vector4")
	_assert_true((got["rot"] as Quaternion).is_equal_approx(q), "variant Quaternion")
	_assert_true((got["tint"] as Color).is_equal_approx(col), "variant Color")
	_assert_true((got["xform"] as Transform3D).is_equal_approx(xform), "variant Transform3D")
	_assert_eq(got["inventory"], ["sword", 42, Vector2(3.0, 4.0)], "variant Array")
	_assert_eq((got["nested"] as Dictionary)["guild"], "omnibuf", "variant nested Dictionary")


func _test_obuf_resource_save_and_load() -> void:
	var saver := ObufResourceSaver.new()
	var loader := ObufResourceLoader.new()
	var tmp_path: String = OS.get_cache_dir().path_join("omnibuf_test_save.obuf")

	var pkt_res: OmniBufWire.Result = OmniBufPacket.from_dictionary(
		{"level": 12, "spawn": Vector3(1.0, 2.0, 3.0), "hero": "Ada"}
	)
	_assert_true(pkt_res.ok, "OmniBufPacket.from_dictionary failed: %s" % pkt_res.error)
	var pkt: OmniBufPacket = pkt_res.value as OmniBufPacket
	_assert_true(saver._recognize(pkt), "saver must recognize OmniBufPacket")
	var save_err: Error = saver._save(pkt, tmp_path, 0)
	_assert_eq(save_err, OK, "ObufResourceSaver._save failed")

	var loaded: Variant = loader._load(tmp_path, tmp_path, false, 0)
	_assert_true(loaded is OmniBufPacket, "ObufResourceLoader._load must return OmniBufPacket")
	var loaded_pkt: OmniBufPacket = loaded as OmniBufPacket
	_assert_eq(loaded_pkt.raw_bytes, pkt.raw_bytes, "loaded .obuf bytes match saved bytes")
	var dict_res: OmniBufWire.Result = loaded_pkt.to_dictionary()
	_assert_true(dict_res.ok, "loaded packet to_dictionary failed: %s" % dict_res.error)
	_assert_eq((dict_res.value as Dictionary)["hero"], "Ada", "loaded hero field")
	_assert_eq((dict_res.value as Dictionary)["spawn"], Vector3(1.0, 2.0, 3.0), "loaded Vector3")

	# Corrupt .obuf file must fail loader validation
	var corrupt_path: String = OS.get_cache_dir().path_join("omnibuf_test_corrupt.obuf")
	var f: FileAccess = FileAccess.open(corrupt_path, FileAccess.WRITE)
	f.store_buffer(PackedByteArray([0x08]))
	f.close()
	var bad_loaded: Variant = loader._load(corrupt_path, corrupt_path, false, 0)
	_assert_eq(bad_loaded, ERR_FILE_CORRUPT, "corrupt .obuf must return ERR_FILE_CORRUPT")

	DirAccess.remove_absolute(tmp_path)
	DirAccess.remove_absolute(corrupt_path)


func _test_gdextension_native_simd_codec() -> void:
	_assert_true(
		ClassDB.class_exists("OmniBufNative"),
		"OmniBufNative GDExtension class must be loaded (run `just build-ext`)"
	)
	if not ClassDB.class_exists("OmniBufNative"):
		return

	# Self-describing dictionary encode / decode / blind JSON / validate
	var sample_dict: Dictionary = {"city": "Frankfurt", "rank": 42, "ok": true, "ratio": 0.5}
	var dict_wire: PackedByteArray = OmniBufNative.encode_dict(sample_dict)
	_assert_true(dict_wire.size() > 0, "native encode_dict non-empty")
	_assert_true(OmniBufNative.validate(dict_wire), "native validate accepts valid packet")
	_assert_true(
		not OmniBufNative.validate(PackedByteArray([0x08])),
		"native validate rejects reserved prefix-varint"
	)
	var decoded_dict: Dictionary = OmniBufNative.decode_dict(dict_wire)
	_assert_eq(decoded_dict["city"], "Frankfurt", "native decode_dict string")
	_assert_eq(decoded_dict["rank"], 42, "native decode_dict int")
	_assert_eq(decoded_dict["ok"], true, "native decode_dict bool")
	_assert_eq(
		OmniBufNative.decode_blind_json(dict_wire),
		'{"city":"Frankfurt","ok":true,"rank":42,"ratio":0.5}',
		"native decode_blind_json"
	)

	# PeerUpdate encode / decode / opaque lookup / splice / grow parity
	var peer: Dictionary = {
		"asn": 64512,
		"router_id": "edge-rtr-fra01.core.backbone.net",
		"active": true,
		"uptime_sec": 1849203,
		"rssi_dbm": -62,
		"cpu_load": 0.42875,
		"tags": ["tier1", "ebgp", "eu-central", "ixp-de-cix"],
		"prefixes": [167772160, 172032000, 3232235520, 2886729728, 134744072, 134743040],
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
	var wire: PackedByteArray = OmniBufNative.encode_peer_update(peer)
	_assert_eq(wire.size(), 366, "native PeerUpdate canonical wire size 366B")
	var decoded_peer: Dictionary = OmniBufNative.decode_peer_update(wire)
	_assert_eq(decoded_peer["asn"], 64512, "native PeerUpdate asn")
	_assert_eq(
		(decoded_peer["location"] as Dictionary)["city"], "Frankfurt", "native PeerUpdate city"
	)
	_assert_eq(
		OmniBufNative.opaque_get_nested_string(wire, 9, 3),
		"Frankfurt",
		"native opaque_get_nested_string"
	)
	_assert_eq(OmniBufNative.opaque_get_uint(wire, 11), 9876543210, "native opaque_get_uint")

	var spliced: PackedByteArray = OmniBufNative.opaque_splice_uint(wire, 11, 9876543211)
	_assert_eq(OmniBufNative.opaque_get_uint(spliced, 11), 9876543211, "native opaque_splice_uint")
	_assert_eq(
		OmniBufNative.opaque_get_nested_string(spliced, 9, 3),
		"Frankfurt",
		"native splice preserves siblings"
	)

	var big_dc: String = "g".repeat(20480)
	var grown: PackedByteArray = OmniBufNative.opaque_grow_nested_string(wire, 9, 2, big_dc)
	_assert_eq(
		OmniBufNative.opaque_get_nested_string(grown, 9, 2).length(),
		20480,
		"native opaque_grow_nested_string 20 KiB"
	)
	_assert_eq(
		OmniBufNative.opaque_get_uint(grown, 11),
		9876543210,
		"native opaque_grow_nested_string preserves trailing sequence"
	)

	# Generic opaque_splice_field deletion
	var deleted: PackedByteArray = OmniBufNative.opaque_splice_field(wire, 11, PackedByteArray())
	_assert_eq(OmniBufNative.opaque_get_uint(deleted, 11), 0, "native opaque_splice_field delete")


func _test_security_and_edge_regressions() -> void:
	# 1. 10-byte negative-length OmniBufOpaque packet (length = -10 in 9-byte varint):
	#    must return immediately with no hang or negative-index crash.
	var neg_len_pkt := PackedByteArray([0x35, 0x00, 0xF6, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
	var neg_op := OmniBufOpaque.new(neg_len_pkt)
	_assert_eq(neg_op.get_uint(1, 77), 77, "negative-length opaque get_uint returns default")
	_assert_eq(neg_op.get_string(1, "def"), "def", "negative-length opaque get_string default")
	neg_op.set_uint(2, 123)
	var neg_splice: OmniBufWire.Result = neg_op.marshal(false)
	_assert_true(not neg_splice.ok, "negative-length opaque splice must fail cleanly")

	# Also test invalid field 0 non-submsg tag and empty WireExtended in _scan_last_field_bounds
	var bad_f0_pkt := PackedByteArray([0x01, 0x03])
	var bad_f0_op := OmniBufOpaque.new(bad_f0_pkt)
	_assert_eq(bad_f0_op.get_uint(0, 99), 99, "field 0 non-submsg rejected in opaque scan")
	var empty_ext_pkt := PackedByteArray([0x3F, 0x01])
	var empty_ext_op := OmniBufOpaque.new(empty_ext_pkt)
	_assert_eq(empty_ext_op.get_uint(1, 55), 55, "0-byte WireExtended rejected in opaque scan")

	# 2. Cyclic Dictionary and Array rejection in OmniBufVariant and OmniBufNative.
	var cyc_dict: Dictionary = {}
	cyc_dict["self"] = cyc_dict
	var cyc_d_res: OmniBufWire.Result = OmniBufVariant.encode_dictionary(cyc_dict)
	_assert_true(not cyc_d_res.ok, "cyclic Dictionary must fail in encode_dictionary")
	var cyc_v_res: OmniBufWire.Result = OmniBufVariant.encode_variant(cyc_dict)
	_assert_true(not cyc_v_res.ok, "cyclic Dictionary must fail in encode_variant")

	var cyc_arr: Array = []
	cyc_arr.append(cyc_arr)
	var cyc_a_res: OmniBufWire.Result = OmniBufVariant.encode_variant(cyc_arr)
	_assert_true(not cyc_a_res.ok, "cyclic Array must fail in encode_variant")

	var mut_d: Dictionary = {}
	var mut_a: Array = [mut_d]
	mut_d["arr"] = mut_a
	var mut_res: OmniBufWire.Result = OmniBufVariant.encode_dictionary(mut_d)
	_assert_true(not mut_res.ok, "mutual Dictionary/Array cycle must fail")

	# Non-cyclic shared DAG reference must still succeed.
	var shared: Dictionary = {"k": 1}
	var dag: Dictionary = {"a": shared, "b": shared}
	var dag_res: OmniBufWire.Result = OmniBufVariant.encode_dictionary(dag)
	_assert_true(dag_res.ok, "non-cyclic shared Dictionary DAG should succeed")

	# 3. Invalid UTF-8 rejected in OmniBufOpaque.get_string and get_nested_string.
	var bad_utf8_raw := PackedByteArray([0x35, 0x05, 0xC3, 0x28])  # fnum=1 WireString len=2 bad utf8
	var bad_str_op := OmniBufOpaque.new(bad_utf8_raw)
	_assert_eq(
		bad_str_op.get_string(1, "fallback"),
		"fallback",
		"OmniBufOpaque.get_string must reject invalid UTF-8"
	)
	var nested_bad := OmniBufEncoder.new(16)
	nested_bad.write_submsg_bytes_field(9, bad_utf8_raw)
	var nested_op := OmniBufOpaque.new(nested_bad.to_bytes())
	_assert_eq(
		nested_op.get_nested_string(9, 1, "nested_fallback"),
		"nested_fallback",
		"OmniBufOpaque.get_nested_string must reject invalid UTF-8"
	)

	# 4. OmniBufDecoder.read_field0_schema_meta validates max_depth bounds.
	var f0_bad_low: OmniBufWire.Result = OmniBufDecoder.read_field0_schema_meta(
		PackedByteArray(), 0
	)
	_assert_true(not f0_bad_low.ok, "read_field0_schema_meta rejects max_depth=0")
	var f0_bad_hi: OmniBufWire.Result = OmniBufDecoder.read_field0_schema_meta(
		PackedByteArray(), 33
	)
	_assert_true(not f0_bad_hi.ok, "read_field0_schema_meta rejects max_depth=33")

	# 5. OmniBufVariant enforces depth through math decoders inside deeply nested dicts.
	var deep_vec: Dictionary = {"v": Vector3(1.0, 2.0, 3.0)}
	for _i in range(32):
		deep_vec = {"n": deep_vec}
	var deep_enc := OmniBufEncoder.new(128)
	# Build depth-32 dict manually containing a Vector3 at depth 32 -> Vector3 body is depth 33.
	var v3_pkt: PackedByteArray = OmniBufVariant.encode_vector3(Vector3(1.0, 2.0, 3.0))
	var leaf := OmniBufEncoder.new(32)
	leaf.write_tag(1, OmniBufWire.WIRE_EXTENDED)
	leaf.write_extended(OmniBufVariant.EXT_VECTOR3, v3_pkt)
	var nested_bytes: PackedByteArray = leaf.to_bytes()
	for _i in range(32):
		var wrap := OmniBufEncoder.new(nested_bytes.size() + 8)
		wrap.write_submsg_bytes_field(1, nested_bytes)
		nested_bytes = wrap.to_bytes()
	var deep_dec: OmniBufWire.Result = OmniBufVariant.decode_dictionary(nested_bytes)
	_assert_true(not deep_dec.ok, "Vector3 at depth 33 must fail max nesting depth")
	_assert_eq(deep_enc.to_bytes().size(), 0, "unused encoder sanity")

	# 6. GDExtension native security checks.
	if not ClassDB.class_exists("OmniBufNative"):
		return

	# OmniBufNative.validate() must accept WireExtended (Vector3) packets!
	var vec3_res: OmniBufWire.Result = OmniBufVariant.encode_dictionary(
		{"pos": Vector3(1.0, 2.0, 3.0)}
	)
	_assert_true(vec3_res.ok, "encode_dictionary with Vector3 succeeded")
	_assert_true(
		OmniBufNative.validate(vec3_res.value as PackedByteArray),
		"OmniBufNative.validate must accept WireExtended Vector3 packets"
	)

	# OmniBufNative.encode_dict must reject cyclic dicts, non-string keys, and unsupported values.
	_assert_eq(
		OmniBufNative.encode_dict(cyc_dict).size(),
		0,
		"OmniBufNative.encode_dict must reject cyclic Dictionary"
	)
	_assert_eq(
		OmniBufNative.encode_dict({123: "v"}).size(),
		0,
		"OmniBufNative.encode_dict must reject non-string keys"
	)
	_assert_eq(
		OmniBufNative.encode_dict({"v": Vector3.ZERO}).size(),
		0,
		"OmniBufNative.encode_dict must reject unsupported Variant value"
	)

	# Wrong-type dynamic callv to OmniBufNative must not crash.
	var native_obj: Object = OmniBufNative
	var wrong_val: Variant = native_obj.callv("validate", [12345])
	_assert_eq(wrong_val, null, "wrong-type callv to validate returns null safely")
	var wrong_dec: Variant = native_obj.callv("decode_peer_update", ["not_bytes"])
	_assert_eq(wrong_dec, null, "wrong-type callv to decode_peer_update returns null safely")
	var wrong_enc: Variant = native_obj.callv("encode_peer_update", [42])
	_assert_eq(wrong_enc, null, "wrong-type callv to encode_peer_update returns null safely")
	var too_many: Variant = native_obj.callv("validate", [PackedByteArray(), 1])
	_assert_eq(too_many, null, "too-many-args callv to validate returns null safely")

	# decode_peer_update rejects trailing bytes in WireArray and clears output on error.
	var bad_peer := OmniBufEncoder.new(32)
	bad_peer.write_uint_field(1, 64512)
	bad_peer.write_tag(8, OmniBufWire.WIRE_ARRAY)
	var bslot: int = bad_peer.reserve_len2()
	bad_peer.write_byte(OmniBufWire.WIRE_UINT)
	bad_peer.write_varint(1)
	bad_peer.write_varint(42)
	bad_peer.write_byte(0xFF)  # trailing byte inside WireArray
	bad_peer.patch_len2(bslot)
	var bad_peer_out: Dictionary = OmniBufNative.decode_peer_update(bad_peer.to_bytes())
	_assert_true(
		bad_peer_out.is_empty(), "decode_peer_update must return empty dict on trailing array bytes"
	)

	# decode_peer_update appends repeated WireArray fields instead of overwriting.
	var rep_peer := OmniBufEncoder.new(64)
	for v in [10, 20]:
		rep_peer.write_tag(8, OmniBufWire.WIRE_ARRAY)
		var rslot: int = rep_peer.reserve_len2()
		rep_peer.write_byte(OmniBufWire.WIRE_UINT)
		rep_peer.write_varint(1)
		rep_peer.write_varint(v)
		rep_peer.patch_len2(rslot)
	var rep_out: Dictionary = OmniBufNative.decode_peer_update(rep_peer.to_bytes())
	_assert_eq(
		rep_out["prefixes"], [10, 20], "decode_peer_update must append repeated array fields"
	)

	# opaque_grow_nested_string merges multi-segment submessages and preserves sibling fields.
	var loc_seg1 := OmniBufEncoder.new(32)
	loc_seg1.write_string_field(1, "eu-central")
	var loc_seg2 := OmniBufEncoder.new(32)
	loc_seg2.write_string_field(2, "FRA1")
	var ms_pkt := OmniBufEncoder.new(64)
	ms_pkt.write_submsg_bytes_field(9, loc_seg1.to_bytes())
	ms_pkt.write_submsg_bytes_field(9, loc_seg2.to_bytes())
	var merged_grown: PackedByteArray = OmniBufNative.opaque_grow_nested_string(
		ms_pkt.to_bytes(), 9, 2, "FRA-MERGED"
	)
	_assert_eq(
		OmniBufNative.opaque_get_nested_string(merged_grown, 9, 1),
		"eu-central",
		"opaque_grow_nested_string preserves earlier submsg segment fields"
	)
	_assert_eq(
		OmniBufNative.opaque_get_nested_string(merged_grown, 9, 2),
		"FRA-MERGED",
		"opaque_grow_nested_string updates target field in merged submsg"
	)

	# opaque_splice_uint rejects field number 0 (leaves packet unchanged).
	var valid_small := OmniBufEncoder.new(16)
	valid_small.write_uint_field(1, 7)
	var small_bytes: PackedByteArray = valid_small.to_bytes()
	_assert_eq(
		OmniBufNative.opaque_splice_uint(small_bytes, 0, 99),
		small_bytes,
		"opaque_splice_uint rejects fnum 0"
	)
