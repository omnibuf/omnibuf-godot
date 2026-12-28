extends SceneTree

## Headless Godot 4 GDScript conformance adapter for OmniBuf conformance-runner.
## Exercises addons/omnibuf/ directly for Tier 3 (Annotated Struct) and Tier 4 (Blind).

const TIER_PLUGIN: int = 1
const TIER_PROTOBUF_TYPES: int = 2
const TIER_ANNOTATED_STRUCT: int = 3
const TIER_BLIND: int = 4
const MAX_FRAME_BYTES: int = 16777216


func _init() -> void:
	var port: int = _parse_port_arg()
	if port <= 0:
		push_error("conformance_godot.gd: missing --port=<port> argument")
		quit(1)
		return
	var exit_code: int = _run_loop(port)
	quit(exit_code)


func _parse_port_arg() -> int:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			return arg.substr(7).to_int()
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--port="):
			return arg.substr(7).to_int()
	return 0


func _run_loop(port: int) -> int:
	var peer := StreamPeerTCP.new()
	var err: Error = peer.connect_to_host("127.0.0.1", port)
	if err != OK:
		push_error("conformance_godot.gd: connect_to_host failed: %d" % err)
		return 1
	var deadline_ms: int = Time.get_ticks_msec() + 10000
	while true:
		peer.poll()
		var st: int = peer.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			break
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			push_error("conformance_godot.gd: TCP connection failed")
			return 1
		if Time.get_ticks_msec() > deadline_ms:
			push_error("conformance_godot.gd: TCP connection timeout")
			return 1
		OS.delay_msec(1)
	peer.set_no_delay(true)

	while true:
		var hdr: PackedByteArray = _read_exact(peer, 4)
		if hdr.is_empty():
			break
		if hdr.size() < 4:
			push_error("conformance_godot.gd: truncated frame length prefix")
			return 1
		var frame_len: int = hdr.decode_u32(0)
		if frame_len > MAX_FRAME_BYTES:
			push_error("conformance_godot.gd: frame size %d exceeds limit" % frame_len)
			return 1
		var req_bytes: PackedByteArray = (
			_read_exact(peer, frame_len) if frame_len > 0 else PackedByteArray()
		)
		if req_bytes.size() < frame_len:
			push_error("conformance_godot.gd: truncated frame payload")
			return 1

		var resp_bytes: PackedByteArray = _handle_request_frame(req_bytes)
		var out_hdr := PackedByteArray()
		out_hdr.resize(4)
		out_hdr.encode_u32(0, resp_bytes.size())
		if not _write_all(peer, out_hdr) or not _write_all(peer, resp_bytes):
			push_error("conformance_godot.gd: failed writing response frame")
			return 1

	peer.disconnect_from_host()
	return 0


func _read_exact(peer: StreamPeerTCP, size: int) -> PackedByteArray:
	var out := PackedByteArray()
	while out.size() < size:
		peer.poll()
		var st: int = peer.get_status()
		var avail: int = peer.get_available_bytes()
		if avail > 0:
			var want: int = mini(avail, size - out.size())
			var res: Array = peer.get_partial_data(want)
			var err: int = res[0]
			var chunk: PackedByteArray = res[1]
			if err != OK:
				return out
			if not chunk.is_empty():
				out.append_array(chunk)
				continue
		if st != StreamPeerTCP.STATUS_CONNECTED:
			return out
		OS.delay_usec(100)
	return out


func _write_all(peer: StreamPeerTCP, data: PackedByteArray) -> bool:
	if data.is_empty():
		return true
	var offset: int = 0
	var total: int = data.size()
	while offset < total:
		peer.poll()
		var slice: PackedByteArray = data if offset == 0 else data.slice(offset, total)
		var res: Array = peer.put_partial_data(slice)
		var err: int = res[0]
		var sent: int = res[1]
		if err != OK:
			return false
		offset += sent
		if offset < total:
			OS.delay_usec(100)
	return true


func _handle_request_frame(req_bytes: PackedByteArray) -> PackedByteArray:
	var req: Dictionary = _decode_conformance_request(req_bytes)
	if not str(req.get("_error", "")).is_empty():
		return _encode_conformance_response({"runtime_error": req["_error"]})
	var tier: int = req["tier"]
	var payload: PackedByteArray = req["omnibuf_payload"]
	if tier == TIER_BLIND:
		var res: OmniBufWire.Result = OmniBufBlind.decode_blind_json(payload)
		if not res.ok:
			return _encode_conformance_response({"parse_error": res.error})
		return _encode_conformance_response({"json_payload": res.value})
	if tier == TIER_ANNOTATED_STRUCT:
		return _handle_struct_tier(req)
	return _encode_conformance_response(
		{"skipped": "tier %d not enabled in pure GDScript runtime" % tier}
	)


func _decode_conformance_request(data: PackedByteArray) -> Dictionary:
	var dec := OmniBufDecoder.new(data)
	var req: Dictionary = {
		"test_name": "",
		"message_type": "",
		"tier": 0,
		"requested_output_format": 0,
		"omnibuf_payload": PackedByteArray(),
		"json_payload": "",
		"self_describing": false,
		"test_opaque_splice": false,
		"test_opaque_splice_shrink": false,
	}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		match fnum:
			1:
				req["test_name"] = dec.read_string()
			2:
				req["message_type"] = dec.read_string()
			3:
				req["tier"] = dec.read_varint()
			4:
				req["requested_output_format"] = dec.read_varint()
			5:
				req["omnibuf_payload"] = dec.read_bytes()
			6:
				req["json_payload"] = dec.read_string()
			7:
				req["self_describing"] = wt == OmniBufWire.WIRE_BOOL_TRUE
			8:
				req["test_opaque_splice"] = wt == OmniBufWire.WIRE_BOOL_TRUE
			9:
				req["test_opaque_splice_shrink"] = wt == OmniBufWire.WIRE_BOOL_TRUE
			_:
				if fnum == 0:
					dec.validate_field0_submsg(0)
				else:
					dec.skip_and_validate_value(wt, 0)
	if dec.has_error():
		req["_error"] = "decode ConformanceRequest: " + dec.error
	return req


func _encode_conformance_response(resp: Dictionary) -> PackedByteArray:
	var enc := OmniBufEncoder.new(256)
	var parse_err: String = resp.get("parse_error", "")
	if not parse_err.is_empty():
		enc.write_string_field(1, parse_err)
	var ser_err: String = resp.get("serialize_error", "")
	if not ser_err.is_empty():
		enc.write_string_field(2, ser_err)
	var run_err: String = resp.get("runtime_error", "")
	if not run_err.is_empty():
		enc.write_string_field(3, run_err)
	var skipped: String = resp.get("skipped", "")
	if not skipped.is_empty():
		enc.write_string_field(4, skipped)
	var out_bytes: PackedByteArray = resp.get("omnibuf_payload", PackedByteArray())
	if not out_bytes.is_empty():
		enc.write_bytes_field(5, out_bytes)
	var out_json: String = resp.get("json_payload", "")
	if not out_json.is_empty():
		enc.write_string_field(6, out_json)
	return enc.to_bytes()


func _handle_struct_tier(req: Dictionary) -> PackedByteArray:
	var msg_type: String = req["message_type"]
	var raw: PackedByteArray = req["omnibuf_payload"]
	var self_describing: bool = req["self_describing"]
	var budget := OmniBufWire.DecodeBudget.new()
	var dec := OmniBufDecoder.new(raw)

	match msg_type:
		"omnibuf.bench.PeerUpdate":
			var peer_msg: Dictionary = _decode_peer_update(dec, 0, budget)
			if dec.has_error():
				return _encode_conformance_response({"parse_error": dec.error})
			var enc := OmniBufEncoder.new(512)
			if self_describing:
				enc.write_field0(_peer_update_schema_meta())
			_encode_peer_update(enc, peer_msg)
			return _encode_conformance_response({"omnibuf_payload": enc.to_bytes()})
		"omnibuf.conformance.TreeNode":
			var node_msg: Dictionary = _decode_tree_node(dec, 0, budget)
			if dec.has_error():
				return _encode_conformance_response({"parse_error": dec.error})
			var enc := OmniBufEncoder.new(512)
			if self_describing:
				enc.write_field0(_tree_node_schema_meta(0, 6), 16)
			_encode_tree_node(enc, node_msg)
			return _encode_conformance_response({"omnibuf_payload": enc.to_bytes()})
		"omnibuf.conformance.NestedCluster":
			var cluster_msg: Dictionary = _decode_nested_cluster(dec, 0, budget)
			if dec.has_error():
				return _encode_conformance_response({"parse_error": dec.error})
			var enc := OmniBufEncoder.new(512)
			_encode_nested_cluster(enc, cluster_msg)
			return _encode_conformance_response({"omnibuf_payload": enc.to_bytes()})
		_:
			var all_msg: Dictionary = _decode_test_all_types(dec, 0, budget)
			if dec.has_error():
				return _encode_conformance_response({"parse_error": dec.error})
			var enc := OmniBufEncoder.new(512)
			if self_describing:
				enc.write_field0(_test_all_types_schema_meta())
			_encode_test_all_types(enc, all_msg)
			return _encode_conformance_response({"omnibuf_payload": enc.to_bytes()})


# ============================================================================
# Shared Helpers for Struct Codecs
# ============================================================================


func _is_non_empty_str(val: Variant) -> bool:
	return not OmniBufWire.utf8_bytes_of(val).is_empty()


func _decode_string_array(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, target: Array
) -> void:
	var next_depth: int = depth + 1
	if next_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_STRING:
		for _i in range(count):
			target.append(body.read_string_value(budget))
			if body.has_error():
				break
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				elem_type, next_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end


func _decode_uint32_array(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, target: Array
) -> void:
	var next_depth: int = depth + 1
	if next_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_UINT:
		for _i in range(count):
			target.append(body.read_uint32())
			if body.has_error():
				break
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				elem_type, next_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end


func _decode_str_uint64_map(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, target: Dictionary
) -> void:
	var next_depth: int = depth + 1
	if next_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_map_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var kt: int = hdr[0]
	var vt: int = hdr[1]
	var count: int = hdr[2]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if kt == OmniBufWire.WIRE_STRING and vt == OmniBufWire.WIRE_UINT:
		for _i in range(count):
			var k_val: Variant = body.read_string_value(budget)
			if body.has_error():
				break
			var v_val: int = body.read_varint()
			if body.has_error():
				break
			target[OmniBufWire.utf8_bytes_of(k_val)] = v_val
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				kt, next_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
			body.skip_and_validate_value(
				vt, next_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireMap trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end


func _encode_bytes_key_uint_map(
	enc: OmniBufEncoder, field_number: int, map_dict: Dictionary
) -> void:
	if map_dict.is_empty():
		return
	enc.write_tag(field_number, OmniBufWire.WIRE_MAP)
	var slot: int = enc.reserve_len2()
	enc.write_byte(OmniBufWire.WIRE_STRING)
	enc.write_byte(OmniBufWire.WIRE_UINT)
	var keys: Array = map_dict.keys()
	keys.sort_custom(
		func(a: PackedByteArray, b: PackedByteArray) -> bool:
			return OmniBufWire.compare_utf8_bytes(a, b) < 0
	)
	enc.write_varint(keys.size())
	for k in keys:
		var kb: PackedByteArray = k as PackedByteArray
		enc.write_varint(kb.size())
		if not kb.is_empty():
			enc.write_raw_bytes(kb)
		enc.write_varint(int(map_dict[k]))
	enc.patch_len2(slot)


# ============================================================================
# PeerUpdate / Location / Neighbor
# ============================================================================


func _peer_update_schema_meta() -> OmniBufWire.SchemaMeta:
	var loc_meta := OmniBufWire.SchemaMeta.new(
		"Location",
		{1: "region", 2: "datacenter", 3: "city", 4: "rack", 5: "latitude", 6: "longitude"}
	)
	var nb_meta := OmniBufWire.SchemaMeta.new(
		"Neighbor", {1: "peer_asn", 2: "router", 3: "latency_us", 4: "established"}
	)
	return (
		OmniBufWire
		. SchemaMeta
		. new(
			"PeerUpdate",
			{
				1: "asn",
				2: "router_id",
				3: "active",
				4: "uptime_sec",
				5: "rssi_dbm",
				6: "cpu_load",
				7: "tags",
				8: "prefixes",
				9: "location",
				10: "neighbors",
				11: "sequence",
			},
			{9: loc_meta, 10: nb_meta}
		)
	)


func _new_location() -> Dictionary:
	return {
		"region": "",
		"datacenter": "",
		"city": "",
		"rack": 0,
		"latitude": 0.0,
		"longitude": 0.0,
	}


func _decode_location_into(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, loc: Dictionary
) -> void:
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_STRING:
					loc["region"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					loc["datacenter"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_STRING:
					loc["city"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			4:
				if wt == OmniBufWire.WIRE_UINT:
					loc["rack"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			5:
				if wt == OmniBufWire.WIRE_FLOAT32:
					loc["latitude"] = dec.read_float32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			6:
				if wt == OmniBufWire.WIRE_FLOAT32:
					loc["longitude"] = dec.read_float32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)


func _encode_location_body(enc: OmniBufEncoder, loc: Dictionary) -> void:
	if _is_non_empty_str(loc["region"]):
		enc.write_string_field(1, loc["region"])
	if _is_non_empty_str(loc["datacenter"]):
		enc.write_string_field(2, loc["datacenter"])
	if _is_non_empty_str(loc["city"]):
		enc.write_string_field(3, loc["city"])
	if int(loc["rack"]) != 0:
		enc.write_uint_field(4, int(loc["rack"]) & 0xFFFFFFFF)
	var lat: float = float(loc["latitude"])
	if lat != 0.0 or OmniBufWire.is_neg_zero(lat):
		enc.write_float32_field(5, lat)
	var lon: float = float(loc["longitude"])
	if lon != 0.0 or OmniBufWire.is_neg_zero(lon):
		enc.write_float32_field(6, lon)


func _is_location_non_empty(loc: Dictionary) -> bool:
	var lat: float = float(loc["latitude"])
	var lon: float = float(loc["longitude"])
	return (
		_is_non_empty_str(loc["region"])
		or _is_non_empty_str(loc["datacenter"])
		or _is_non_empty_str(loc["city"])
		or int(loc["rack"]) != 0
		or lat != 0.0
		or OmniBufWire.is_neg_zero(lat)
		or lon != 0.0
		or OmniBufWire.is_neg_zero(lon)
	)


func _decode_neighbor(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var nb: Dictionary = {"peer_asn": 0, "router": "", "latency_us": 0, "established": false}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					nb["peer_asn"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					nb["router"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_UINT:
					nb["latency_us"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			4:
				if wt == OmniBufWire.WIRE_BOOL_TRUE:
					nb["established"] = true
				elif wt == OmniBufWire.WIRE_BOOL_FALSE:
					nb["established"] = false
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return nb


func _encode_neighbor_body(enc: OmniBufEncoder, nb: Dictionary) -> void:
	if int(nb["peer_asn"]) != 0:
		enc.write_uint_field(1, int(nb["peer_asn"]) & 0xFFFFFFFF)
	if _is_non_empty_str(nb["router"]):
		enc.write_string_field(2, nb["router"])
	if int(nb["latency_us"]) != 0:
		enc.write_uint_field(3, int(nb["latency_us"]) & 0xFFFFFFFF)
	if bool(nb["established"]):
		enc.write_bool_field(4, true)


func _decode_peer_update(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var msg: Dictionary = {
		"asn": 0,
		"router_id": "",
		"active": false,
		"uptime_sec": 0,
		"rssi_dbm": 0,
		"cpu_load": 0.0,
		"tags": [],
		"prefixes": [],
		"location": _new_location(),
		"neighbors": [],
		"sequence": 0,
	}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					msg["asn"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					msg["router_id"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_BOOL_TRUE:
					msg["active"] = true
				elif wt == OmniBufWire.WIRE_BOOL_FALSE:
					msg["active"] = false
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			4:
				if wt == OmniBufWire.WIRE_UINT:
					msg["uptime_sec"] = dec.read_varint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			5:
				if wt == OmniBufWire.WIRE_SINT:
					msg["rssi_dbm"] = dec.read_sint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			6:
				if wt == OmniBufWire.WIRE_FLOAT64:
					msg["cpu_load"] = dec.read_float64()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			7:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_string_array(dec, depth, budget, msg["tags"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			8:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_uint32_array(dec, depth, budget, msg["prefixes"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			9:
				if wt == OmniBufWire.WIRE_SUB_MSG:
					var next_d: int = depth + 1
					if next_d > OmniBufWire.MAX_NESTING_DEPTH:
						dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
						break
					var length: int = dec.read_checked_length()
					if dec.has_error():
						break
					var sub_end: int = dec.pos + length
					var sub: OmniBufDecoder = dec.sub_decoder(dec.pos, sub_end)
					_decode_location_into(sub, next_d, budget, msg["location"] as Dictionary)
					dec.propagate_from(sub)
					dec.pos = sub_end
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			10:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_neighbor_array(dec, depth, budget, msg["neighbors"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			11:
				if wt == OmniBufWire.WIRE_UINT:
					msg["sequence"] = dec.read_varint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return msg


func _decode_neighbor_array(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, target: Array
) -> void:
	var arr_depth: int = depth + 1
	if arr_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_SUB_MSG:
		var elem_depth: int = arr_depth + 1
		for _i in range(count):
			if elem_depth > OmniBufWire.MAX_NESTING_DEPTH:
				body.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
				break
			var e_len: int = body.read_checked_length()
			if body.has_error():
				break
			var e_end: int = body.pos + e_len
			var e_sub: OmniBufDecoder = body.sub_decoder(body.pos, e_end)
			target.append(_decode_neighbor(e_sub, elem_depth, budget))
			body.propagate_from(e_sub)
			body.pos = e_end
			if body.has_error():
				break
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				elem_type, arr_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end


func _encode_peer_update(enc: OmniBufEncoder, msg: Dictionary) -> void:
	if int(msg["asn"]) != 0:
		enc.write_uint_field(1, int(msg["asn"]) & 0xFFFFFFFF)
	if _is_non_empty_str(msg["router_id"]):
		enc.write_string_field(2, msg["router_id"])
	if bool(msg["active"]):
		enc.write_bool_field(3, true)
	if int(msg["uptime_sec"]) != 0:
		enc.write_uint_field(4, int(msg["uptime_sec"]))
	if int(msg["rssi_dbm"]) != 0:
		enc.write_sint32_field(5, int(msg["rssi_dbm"]))
	var cpu: float = float(msg["cpu_load"])
	if cpu != 0.0 or OmniBufWire.is_neg_zero(cpu):
		enc.write_float64_field(6, cpu)
	var tags: Array = msg["tags"] as Array
	if not tags.is_empty():
		enc.write_string_array_field(7, tags)
	var prefixes: Array = msg["prefixes"] as Array
	if not prefixes.is_empty():
		enc.write_uint_array_field(8, prefixes)
	var loc: Dictionary = msg["location"] as Dictionary
	if _is_location_non_empty(loc):
		enc.write_tag(9, OmniBufWire.WIRE_SUB_MSG)
		var l_slot: int = enc.reserve_len2()
		_encode_location_body(enc, loc)
		enc.patch_len2(l_slot)
	var neighbors: Array = msg["neighbors"] as Array
	if not neighbors.is_empty():
		enc.write_tag(10, OmniBufWire.WIRE_ARRAY)
		var a_slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(neighbors.size())
		for nb in neighbors:
			var n_slot: int = enc.reserve_len2()
			_encode_neighbor_body(enc, nb as Dictionary)
			enc.patch_len2(n_slot)
		enc.patch_len2(a_slot)
	if int(msg["sequence"]) != 0:
		enc.write_uint_field(11, int(msg["sequence"]))


# ============================================================================
# TestAllTypes / AllTypesSubMsg
# ============================================================================


func _test_all_types_schema_meta() -> OmniBufWire.SchemaMeta:
	var sub_meta := OmniBufWire.SchemaMeta.new(
		"AllTypesSubMsg", {1: "id", 2: "label", 3: "flag", 4: "score"}
	)
	return (
		OmniBufWire
		. SchemaMeta
		. new(
			"TestAllTypes",
			{
				1: "f1_uint32",
				2: "f2_uint64",
				3: "f3_sint32",
				4: "f4_sint64",
				5: "f5_bool",
				6: "f6_string",
				7: "f7_bytes",
				8: "f8_sub_msg",
				9: "f9_string_arr",
				10: "f10_uint32_arr",
				11: "f11_sub_msg_arr",
				12: "f12_map_str_uint",
				13: "f13_float32",
				14: "f14_float64",
				15: "f15_fixed32",
				16: "f16_fixed64",
				20: "f20_overflow_str",
			},
			{8: sub_meta, 11: sub_meta}
		)
	)


func _new_all_types_submsg() -> Dictionary:
	return {"id": 0, "label": "", "flag": false, "score": 0}


func _decode_all_types_submsg_into(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, sub: Dictionary
) -> void:
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					sub["id"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					sub["label"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_BOOL_TRUE:
					sub["flag"] = true
				elif wt == OmniBufWire.WIRE_BOOL_FALSE:
					sub["flag"] = false
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			4:
				if wt == OmniBufWire.WIRE_SINT:
					sub["score"] = dec.read_sint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)


func _encode_all_types_submsg_body(enc: OmniBufEncoder, sub: Dictionary) -> void:
	if int(sub["id"]) != 0:
		enc.write_uint_field(1, int(sub["id"]) & 0xFFFFFFFF)
	if _is_non_empty_str(sub["label"]):
		enc.write_string_field(2, sub["label"])
	if bool(sub["flag"]):
		enc.write_bool_field(3, true)
	if int(sub["score"]) != 0:
		enc.write_sint_field(4, int(sub["score"]))


func _decode_test_all_types(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var msg: Dictionary = {
		"f1_uint32": 0,
		"f2_uint64": 0,
		"f3_sint32": 0,
		"f4_sint64": 0,
		"f5_bool": false,
		"f6_string": "",
		"f7_bytes": PackedByteArray(),
		"f8_sub_msg": null,
		"f9_string_arr": [],
		"f10_uint32_arr": [],
		"f11_sub_msg_arr": [],
		"f12_map_str_uint": {},
		"f13_float32": 0.0,
		"f14_float64": 0.0,
		"f15_fixed32": 0,
		"f16_fixed64": 0,
		"f20_overflow_str": "",
	}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					msg["f1_uint32"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_UINT:
					msg["f2_uint64"] = dec.read_varint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_SINT:
					msg["f3_sint32"] = dec.read_sint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			4:
				if wt == OmniBufWire.WIRE_SINT:
					msg["f4_sint64"] = dec.read_sint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			5:
				if wt == OmniBufWire.WIRE_BOOL_TRUE:
					msg["f5_bool"] = true
				elif wt == OmniBufWire.WIRE_BOOL_FALSE:
					msg["f5_bool"] = false
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			6:
				if wt == OmniBufWire.WIRE_STRING:
					msg["f6_string"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			7:
				if wt == OmniBufWire.WIRE_BYTES:
					msg["f7_bytes"] = dec.read_bytes(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			8:
				if wt == OmniBufWire.WIRE_SUB_MSG:
					var next_d: int = depth + 1
					if next_d > OmniBufWire.MAX_NESTING_DEPTH:
						dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
						break
					var length: int = dec.read_checked_length()
					if dec.has_error():
						break
					var sub_end: int = dec.pos + length
					var sub_dec: OmniBufDecoder = dec.sub_decoder(dec.pos, sub_end)
					if msg["f8_sub_msg"] == null:
						msg["f8_sub_msg"] = _new_all_types_submsg()
					_decode_all_types_submsg_into(
						sub_dec, next_d, budget, msg["f8_sub_msg"] as Dictionary
					)
					dec.propagate_from(sub_dec)
					dec.pos = sub_end
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			9:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_string_array(dec, depth, budget, msg["f9_string_arr"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			10:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_uint32_array(dec, depth, budget, msg["f10_uint32_arr"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			11:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_all_types_submsg_array(
						dec, depth, budget, msg["f11_sub_msg_arr"] as Array
					)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			12:
				if wt == OmniBufWire.WIRE_MAP:
					_decode_str_uint64_map(
						dec, depth, budget, msg["f12_map_str_uint"] as Dictionary
					)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			13:
				if wt == OmniBufWire.WIRE_FLOAT32:
					msg["f13_float32"] = dec.read_float32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			14:
				if wt == OmniBufWire.WIRE_FLOAT64:
					msg["f14_float64"] = dec.read_float64()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			15:
				if wt == OmniBufWire.WIRE_FIXED32:
					msg["f15_fixed32"] = dec.read_fixed32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			16:
				if wt == OmniBufWire.WIRE_FIXED64:
					msg["f16_fixed64"] = dec.read_fixed64()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			20:
				if wt == OmniBufWire.WIRE_STRING:
					msg["f20_overflow_str"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return msg


func _decode_all_types_submsg_array(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, target: Array
) -> void:
	var arr_depth: int = depth + 1
	if arr_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_SUB_MSG:
		var elem_depth: int = arr_depth + 1
		for _i in range(count):
			if elem_depth > OmniBufWire.MAX_NESTING_DEPTH:
				body.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
				break
			var e_len: int = body.read_checked_length()
			if body.has_error():
				break
			var e_end: int = body.pos + e_len
			var e_sub: OmniBufDecoder = body.sub_decoder(body.pos, e_end)
			var item: Dictionary = _new_all_types_submsg()
			_decode_all_types_submsg_into(e_sub, elem_depth, budget, item)
			body.propagate_from(e_sub)
			body.pos = e_end
			if body.has_error():
				break
			target.append(item)
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				elem_type, arr_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end


func _encode_test_all_types(enc: OmniBufEncoder, msg: Dictionary) -> void:
	if int(msg["f1_uint32"]) != 0:
		enc.write_uint_field(1, int(msg["f1_uint32"]) & 0xFFFFFFFF)
	if int(msg["f2_uint64"]) != 0:
		enc.write_uint_field(2, int(msg["f2_uint64"]))
	if int(msg["f3_sint32"]) != 0:
		enc.write_sint32_field(3, int(msg["f3_sint32"]))
	if int(msg["f4_sint64"]) != 0:
		enc.write_sint_field(4, int(msg["f4_sint64"]))
	if bool(msg["f5_bool"]):
		enc.write_bool_field(5, true)
	if _is_non_empty_str(msg["f6_string"]):
		enc.write_string_field(6, msg["f6_string"])
	var f7: PackedByteArray = msg["f7_bytes"] as PackedByteArray
	if not f7.is_empty():
		enc.write_bytes_field(7, f7)
	if msg["f8_sub_msg"] != null:
		enc.write_tag(8, OmniBufWire.WIRE_SUB_MSG)
		var s_slot: int = enc.reserve_len2()
		_encode_all_types_submsg_body(enc, msg["f8_sub_msg"] as Dictionary)
		enc.patch_len2(s_slot)
	var f9: Array = msg["f9_string_arr"] as Array
	if not f9.is_empty():
		enc.write_string_array_field(9, f9)
	var f10: Array = msg["f10_uint32_arr"] as Array
	if not f10.is_empty():
		enc.write_uint_array_field(10, f10)
	var f11: Array = msg["f11_sub_msg_arr"] as Array
	if not f11.is_empty():
		enc.write_tag(11, OmniBufWire.WIRE_ARRAY)
		var a_slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(f11.size())
		for item in f11:
			var e_slot: int = enc.reserve_len2()
			_encode_all_types_submsg_body(enc, item as Dictionary)
			enc.patch_len2(e_slot)
		enc.patch_len2(a_slot)
	_encode_bytes_key_uint_map(enc, 12, msg["f12_map_str_uint"] as Dictionary)
	var f13: float = float(msg["f13_float32"])
	if is_nan(f13) or f13 != 0.0 or OmniBufWire.is_neg_zero(f13):
		enc.write_float32_field(13, f13)
	var f14: float = float(msg["f14_float64"])
	if is_nan(f14) or f14 != 0.0 or OmniBufWire.is_neg_zero(f14):
		enc.write_float64_field(14, f14)
	if int(msg["f15_fixed32"]) != 0:
		enc.write_fixed32_field(15, int(msg["f15_fixed32"]))
	if int(msg["f16_fixed64"]) != 0:
		enc.write_fixed64_field(16, int(msg["f16_fixed64"]))
	if _is_non_empty_str(msg["f20_overflow_str"]):
		enc.write_string_field(20, msg["f20_overflow_str"])


# ============================================================================
# TreeNode
# ============================================================================


func _tree_node_schema_meta(depth: int, max_levels: int) -> OmniBufWire.SchemaMeta:
	var children: Dictionary = {}
	if depth < max_levels:
		var child_meta: OmniBufWire.SchemaMeta = _tree_node_schema_meta(depth + 1, max_levels)
		children[4] = child_meta
		children[5] = child_meta
		children[6] = child_meta
	return (
		OmniBufWire
		. SchemaMeta
		. new(
			"TreeNode",
			{
				1: "id",
				2: "name",
				3: "weight",
				4: "primary",
				5: "children",
				6: "branches",
				7: "labels",
			},
			children
		)
	)


func _new_tree_node() -> Dictionary:
	return {
		"id": 0,
		"name": "",
		"weight": 0,
		"primary": null,
		"children": [],
		"has_children": false,
		"branches": [],
		"has_branches": false,
		"labels": {},
		"has_labels": false,
	}


func _decode_tree_node(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var node: Dictionary = _new_tree_node()
	_decode_tree_node_into(dec, depth, budget, node)
	return node


func _decode_tree_node_into(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, node: Dictionary
) -> void:
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					node["id"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					node["name"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_SINT:
					node["weight"] = dec.read_sint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			4:
				if wt == OmniBufWire.WIRE_SUB_MSG:
					var next_d: int = depth + 1
					if next_d > OmniBufWire.MAX_NESTING_DEPTH:
						dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
						break
					var length: int = dec.read_checked_length()
					if dec.has_error():
						break
					var sub_end: int = dec.pos + length
					var sub: OmniBufDecoder = dec.sub_decoder(dec.pos, sub_end)
					if node["primary"] == null:
						node["primary"] = _new_tree_node()
					_decode_tree_node_into(sub, next_d, budget, node["primary"] as Dictionary)
					dec.propagate_from(sub)
					dec.pos = sub_end
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			5:
				if wt == OmniBufWire.WIRE_ARRAY:
					node["has_children"] = true
					_decode_tree_node_array(dec, depth, budget, node["children"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			6:
				if wt == OmniBufWire.WIRE_ARRAY:
					node["has_branches"] = true
					_decode_tree_node_array(dec, depth, budget, node["branches"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			7:
				if wt == OmniBufWire.WIRE_MAP:
					node["has_labels"] = true
					_decode_str_uint64_map(dec, depth, budget, node["labels"] as Dictionary)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)


func _decode_tree_node_array(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget, target: Array
) -> void:
	var arr_depth: int = depth + 1
	if arr_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_SUB_MSG:
		var elem_depth: int = arr_depth + 1
		for _i in range(count):
			if elem_depth > OmniBufWire.MAX_NESTING_DEPTH:
				body.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
				break
			var e_len: int = body.read_checked_length()
			if body.has_error():
				break
			var e_end: int = body.pos + e_len
			var e_sub: OmniBufDecoder = body.sub_decoder(body.pos, e_end)
			target.append(_decode_tree_node(e_sub, elem_depth, budget))
			body.propagate_from(e_sub)
			body.pos = e_end
			if body.has_error():
				break
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				elem_type, arr_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end


func _encode_tree_node(enc: OmniBufEncoder, node: Dictionary) -> void:
	if int(node["id"]) != 0:
		enc.write_uint_field(1, int(node["id"]) & 0xFFFFFFFF)
	if _is_non_empty_str(node["name"]):
		enc.write_string_field(2, node["name"])
	if int(node["weight"]) != 0:
		enc.write_sint_field(3, int(node["weight"]))
	if node["primary"] != null:
		enc.write_tag(4, OmniBufWire.WIRE_SUB_MSG)
		var p_slot: int = enc.reserve_len2()
		_encode_tree_node(enc, node["primary"] as Dictionary)
		enc.patch_len2(p_slot)
	var children: Array = node["children"] as Array
	if not children.is_empty() or bool(node["has_children"]):
		enc.write_tag(5, OmniBufWire.WIRE_ARRAY)
		var c_slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(children.size())
		for ch in children:
			var e_slot: int = enc.reserve_len2()
			_encode_tree_node(enc, ch as Dictionary)
			enc.patch_len2(e_slot)
		enc.patch_len2(c_slot)
	var branches: Array = node["branches"] as Array
	if not branches.is_empty() or bool(node["has_branches"]):
		enc.write_tag(6, OmniBufWire.WIRE_ARRAY)
		var b_slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(branches.size())
		for br in branches:
			var e_slot: int = enc.reserve_len2()
			_encode_tree_node(enc, br as Dictionary)
			enc.patch_len2(e_slot)
		enc.patch_len2(b_slot)
	var labels: Dictionary = node["labels"] as Dictionary
	if not labels.is_empty() or bool(node["has_labels"]):
		enc.write_tag(7, OmniBufWire.WIRE_MAP)
		var l_slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_STRING)
		enc.write_byte(OmniBufWire.WIRE_UINT)
		var lkeys: Array = labels.keys()
		lkeys.sort_custom(
			func(a: PackedByteArray, b: PackedByteArray) -> bool:
				return OmniBufWire.compare_utf8_bytes(a, b) < 0
		)
		enc.write_varint(lkeys.size())
		for k in lkeys:
			var kb: PackedByteArray = k as PackedByteArray
			enc.write_varint(kb.size())
			if not kb.is_empty():
				enc.write_raw_bytes(kb)
			enc.write_varint(int(labels[k]))
		enc.patch_len2(l_slot)


# ============================================================================
# NestedCluster / NestedRack / NestedServer / NestedNIC
# ============================================================================


func _decode_nested_nic(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var nic: Dictionary = {"if_index": 0, "mac": "", "ips": []}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					nic["if_index"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					nic["mac"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_uint32_array(dec, depth, budget, nic["ips"] as Array)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return nic


func _encode_nested_nic(enc: OmniBufEncoder, nic: Dictionary) -> void:
	if int(nic["if_index"]) != 0:
		enc.write_uint_field(1, int(nic["if_index"]) & 0xFFFFFFFF)
	if _is_non_empty_str(nic["mac"]):
		enc.write_string_field(2, nic["mac"])
	var ips: Array = nic["ips"] as Array
	if not ips.is_empty():
		enc.write_uint_array_field(3, ips)


func _decode_nested_server(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var srv: Dictionary = {"server_id": 0, "hostname": "", "nics": []}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					srv["server_id"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					srv["hostname"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_submsg_array(
						dec, depth, budget, srv["nics"] as Array, _decode_nested_nic
					)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return srv


func _encode_nested_server(enc: OmniBufEncoder, srv: Dictionary) -> void:
	if int(srv["server_id"]) != 0:
		enc.write_uint_field(1, int(srv["server_id"]) & 0xFFFFFFFF)
	if _is_non_empty_str(srv["hostname"]):
		enc.write_string_field(2, srv["hostname"])
	var nics: Array = srv["nics"] as Array
	if not nics.is_empty():
		enc.write_tag(3, OmniBufWire.WIRE_ARRAY)
		var slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(nics.size())
		for nic in nics:
			var n_slot: int = enc.reserve_len2()
			_encode_nested_nic(enc, nic as Dictionary)
			enc.patch_len2(n_slot)
		enc.patch_len2(slot)


func _decode_nested_rack(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var rack: Dictionary = {"rack_id": 0, "zone": "", "servers": []}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_UINT:
					rack["rack_id"] = dec.read_uint32()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_STRING:
					rack["zone"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_submsg_array(
						dec, depth, budget, rack["servers"] as Array, _decode_nested_server
					)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return rack


func _encode_nested_rack(enc: OmniBufEncoder, rack: Dictionary) -> void:
	if int(rack["rack_id"]) != 0:
		enc.write_uint_field(1, int(rack["rack_id"]) & 0xFFFFFFFF)
	if _is_non_empty_str(rack["zone"]):
		enc.write_string_field(2, rack["zone"])
	var servers: Array = rack["servers"] as Array
	if not servers.is_empty():
		enc.write_tag(3, OmniBufWire.WIRE_ARRAY)
		var slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(servers.size())
		for srv in servers:
			var s_slot: int = enc.reserve_len2()
			_encode_nested_server(enc, srv as Dictionary)
			enc.patch_len2(s_slot)
		enc.patch_len2(slot)


func _decode_nested_cluster(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	var cluster: Dictionary = {"cluster_name": "", "racks": [], "epoch": 0}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
			continue
		match fnum:
			1:
				if wt == OmniBufWire.WIRE_STRING:
					cluster["cluster_name"] = dec.read_string_value(budget)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			2:
				if wt == OmniBufWire.WIRE_ARRAY:
					_decode_submsg_array(
						dec, depth, budget, cluster["racks"] as Array, _decode_nested_rack
					)
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			3:
				if wt == OmniBufWire.WIRE_UINT:
					cluster["epoch"] = dec.read_varint()
				else:
					dec.skip_and_validate_value(
						wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
					)
			_:
				dec.skip_and_validate_value(
					wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget
				)
	return cluster


func _encode_nested_cluster(enc: OmniBufEncoder, cluster: Dictionary) -> void:
	if _is_non_empty_str(cluster["cluster_name"]):
		enc.write_string_field(1, cluster["cluster_name"])
	var racks: Array = cluster["racks"] as Array
	if not racks.is_empty():
		enc.write_tag(2, OmniBufWire.WIRE_ARRAY)
		var slot: int = enc.reserve_len2()
		enc.write_byte(OmniBufWire.WIRE_SUB_MSG)
		enc.write_varint(racks.size())
		for rack in racks:
			var r_slot: int = enc.reserve_len2()
			_encode_nested_rack(enc, rack as Dictionary)
			enc.patch_len2(r_slot)
		enc.patch_len2(slot)
	if int(cluster["epoch"]) != 0:
		enc.write_uint_field(3, int(cluster["epoch"]))


func _decode_submsg_array(
	dec: OmniBufDecoder,
	depth: int,
	budget: OmniBufWire.DecodeBudget,
	target: Array,
	decode_elem: Callable
) -> void:
	var arr_depth: int = depth + 1
	if arr_depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_SUB_MSG:
		var elem_depth: int = arr_depth + 1
		for _i in range(count):
			if elem_depth > OmniBufWire.MAX_NESTING_DEPTH:
				body.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
				break
			var e_len: int = body.read_checked_length()
			if body.has_error():
				break
			var e_end: int = body.pos + e_len
			var e_sub: OmniBufDecoder = body.sub_decoder(body.pos, e_end)
			target.append(decode_elem.call(e_sub, elem_depth, budget))
			body.propagate_from(e_sub)
			body.pos = e_end
			if body.has_error():
				break
	else:
		for _i in range(count):
			body.skip_and_validate_value(
				elem_type, arr_depth, OmniBufWire.MAX_NESTING_DEPTH, true, true, budget
			)
			if body.has_error():
				break
	if body.has_error():
		dec.propagate_from(body)
		return
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	dec.pos = body_end
