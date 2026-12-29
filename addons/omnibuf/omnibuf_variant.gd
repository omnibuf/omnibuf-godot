class_name OmniBufVariant
extends RefCounted

## Godot Variant, Dictionary, and math type serialization helpers over OmniBuf v1 DRAFT-1.
##
## Uses WireExtended subtype codes 0x80..0x87 for native Godot math types and null,
## and standard OmniBuf wire types for scalars, strings, bytes, arrays, and dictionaries.

const EXT_NULL: int = 0x80
const EXT_VECTOR2: int = 0x81
const EXT_VECTOR3: int = 0x82
const EXT_VECTOR4: int = 0x83
const EXT_QUATERNION: int = 0x84
const EXT_COLOR: int = 0x85
const EXT_TRANSFORM3D: int = 0x86
const EXT_TYPED_ARRAY: int = 0x87


## Encodes a Vector2 into a standalone OmniBuf submessage (fields #1=x, #2=y as float32).
static func encode_vector2(v: Vector2) -> PackedByteArray:
	var enc := OmniBufEncoder.new(16)
	enc.write_float32_field(1, v.x)
	enc.write_float32_field(2, v.y)
	return enc.to_bytes()


## Decodes a Vector2 from an OmniBuf submessage.
static func decode_vector2(
	data: PackedByteArray, depth: int = 0, budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.Result:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure("packet exceeds max message size", OmniBufWire.ERR_ALLOC)
	var active_budget: OmniBufWire.DecodeBudget = (
		budget if budget != null else OmniBufWire.DecodeBudget.new()
	)
	var dec := OmniBufDecoder.new(data)
	var x: float = 0.0
	var y: float = 0.0
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 1 and wt == OmniBufWire.WIRE_FLOAT32:
			x = dec.read_float32()
		elif fnum == 2 and wt == OmniBufWire.WIRE_FLOAT32:
			y = dec.read_float32()
		elif fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, active_budget)
		else:
			dec.skip_and_validate_value(
				wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, active_budget
			)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(Vector2(x, y))


## Encodes a Vector3 into a standalone OmniBuf submessage (fields #1=x, #2=y, #3=z as float32).
static func encode_vector3(v: Vector3) -> PackedByteArray:
	var enc := OmniBufEncoder.new(24)
	enc.write_float32_field(1, v.x)
	enc.write_float32_field(2, v.y)
	enc.write_float32_field(3, v.z)
	return enc.to_bytes()


## Decodes a Vector3 from an OmniBuf submessage.
static func decode_vector3(
	data: PackedByteArray, depth: int = 0, budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.Result:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure("packet exceeds max message size", OmniBufWire.ERR_ALLOC)
	var active_budget: OmniBufWire.DecodeBudget = (
		budget if budget != null else OmniBufWire.DecodeBudget.new()
	)
	var dec := OmniBufDecoder.new(data)
	var x: float = 0.0
	var y: float = 0.0
	var z: float = 0.0
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 1 and wt == OmniBufWire.WIRE_FLOAT32:
			x = dec.read_float32()
		elif fnum == 2 and wt == OmniBufWire.WIRE_FLOAT32:
			y = dec.read_float32()
		elif fnum == 3 and wt == OmniBufWire.WIRE_FLOAT32:
			z = dec.read_float32()
		elif fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, active_budget)
		else:
			dec.skip_and_validate_value(
				wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, active_budget
			)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(Vector3(x, y, z))


## Encodes a Vector4 into an OmniBuf submessage (fields #1..#4 = x, y, z, w as float32).
static func encode_vector4(v: Vector4) -> PackedByteArray:
	var enc := OmniBufEncoder.new(32)
	enc.write_float32_field(1, v.x)
	enc.write_float32_field(2, v.y)
	enc.write_float32_field(3, v.z)
	enc.write_float32_field(4, v.w)
	return enc.to_bytes()


## Decodes a Vector4 from an OmniBuf submessage.
static func decode_vector4(
	data: PackedByteArray, depth: int = 0, budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.Result:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure("packet exceeds max message size", OmniBufWire.ERR_ALLOC)
	var active_budget: OmniBufWire.DecodeBudget = (
		budget if budget != null else OmniBufWire.DecodeBudget.new()
	)
	var dec := OmniBufDecoder.new(data)
	var x: float = 0.0
	var y: float = 0.0
	var z: float = 0.0
	var w: float = 0.0
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 1 and wt == OmniBufWire.WIRE_FLOAT32:
			x = dec.read_float32()
		elif fnum == 2 and wt == OmniBufWire.WIRE_FLOAT32:
			y = dec.read_float32()
		elif fnum == 3 and wt == OmniBufWire.WIRE_FLOAT32:
			z = dec.read_float32()
		elif fnum == 4 and wt == OmniBufWire.WIRE_FLOAT32:
			w = dec.read_float32()
		elif fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, active_budget)
		else:
			dec.skip_and_validate_value(
				wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, active_budget
			)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(Vector4(x, y, z, w))


## Encodes a Quaternion into an OmniBuf submessage (fields #1..#4 = x, y, z, w as float32).
static func encode_quaternion(q: Quaternion) -> PackedByteArray:
	var enc := OmniBufEncoder.new(32)
	enc.write_float32_field(1, q.x)
	enc.write_float32_field(2, q.y)
	enc.write_float32_field(3, q.z)
	enc.write_float32_field(4, q.w)
	return enc.to_bytes()


## Decodes a Quaternion from an OmniBuf submessage.
static func decode_quaternion(
	data: PackedByteArray, depth: int = 0, budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.Result:
	var res: OmniBufWire.Result = decode_vector4(data, depth, budget)
	if not res.ok:
		return res
	var v: Vector4 = res.value as Vector4
	return OmniBufWire.Result.success(Quaternion(v.x, v.y, v.z, v.w))


## Encodes a Color into an OmniBuf submessage (fields #1..#4 = r, g, b, a as float32).
static func encode_color(c: Color) -> PackedByteArray:
	var enc := OmniBufEncoder.new(32)
	enc.write_float32_field(1, c.r)
	enc.write_float32_field(2, c.g)
	enc.write_float32_field(3, c.b)
	enc.write_float32_field(4, c.a)
	return enc.to_bytes()


## Decodes a Color from an OmniBuf submessage.
static func decode_color(
	data: PackedByteArray, depth: int = 0, budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.Result:
	var res: OmniBufWire.Result = decode_vector4(data, depth, budget)
	if not res.ok:
		return res
	var v: Vector4 = res.value as Vector4
	return OmniBufWire.Result.success(Color(v.x, v.y, v.z, v.w))


## Encodes a Transform3D into an OmniBuf submessage (basis x/y/z + origin as fields #1..#4).
static func encode_transform3d(t: Transform3D) -> PackedByteArray:
	var enc := OmniBufEncoder.new(96)
	enc.write_submsg_bytes_field(1, encode_vector3(t.basis.x))
	enc.write_submsg_bytes_field(2, encode_vector3(t.basis.y))
	enc.write_submsg_bytes_field(3, encode_vector3(t.basis.z))
	enc.write_submsg_bytes_field(4, encode_vector3(t.origin))
	return enc.to_bytes()


## Decodes a Transform3D from an OmniBuf submessage.
static func decode_transform3d(
	data: PackedByteArray, depth: int = 0, budget: OmniBufWire.DecodeBudget = null
) -> OmniBufWire.Result:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		return OmniBufWire.Result.failure("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure("packet exceeds max message size", OmniBufWire.ERR_ALLOC)
	var active_budget: OmniBufWire.DecodeBudget = (
		budget if budget != null else OmniBufWire.DecodeBudget.new()
	)
	var dec := OmniBufDecoder.new(data)
	var bx := Vector3.RIGHT
	var by := Vector3.UP
	var bz := Vector3.BACK
	var origin := Vector3.ZERO
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if wt == OmniBufWire.WIRE_SUB_MSG and fnum >= 1 and fnum <= 4:
			var sub_bytes: PackedByteArray = dec.read_bytes()
			if dec.has_error():
				break
			var vr: OmniBufWire.Result = decode_vector3(sub_bytes, depth + 1, active_budget)
			if not vr.ok:
				return vr
			var vec: Vector3 = vr.value as Vector3
			match fnum:
				1:
					bx = vec
				2:
					by = vec
				3:
					bz = vec
				4:
					origin = vec
		elif fnum == 0:
			dec.validate_field0_submsg(depth, OmniBufWire.MAX_NESTING_DEPTH, true, active_budget)
		else:
			dec.skip_and_validate_value(
				wt, depth, OmniBufWire.MAX_NESTING_DEPTH, false, true, active_budget
			)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(Transform3D(Basis(bx, by, bz), origin))


## Encodes an arbitrary Godot Variant (including nested Dictionaries, Arrays, and math types)
## as a self-contained OmniBuf packet (wrapped in Field #1).
static func encode_variant(value: Variant) -> OmniBufWire.Result:
	var enc := OmniBufEncoder.new(128)
	var visiting: Array = []
	var ok: bool = _encode_variant_field(enc, 1, value, 0, visiting)
	if not ok:
		return OmniBufWire.Result.failure(enc.error, OmniBufWire.ERR_SERIALIZE)
	return OmniBufWire.Result.success(enc.to_bytes())


## Decodes a Godot Variant previously encoded with encode_variant.
static func decode_variant(data: PackedByteArray) -> OmniBufWire.Result:
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure(
			"packet exceeds max message size %d" % OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES,
			OmniBufWire.ERR_ALLOC
		)
	var budget := OmniBufWire.DecodeBudget.new()
	var dec := OmniBufDecoder.new(data)
	var result: Variant = null
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 1:
			result = _decode_variant_value(dec, wt, 0, budget)
		elif fnum == 0:
			dec.validate_field0_submsg(0, OmniBufWire.MAX_NESTING_DEPTH, true, budget)
		else:
			dec.skip_and_validate_value(wt, 0, OmniBufWire.MAX_NESTING_DEPTH, false, true, budget)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(result)


## Encodes a string-keyed Godot Dictionary as a self-describing OmniBuf packet.
static func encode_dictionary(dict: Dictionary) -> OmniBufWire.Result:
	var enc := OmniBufEncoder.new(128)
	var visiting: Array = []
	var ok: bool = _encode_dict_body(enc, dict, 0, visiting)
	if not ok:
		return OmniBufWire.Result.failure(enc.error, OmniBufWire.ERR_SERIALIZE)
	return OmniBufWire.Result.success(enc.to_bytes())


## Decodes a self-describing OmniBuf packet into a Godot Dictionary.
static func decode_dictionary(data: PackedByteArray) -> OmniBufWire.Result:
	if data.size() > OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES:
		return OmniBufWire.Result.failure(
			"packet exceeds max message size %d" % OmniBufWire.DEFAULT_MAX_MESSAGE_BYTES,
			OmniBufWire.ERR_ALLOC
		)
	var budget := OmniBufWire.DecodeBudget.new()
	var dec := OmniBufDecoder.new(data)
	var out: Dictionary = _decode_dict_body(dec, 0, budget)
	if dec.has_error():
		return OmniBufWire.Result.failure(dec.error, dec.error_kind)
	return OmniBufWire.Result.success(out)


static func _is_visiting(visiting: Array, container: Variant) -> bool:
	for active in visiting:
		if is_same(active, container):
			return true
	return false


static func _encode_variant_field(
	enc: OmniBufEncoder, field_number: int, value: Variant, depth: int, visiting: Array
) -> bool:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		enc.error = "max nesting depth exceeded encoding Variant"
		return false
	match typeof(value):
		TYPE_NIL:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_NULL, PackedByteArray())
		TYPE_BOOL:
			enc.write_bool_field(field_number, value as bool)
		TYPE_INT:
			enc.write_sint_field(field_number, value as int)
		TYPE_FLOAT:
			enc.write_float64_field(field_number, value as float)
		TYPE_STRING, TYPE_STRING_NAME:
			enc.write_string_field(field_number, str(value))
		TYPE_PACKED_BYTE_ARRAY:
			enc.write_bytes_field(field_number, value as PackedByteArray)
		TYPE_VECTOR2:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_VECTOR2, encode_vector2(value as Vector2))
		TYPE_VECTOR3:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_VECTOR3, encode_vector3(value as Vector3))
		TYPE_VECTOR4:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_VECTOR4, encode_vector4(value as Vector4))
		TYPE_QUATERNION:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_QUATERNION, encode_quaternion(value as Quaternion))
		TYPE_COLOR:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_COLOR, encode_color(value as Color))
		TYPE_TRANSFORM3D:
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_TRANSFORM3D, encode_transform3d(value as Transform3D))
		TYPE_ARRAY:
			var arr: Array = value as Array
			if _is_visiting(visiting, arr):
				enc.error = "cyclic Array detected encoding Variant"
				return false
			visiting.append(arr)
			var sub_enc := OmniBufEncoder.new(64)
			for i in range(arr.size()):
				if not _encode_variant_field(sub_enc, i + 1, arr[i], depth + 1, visiting):
					visiting.pop_back()
					enc.error = sub_enc.error
					return false
			visiting.pop_back()
			enc.write_tag(field_number, OmniBufWire.WIRE_EXTENDED)
			enc.write_extended(EXT_TYPED_ARRAY, sub_enc.to_bytes())
		TYPE_DICTIONARY:
			enc.write_tag(field_number, OmniBufWire.WIRE_SUB_MSG)
			var slot: int = enc.reserve_len2()
			if not _encode_dict_body(enc, value as Dictionary, depth + 1, visiting):
				return false
			enc.patch_len2(slot)
		_:
			enc.error = "unsupported Variant type %d" % typeof(value)
			return false
	return true


static func _encode_dict_body(
	enc: OmniBufEncoder, dict: Dictionary, depth: int, visiting: Array
) -> bool:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		enc.error = "max nesting depth exceeded encoding Dictionary"
		return false
	if _is_visiting(visiting, dict):
		enc.error = "cyclic Dictionary detected encoding Dictionary"
		return false
	visiting.append(dict)
	var keys: Array = dict.keys()
	keys.sort_custom(
		func(a: Variant, b: Variant) -> bool: return OmniBufWire.compare_utf8(str(a), str(b)) < 0
	)
	var meta := OmniBufWire.SchemaMeta.new("godot.Dictionary")
	for i in range(keys.size()):
		meta.fields[i + 1] = str(keys[i])
	if not meta.fields.is_empty():
		if not enc.write_field0(meta):
			visiting.pop_back()
			return false
	for i in range(keys.size()):
		if not _encode_variant_field(enc, i + 1, dict[keys[i]], depth, visiting):
			visiting.pop_back()
			return false
	visiting.pop_back()
	return true


static func _decode_dict_body(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Dictionary:
	if depth > OmniBufWire.MAX_NESTING_DEPTH:
		dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
		return {}
	var meta: OmniBufWire.SchemaMeta = null
	var raw_fields: Dictionary = {}
	while dec.has_more():
		var tag: int = dec.read_tag()
		if dec.has_error():
			break
		var fnum: int = tag >> 4
		var wt: int = tag & 0x0F
		if fnum == 0:
			var block: OmniBufWire.SchemaMeta = dec.decode_field0_submsg(
				depth, OmniBufWire.MAX_NESTING_DEPTH, budget
			)
			if dec.has_error():
				break
			if meta == null:
				meta = block
			elif not meta.merge_from(block, false):
				dec.fail("SchemaMeta merge depth limit exceeded", OmniBufWire.ERR_DEPTH)
				break
		else:
			if not budget.consume(1):
				dec.fail(budget.error, budget.error_kind)
				break
			raw_fields[fnum] = _decode_variant_value(dec, wt, depth, budget)
			if dec.has_error():
				break
	var out: Dictionary = {}
	var sorted_nums: Array = raw_fields.keys()
	sorted_nums.sort()
	for fnum in sorted_nums:
		var key: String = "field_%d" % fnum
		if meta != null and meta.fields.has(fnum):
			var declared: String = str(meta.fields[fnum])
			if not declared.is_empty():
				key = declared
		out[key] = raw_fields[fnum]
	return out


static func _decode_variant_value(
	dec: OmniBufDecoder, wt: int, depth: int, budget: OmniBufWire.DecodeBudget
) -> Variant:
	match wt:
		OmniBufWire.WIRE_UINT:
			return dec.read_varint()
		OmniBufWire.WIRE_SINT:
			return dec.read_sint()
		OmniBufWire.WIRE_BOOL_FALSE:
			return false
		OmniBufWire.WIRE_BOOL_TRUE:
			return true
		OmniBufWire.WIRE_FIXED32:
			return dec.read_fixed32()
		OmniBufWire.WIRE_FIXED64:
			return dec.read_fixed64()
		OmniBufWire.WIRE_SFIXED32:
			return dec.read_sfixed32()
		OmniBufWire.WIRE_SFIXED64:
			return dec.read_sfixed64()
		OmniBufWire.WIRE_FLOAT32:
			return dec.read_float32()
		OmniBufWire.WIRE_FLOAT64:
			return dec.read_float64()
		OmniBufWire.WIRE_STRING:
			return dec.read_string_value()
		OmniBufWire.WIRE_BYTES:
			return dec.read_bytes()
		OmniBufWire.WIRE_SUB_MSG:
			if depth + 1 > OmniBufWire.MAX_NESTING_DEPTH:
				dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
				return null
			var length: int = dec.read_checked_length()
			if dec.has_error():
				return null
			var sub_end: int = dec.pos + length
			var sub: OmniBufDecoder = dec.sub_decoder(dec.pos, sub_end)
			var dict: Dictionary = _decode_dict_body(sub, depth + 1, budget)
			dec.propagate_from(sub)
			dec.pos = sub_end
			return dict
		OmniBufWire.WIRE_EXTENDED:
			return _decode_variant_extended(dec, depth, budget)
		_:
			dec.fail("unsupported wire type %d for Variant" % wt, OmniBufWire.ERR_PARSE)
			return null


static func _decode_variant_extended(
	dec: OmniBufDecoder, depth: int, budget: OmniBufWire.DecodeBudget
) -> Variant:
	var length: int = dec.read_checked_length()
	if dec.has_error():
		return null
	if length < 1:
		dec.fail("WireExtended requires ByteLen >= 1", OmniBufWire.ERR_PARSE)
		return null
	var ext_type: int = dec.read_byte()
	var payload_len: int = length - 1
	var payload: PackedByteArray = (
		dec.buf.slice(dec.pos, dec.pos + payload_len) if payload_len > 0 else PackedByteArray()
	)
	dec.pos += payload_len
	match ext_type:
		EXT_NULL:
			return null
		EXT_VECTOR2:
			return _unwrap_or_fail(dec, decode_vector2(payload, depth + 1, budget))
		EXT_VECTOR3:
			return _unwrap_or_fail(dec, decode_vector3(payload, depth + 1, budget))
		EXT_VECTOR4:
			return _unwrap_or_fail(dec, decode_vector4(payload, depth + 1, budget))
		EXT_QUATERNION:
			return _unwrap_or_fail(dec, decode_quaternion(payload, depth + 1, budget))
		EXT_COLOR:
			return _unwrap_or_fail(dec, decode_color(payload, depth + 1, budget))
		EXT_TRANSFORM3D:
			return _unwrap_or_fail(dec, decode_transform3d(payload, depth + 1, budget))
		EXT_TYPED_ARRAY:
			if depth + 1 > OmniBufWire.MAX_NESTING_DEPTH:
				dec.fail("max nesting depth exceeded", OmniBufWire.ERR_DEPTH)
				return null
			var arr_dec := OmniBufDecoder.new(payload)
			var arr: Array = []
			while arr_dec.has_more():
				var tag: int = arr_dec.read_tag()
				if arr_dec.has_error():
					break
				var fnum: int = tag >> 4
				var wt: int = tag & 0x0F
				if fnum == 0:
					arr_dec.validate_field0_submsg(
						depth + 1, OmniBufWire.MAX_NESTING_DEPTH, true, budget
					)
					continue
				if not budget.consume(1):
					arr_dec.fail(budget.error, budget.error_kind)
					break
				arr.append(_decode_variant_value(arr_dec, wt, depth + 1, budget))
				if arr_dec.has_error():
					break
			dec.propagate_from(arr_dec)
			return arr
		_:
			dec.fail(
				"unknown Godot Variant WireExtended subtype 0x%02x" % ext_type,
				OmniBufWire.ERR_PARSE
			)
			return null


static func _unwrap_or_fail(dec: OmniBufDecoder, res: OmniBufWire.Result) -> Variant:
	if not res.ok:
		dec.fail(res.error, res.error_kind)
		return null
	return res.value
