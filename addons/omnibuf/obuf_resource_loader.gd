@tool
class_name ObufResourceLoader
extends ResourceFormatLoader

## Loads binary .obuf wire packets as OmniBufPacket resources.


func _get_recognized_extensions() -> PackedStringArray:
	return PackedStringArray(["obuf"])


func _handles_type(type: StringName) -> bool:
	return type == &"Resource" or type == &"OmniBufPacket"


func _get_resource_type(path: String) -> String:
	if path.get_extension().to_lower() == "obuf":
		return "OmniBufPacket"
	return ""


func _load(
	path: String, _original_path: String, _use_sub_threads: bool, _cache_mode: int
) -> Variant:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return FileAccess.get_open_error()
	var bytes: PackedByteArray = file.get_buffer(file.get_length())
	file.close()
	var val_res: OmniBufWire.Result = OmniBufDecoder.validate_packet(bytes)
	if not val_res.ok:
		push_error("ObufResourceLoader: corrupt .obuf file %s: %s" % [path, val_res.error])
		return ERR_FILE_CORRUPT
	return OmniBufPacket.from_bytes(bytes)
