class_name OmniBufOpaque
extends RefCounted

## Lazy packet view for O(fields) header-hop field lookups and in-place field splicing.

var raw_bytes: PackedByteArray
var _dirty: Dictionary = {}


func _init(data: PackedByteArray = PackedByteArray()) -> void:
	raw_bytes = data


class FieldSpan:
	extends RefCounted
	var value_start: int = 0
	var value_end: int = 0
	var wire_type: int = 0

	func _init(p_start: int = 0, p_end: int = 0, p_wt: int = 0) -> void:
		value_start = p_start
		value_end = p_end
		wire_type = p_wt


class FieldPatch:
	extends RefCounted
	var field_number: int = 0
	## Complete encoded [Tag][Value] bytes, or empty PackedByteArray to delete the field.
	var encoded_field: PackedByteArray

	func _init(
		p_field_number: int = 0, p_encoded_field: PackedByteArray = PackedByteArray()
	) -> void:
		field_number = p_field_number
		encoded_field = p_encoded_field


## Records a raw encoded [Tag][Value] patch for field_number.
## Pass an empty PackedByteArray to delete all occurrences of field_number.
func set_patch(field_number: int, encoded_field: PackedByteArray) -> void:
	_dirty[field_number] = encoded_field


func has_patch(field_number: int) -> bool:
	return _dirty.has(field_number)


func get_patch(field_number: int) -> PackedByteArray:
	if _dirty.has(field_number):
		return _dirty[field_number] as PackedByteArray
	return PackedByteArray()


func clear_patches() -> void:
	_dirty.clear()


## Convenience patch setter for uint fields.
func set_uint(field_number: int, v: int) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_uint_field(field_number, v)
	set_patch(field_number, enc.to_bytes())


## Convenience patch setter for sint fields.
func set_sint(field_number: int, v: int) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_sint_field(field_number, v)
	set_patch(field_number, enc.to_bytes())


## Convenience patch setter for bool fields.
func set_bool(field_number: int, v: bool) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_bool_field(field_number, v)
	set_patch(field_number, enc.to_bytes())


## Convenience patch setter for float32 fields.
func set_float32(field_number: int, v: float) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_float32_field(field_number, v)
	set_patch(field_number, enc.to_bytes())


## Convenience patch setter for float64 fields.
func set_float64(field_number: int, v: float) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_float64_field(field_number, v)
	set_patch(field_number, enc.to_bytes())


## Convenience patch setter for string fields.
func set_string(field_number: int, val: Variant) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_string_field(field_number, val)
	set_patch(field_number, enc.to_bytes())


## Convenience patch setter for submessage fields.
func set_submsg_bytes(field_number: int, sub_bytes: PackedByteArray) -> void:
	var enc := OmniBufEncoder.new()
	enc.write_submsg_bytes_field(field_number, sub_bytes)
	set_patch(field_number, enc.to_bytes())


## Deletes all occurrences of field_number when spliced.
func clear_field(field_number: int) -> void:
	set_patch(field_number, PackedByteArray())


## Reads the last uint occurrence of field_number without decoding sibling fields.
func get_uint(field_number: int, default_value: int = 0) -> int:
	var bounds: PackedInt32Array = _scan_last_field_bounds(
		raw_bytes, 0, raw_bytes.size(), field_number, OmniBufWire.WIRE_UINT
	)
	if bounds.is_empty():
		return default_value
	var pos: int = bounds[0]
	var b0: int = raw_bytes[pos]
	if (b0 & 1) != 0:
		return b0 >> 1
	if (b0 & 2) != 0:
		return (b0 | (raw_bytes[pos + 1] << 8)) >> 2
	if (b0 & 4) != 0:
		return raw_bytes.decode_u32(pos) >> 3
	return raw_bytes.decode_u64(pos + 1)


## Reads the last sint occurrence of field_number without decoding sibling fields.
func get_sint(field_number: int, default_value: int = 0) -> int:
	var bounds: PackedInt32Array = _scan_last_field_bounds(
		raw_bytes, 0, raw_bytes.size(), field_number, OmniBufWire.WIRE_SINT
	)
	if bounds.is_empty():
		return default_value
	var dec := OmniBufDecoder.new(raw_bytes, bounds[0], bounds[1])
	return dec.read_sint()


## Reads the last bool occurrence of field_number without decoding sibling fields.
func get_bool(field_number: int, default_value: bool = false) -> bool:
	var wt: int = find_last_bool_field(raw_bytes, field_number)
	if wt == OmniBufWire.WIRE_BOOL_TRUE:
		return true
	if wt == OmniBufWire.WIRE_BOOL_FALSE:
		return false
	return default_value


## Reads the last string occurrence of field_number without decoding sibling fields.
func get_string(field_number: int, default_value: String = "") -> String:
	var bounds: PackedInt32Array = _scan_last_field_bounds(
		raw_bytes, 0, raw_bytes.size(), field_number, OmniBufWire.WIRE_STRING
	)
	if bounds.is_empty():
		return default_value
	var pos: int = bounds[0]
	var end_pos: int = bounds[1]
	var b0: int = raw_bytes[pos]
	var str_start: int
	var str_len: int
	if (b0 & 1) != 0:
		str_len = b0 >> 1
		str_start = pos + 1
	elif (b0 & 2) != 0:
		str_len = (b0 | (raw_bytes[pos + 1] << 8)) >> 2
		str_start = pos + 2
	elif (b0 & 4) != 0:
		str_len = raw_bytes.decode_u32(pos) >> 3
		str_start = pos + 4
	elif b0 == 0:
		str_len = raw_bytes.decode_u64(pos + 1)
		str_start = pos + 9
	else:
		return default_value
	if str_len < 0 or str_len > end_pos - str_start or str_start + str_len != end_pos:
		return default_value
	if str_len == 0:
		return ""
	if OmniBufWire.validate_utf8(raw_bytes, str_start, end_pos) == OmniBufWire.UTF8_INVALID:
		return default_value
	return raw_bytes.slice(str_start, end_pos).get_string_from_utf8()


## Reads a nested string inside a submessage field without allocating intermediate views.
func get_nested_string(submsg_field: int, inner_field: int, default_value: String = "") -> String:
	var sub_bounds: PackedInt32Array = _scan_last_field_bounds(
		raw_bytes, 0, raw_bytes.size(), submsg_field, OmniBufWire.WIRE_SUB_MSG
	)
	if sub_bounds.is_empty():
		return default_value
	var pos: int = sub_bounds[0]
	var sub_end: int = sub_bounds[1]
	var b0: int = raw_bytes[pos]
	var body_start: int = (
		pos + (1 if (b0 & 1) != 0 else (2 if (b0 & 2) != 0 else (4 if (b0 & 4) != 0 else 9)))
	)
	var inner_bounds: PackedInt32Array = _scan_last_field_bounds(
		raw_bytes, body_start, sub_end, inner_field, OmniBufWire.WIRE_STRING
	)
	if inner_bounds.is_empty():
		return default_value
	var ipos: int = inner_bounds[0]
	var iend: int = inner_bounds[1]
	var ib0: int = raw_bytes[ipos]
	var str_start: int
	var str_len: int
	if (ib0 & 1) != 0:
		str_len = ib0 >> 1
		str_start = ipos + 1
	elif (ib0 & 2) != 0:
		str_len = (ib0 | (raw_bytes[ipos + 1] << 8)) >> 2
		str_start = ipos + 2
	elif (ib0 & 4) != 0:
		str_len = raw_bytes.decode_u32(ipos) >> 3
		str_start = ipos + 4
	elif ib0 == 0:
		str_len = raw_bytes.decode_u64(ipos + 1)
		str_start = ipos + 9
	else:
		return default_value
	if str_len < 0 or str_len > iend - str_start or str_start + str_len != iend:
		return default_value
	if str_len == 0:
		return ""
	if OmniBufWire.validate_utf8(raw_bytes, str_start, iend) == OmniBufWire.UTF8_INVALID:
		return default_value
	return raw_bytes.slice(str_start, iend).get_string_from_utf8()


## Returns a lazy OmniBufOpaque view over the last submessage occurrence of field_number.
func get_submsg(field_number: int) -> OmniBufOpaque:
	var bounds: PackedInt32Array = _scan_last_field_bounds(
		raw_bytes, 0, raw_bytes.size(), field_number, OmniBufWire.WIRE_SUB_MSG
	)
	if bounds.is_empty():
		return null
	var pos: int = bounds[0]
	var sub_end: int = bounds[1]
	var b0: int = raw_bytes[pos]
	var body_start: int = (
		pos + (1 if (b0 & 1) != 0 else (2 if (b0 & 2) != 0 else (4 if (b0 & 4) != 0 else 9)))
	)
	return OmniBufOpaque.new(raw_bytes.slice(body_start, sub_end))


## Splices all recorded patches into raw_bytes without mutating raw_bytes.
## Returns OmniBufWire.Result containing the new PackedByteArray.
func marshal(validate: bool = false) -> OmniBufWire.Result:
	if _dirty.is_empty():
		if validate:
			var val_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(raw_bytes)
			if not val_res.ok:
				return val_res
		return OmniBufWire.Result.success(raw_bytes.duplicate())
	return _splice_patch_map(raw_bytes, _dirty, validate)


## Tight O(fields) header-hop scanner returning [val_start, val_end] or empty array.
static func _scan_last_field_bounds(
	buf: PackedByteArray, start: int, end: int, target_fnum: int, expected_wt: int
) -> PackedInt32Array:
	var pos: int = start
	var found_start: int = -1
	var found_end: int = -1
	while pos < end:
		var b0: int = buf[pos]
		var tag: int
		if (b0 & 1) != 0:
			tag = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			if pos + 2 > end:
				return PackedInt32Array()
			tag = (b0 | (buf[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			if pos + 4 > end:
				return PackedInt32Array()
			tag = buf.decode_u32(pos) >> 3
			pos += 4
		elif b0 == 0:
			if pos + 9 > end:
				return PackedInt32Array()
			tag = buf.decode_u64(pos + 1)
			pos += 9
		else:
			return PackedInt32Array()
		if tag < 0 or tag > OmniBufWire.MAX_TAG:
			return PackedInt32Array()
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0 and wt != OmniBufWire.WIRE_SUB_MSG:
			return PackedInt32Array()
		var val_start: int = pos
		if wt <= 1:
			if pos >= end:
				return PackedInt32Array()
			var vb: int = buf[pos]
			if (vb & 1) != 0:
				pos += 1
			elif (vb & 2) != 0:
				pos += 2
			elif (vb & 4) != 0:
				pos += 4
			elif vb == 0:
				pos += 9
			else:
				return PackedInt32Array()
		elif wt <= 3:
			pass
		elif wt == 4 or wt == 6 or wt == 8:
			pos += 4
		elif wt == 5 or wt == 7 or wt == 9:
			pos += 8
		else:
			if pos >= end:
				return PackedInt32Array()
			var lb: int = buf[pos]
			var length: int
			if (lb & 1) != 0:
				length = lb >> 1
				pos += 1
			elif (lb & 2) != 0:
				if pos + 2 > end:
					return PackedInt32Array()
				length = (lb | (buf[pos + 1] << 8)) >> 2
				pos += 2
			elif (lb & 4) != 0:
				if pos + 4 > end:
					return PackedInt32Array()
				length = buf.decode_u32(pos) >> 3
				pos += 4
			elif lb == 0:
				if pos + 9 > end:
					return PackedInt32Array()
				length = buf.decode_u64(pos + 1)
				pos += 9
			else:
				return PackedInt32Array()
			if wt == OmniBufWire.WIRE_EXTENDED and length < 1:
				return PackedInt32Array()
			if length < 0 or length > end - pos:
				return PackedInt32Array()
			pos += length
		if pos > end:
			return PackedInt32Array()
		if fnum == target_fnum and (expected_wt < 0 or wt == expected_wt):
			found_start = val_start
			found_end = pos
	if found_start < 0:
		return PackedInt32Array()
	return PackedInt32Array([found_start, found_end])


## Scans src in O(fields) time and returns the last FieldSpan for target_field_number, or null.
static func find_last_field(src: PackedByteArray, target_field_number: int) -> FieldSpan:
	var dec := OmniBufDecoder.new(src)
	var found: FieldSpan = null
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			return null
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		var val_start: int = dec.pos
		var val_end: int = dec.fast_skip_value(wt)
		if dec.has_error():
			return null
		if fnum == target_field_number:
			found = FieldSpan.new(val_start, val_end, wt)
	return found


## Scans src and returns the last FieldSpan matching target_field_number and expected_wt, or null.
static func find_last_field_with_wire_type(
	src: PackedByteArray, target_field_number: int, expected_wt: int
) -> FieldSpan:
	var bounds: PackedInt32Array = _scan_last_field_bounds(
		src, 0, src.size(), target_field_number, expected_wt
	)
	if bounds.is_empty():
		return null
	return FieldSpan.new(bounds[0], bounds[1], expected_wt)


## Scans src and returns the wire type of the last bool field, or -1 if absent.
static func find_last_bool_field(src: PackedByteArray, target_field_number: int) -> int:
	var dec := OmniBufDecoder.new(src)
	var found: int = -1
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			return -1
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		dec.fast_skip_value(wt)
		if dec.has_error():
			return -1
		if (
			fnum == target_field_number
			and (wt == OmniBufWire.WIRE_BOOL_FALSE or wt == OmniBufWire.WIRE_BOOL_TRUE)
		):
			found = wt
	return found


## Splices patches into src without decoding untouched fields or mutating src.
static func splice_fields(
	src: PackedByteArray, patches: Array, validate: bool = true
) -> OmniBufWire.Result:
	var patch_map: Dictionary = {}
	for item in patches:
		var p: FieldPatch = item as FieldPatch
		patch_map[p.field_number] = p.encoded_field
	return _splice_patch_map(src, patch_map, validate)


static func _splice_patch_map(
	src: PackedByteArray, patch_map: Dictionary, validate: bool
) -> OmniBufWire.Result:
	if validate:
		var val_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(src)
		if not val_res.ok:
			return val_res
	if patch_map.is_empty():
		return OmniBufWire.Result.success(src.duplicate())

	var out := PackedByteArray()
	var emitted: Dictionary = {}
	var pos: int = 0
	var end: int = src.size()
	var copy_start: int = 0

	while pos < end:
		var field_start: int = pos
		var b0: int = src[pos]
		var tag: int
		if (b0 & 1) != 0:
			tag = b0 >> 1
			pos += 1
		elif (b0 & 2) != 0:
			if pos + 2 > end:
				return OmniBufWire.Result.failure("truncated 2-byte tag", OmniBufWire.ERR_PARSE)
			tag = (b0 | (src[pos + 1] << 8)) >> 2
			pos += 2
		elif (b0 & 4) != 0:
			if pos + 4 > end:
				return OmniBufWire.Result.failure("truncated 4-byte tag", OmniBufWire.ERR_PARSE)
			tag = src.decode_u32(pos) >> 3
			pos += 4
		elif b0 == 0:
			if pos + 9 > end:
				return OmniBufWire.Result.failure("truncated 9-byte tag", OmniBufWire.ERR_PARSE)
			tag = src.decode_u64(pos + 1)
			pos += 9
		else:
			return OmniBufWire.Result.failure("reserved varint tag", OmniBufWire.ERR_PARSE)
		if tag < 0 or tag > OmniBufWire.MAX_TAG:
			return OmniBufWire.Result.failure("field tag out of range", OmniBufWire.ERR_PARSE)
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0 and wt != OmniBufWire.WIRE_SUB_MSG:
			return OmniBufWire.Result.failure("field 0 must use WireSubMsg", OmniBufWire.ERR_PARSE)
		if wt <= 1:
			if pos >= end:
				return OmniBufWire.Result.failure("truncated varint value", OmniBufWire.ERR_PARSE)
			var vb: int = src[pos]
			if (vb & 1) != 0:
				pos += 1
			elif (vb & 2) != 0:
				pos += 2
			elif (vb & 4) != 0:
				pos += 4
			elif vb == 0:
				pos += 9
			else:
				return OmniBufWire.Result.failure("reserved varint value", OmniBufWire.ERR_PARSE)
		elif wt <= 3:
			pass
		elif wt == 4 or wt == 6 or wt == 8:
			pos += 4
		elif wt == 5 or wt == 7 or wt == 9:
			pos += 8
		else:
			if pos >= end:
				return OmniBufWire.Result.failure("truncated length prefix", OmniBufWire.ERR_PARSE)
			var lb: int = src[pos]
			var length: int
			if (lb & 1) != 0:
				length = lb >> 1
				pos += 1
			elif (lb & 2) != 0:
				if pos + 2 > end:
					return OmniBufWire.Result.failure("truncated 2-byte len", OmniBufWire.ERR_PARSE)
				length = (lb | (src[pos + 1] << 8)) >> 2
				pos += 2
			elif (lb & 4) != 0:
				if pos + 4 > end:
					return OmniBufWire.Result.failure("truncated 4-byte len", OmniBufWire.ERR_PARSE)
				length = src.decode_u32(pos) >> 3
				pos += 4
			elif lb == 0:
				if pos + 9 > end:
					return OmniBufWire.Result.failure("truncated 9-byte len", OmniBufWire.ERR_PARSE)
				length = src.decode_u64(pos + 1)
				pos += 9
			else:
				return OmniBufWire.Result.failure("reserved varint len", OmniBufWire.ERR_PARSE)
			if wt == OmniBufWire.WIRE_EXTENDED and length < 1:
				return OmniBufWire.Result.failure(
					"WireExtended requires ByteLen >= 1", OmniBufWire.ERR_PARSE
				)
			if length < 0 or length > end - pos:
				return OmniBufWire.Result.failure(
					"field value exceeds bounds", OmniBufWire.ERR_PARSE
				)
			pos += length
		if pos > end:
			return OmniBufWire.Result.failure("field value exceeds bounds", OmniBufWire.ERR_PARSE)
		if patch_map.has(fnum):
			if field_start > copy_start:
				out.append_array(src.slice(copy_start, field_start))
			if not emitted.has(fnum):
				emitted[fnum] = true
				var replacement: PackedByteArray = patch_map[fnum] as PackedByteArray
				if not replacement.is_empty():
					out.append_array(replacement)
			copy_start = pos

	if end > copy_start:
		out.append_array(src.slice(copy_start, end))

	if emitted.size() < patch_map.size():
		var remaining_fields: Array = []
		for fnum in patch_map:
			if not emitted.has(fnum):
				remaining_fields.append(fnum)
		remaining_fields.sort()
		for fnum in remaining_fields:
			var replacement: PackedByteArray = patch_map[fnum] as PackedByteArray
			if not replacement.is_empty():
				out.append_array(replacement)

	return OmniBufWire.Result.success(out)
