class_name OmniBufDecoder
extends RefCounted

## Bounds-checked OmniBuf v1 DRAFT-1 binary decoder with strict validation.

var buf: PackedByteArray
var pos: int = 0
var end: int = 0
var error: String = ""
var error_kind: int = OmniBufWire.ERR_NONE


func _init(data: PackedByteArray, start_offset: int = 0, end_offset: int = -1) -> void:
	buf = data
	pos = start_offset
	end = data.size() if end_offset < 0 else end_offset


func remaining() -> int:
	return end - pos


func has_more() -> bool:
	return pos < end and error.is_empty()


func has_error() -> bool:
	return not error.is_empty()


func fail(msg: String, kind: int = OmniBufWire.ERR_PARSE) -> void:
	if error.is_empty():
		error = msg
		error_kind = kind


func propagate_from(other: OmniBufDecoder) -> void:
	if other.has_error():
		fail(other.error, other.error_kind)


func sub_decoder(start_offset: int, end_offset: int) -> OmniBufDecoder:
	return OmniBufDecoder.new(buf, start_offset, end_offset)


func read_byte() -> int:
	if has_error():
		return 0
	if pos >= end:
		fail("unexpected EOF reading byte", OmniBufWire.ERR_PARSE)
		return 0
	var b: int = buf[pos]
	pos += 1
	return b


## Reads a TZCNT Prefix-Varint (1/2/4/9 bytes).
## Accepts non-minimal encodings; rejects reserved markers (b0 & 0x07) == 0 && b0 != 0.
func read_varint() -> int:
	if has_error():
		return 0
	if pos >= end:
		fail("unexpected EOF reading prefix-varint", OmniBufWire.ERR_PARSE)
		return 0
	var b0: int = buf[pos]
	if (b0 & 1) != 0:
		pos += 1
		return b0 >> 1
	if (b0 & 2) != 0:
		if pos + 2 > end:
			fail("truncated 2-byte prefix-varint", OmniBufWire.ERR_PARSE)
			return 0
		var v2: int = (b0 | (buf[pos + 1] << 8)) >> 2
		pos += 2
		return v2
	if (b0 & 4) != 0:
		if pos + 4 > end:
			fail("truncated 4-byte prefix-varint", OmniBufWire.ERR_PARSE)
			return 0
		var v4: int = buf.decode_u32(pos) >> 3
		pos += 4
		return v4
	if b0 == 0:
		if pos + 9 > end:
			fail("truncated 9-byte prefix-varint", OmniBufWire.ERR_PARSE)
			return 0
		var v9: int = buf.decode_u64(pos + 1)
		pos += 9
		return v9
	fail("reserved prefix-varint first byte 0x%02x" % b0, OmniBufWire.ERR_PARSE)
	return 0


## Reads and validates a field tag with an inline 1-byte varint fast path.
func read_tag() -> int:
	if not error.is_empty():
		return 0
	if pos < end:
		var b0: int = buf[pos]
		if (b0 & 1) != 0:
			pos += 1
			var tag1: int = b0 >> 1
			if (tag1 >> 4) == 0 and (tag1 & 0x0F) != OmniBufWire.WIRE_SUB_MSG:
				fail(
					"Field #0 must use WireSubMsg (12), got %d" % (tag1 & 0x0F),
					OmniBufWire.ERR_PARSE
				)
				return 0
			return tag1
	var tag: int = read_varint()
	if not error.is_empty():
		return 0
	if tag < 0 or tag > OmniBufWire.MAX_TAG:
		fail("field tag out of valid range", OmniBufWire.ERR_PARSE)
		return 0
	var fnum: int = tag >> 4
	var wt: int = tag & 0x0F
	if fnum == 0 and wt != OmniBufWire.WIRE_SUB_MSG:
		fail("Field #0 must use WireSubMsg (12), got %d" % wt, OmniBufWire.ERR_PARSE)
		return 0
	return tag


func read_sint() -> int:
	return OmniBufWire.zigzag_decode(read_varint())


func read_sint32() -> int:
	return OmniBufWire.sign_extend_32(OmniBufWire.zigzag_decode(read_varint()))


func read_uint32() -> int:
	return read_varint() & 0xFFFFFFFF


func read_fixed32() -> int:
	if has_error():
		return 0
	if pos + 4 > end:
		fail("truncated WireFixed32", OmniBufWire.ERR_PARSE)
		return 0
	var v: int = buf.decode_u32(pos)
	pos += 4
	return v


func read_fixed64() -> int:
	if has_error():
		return 0
	if pos + 8 > end:
		fail("truncated WireFixed64", OmniBufWire.ERR_PARSE)
		return 0
	var v: int = buf.decode_u64(pos)
	pos += 8
	return v


func read_sfixed32() -> int:
	if has_error():
		return 0
	if pos + 4 > end:
		fail("truncated WireSfixed32", OmniBufWire.ERR_PARSE)
		return 0
	var v: int = buf.decode_s32(pos)
	pos += 4
	return v


func read_sfixed64() -> int:
	if has_error():
		return 0
	if pos + 8 > end:
		fail("truncated WireSfixed64", OmniBufWire.ERR_PARSE)
		return 0
	var v: int = buf.decode_s64(pos)
	pos += 8
	return v


func read_float32() -> float:
	if has_error():
		return 0.0
	if pos + 4 > end:
		fail("truncated WireFloat32", OmniBufWire.ERR_PARSE)
		return 0.0
	var v: float = buf.decode_float(pos)
	pos += 4
	return v


func read_float32_boxed() -> OmniBufWire.Float32:
	if has_error():
		return OmniBufWire.Float32.new()
	if pos + 4 > end:
		fail("truncated WireFloat32", OmniBufWire.ERR_PARSE)
		return OmniBufWire.Float32.new()
	var bits: int = buf.decode_u32(pos)
	var v: float = buf.decode_float(pos)
	pos += 4
	return OmniBufWire.Float32.new(v, bits)


func read_float64() -> float:
	if has_error():
		return 0.0
	if pos + 8 > end:
		fail("truncated WireFloat64", OmniBufWire.ERR_PARSE)
		return 0.0
	var v: float = buf.decode_double(pos)
	pos += 8
	return v


func read_checked_length() -> int:
	if not error.is_empty():
		return 0
	var length: int
	if pos < end and (buf[pos] & 1) != 0:
		length = buf[pos] >> 1
		pos += 1
	else:
		length = read_varint()
		if not error.is_empty():
			return 0
	if length < 0 or length > end - pos:
		fail("length prefix exceeds remaining container bounds", OmniBufWire.ERR_PARSE)
		return 0
	return length


## Reads a length-prefixed strict UTF-8 string.
## Returns String for clean UTF-8, or OmniBufWire.RawUtf8 when valid UTF-8 contains NUL.
func read_string_value(budget: OmniBufWire.DecodeBudget = null) -> Variant:
	var length: int = read_checked_length()
	if not error.is_empty():
		return ""
	if length == 0:
		return ""
	if budget != null and not budget.consume_bytes(length):
		fail(budget.error, budget.error_kind)
		return ""
	var start: int = pos
	var str_end: int = start + length
	pos = str_end
	var status: int = OmniBufWire.validate_utf8(buf, start, str_end)
	if status == OmniBufWire.UTF8_INVALID:
		fail("invalid UTF-8 byte sequence", OmniBufWire.ERR_UTF8)
		return ""
	var slice: PackedByteArray = buf.slice(start, str_end)
	if status == OmniBufWire.UTF8_VALID_WITH_NUL:
		return OmniBufWire.RawUtf8.new(slice)
	return slice.get_string_from_utf8()


func read_string(budget: OmniBufWire.DecodeBudget = null) -> String:
	var length: int = read_checked_length()
	if not error.is_empty() or length == 0:
		return ""
	if budget != null and not budget.consume_bytes(length):
		fail(budget.error, budget.error_kind)
		return ""
	var start: int = pos
	var str_end: int = start + length
	pos = str_end
	var status: int = OmniBufWire.validate_utf8(buf, start, str_end)
	if status == OmniBufWire.UTF8_INVALID:
		fail("invalid UTF-8 byte sequence", OmniBufWire.ERR_UTF8)
		return ""
	return buf.slice(start, str_end).get_string_from_utf8()


func read_bytes(budget: OmniBufWire.DecodeBudget = null) -> PackedByteArray:
	var length: int = read_checked_length()
	if has_error():
		return PackedByteArray()
	if length == 0:
		return PackedByteArray()
	if budget != null and not budget.consume_bytes(length):
		fail(budget.error, budget.error_kind)
		return PackedByteArray()
	var out: PackedByteArray = buf.slice(pos, pos + length)
	pos += length
	return out


func read_collection_bool() -> bool:
	var b: int = read_byte()
	if has_error():
		return false
	if b == 0:
		return false
	if b == 1:
		return true
	fail("invalid collection boolean byte %d" % b, OmniBufWire.ERR_PARSE)
	return false


## Parses a WireArray header inside an already-bounded array body decoder.
## Returns [elem_type, count] and rejects trailing bytes when count == 0.
func read_array_header(max_elements: int = OmniBufWire.DEFAULT_MAX_COLLECTION_ELEMENTS) -> Array:
	var elem_type: int = read_byte()
	if has_error():
		return [0, 0]
	if not OmniBufWire.is_valid_collection_type(elem_type):
		fail("invalid WireArray ElementType %d" % elem_type, OmniBufWire.ERR_PARSE)
		return [0, 0]
	var count: int = read_varint()
	if has_error():
		return [0, 0]
	var rem: int = end - pos
	if count < 0 or count > max_elements:
		fail("WireArray element count exceeds limit", OmniBufWire.ERR_ALLOC)
		return [0, 0]
	if count == 0:
		if rem != 0:
			fail("empty WireArray (Count=0) has %d trailing bytes" % rem, OmniBufWire.ERR_PARSE)
			return [0, 0]
		return [elem_type, 0]
	var fixed_w: int = OmniBufWire.fixed_collection_width(elem_type)
	if fixed_w > 0:
		@warning_ignore("integer_division")
		var expected_count: int = rem / fixed_w
		if rem % fixed_w != 0 or count != expected_count:
			fail(
				"fixed-width WireArray count %d does not match %d remaining bytes" % [count, rem],
				OmniBufWire.ERR_PARSE
			)
			return [0, 0]
	elif count > rem:
		fail(
			"variable-width WireArray count %d exceeds %d remaining bytes" % [count, rem],
			OmniBufWire.ERR_PARSE
		)
		return [0, 0]
	return [elem_type, count]


## Parses a WireMap header inside an already-bounded map body decoder.
## Returns [key_type, val_type, count] and rejects trailing bytes when count == 0.
func read_map_header(max_elements: int = OmniBufWire.DEFAULT_MAX_COLLECTION_ELEMENTS) -> Array:
	var key_type: int = read_byte()
	var val_type: int = read_byte()
	if has_error():
		return [0, 0, 0]
	if not OmniBufWire.is_valid_map_key_type(key_type):
		fail("invalid WireMap KeyType %d" % key_type, OmniBufWire.ERR_PARSE)
		return [0, 0, 0]
	if not OmniBufWire.is_valid_collection_type(val_type):
		fail("invalid WireMap ValueType %d" % val_type, OmniBufWire.ERR_PARSE)
		return [0, 0, 0]
	var count: int = read_varint()
	if has_error():
		return [0, 0, 0]
	var rem: int = end - pos
	if count < 0 or count > max_elements:
		fail("WireMap entry count exceeds limit", OmniBufWire.ERR_ALLOC)
		return [0, 0, 0]
	if count == 0:
		if rem != 0:
			fail("empty WireMap (Count=0) has %d trailing bytes" % rem, OmniBufWire.ERR_PARSE)
			return [0, 0, 0]
		return [key_type, val_type, 0]
	@warning_ignore("integer_division")
	var max_entries: int = rem / 2
	if count > max_entries:
		fail(
			"WireMap count %d exceeds physical maximum %d entries" % [count, max_entries],
			OmniBufWire.ERR_PARSE
		)
		return [0, 0, 0]
	return [key_type, val_type, count]


## Fast O(1) value skip without recursing into containers.
func fast_skip_value(wire_type: int) -> int:
	if has_error():
		return pos
	match wire_type:
		OmniBufWire.WIRE_UINT, OmniBufWire.WIRE_SINT:
			read_varint()
		OmniBufWire.WIRE_BOOL_FALSE, OmniBufWire.WIRE_BOOL_TRUE:
			pass
		OmniBufWire.WIRE_FIXED32, OmniBufWire.WIRE_SFIXED32, OmniBufWire.WIRE_FLOAT32:
			if pos + 4 > end:
				fail("truncated 4-byte fixed value", OmniBufWire.ERR_PARSE)
			else:
				pos += 4
		OmniBufWire.WIRE_FIXED64, OmniBufWire.WIRE_SFIXED64, OmniBufWire.WIRE_FLOAT64:
			if pos + 8 > end:
				fail("truncated 8-byte fixed value", OmniBufWire.ERR_PARSE)
			else:
				pos += 8
		OmniBufWire.WIRE_STRING, OmniBufWire.WIRE_BYTES:
			var length: int = read_checked_length()
			if not has_error():
				pos += length
		OmniBufWire.WIRE_SUB_MSG, OmniBufWire.WIRE_ARRAY, OmniBufWire.WIRE_MAP:
			var container_len: int = read_checked_length()
			if not has_error():
				pos += container_len
		OmniBufWire.WIRE_EXTENDED:
			var ext_len: int = read_checked_length()
			if not has_error():
				if ext_len < 1:
					fail("WireExtended requires ByteLen >= 1", OmniBufWire.ERR_PARSE)
				else:
					pos += ext_len
		_:
			fail("unknown wire type %d" % wire_type, OmniBufWire.ERR_PARSE)
	return pos


## Recursively skips and validates a wire value, enforcing depth, UTF-8, and container rules.
func skip_and_validate_value(
	wire_type: int,
	depth: int,
	max_depth: int = OmniBufWire.MAX_NESTING_DEPTH,
	in_collection: bool = false,
	validate_strings: bool = true,
	budget: OmniBufWire.DecodeBudget = null
) -> void:
	if has_error():
		return
	var eff_budget: OmniBufWire.DecodeBudget = (
		budget if budget != null else OmniBufWire.DecodeBudget.new()
	)
	match wire_type:
		OmniBufWire.WIRE_UINT, OmniBufWire.WIRE_SINT:
			read_varint()
		OmniBufWire.WIRE_BOOL_FALSE:
			if in_collection:
				read_collection_bool()
		OmniBufWire.WIRE_BOOL_TRUE:
			if in_collection:
				fail("WireBoolTrue (3) is invalid inside collections", OmniBufWire.ERR_PARSE)
		OmniBufWire.WIRE_FIXED32, OmniBufWire.WIRE_SFIXED32, OmniBufWire.WIRE_FLOAT32:
			if pos + 4 > end:
				fail("truncated 4-byte fixed value", OmniBufWire.ERR_PARSE)
			else:
				pos += 4
		OmniBufWire.WIRE_FIXED64, OmniBufWire.WIRE_SFIXED64, OmniBufWire.WIRE_FLOAT64:
			if pos + 8 > end:
				fail("truncated 8-byte fixed value", OmniBufWire.ERR_PARSE)
			else:
				pos += 8
		OmniBufWire.WIRE_STRING:
			var str_len: int = read_checked_length()
			if not has_error():
				if validate_strings and str_len > 0:
					if (
						OmniBufWire.validate_utf8(buf, pos, pos + str_len)
						== OmniBufWire.UTF8_INVALID
					):
						fail("invalid UTF-8 string", OmniBufWire.ERR_UTF8)
						return
				pos += str_len
		OmniBufWire.WIRE_BYTES:
			var bytes_len: int = read_checked_length()
			if not has_error():
				pos += bytes_len
		OmniBufWire.WIRE_SUB_MSG:
			_validate_submsg(depth, max_depth, validate_strings, eff_budget)
		OmniBufWire.WIRE_ARRAY:
			_validate_array(depth, max_depth, validate_strings, eff_budget)
		OmniBufWire.WIRE_MAP:
			_validate_map(depth, max_depth, validate_strings, eff_budget)
		OmniBufWire.WIRE_EXTENDED:
			var ext_len: int = read_checked_length()
			if not has_error():
				if ext_len < 1:
					fail(
						"WireExtended requires ByteLen >= 1 for ExtType byte", OmniBufWire.ERR_PARSE
					)
				else:
					pos += ext_len
		_:
			fail("unknown wire type %d" % wire_type, OmniBufWire.ERR_PARSE)


func _validate_submsg(
	depth: int, max_depth: int, validate_strings: bool, budget: OmniBufWire.DecodeBudget
) -> void:
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return
	var length: int = read_checked_length()
	if has_error():
		return
	var sub_end: int = pos + length
	var sub: OmniBufDecoder = sub_decoder(pos, sub_end)
	while sub.has_more():
		var tag: int = sub.read_tag()
		if sub.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			sub.validate_field0_submsg(next_depth, max_depth, validate_strings, budget)
		else:
			sub.skip_and_validate_value(wt, next_depth, max_depth, false, validate_strings, budget)
	propagate_from(sub)
	pos = sub_end


func _validate_array(
	depth: int, max_depth: int, validate_strings: bool, budget: OmniBufWire.DecodeBudget
) -> void:
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return
	var length: int = read_checked_length()
	if has_error():
		return
	var body_end: int = pos + length
	var body: OmniBufDecoder = sub_decoder(pos, body_end)
	var hdr: Array = body.read_array_header(budget.max_elements)
	if body.has_error():
		propagate_from(body)
		return
	var elem_type: int = hdr[0]
	var count: int = hdr[1]
	if not budget.consume(count):
		fail(budget.error, budget.error_kind)
		return
	if elem_type == OmniBufWire.WIRE_BOOL_FALSE:
		for _i in range(count):
			body.read_collection_bool()
			if body.has_error():
				break
	else:
		var fixed_w: int = OmniBufWire.fixed_collection_width(elem_type)
		if fixed_w > 0:
			body.pos = body_end
		else:
			for _i in range(count):
				body.skip_and_validate_value(
					elem_type, next_depth, max_depth, true, validate_strings, budget
				)
				if body.has_error():
					break
	if body.has_error():
		propagate_from(body)
		return
	if body.pos != body_end:
		fail("WireArray trailing bytes", OmniBufWire.ERR_PARSE)
		return
	pos = body_end


func _validate_map(
	depth: int, max_depth: int, validate_strings: bool, budget: OmniBufWire.DecodeBudget
) -> void:
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return
	var length: int = read_checked_length()
	if has_error():
		return
	var body_end: int = pos + length
	var body: OmniBufDecoder = sub_decoder(pos, body_end)
	var hdr: Array = body.read_map_header(budget.max_elements)
	if body.has_error():
		propagate_from(body)
		return
	var key_type: int = hdr[0]
	var val_type: int = hdr[1]
	var count: int = hdr[2]
	if not budget.consume(count):
		fail(budget.error, budget.error_kind)
		return
	for _i in range(count):
		body.skip_and_validate_value(
			key_type, next_depth, max_depth, true, validate_strings, budget
		)
		if body.has_error():
			break
		body.skip_and_validate_value(
			val_type, next_depth, max_depth, true, validate_strings, budget
		)
		if body.has_error():
			break
	if body.has_error():
		propagate_from(body)
		return
	if body.pos != body_end:
		fail("WireMap trailing bytes", OmniBufWire.ERR_PARSE)
		return
	pos = body_end


## Decodes a Field #0 (SchemaMeta) submessage starting at its ByteLen prefix.
func decode_field0_submsg(
	depth: int,
	max_depth: int = OmniBufWire.MAX_NESTING_DEPTH,
	budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.SchemaMeta:
	if has_error():
		return null
	var eff_budget: OmniBufWire.DecodeBudget = (
		budget if budget != null else OmniBufWire.DecodeBudget.new()
	)
	if not eff_budget.consume(1):
		fail(eff_budget.error, eff_budget.error_kind)
		return null
	var next_depth: int = depth + 1
	if next_depth > max_depth:
		fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return null
	var length: int = read_checked_length()
	if has_error():
		return null
	var sub_end: int = pos + length
	var sub: OmniBufDecoder = sub_decoder(pos, sub_end)
	var meta := OmniBufWire.SchemaMeta.new()
	while sub.has_more():
		var tag: int = sub.read_tag()
		if sub.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			sub.fail(
				"nested Field #0 (SchemaMeta) is not allowed inside SchemaMeta",
				OmniBufWire.ERR_PARSE
			)
			break
		match fnum:
			1:
				if wt != OmniBufWire.WIRE_STRING:
					sub.fail(
						"SchemaMeta.type_name expects WireString(10), got %d" % wt,
						OmniBufWire.ERR_TYPE_MISMATCH
					)
					break
				meta.type_name = sub.read_string_value(eff_budget)
			2:
				_decode_field0_fields_map(sub, wt, next_depth, max_depth, eff_budget, meta)
			3:
				_decode_field0_children_map(sub, wt, next_depth, max_depth, eff_budget, meta)
			_:
				sub.skip_and_validate_value(wt, next_depth, max_depth, false, true, eff_budget)
	if sub.has_error():
		propagate_from(sub)
		return null
	pos = sub_end
	return meta


func _decode_field0_fields_map(
	sub: OmniBufDecoder,
	wt: int,
	next_depth: int,
	max_depth: int,
	budget: OmniBufWire.DecodeBudget,
	meta: OmniBufWire.SchemaMeta
) -> void:
	if wt != OmniBufWire.WIRE_MAP:
		sub.fail(
			"SchemaMeta.fields expects WireMap(14), got %d" % wt, OmniBufWire.ERR_TYPE_MISMATCH
		)
		return
	var map_depth: int = next_depth + 1
	if map_depth > max_depth:
		sub.fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return
	var m_len: int = sub.read_checked_length()
	if sub.has_error():
		return
	var m_end: int = sub.pos + m_len
	var m_body: OmniBufDecoder = sub.sub_decoder(sub.pos, m_end)
	var hdr: Array = m_body.read_map_header(budget.max_elements)
	if m_body.has_error():
		sub.propagate_from(m_body)
		return
	var kt: int = hdr[0]
	var vt: int = hdr[1]
	var count: int = hdr[2]
	if not budget.consume(count):
		sub.fail(budget.error, budget.error_kind)
		return
	if kt != OmniBufWire.WIRE_UINT or vt != OmniBufWire.WIRE_STRING:
		sub.fail(
			"SchemaMeta.fields expects map<uint, string>, got <%d, %d>" % [kt, vt],
			OmniBufWire.ERR_TYPE_MISMATCH
		)
		return
	for _i in range(count):
		var k: int = m_body.read_varint()
		if m_body.has_error():
			break
		if k < 1 or k > OmniBufWire.MAX_FIELD_NUMBER:
			m_body.fail(
				"SchemaMeta.fields key %d out of valid field number range" % k,
				OmniBufWire.ERR_PARSE
			)
			break
		var v: Variant = m_body.read_string_value(budget)
		if m_body.has_error():
			break
		meta.fields[k] = v
	if m_body.has_error():
		sub.propagate_from(m_body)
		return
	if m_body.pos != m_end:
		sub.fail("SchemaMeta.fields trailing bytes", OmniBufWire.ERR_PARSE)
		return
	sub.pos = m_end


func _decode_field0_children_map(
	sub: OmniBufDecoder,
	wt: int,
	next_depth: int,
	max_depth: int,
	budget: OmniBufWire.DecodeBudget,
	meta: OmniBufWire.SchemaMeta
) -> void:
	if wt != OmniBufWire.WIRE_MAP:
		sub.fail(
			"SchemaMeta.children expects WireMap(14), got %d" % wt, OmniBufWire.ERR_TYPE_MISMATCH
		)
		return
	var map_depth: int = next_depth + 1
	if map_depth > max_depth:
		sub.fail("max nesting depth %d exceeded" % max_depth, OmniBufWire.ERR_DEPTH)
		return
	var m_len: int = sub.read_checked_length()
	if sub.has_error():
		return
	var m_end: int = sub.pos + m_len
	var m_body: OmniBufDecoder = sub.sub_decoder(sub.pos, m_end)
	var hdr: Array = m_body.read_map_header(budget.max_elements)
	if m_body.has_error():
		sub.propagate_from(m_body)
		return
	var kt: int = hdr[0]
	var vt: int = hdr[1]
	var count: int = hdr[2]
	if not budget.consume(count):
		sub.fail(budget.error, budget.error_kind)
		return
	if kt != OmniBufWire.WIRE_UINT or vt != OmniBufWire.WIRE_SUB_MSG:
		sub.fail(
			"SchemaMeta.children expects map<uint, submsg>, got <%d, %d>" % [kt, vt],
			OmniBufWire.ERR_TYPE_MISMATCH
		)
		return
	var map_children: Dictionary = {}
	for _i in range(count):
		var k: int = m_body.read_varint()
		if m_body.has_error():
			break
		if k < 1 or k > OmniBufWire.MAX_FIELD_NUMBER:
			m_body.fail(
				"SchemaMeta.children key %d out of valid field number range" % k,
				OmniBufWire.ERR_PARSE
			)
			break
		var child: OmniBufWire.SchemaMeta = m_body.decode_field0_submsg(
			map_depth, max_depth, budget
		)
		if m_body.has_error():
			break
		map_children[k] = child
	if m_body.has_error():
		sub.propagate_from(m_body)
		return
	if m_body.pos != m_end:
		sub.fail("SchemaMeta.children trailing bytes", OmniBufWire.ERR_PARSE)
		return
	sub.pos = m_end
	for k in map_children:
		var child_meta: OmniBufWire.SchemaMeta = map_children[k]
		if meta.children.has(k):
			var existing: OmniBufWire.SchemaMeta = meta.children[k]
			if not existing.merge_from(child_meta, true):
				sub.fail("SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH)
				return
		else:
			meta.children[k] = child_meta


## Validates a Field #0 (SchemaMeta) submessage without retaining decoded strings.
func validate_field0_submsg(
	depth: int,
	max_depth: int = OmniBufWire.MAX_NESTING_DEPTH,
	_validate_strings: bool = true,
	budget: OmniBufWire.DecodeBudget = null
) -> void:
	decode_field0_submsg(depth, max_depth, budget)


## Validates an entire OmniBuf packet including container bounds, depth, Field #0, and UTF-8.
static func validate_packet(
	data: PackedByteArray,
	max_depth: int = OmniBufWire.MAX_NESTING_DEPTH,
	validate_strings: bool = true,
	max_elements: int = OmniBufWire.DEFAULT_MAX_COLLECTION_ELEMENTS,
	max_alloc_bytes: int = OmniBufWire.DEFAULT_MAX_ALLOC_BYTES
) -> OmniBufWire.Result:
	if max_depth < 1 or max_depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure(
			"max_depth must be between 1 and %d" % OmniBufWire.MAX_NESTING_DEPTH,
			OmniBufWire.ERR_PARSE
		)
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure(
			"packet exceeds max message size %d" % OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES,
			OmniBufWire.ERR_ALLOC
		)
	var budget := OmniBufWire.DecodeBudget.new(max_elements, max_alloc_bytes)
	var dec := OmniBufDecoder.new(data)
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			dec.validate_field0_submsg(0, max_depth, validate_strings, budget)
		else:
			dec.skip_and_validate_value(wt, 0, max_depth, false, validate_strings, budget)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(true)


## Reads and merges all top-level Field #0 SchemaMeta blocks from a packet.
static func read_field0_schema_meta(
	data: PackedByteArray, max_depth: int = OmniBufWire.MAX_NESTING_DEPTH
) -> OmniBufWire.Result:
	if max_depth < 1 or max_depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure(
			"max_depth must be between 1 and %d" % OmniBufWire.MAX_NESTING_DEPTH,
			OmniBufWire.ERR_PARSE
		)
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure(
			"packet exceeds max message size %d" % OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES,
			OmniBufWire.ERR_ALLOC
		)
	var budget := OmniBufWire.DecodeBudget.new()
	var dec := OmniBufDecoder.new(data)
	var merged: OmniBufWire.SchemaMeta = null
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			var block: OmniBufWire.SchemaMeta = dec.decode_field0_submsg(0, max_depth, budget)
			if dec.has_error():
				break
			if merged == null:
				merged = OmniBufWire.SchemaMeta.new()
			if not merged.merge_from(block, false):
				return OmniBufWire.Result.failure(
					"SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH
				)
		else:
			dec.fast_skip_value(wt)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(merged)
