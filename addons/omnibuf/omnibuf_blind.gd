class_name OmniBufBlind
extends RefCounted

## Schema-less (Tier 4) OmniBuf packet inspector and canonical JSON serializer.
##
## Performs numeric-keyed decoding and merging before applying Field #0 (SchemaMeta)
## names, so trailing and concatenated Field #0 blocks retroactively name earlier fields.


class _ContainerShape:
	extends RefCounted
	var is_map: bool = false
	var key_type: int = 0
	var elem_type: int = 0
	var inner: _ContainerShape = null

	static func make_array(p_elem_type: int, p_inner: _ContainerShape = null) -> _ContainerShape:
		var s := _ContainerShape.new()
		s.is_map = false
		s.elem_type = p_elem_type
		s.inner = p_inner
		return s

	static func make_map(
		p_key_type: int, p_val_type: int, p_inner: _ContainerShape = null
	) -> _ContainerShape:
		var s := _ContainerShape.new()
		s.is_map = true
		s.key_type = p_key_type
		s.elem_type = p_val_type
		s.inner = p_inner
		return s

	func unify(other: _ContainerShape) -> _ContainerShape:
		if is_map != other.is_map:
			return null
		if is_map:
			if key_type != other.key_type or elem_type != other.elem_type:
				return null
			var u_inner: _ContainerShape = _unify_inner(inner, other.inner)
			if inner != null and other.inner != null and u_inner == null:
				return null
			return make_map(key_type, elem_type, u_inner)
		if elem_type != other.elem_type:
			return null
		var a_inner: _ContainerShape = _unify_inner(inner, other.inner)
		if inner != null and other.inner != null and a_inner == null:
			return null
		return make_array(elem_type, a_inner)

	static func _unify_inner(a: _ContainerShape, b: _ContainerShape) -> _ContainerShape:
		if a == null:
			return b
		if b == null:
			return a
		return a.unify(b)


class _BlindArrayResult:
	extends RefCounted
	var shape: _ContainerShape
	var items: Array

	func _init(p_shape: _ContainerShape, p_items: Array) -> void:
		shape = p_shape
		items = p_items


class _BlindMap:
	extends RefCounted
	## Maps UTF-8 key PackedByteArray -> decoded value so keys containing NUL compare by value.
	var entries: Dictionary = {}

	func merge_from(other: _BlindMap) -> void:
		for k in other.entries:
			entries[k] = other.entries[k]


class _BlindMapResult:
	extends RefCounted
	var shape: _ContainerShape
	var map: _BlindMap

	func _init(p_shape: _ContainerShape, p_map: _BlindMap) -> void:
		shape = p_shape
		map = p_map


class _BlindMsg:
	extends RefCounted
	var meta: OmniBufWire.SchemaMeta = null
	var fields: Dictionary = {}
	var wire_types: Dictionary = {}
	var shape_signatures: Dictionary = {}

	func resolve_names(inherited: OmniBufWire.SchemaMeta) -> OmniBufWire.Result:
		var effective: OmniBufWire.SchemaMeta = null
		if inherited != null:
			effective = inherited.clone_meta()
			if effective == null:
				return OmniBufWire.Result.failure(
					"SchemaMeta depth limit exceeded", OmniBufWire.ERR_DEPTH
				)
			if meta != null and not effective.merge_from(meta, false):
				return OmniBufWire.Result.failure(
					"SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH
				)
		elif meta != null:
			effective = OmniBufWire.SchemaMeta.new()
			if not effective.merge_from(meta, false):
				return OmniBufWire.Result.failure(
					"SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH
				)

		if effective != null and effective.fields.size() > 1:
			var seen_names: Dictionary = {}
			for fnum in effective.fields:
				var name_bytes: PackedByteArray = OmniBufWire.utf8_bytes_of(effective.fields[fnum])
				if name_bytes.is_empty():
					continue
				if seen_names.has(name_bytes) and seen_names[name_bytes] != fnum:
					return OmniBufWire.Result.failure(
						(
							"Field #0 name collision on fields #%d and #%d"
							% [seen_names[name_bytes], fnum]
						),
						OmniBufWire.ERR_PARSE
					)
				seen_names[name_bytes] = fnum

		var out := _BlindMap.new()
		var sorted_nums: Array = fields.keys()
		sorted_nums.sort()
		for fnum in sorted_nums:
			var key_bytes: PackedByteArray
			if effective != null and effective.fields.has(fnum):
				var declared: PackedByteArray = OmniBufWire.utf8_bytes_of(effective.fields[fnum])
				if not declared.is_empty():
					key_bytes = declared
				else:
					key_bytes = ("field_%d" % fnum).to_utf8_buffer()
			else:
				key_bytes = ("field_%d" % fnum).to_utf8_buffer()
			var child_meta: OmniBufWire.SchemaMeta = null
			if effective != null and effective.children.has(fnum):
				child_meta = effective.children[fnum]
			var resolved_res: OmniBufWire.Result = _resolve_value(fields[fnum], child_meta)
			if not resolved_res.ok:
				return resolved_res
			if out.entries.has(key_bytes):
				return OmniBufWire.Result.failure(
					"Field #0 resolved key collision on field #%d" % fnum, OmniBufWire.ERR_PARSE
				)
			out.entries[key_bytes] = resolved_res.value
		return OmniBufWire.Result.success(out)

	static func _resolve_value(
		val: Variant, child_meta: OmniBufWire.SchemaMeta
	) -> OmniBufWire.Result:
		if val is PackedByteArray:
			return OmniBufWire.Result.success(val)
		if val is _BlindMsg:
			return (val as _BlindMsg).resolve_names(child_meta)
		if val is Array:
			var out_arr: Array = []
			for item in val as Array:
				var r: OmniBufWire.Result = _resolve_value(item, child_meta)
				if not r.ok:
					return r
				out_arr.append(r.value)
			return OmniBufWire.Result.success(out_arr)
		if val is _BlindMap:
			var out_map := _BlindMap.new()
			var src_map: _BlindMap = val as _BlindMap
			for k in src_map.entries:
				var r: OmniBufWire.Result = _resolve_value(src_map.entries[k], child_meta)
				if not r.ok:
					return r
				out_map.entries[k] = r.value
			return OmniBufWire.Result.success(out_map)
		return OmniBufWire.Result.success(val)


## Decodes an arbitrary OmniBuf packet without an external schema (Tier 4).
## Returns OmniBufWire.Result whose value is a Dictionary.
static func decode_blind(
	data: PackedByteArray,
	max_depth: int = OmniBufWire.MAX_NESTING_DEPTH,
	max_elements: int = OmniBufWire.DEFAULT_MAX_COLLECTION_ELEMENTS,
	max_message_bytes: int = OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES,
	max_alloc_bytes: int = OmniBufWire.DEFAULT_MAX_ALLOC_BYTES,
	inherited_schema: OmniBufWire.SchemaMeta = null
) -> OmniBufWire.Result:
	var map_res: OmniBufWire.Result = _decode_blind_internal(
		data, max_depth, max_elements, max_message_bytes, max_alloc_bytes, inherited_schema
	)
	if not map_res.ok:
		return map_res
	return OmniBufWire.Result.success(_blind_map_to_dict(map_res.value as _BlindMap))


## Decodes an arbitrary OmniBuf packet without a schema and serializes canonical JSON.
## Returns OmniBufWire.Result whose value is a JSON String.
static func decode_blind_json(
	data: PackedByteArray,
	max_depth: int = OmniBufWire.MAX_NESTING_DEPTH,
	max_elements: int = OmniBufWire.DEFAULT_MAX_COLLECTION_ELEMENTS,
	max_message_bytes: int = OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES,
	max_alloc_bytes: int = OmniBufWire.DEFAULT_MAX_ALLOC_BYTES,
	inherited_schema: OmniBufWire.SchemaMeta = null
) -> OmniBufWire.Result:
	var map_res: OmniBufWire.Result = _decode_blind_internal(
		data, max_depth, max_elements, max_message_bytes, max_alloc_bytes, inherited_schema
	)
	if not map_res.ok:
		return map_res
	var parts := PackedStringArray()
	_write_json_value(parts, map_res.value)
	return OmniBufWire.Result.success("".join(parts))


static func _decode_blind_internal(
	data: PackedByteArray,
	max_depth: int,
	max_elements: int,
	max_message_bytes: int,
	max_alloc_bytes: int,
	inherited_schema: OmniBufWire.SchemaMeta
) -> OmniBufWire.Result:
	if max_depth < 1 or max_depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure(
			"max_depth must be between 1 and %d" % OmniBufWire.MAX_NESTING_DEPTH,
			OmniBufWire.ERR_PARSE
		)
	if data.size() > max_message_bytes:
		return OmniBufWire.Result.failure(
			"packet size %d exceeds max_message_bytes %d" % [data.size(), max_message_bytes],
			OmniBufWire.ERR_ALLOC
		)
	var budget := OmniBufWire.DecodeBudget.new(max_elements, max_alloc_bytes)
	var dec := OmniBufDecoder.new(data)
	var msg: _BlindMsg = _decode_blind_msg(dec, 0, max_depth, budget)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return msg.resolve_names(inherited_schema)


static func _same_logical_wire_type(a: int, b: int) -> bool:
	if a == b:
		return true
	var a_bool: bool = a == OmniBufWire.WIRE_BOOL_FALSE or a == OmniBufWire.WIRE_BOOL_TRUE
	var b_bool: bool = b == OmniBufWire.WIRE_BOOL_FALSE or b == OmniBufWire.WIRE_BOOL_TRUE
	return a_bool and b_bool


static func _decode_blind_msg(
	dec: OmniBufDecoder, depth: int, max_depth: int, budget: OmniBufWire.DecodeBudget
) -> _BlindMsg:
	var msg := _BlindMsg.new()
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			var block: OmniBufWire.SchemaMeta = dec.decode_field0_submsg(depth, max_depth, budget)
			if dec.has_error():
				break
			if msg.meta == null:
				msg.meta = block
			elif not msg.meta.merge_from(block, true):
				dec.fail("SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH)
				break
			continue
		if wt == OmniBufWire.WIRE_EXTENDED:
			var ext_len: int = dec.read_checked_length()
			if not dec.has_error():
				if ext_len < 1:
					dec.fail("WireExtended requires ByteLen >= 1", OmniBufWire.ERR_PARSE)
				else:
					dec.fail("unsupported WireExtended type in blind decode", OmniBufWire.ERR_PARSE)
			break
		if not budget.consume(1):
			dec.fail(budget.error, budget.error_kind)
			break
		if msg.wire_types.has(fnum):
			var prev_wt: int = msg.wire_types[fnum]
			if not _same_logical_wire_type(prev_wt, wt):
				dec.fail(
					"wire type shape change on field #%d: %d -> %d" % [fnum, prev_wt, wt],
					OmniBufWire.ERR_PARSE
				)
				break
		var raw_val: Variant = _decode_blind_value(dec, wt, depth, max_depth, budget, false)
		if dec.has_error():
			break
		_apply_blind_field(dec, msg, fnum, wt, raw_val)
		if dec.has_error():
			break
	return msg


static func _apply_blind_field(
	dec: OmniBufDecoder, msg: _BlindMsg, fnum: int, wt: int, raw_val: Variant
) -> void:
	var has_prev: bool = msg.wire_types.has(fnum)
	if wt == OmniBufWire.WIRE_ARRAY:
		var arr_res: _BlindArrayResult = raw_val as _BlindArrayResult
		if msg.shape_signatures.has(fnum):
			var prev_sig: _ContainerShape = msg.shape_signatures[fnum]
			var unified: _ContainerShape = prev_sig.unify(arr_res.shape)
			if unified == null:
				dec.fail("WireArray shape change on field #%d" % fnum, OmniBufWire.ERR_PARSE)
				return
			msg.shape_signatures[fnum] = unified
		else:
			msg.shape_signatures[fnum] = arr_res.shape
		if has_prev:
			(msg.fields[fnum] as Array).append_array(arr_res.items)
		else:
			msg.fields[fnum] = arr_res.items
			msg.wire_types[fnum] = wt
		return
	if wt == OmniBufWire.WIRE_MAP:
		var map_res: _BlindMapResult = raw_val as _BlindMapResult
		if msg.shape_signatures.has(fnum):
			var prev_sig: _ContainerShape = msg.shape_signatures[fnum]
			var unified: _ContainerShape = prev_sig.unify(map_res.shape)
			if unified == null:
				dec.fail("WireMap shape change on field #%d" % fnum, OmniBufWire.ERR_PARSE)
				return
			msg.shape_signatures[fnum] = unified
		else:
			msg.shape_signatures[fnum] = map_res.shape
		if has_prev:
			(msg.fields[fnum] as _BlindMap).merge_from(map_res.map)
		else:
			msg.fields[fnum] = map_res.map
			msg.wire_types[fnum] = wt
		return
	if wt == OmniBufWire.WIRE_SUB_MSG and has_prev:
		_merge_blind_msg(dec, msg.fields[fnum] as _BlindMsg, raw_val as _BlindMsg)
		return
	msg.fields[fnum] = raw_val
	msg.wire_types[fnum] = wt


static func _merge_blind_msg(dec: OmniBufDecoder, dst: _BlindMsg, src: _BlindMsg) -> void:
	if src.meta != null:
		if dst.meta == null:
			dst.meta = src.meta.clone_meta()
			if dst.meta == null:
				dec.fail("SchemaMeta clone depth limit exceeded", OmniBufWire.ERR_DEPTH)
				return
		elif not dst.meta.merge_from(src.meta, true):
			dec.fail("SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH)
			return
	for fnum in src.fields:
		var wt: int = src.wire_types[fnum]
		if dst.wire_types.has(fnum):
			var prev_wt: int = dst.wire_types[fnum]
			if not _same_logical_wire_type(prev_wt, wt):
				dec.fail(
					"wire type shape change on merged field #%d: %d -> %d" % [fnum, prev_wt, wt],
					OmniBufWire.ERR_PARSE
				)
				return
			if dst.shape_signatures.has(fnum) and src.shape_signatures.has(fnum):
				var prev_sig: _ContainerShape = dst.shape_signatures[fnum]
				var src_sig: _ContainerShape = src.shape_signatures[fnum]
				var unified: _ContainerShape = prev_sig.unify(src_sig)
				if unified == null:
					dec.fail(
						"container shape change on merged field #%d" % fnum, OmniBufWire.ERR_PARSE
					)
					return
				dst.shape_signatures[fnum] = unified
			if wt == OmniBufWire.WIRE_ARRAY:
				(dst.fields[fnum] as Array).append_array(src.fields[fnum] as Array)
				continue
			if wt == OmniBufWire.WIRE_SUB_MSG:
				_merge_blind_msg(dec, dst.fields[fnum] as _BlindMsg, src.fields[fnum] as _BlindMsg)
				if dec.has_error():
					return
				continue
			if wt == OmniBufWire.WIRE_MAP:
				(dst.fields[fnum] as _BlindMap).merge_from(src.fields[fnum] as _BlindMap)
				continue
		dst.fields[fnum] = src.fields[fnum]
		dst.wire_types[fnum] = wt
		if src.shape_signatures.has(fnum):
			dst.shape_signatures[fnum] = src.shape_signatures[fnum]


static func _decode_blind_value(
	dec: OmniBufDecoder,
	wt: int,
	depth: int,
	max_depth: int,
	budget: OmniBufWire.DecodeBudget,
	in_collection: bool
) -> Variant:
	match wt:
		OmniBufWire.WIRE_UINT:
			var u: int = dec.read_varint()
			return OmniBufWire.Uint64.new(u) if u < 0 else u
		OmniBufWire.WIRE_SINT:
			return dec.read_sint()
		OmniBufWire.WIRE_BOOL_FALSE:
			return dec.read_collection_bool() if in_collection else false
		OmniBufWire.WIRE_BOOL_TRUE:
			if in_collection:
				dec.fail("WireBoolTrue (3) is invalid inside collections", OmniBufWire.ERR_PARSE)
				return false
			return true
		OmniBufWire.WIRE_FIXED32:
			return dec.read_fixed32()
		OmniBufWire.WIRE_FIXED64:
			var f64u: int = dec.read_fixed64()
			return OmniBufWire.Uint64.new(f64u) if f64u < 0 else f64u
		OmniBufWire.WIRE_SFIXED32:
			return dec.read_sfixed32()
		OmniBufWire.WIRE_SFIXED64:
			return dec.read_sfixed64()
		OmniBufWire.WIRE_FLOAT32:
			return dec.read_float32_boxed()
		OmniBufWire.WIRE_FLOAT64:
			return dec.read_float64()
		OmniBufWire.WIRE_STRING:
			return dec.read_string_value(budget)
		OmniBufWire.WIRE_BYTES:
			return dec.read_bytes(budget)
		OmniBufWire.WIRE_SUB_MSG:
			return _decode_blind_submsg(dec, depth, max_depth, budget)
		OmniBufWire.WIRE_ARRAY:
			return _decode_blind_array(dec, depth, max_depth, budget)
		OmniBufWire.WIRE_MAP:
			return _decode_blind_map(dec, depth, max_depth, budget)
		OmniBufWire.WIRE_EXTENDED:
			var ext_len: int = dec.read_checked_length()
			if not dec.has_error():
				if ext_len < 1:
					dec.fail("WireExtended requires ByteLen >= 1", OmniBufWire.ERR_PARSE)
				else:
					dec.fail("unsupported WireExtended type in blind decode", OmniBufWire.ERR_PARSE)
			return null
		_:
			dec.fail("unknown wire type %d" % wt, OmniBufWire.ERR_PARSE)
			return null


static func _decode_blind_submsg(
	dec: OmniBufDecoder, depth: int, max_depth: int, budget: OmniBufWire.DecodeBudget
) -> _BlindMsg:
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		dec.fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return null
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return null
	var sub_end: int = dec.pos + length
	var sub: OmniBufDecoder = dec.sub_decoder(dec.pos, sub_end)
	var res: _BlindMsg = _decode_blind_msg(sub, next_depth, max_depth, budget)
	if sub.has_error():
		dec.propagate_from(sub)
		return null
	dec.pos = sub_end
	return res


static func _decode_blind_array(
	dec: OmniBufDecoder, depth: int, max_depth: int, budget: OmniBufWire.DecodeBudget
) -> _BlindArrayResult:
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		dec.fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return null
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return null
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return null
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return null
	var items: Array = []
	var inner_shape: _ContainerShape = null
	for _i in range(count):
		var item: Variant = _decode_blind_value(
			body, elem_type, next_depth, max_depth, budget, true
		)
		if body.has_error():
			break
		if item is _BlindArrayResult:
			var a_item: _BlindArrayResult = item as _BlindArrayResult
			inner_shape = _unify_or_fail(body, inner_shape, a_item.shape, "WireArray")
			if body.has_error():
				break
			items.append(a_item.items)
		elif item is _BlindMapResult:
			var m_item: _BlindMapResult = item as _BlindMapResult
			inner_shape = _unify_or_fail(body, inner_shape, m_item.shape, "WireMap")
			if body.has_error():
				break
			items.append(m_item.map)
		else:
			items.append(item)
	if body.has_error():
		dec.propagate_from(body)
		return null
	if body.pos != body_end:
		dec.fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return null
	dec.pos = body_end
	return _BlindArrayResult.new(_ContainerShape.make_array(elem_type, inner_shape), items)


static func _decode_blind_map(
	dec: OmniBufDecoder, depth: int, max_depth: int, budget: OmniBufWire.DecodeBudget
) -> _BlindMapResult:
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		dec.fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return null
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return null
	var body_end: int = dec.pos + length
	var body: OmniBufDecoder = dec.sub_decoder(dec.pos, body_end)
	var hdr: Array = body.read_map_header(budget.max_elements)
	if body.has_error():
		dec.propagate_from(body)
		return null
	var key_type: int = hdr[0]
	var val_type: int = hdr[1]
	var count: int = hdr[2]
	if not budget.consume(count):
		dec.fail(budget.error, budget.error_kind)
		return null
	var map := _BlindMap.new()
	var val_inner_shape: _ContainerShape = null
	for _i in range(count):
		var key_bytes: PackedByteArray = _decode_blind_map_key(body, key_type, budget)
		if body.has_error():
			break
		var val: Variant = _decode_blind_value(body, val_type, next_depth, max_depth, budget, true)
		if body.has_error():
			break
		if val is _BlindArrayResult:
			var a_val: _BlindArrayResult = val as _BlindArrayResult
			val_inner_shape = _unify_or_fail(body, val_inner_shape, a_val.shape, "WireMap value")
			if body.has_error():
				break
			map.entries[key_bytes] = a_val.items
		elif val is _BlindMapResult:
			var m_val: _BlindMapResult = val as _BlindMapResult
			val_inner_shape = _unify_or_fail(body, val_inner_shape, m_val.shape, "WireMap value")
			if body.has_error():
				break
			map.entries[key_bytes] = m_val.map
		else:
			map.entries[key_bytes] = val
	if body.has_error():
		dec.propagate_from(body)
		return null
	if body.pos != body_end:
		dec.fail("WireMap trailing bytes", OmniBufWire.ERR_PARSE)
		return null
	dec.pos = body_end
	return _BlindMapResult.new(_ContainerShape.make_map(key_type, val_type, val_inner_shape), map)


static func _unify_or_fail(
	dec: OmniBufDecoder, existing: _ContainerShape, incoming: _ContainerShape, label: String
) -> _ContainerShape:
	if existing == null:
		return incoming
	var unified: _ContainerShape = existing.unify(incoming)
	if unified == null:
		dec.fail("nested %s inner container type conflict" % label, OmniBufWire.ERR_PARSE)
		return null
	return unified


static func _decode_blind_map_key(
	dec: OmniBufDecoder, key_type: int, budget: OmniBufWire.DecodeBudget
) -> PackedByteArray:
	match key_type:
		OmniBufWire.WIRE_UINT:
			return OmniBufWire.uint64_to_decimal(dec.read_varint()).to_utf8_buffer()
		OmniBufWire.WIRE_SINT:
			return str(dec.read_sint()).to_utf8_buffer()
		OmniBufWire.WIRE_BOOL_FALSE:
			return ("true" if dec.read_collection_bool() else "false").to_utf8_buffer()
		OmniBufWire.WIRE_FIXED32:
			return str(dec.read_fixed32()).to_utf8_buffer()
		OmniBufWire.WIRE_FIXED64:
			return OmniBufWire.uint64_to_decimal(dec.read_fixed64()).to_utf8_buffer()
		OmniBufWire.WIRE_SFIXED32:
			return str(dec.read_sfixed32()).to_utf8_buffer()
		OmniBufWire.WIRE_SFIXED64:
			return str(dec.read_sfixed64()).to_utf8_buffer()
		OmniBufWire.WIRE_STRING:
			var s_val: Variant = dec.read_string_value(budget)
			return OmniBufWire.utf8_bytes_of(s_val)
		_:
			dec.fail("invalid WireMap KeyType %d" % key_type, OmniBufWire.ERR_PARSE)
			return PackedByteArray()


static func _blind_map_to_dict(bmap: _BlindMap) -> Dictionary:
	var out: Dictionary = {}
	var keys: Array = bmap.entries.keys()
	keys.sort_custom(
		func(a: PackedByteArray, b: PackedByteArray) -> bool:
			return OmniBufWire.compare_utf8_bytes(a, b) < 0
	)
	for k in keys:
		var kb: PackedByteArray = k as PackedByteArray
		var dict_key: Variant = _utf8_bytes_to_key(kb)
		out[dict_key] = _convert_public_value(bmap.entries[k])
	return out


static func _utf8_bytes_to_key(kb: PackedByteArray) -> Variant:
	if kb.is_empty():
		return ""
	for i in range(kb.size()):
		if kb[i] == 0:
			return OmniBufWire.RawUtf8.new(kb)
	return kb.get_string_from_utf8()


static func _convert_public_value(val: Variant) -> Variant:
	if val is _BlindMap:
		return _blind_map_to_dict(val as _BlindMap)
	if val is Array:
		var out: Array = []
		for item in val as Array:
			out.append(_convert_public_value(item))
		return out
	if val is OmniBufWire.Float32:
		return (val as OmniBufWire.Float32).value
	return val


static func _write_json_value(parts: PackedStringArray, val: Variant) -> void:
	if val == null:
		parts.append("null")
	elif val is bool:
		parts.append("true" if val else "false")
	elif val is int:
		parts.append(str(val))
	elif val is OmniBufWire.Uint64:
		parts.append((val as OmniBufWire.Uint64).to_decimal())
	elif val is OmniBufWire.Float32:
		var f32: OmniBufWire.Float32 = val as OmniBufWire.Float32
		parts.append(_format_json_float32(f32.value, f32.bits))
	elif val is float:
		parts.append(_format_json_float64(val as float))
	elif val is String:
		_write_json_utf8_string(parts, (val as String).to_utf8_buffer())
	elif val is OmniBufWire.RawUtf8:
		_write_json_utf8_string(parts, (val as OmniBufWire.RawUtf8).bytes)
	elif val is PackedByteArray:
		parts.append('"')
		parts.append(Marshalls.raw_to_base64(val as PackedByteArray))
		parts.append('"')
	elif val is Array:
		parts.append("[")
		var arr: Array = val as Array
		for i in range(arr.size()):
			if i > 0:
				parts.append(",")
			_write_json_value(parts, arr[i])
		parts.append("]")
	elif val is _BlindMap:
		parts.append("{")
		var bmap: _BlindMap = val as _BlindMap
		var keys: Array = bmap.entries.keys()
		keys.sort_custom(
			func(a: PackedByteArray, b: PackedByteArray) -> bool:
				return OmniBufWire.compare_utf8_bytes(a, b) < 0
		)
		for i in range(keys.size()):
			if i > 0:
				parts.append(",")
			var kb: PackedByteArray = keys[i] as PackedByteArray
			_write_json_utf8_string(parts, kb)
			parts.append(":")
			_write_json_value(parts, bmap.entries[kb])
		parts.append("}")
	else:
		_write_json_utf8_string(parts, str(val).to_utf8_buffer())


static func _write_json_utf8_string(parts: PackedStringArray, raw: PackedByteArray) -> void:
	parts.append('"')
	var n: int = raw.size()
	var run_start: int = 0
	for i in range(n):
		var b: int = raw[i]
		if b < 0x20 or b == 0x22 or b == 0x5C:
			if i > run_start:
				parts.append(raw.slice(run_start, i).get_string_from_utf8())
			match b:
				0x22:
					parts.append('\\"')
				0x5C:
					parts.append("\\\\")
				0x08:
					parts.append("\\b")
				0x0C:
					parts.append("\\f")
				0x0A:
					parts.append("\\n")
				0x0D:
					parts.append("\\r")
				0x09:
					parts.append("\\t")
				_:
					parts.append("\\u%04x" % b)
			run_start = i + 1
	if run_start < n:
		parts.append(raw.slice(run_start, n).get_string_from_utf8())
	parts.append('"')


static func _format_json_float32(v: float, raw_bits: int) -> String:
	var u32: int = raw_bits & 0xFFFFFFFF
	var exp_bits: int = (u32 >> 23) & 0xFF
	var frac_bits: int = u32 & 0x7FFFFF
	var neg: bool = (u32 & 0x80000000) != 0
	if exp_bits == 0xFF:
		if frac_bits != 0:
			return '"NaN"'
		return '"-Infinity"' if neg else '"Infinity"'
	if exp_bits == 0 and frac_bits == 0:
		return "-0" if neg else "0"
	var abs_v: float = absf(v)
	var sci: String = _float_to_scientific(abs_v)
	var best: String = sci
	for digits in range(1, 10):
		var cand: String = _round_scientific(sci, digits)
		var signed_cand: String = ("-" + cand) if neg else cand
		if OmniBufWire.float32_bits(signed_cand.to_float()) == u32:
			best = cand
			break
	var signed_best: String = ("-" + best) if neg else best
	if abs_v >= 1e-6 and abs_v < 1e21:
		return _expand_scientific(signed_best)
	return _normalize_exponent(signed_best)


static func _format_json_float64(v: float) -> String:
	if is_nan(v):
		return '"NaN"'
	if is_inf(v):
		return '"-Infinity"' if v < 0.0 else '"Infinity"'
	var bits: int = OmniBufWire.float64_bits(v)
	var neg: bool = (bits & OmniBufWire.INT64_MIN) != 0
	var mag_bits: int = bits & OmniBufWire.U64_SIGN_MASK
	if mag_bits == 0:
		return "-0" if neg else "0"
	if mag_bits == 1:
		return "-5e-324" if neg else "5e-324"
	var abs_v: float = absf(v)
	var sci: String = _float_to_scientific(abs_v)
	var signed_sci: String = ("-" + sci) if neg else sci
	if abs_v >= 1e-6 and abs_v < 1e21:
		return _expand_scientific(signed_sci)
	return _normalize_exponent(signed_sci)


static func _float_to_scientific(abs_v: float) -> String:
	if abs_v < 1e-300:
		var scaled: String = String.num_scientific(abs_v * 1e20)
		return _shift_scientific_exp(scaled, -20)
	return String.num_scientific(abs_v)


static func _shift_scientific_exp(s: String, delta: int) -> String:
	var e_idx: int = s.find("e")
	if e_idx < 0:
		e_idx = s.find("E")
	if e_idx < 0:
		return s + "e" + str(delta)
	var mant: String = s.substr(0, e_idx)
	var exp_val: int = s.substr(e_idx + 1).to_int() + delta
	if exp_val >= 0:
		return "%se+%d" % [mant, exp_val]
	return "%se%d" % [mant, exp_val]


static func _round_scientific(s: String, sig_digits: int) -> String:
	var parsed: Array = _split_digits_and_exp(s)
	var digits: String = parsed[0]
	var exp_val: int = parsed[1]
	if digits.is_empty():
		return "0"
	if digits.length() > sig_digits:
		var round_up: bool = digits.unicode_at(sig_digits) >= 53
		var kept: Array = []
		for i in range(sig_digits):
			kept.append(digits.unicode_at(i) - 48)
		if round_up:
			var carry: int = 1
			var idx: int = sig_digits - 1
			while idx >= 0 and carry > 0:
				var d: int = kept[idx] + carry
				if d >= 10:
					kept[idx] = 0
					carry = 1
				else:
					kept[idx] = d
					carry = 0
				idx -= 1
			if carry > 0:
				kept.push_front(1)
				kept.pop_back()
				exp_val += 1
		var out_str := ""
		for d in kept:
			out_str += str(d)
		digits = out_str
	while digits.length() > 1 and digits.ends_with("0"):
		digits = digits.substr(0, digits.length() - 1)
	var mant: String = digits if digits.length() == 1 else (digits[0] + "." + digits.substr(1))
	if exp_val == 0:
		return mant
	if exp_val > 0:
		return "%se+%d" % [mant, exp_val]
	return "%se%d" % [mant, exp_val]


static func _split_digits_and_exp(s: String) -> Array:
	var body: String = s
	var exp_val: int = 0
	var e_idx: int = body.find("e")
	if e_idx < 0:
		e_idx = body.find("E")
	if e_idx >= 0:
		exp_val = body.substr(e_idx + 1).to_int()
		body = body.substr(0, e_idx)
	var dot_idx: int = body.find(".")
	var int_len: int = body.length() if dot_idx < 0 else dot_idx
	var raw_digits: String = (
		body if dot_idx < 0 else (body.substr(0, dot_idx) + body.substr(dot_idx + 1))
	)
	var first_nz: int = 0
	while first_nz < raw_digits.length() and raw_digits[first_nz] == "0":
		first_nz += 1
	if first_nz >= raw_digits.length():
		return ["0", 0]
	var norm_exp: int = exp_val + (int_len - 1 - first_nz)
	return [raw_digits.substr(first_nz), norm_exp]


static func _expand_scientific(s: String) -> String:
	var neg: bool = s.begins_with("-")
	var body: String = s.substr(1) if neg else s
	var parsed: Array = _split_digits_and_exp(body)
	var digits: String = parsed[0]
	var exp_val: int = parsed[1]
	while digits.length() > 1 and digits.ends_with("0"):
		digits = digits.substr(0, digits.length() - 1)
	var prefix: String = "-" if neg else ""
	var new_dot: int = exp_val + 1
	if new_dot <= 0:
		return "%s0.%s%s" % [prefix, "0".repeat(-new_dot), digits]
	if new_dot >= digits.length():
		return "%s%s%s" % [prefix, digits, "0".repeat(new_dot - digits.length())]
	return "%s%s.%s" % [prefix, digits.substr(0, new_dot), digits.substr(new_dot)]


static func _normalize_exponent(s: String) -> String:
	var e_idx: int = s.find("e")
	if e_idx < 0:
		e_idx = s.find("E")
	if e_idx < 0:
		return s
	var mant: String = s.substr(0, e_idx)
	var exp_val: int = s.substr(e_idx + 1).to_int()
	if exp_val >= 0:
		return "%se+%d" % [mant, exp_val]
	return "%se%d" % [mant, exp_val]
