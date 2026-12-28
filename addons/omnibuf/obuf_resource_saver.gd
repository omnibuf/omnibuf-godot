@tool
class_name ObufResourceSaver
extends ResourceFormatSaver

## Saves OmniBufPacket resources directly as binary .obuf wire packets.


func _get_recognized_extensions(resource: Resource) -> PackedStringArray:
	if resource is OmniBufPacket:
		return PackedStringArray(["obuf"])
	return PackedStringArray()


func _recognize(resource: Resource) -> bool:
	return resource is OmniBufPacket


func _save(resource: Resource, path: String, _flags: int) -> Error:
	if not (resource is OmniBufPacket):
		return ERR_INVALID_PARAMETER
	var pkt: OmniBufPacket = resource as OmniBufPacket
	var val_res: OmniBufWire.Result = pkt.validate()
	if not val_res.ok:
		push_error("ObufResourceSaver: invalid OmniBuf packet: %s" % val_res.error)
		return ERR_FILE_CORRUPT
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(pkt.raw_bytes)
	file.close()
	return OK
