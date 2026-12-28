class_name OmniBufWire
extends RefCounted

## OmniBuf v1 DRAFT-1 wire format constants, varint/UTF-8 helpers, and shared types.

const WIRE_UINT: int = 0
const WIRE_SINT: int = 1
const WIRE_BOOL_FALSE: int = 2
const WIRE_BOOL_TRUE: int = 3
const WIRE_FIXED32: int = 4
const WIRE_FIXED64: int = 5
const WIRE_SFIXED32: int = 6
const WIRE_SFIXED64: int = 7
const WIRE_FLOAT32: int = 8
const WIRE_FLOAT64: int = 9
const WIRE_STRING: int = 10
const WIRE_BYTES: int = 11
const WIRE_SUB_MSG: int = 12
const WIRE_ARRAY: int = 13
const WIRE_MAP: int = 14
const WIRE_EXTENDED: int = 15

const WIRE_COLLECTION_BOOL: int = WIRE_BOOL_FALSE

const MAX_FIELD_NUMBER: int = 536870911
const MAX_TAG: int = (MAX_FIELD_NUMBER << 4) | 0x0F
const FIELD0_ENCODED_TAG: int = 0x19

const MAX_NESTING_DEPTH: int = 32
const DEFAULT_MAX_COLLECTION_ELEMENTS: int = 16777216
const DEFAULT_MAX_MESSAGE_BYTES: int = 67108864
const DEFAULT_MAX_ALLOC_BYTES: int = 67108864

const INT64_MIN: int = -9223372036854775807 - 1
const INT64_MAX: int = 9223372036854775807
const U64_SIGN_MASK: int = 0x7FFFFFFFFFFFFFFF
const SWAR_HIGH_BITS: int = -9187201950435737472
const SWAR_LO_ONES: int = 0x0101010101010101

const ERR_NONE: int = 0
const ERR_PARSE: int = 1
const ERR_SERIALIZE: int = 2
const ERR_DEPTH: int = 3
const ERR_UTF8: int = 4
const ERR_ALLOC: int = 5
const ERR_TYPE_MISMATCH: int = 6

const UTF8_INVALID: int = -1
const UTF8_VALID_CLEAN: int = 0
const UTF8_VALID_WITH_NUL: int = 1


static func is_valid_collection_type(wt: int) -> bool:
	return wt >= 0 and wt <= 15 and wt != WIRE_BOOL_TRUE


static func is_valid_map_key_type(wt: int) -> bool:
	return (
		wt == WIRE_UINT
		or wt == WIRE_SINT
		or wt == WIRE_BOOL_FALSE
		or wt == WIRE_FIXED32
		or wt == WIRE_FIXED64
		or wt == WIRE_SFIXED32
		or wt == WIRE_SFIXED64
		or wt == WIRE_STRING
	)


static func fixed_collection_width(wt: int) -> int:
	match wt:
		WIRE_BOOL_FALSE:
			return 1
		WIRE_FIXED32, WIRE_SFIXED32, WIRE_FLOAT32:
			return 4
		WIRE_FIXED64, WIRE_SFIXED64, WIRE_FLOAT64:
			return 8
		_:
			return 0


static func make_tag(field_number: int, wire_type: int) -> int:
	return (field_number << 4) | (wire_type & 0x0F)


static func varint_width(v: int) -> int:
	if v >= 0:
		if v < 128:
			return 1
		if v < 16384:
			return 2
		if v < 536870912:
			return 4
	return 9


static func zigzag_encode(n: int) -> int:
	return (n << 1) ^ (n >> 63)


static func zigzag_decode(u: int) -> int:
	return ((u >> 1) & U64_SIGN_MASK) ^ -(u & 1)


static func sign_extend_32(v: int) -> int:
	var low: int = v & 0xFFFFFFFF
	if (low & 0x80000000) != 0:
		return low - 0x100000000
	return low


static func uint64_to_decimal(bits: int) -> String:
	if bits >= 0:
		return str(bits)
	var high: int = (bits >> 1) & U64_SIGN_MASK
	@warning_ignore("integer_division")
	var q: int = high / 5
	var rem: int = (high % 5) * 2 + (bits & 1)
	return str(q) + str(rem)


static func compare_uint64(a: int, b: int) -> int:
	var ua: int = a ^ INT64_MIN
	var ub: int = b ^ INT64_MIN
	if ua < ub:
		return -1
	if ua > ub:
		return 1
	return 0


static func utf8_bytes_of(val: Variant) -> PackedByteArray:
	if val is RawUtf8:
		return (val as RawUtf8).bytes
	if val is PackedByteArray:
		return val as PackedByteArray
	return str(val).to_utf8_buffer()


static func compare_utf8_bytes(a: PackedByteArray, b: PackedByteArray) -> int:
	var len_a: int = a.size()
	var len_b: int = b.size()
	var min_len: int = mini(len_a, len_b)
	for i in range(min_len):
		var ba: int = a[i]
		var bb: int = b[i]
		if ba != bb:
			return -1 if ba < bb else 1
	if len_a < len_b:
		return -1
	if len_a > len_b:
		return 1
	return 0


static func compare_utf8(a: Variant, b: Variant) -> int:
	return compare_utf8_bytes(utf8_bytes_of(a), utf8_bytes_of(b))


## Fast 64-bit SWAR check verifying buf[start:end] is pure non-NUL 7-bit ASCII (0x01..0x7F).
static func is_clean_ascii_swar(buf: PackedByteArray, start: int, end: int) -> bool:
	var i: int = start
	while i + 8 <= end:
		var w: int = buf.decode_u64(i)
		if (w & SWAR_HIGH_BITS) != 0 or (((w - SWAR_LO_ONES) & ~w) & SWAR_HIGH_BITS) != 0:
			return false
		i += 8
	while i < end:
		var b: int = buf[i]
		if b == 0 or b >= 0x80:
			return false
		i += 1
	return true


## Validates strict UTF-8 over buf[start:end] with a 64-bit SWAR ASCII fast path.
## Returns UTF8_VALID_CLEAN (0), UTF8_VALID_WITH_NUL (1), or UTF8_INVALID (-1).
static func validate_utf8(buf: PackedByteArray, start: int, end: int) -> int:
	var has_nul: bool = false
	var i: int = start
	while i + 8 <= end:
		var w: int = buf.decode_u64(i)
		if (w & SWAR_HIGH_BITS) == 0:
			if (((w - SWAR_LO_ONES) & ~w) & SWAR_HIGH_BITS) != 0:
				has_nul = true
			i += 8
			continue
		break
	while i < end:
		var b0: int = buf[i]
		if b0 < 0x80:
			if b0 == 0:
				has_nul = true
			i += 1
			continue
		if b0 >= 0xC2 and b0 <= 0xDF:
			if i + 2 > end:
				return UTF8_INVALID
			var b1: int = buf[i + 1]
			if (b1 & 0xC0) != 0x80:
				return UTF8_INVALID
			i += 2
			continue
		if b0 >= 0xE0 and b0 <= 0xEF:
			if i + 3 > end:
				return UTF8_INVALID
			var b1: int = buf[i + 1]
			var b2: int = buf[i + 2]
			if (b2 & 0xC0) != 0x80:
				return UTF8_INVALID
			if b0 == 0xE0:
				if b1 < 0xA0 or b1 > 0xBF:
					return UTF8_INVALID
			elif b0 == 0xED:
				if b1 < 0x80 or b1 > 0x9F:
					return UTF8_INVALID
			elif (b1 & 0xC0) != 0x80:
				return UTF8_INVALID
			i += 3
			continue
		if b0 >= 0xF0 and b0 <= 0xF4:
			if i + 4 > end:
				return UTF8_INVALID
			var b1: int = buf[i + 1]
			var b2: int = buf[i + 2]
			var b3: int = buf[i + 3]
			if (b2 & 0xC0) != 0x80 or (b3 & 0xC0) != 0x80:
				return UTF8_INVALID
			if b0 == 0xF0:
				if b1 < 0x90 or b1 > 0xBF:
					return UTF8_INVALID
			elif b0 == 0xF4:
				if b1 < 0x80 or b1 > 0x8F:
					return UTF8_INVALID
			elif (b1 & 0xC0) != 0x80:
				return UTF8_INVALID
			i += 4
			continue
		return UTF8_INVALID
	return UTF8_VALID_WITH_NUL if has_nul else UTF8_VALID_CLEAN


static func decode_utf8_slice(buf: PackedByteArray, start: int, end: int) -> Result:
	if start == end:
		return Result.success("")
	var status: int = validate_utf8(buf, start, end)
	if status == UTF8_INVALID:
		return Result.failure("invalid UTF-8 byte sequence", ERR_UTF8)
	var slice: PackedByteArray = buf.slice(start, end)
	if status == UTF8_VALID_WITH_NUL:
		return Result.success(RawUtf8.new(slice))
	return Result.success(slice.get_string_from_utf8())


static func float64_bits(v: float) -> int:
	var scratch := PackedByteArray()
	scratch.resize(8)
	scratch.encode_double(0, v)
	return scratch.decode_u64(0)


static func float32_bits(v: float) -> int:
	var scratch := PackedByteArray()
	scratch.resize(4)
	scratch.encode_float(0, v)
	return scratch.decode_u32(0)


static func is_neg_zero(v: float) -> bool:
	if v != 0.0:
		return false
	return float64_bits(v) == INT64_MIN


static func is_neg_zero_f32(bits: int) -> bool:
	return (bits & 0xFFFFFFFF) == 0x80000000


class Result:
	extends RefCounted
	var ok: bool = true
	var value: Variant = null
	var error: String = ""
	var error_kind: int = ERR_NONE

	static func success(val: Variant) -> Result:
		var r := Result.new()
		r.ok = true
		r.value = val
		return r

	static func failure(msg: String, kind: int = ERR_PARSE) -> Result:
		var r := Result.new()
		r.ok = false
		r.error = msg
		r.error_kind = kind
		return r


class RawUtf8:
	extends RefCounted
	var bytes: PackedByteArray

	func _init(raw: PackedByteArray = PackedByteArray()) -> void:
		bytes = raw

	func is_empty() -> bool:
		return bytes.is_empty()

	func equals(other: Variant) -> bool:
		if other is RawUtf8:
			return bytes == (other as RawUtf8).bytes
		if other is String:
			return bytes == (other as String).to_utf8_buffer()
		return false


class Uint64:
	extends RefCounted
	var bits: int = 0

	func _init(raw_bits: int = 0) -> void:
		bits = raw_bits

	func to_decimal() -> String:
		return OmniBufWire.uint64_to_decimal(bits)


class Float32:
	extends RefCounted
	var value: float = 0.0
	var bits: int = 0

	func _init(v: float = 0.0, raw_bits: int = 0) -> void:
		value = v
		bits = raw_bits


class DecodeBudget:
	extends RefCounted
	var max_elements: int = DEFAULT_MAX_COLLECTION_ELEMENTS
	var max_alloc_bytes: int = DEFAULT_MAX_ALLOC_BYTES
	var elements: int = 0
	var alloc_bytes: int = 0
	var error: String = ""
	var error_kind: int = ERR_NONE

	func _init(
		p_max_elements: int = DEFAULT_MAX_COLLECTION_ELEMENTS,
		p_max_alloc_bytes: int = DEFAULT_MAX_ALLOC_BYTES
	) -> void:
		max_elements = p_max_elements
		max_alloc_bytes = p_max_alloc_bytes

	func has_error() -> bool:
		return not error.is_empty()

	func consume(count: int) -> bool:
		if has_error():
			return false
		if count < 0 or count > max_elements - elements:
			error = "cumulative element count exceeds limit %d" % max_elements
			error_kind = ERR_ALLOC
			return false
		elements += count
		return true

	func consume_bytes(n: int) -> bool:
		if has_error():
			return false
		if n < 0 or n > max_alloc_bytes - alloc_bytes:
			error = "cumulative allocated bytes exceeds limit %d" % max_alloc_bytes
			error_kind = ERR_ALLOC
			return false
		alloc_bytes += n
		return true


class SchemaMeta:
	extends RefCounted
	var type_name: Variant = ""
	var fields: Dictionary = {}
	var children: Dictionary = {}

	func _init(
		p_type_name: Variant = "", p_fields: Dictionary = {}, p_children: Dictionary = {}
	) -> void:
		type_name = p_type_name
		fields = p_fields.duplicate()
		children = p_children.duplicate()

	func clone_meta() -> SchemaMeta:
		return _clone_depth(0, {})

	func _clone_depth(depth: int, visiting: Dictionary) -> SchemaMeta:
		var oid: int = get_instance_id()
		if depth > MAX_NESTING_DEPTH or visiting.has(oid):
			return null
		visiting[oid] = true
		var cloned_children: Dictionary = {}
		for k in children:
			var child: SchemaMeta = children[k]
			var c_copy: SchemaMeta = child._clone_depth(depth + 1, visiting)
			if c_copy == null:
				visiting.erase(oid)
				return null
			cloned_children[k] = c_copy
		visiting.erase(oid)
		return SchemaMeta.new(type_name, fields, cloned_children)

	func merge_from(other: SchemaMeta, preserve_empty: bool = false) -> bool:
		return _merge_depth(other, preserve_empty, 0, {}, {})

	func _merge_depth(
		other: SchemaMeta,
		preserve_empty: bool,
		depth: int,
		visiting_dst: Dictionary,
		visiting_src: Dictionary
	) -> bool:
		var dst_id: int = get_instance_id()
		var src_id: int = other.get_instance_id()
		if depth > MAX_NESTING_DEPTH or visiting_dst.has(dst_id) or visiting_src.has(src_id):
			return false
		visiting_dst[dst_id] = true
		visiting_src[src_id] = true
		if not OmniBufWire.utf8_bytes_of(other.type_name).is_empty():
			type_name = other.type_name
		for k in other.fields:
			var v: Variant = other.fields[k]
			if OmniBufWire.utf8_bytes_of(v).is_empty() and not preserve_empty:
				fields.erase(k)
			else:
				fields[k] = v
		for k in other.children:
			var src_child: SchemaMeta = other.children[k]
			if children.has(k):
				var existing: SchemaMeta = children[k]
				if not existing._merge_depth(
					src_child, preserve_empty, depth + 1, visiting_dst, visiting_src
				):
					visiting_dst.erase(dst_id)
					visiting_src.erase(src_id)
					return false
			else:
				var cloned: SchemaMeta = src_child._clone_depth(depth + 1, visiting_src)
				if cloned == null:
					visiting_dst.erase(dst_id)
					visiting_src.erase(src_id)
					return false
				children[k] = cloned
		visiting_dst.erase(dst_id)
		visiting_src.erase(src_id)
		return true
