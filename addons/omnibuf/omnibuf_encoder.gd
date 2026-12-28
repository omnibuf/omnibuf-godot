class_name OmniBufEncoder
extends RefCounted

## Single-pass OmniBuf v1 DRAFT-1 binary encoder with 2B/4B container backpatching.
## Uses native C++ PackedByteArray operations for high-throughput encoding in GDScript.

var error: String = ""
var _buf: PackedByteArray


func _init(_initial_capacity: int = 512) -> void:
	_buf = PackedByteArray()


func get_length() -> int:
	return _buf.size()


func has_error() -> bool:
	return not error.is_empty()


func reset() -> void:
	_buf.clear()
	error = ""


func to_bytes() -> PackedByteArray:
	return _buf


func write_byte(b: int) -> void:
	_buf.append(b & 0xFF)


func write_raw_bytes(data: PackedByteArray) -> void:
	if not data.is_empty():
		_buf.append_array(data)


func write_raw_slice(data: PackedByteArray, start: int, end: int) -> void:
	if end > start:
		_buf.append_array(data.slice(start, end))


## Writes an unsigned 64-bit integer as a minimal TZCNT Prefix-Varint (1/2/4/9 bytes).
func write_varint(v: int) -> void:
	if v >= 0:
		if v < 128:
			_buf.append((v << 1) | 1)
			return
		if v < 16384:
			var enc2: int = (v << 2) | 2
			var pos2: int = _buf.size()
			_buf.resize(pos2 + 2)
			_buf[pos2] = enc2 & 0xFF
			_buf[pos2 + 1] = (enc2 >> 8) & 0xFF
			return
		if v < 536870912:
			var pos4: int = _buf.size()
			_buf.resize(pos4 + 4)
			_buf.encode_u32(pos4, (v << 3) | 4)
			return
	var pos9: int = _buf.size()
	_buf.resize(pos9 + 9)
	_buf[pos9] = 0
	_buf.encode_u64(pos9 + 1, v)


func write_tag(field_number: int, wire_type: int) -> void:
	write_varint((field_number << 4) | (wire_type & 0x0F))


func write_uint(v: int) -> void:
	write_varint(v)


func write_sint(v: int) -> void:
	write_varint((v << 1) ^ (v >> 63))


func write_sint32(v: int) -> void:
	var s32: int = OmniBufWire.sign_extend_32(v)
	write_varint((s32 << 1) ^ (s32 >> 63))


func write_bool_field(field_number: int, v: bool) -> void:
	write_varint(
		(field_number << 4) | (OmniBufWire.WIRE_BOOL_TRUE if v else OmniBufWire.WIRE_BOOL_FALSE)
	)


func write_collection_bool(v: bool) -> void:
	_buf.append(1 if v else 0)


func write_fixed32(v: int) -> void:
	var p: int = _buf.size()
	_buf.resize(p + 4)
	_buf.encode_u32(p, v & 0xFFFFFFFF)


func write_fixed64(v: int) -> void:
	var p: int = _buf.size()
	_buf.resize(p + 8)
	_buf.encode_u64(p, v)


func write_sfixed32(v: int) -> void:
	var p: int = _buf.size()
	_buf.resize(p + 4)
	_buf.encode_s32(p, OmniBufWire.sign_extend_32(v))


func write_sfixed64(v: int) -> void:
	var p: int = _buf.size()
	_buf.resize(p + 8)
	_buf.encode_s64(p, v)


func write_float32(v: float) -> void:
	var p: int = _buf.size()
	_buf.resize(p + 4)
	_buf.encode_float(p, v)


func write_float64(v: float) -> void:
	var p: int = _buf.size()
	_buf.resize(p + 8)
	_buf.encode_double(p, v)


func write_string(val: Variant) -> void:
	var raw: PackedByteArray = (
		(val as String).to_utf8_buffer() if val is String else OmniBufWire.utf8_bytes_of(val)
	)
	var n: int = raw.size()
	write_varint(n)
	if n > 0:
		_buf.append_array(raw)


func write_bytes(data: PackedByteArray) -> void:
	var n: int = data.size()
	write_varint(n)
	if n > 0:
		_buf.append_array(data)


func write_extended(ext_type: int, payload: PackedByteArray) -> void:
	write_varint(1 + payload.size())
	_buf.append(ext_type & 0xFF)
	if not payload.is_empty():
		_buf.append_array(payload)


## Reserves a 2-byte Prefix-Varint length slot for single-pass container backpatching.
func reserve_len2() -> int:
	var slot: int = _buf.size()
	_buf.resize(slot + 2)
	return slot


## Reserves a 4-byte Prefix-Varint length slot for large containers (>= 16 KiB).
func reserve_len4() -> int:
	var slot: int = _buf.size()
	_buf.resize(slot + 4)
	return slot


## Patches a 2-byte reserved length slot, widening and shifting in C++ when >= 16 KiB.
func patch_len2(slot: int) -> void:
	var body_start: int = slot + 2
	var body_len: int = _buf.size() - body_start
	if body_len < 16384:
		var enc: int = (body_len << 2) | 2
		_buf[slot] = enc & 0xFF
		_buf[slot + 1] = (enc >> 8) & 0xFF
		return
	var tail: PackedByteArray = _buf.slice(body_start)
	if body_len < 536870912:
		_buf.resize(slot + 4)
		_buf.encode_u32(slot, (body_len << 3) | 4)
		_buf.append_array(tail)
		return
	_buf.resize(slot + 9)
	_buf[slot] = 0
	_buf.encode_u64(slot + 1, body_len)
	_buf.append_array(tail)


## Patches a 4-byte reserved length slot, widening to 9 bytes if body >= 512 MiB.
func patch_len4(slot: int) -> void:
	var body_start: int = slot + 4
	var body_len: int = _buf.size() - body_start
	if body_len < 536870912:
		_buf.encode_u32(slot, (body_len << 3) | 4)
		return
	var tail: PackedByteArray = _buf.slice(body_start)
	_buf.resize(slot + 9)
	_buf[slot] = 0
	_buf.encode_u64(slot + 1, body_len)
	_buf.append_array(tail)


func write_uint_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_UINT)
	write_varint(v)


func write_sint_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_SINT)
	write_varint((v << 1) ^ (v >> 63))


func write_sint32_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_SINT)
	write_sint32(v)


func write_fixed32_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_FIXED32)
	write_fixed32(v)


func write_fixed64_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_FIXED64)
	write_fixed64(v)


func write_sfixed32_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_SFIXED32)
	write_sfixed32(v)


func write_sfixed64_field(field_number: int, v: int) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_SFIXED64)
	write_sfixed64(v)


func write_float32_field(field_number: int, v: float) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_FLOAT32)
	write_float32(v)


func write_float64_field(field_number: int, v: float) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_FLOAT64)
	write_float64(v)


func write_string_field(field_number: int, val: Variant) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_STRING)
	write_string(val)


func write_bytes_field(field_number: int, data: PackedByteArray) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_BYTES)
	write_bytes(data)


func write_submsg_bytes_field(field_number: int, sub_bytes: PackedByteArray) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_SUB_MSG)
	write_bytes(sub_bytes)


## Writes a WireArray of strings.
func write_string_array_field(field_number: int, items: Array) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_ARRAY)
	var slot: int = reserve_len2()
	_buf.append(OmniBufWire.WIRE_STRING)
	write_varint(items.size())
	for item in items:
		write_string(item)
	patch_len2(slot)


## Writes a WireArray of unsigned varints.
func write_uint_array_field(field_number: int, items: Array) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_ARRAY)
	var slot: int = reserve_len2()
	_buf.append(OmniBufWire.WIRE_UINT)
	write_varint(items.size())
	for item in items:
		write_varint(int(item))
	patch_len2(slot)


## Writes a deterministic WireMap<string, uint64> sorted in canonical UTF-8 byte order.
func write_string_uint_map_field(field_number: int, map_dict: Dictionary) -> void:
	write_varint((field_number << 4) | OmniBufWire.WIRE_MAP)
	var slot: int = reserve_len2()
	_buf.append(OmniBufWire.WIRE_STRING)
	_buf.append(OmniBufWire.WIRE_UINT)
	var keys: Array = map_dict.keys()
	keys.sort_custom(
		func(a: Variant, b: Variant) -> bool: return OmniBufWire.compare_utf8(a, b) < 0
	)
	write_varint(keys.size())
	for k in keys:
		write_string(k)
		var v: Variant = map_dict[k]
		if v is OmniBufWire.Uint64:
			write_varint((v as OmniBufWire.Uint64).bits)
		else:
			write_varint(int(v))
	patch_len2(slot)


## Writes Field #0 (SchemaMeta) with cycle and depth protection.
func write_field0(meta: OmniBufWire.SchemaMeta, max_depth: int = 16) -> bool:
	_buf.append(OmniBufWire.FIELD0_ENCODED_TAG)
	return _write_schema_meta_body(meta, 0, max_depth, {})


func _write_schema_meta_body(
	meta: OmniBufWire.SchemaMeta, depth: int, max_depth: int, visiting: Dictionary
) -> bool:
	var oid: int = meta.get_instance_id()
	if depth > OmniBufWire.MAX_NESTING_DEPTH or visiting.has(oid):
		error = "SchemaMeta cycle or recursion depth limit exceeded"
		return false
	visiting[oid] = true
	var slot: int = reserve_len2()
	if not OmniBufWire.utf8_bytes_of(meta.type_name).is_empty():
		write_tag(1, OmniBufWire.WIRE_STRING)
		write_string(meta.type_name)
	if not meta.fields.is_empty():
		write_tag(2, OmniBufWire.WIRE_MAP)
		var m_slot: int = reserve_len2()
		_buf.append(OmniBufWire.WIRE_UINT)
		_buf.append(OmniBufWire.WIRE_STRING)
		var fkeys: Array = meta.fields.keys()
		fkeys.sort()
		write_varint(fkeys.size())
		for k in fkeys:
			write_varint(int(k))
			write_string(meta.fields[k])
		patch_len2(m_slot)
	if not meta.children.is_empty() and depth + 2 <= max_depth:
		write_tag(3, OmniBufWire.WIRE_MAP)
		var c_slot: int = reserve_len2()
		_buf.append(OmniBufWire.WIRE_UINT)
		_buf.append(OmniBufWire.WIRE_SUB_MSG)
		var ckeys: Array = meta.children.keys()
		ckeys.sort()
		write_varint(ckeys.size())
		for k in ckeys:
			write_varint(int(k))
			var child: OmniBufWire.SchemaMeta = meta.children[k]
			if not _write_schema_meta_body(child, depth + 2, max_depth, visiting):
				visiting.erase(oid)
				return false
		patch_len2(c_slot)
	patch_len2(slot)
	visiting.erase(oid)
	return true
