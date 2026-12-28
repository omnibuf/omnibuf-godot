@tool
class_name OmniBufPacket
extends Resource

## Resource container for raw OmniBuf v1 DRAFT-1 binary packets (.obuf save files).

@export var raw_bytes: PackedByteArray = PackedByteArray()


static func from_bytes(data: PackedByteArray) -> OmniBufPacket:
	var pkt := OmniBufPacket.new()
	pkt.raw_bytes = data
	return pkt


static func from_dictionary(dict: Dictionary) -> OmniBufWire.Result:
	var res: OmniBufWire.Result = OmniBufVariant.encode_dictionary(dict)
	if not res.ok:
		return res
	return OmniBufWire.Result.success(from_bytes(res.value as PackedByteArray))


func to_dictionary() -> OmniBufWire.Result:
	return OmniBufVariant.decode_dictionary(raw_bytes)


func to_blind_json() -> OmniBufWire.Result:
	return OmniBufBlind.decode_blind_json(raw_bytes)


func to_opaque() -> OmniBufOpaque:
	return OmniBufOpaque.new(raw_bytes)


func validate() -> OmniBufWire.Result:
	return OmniBufDecoder.validate_packet(raw_bytes)
