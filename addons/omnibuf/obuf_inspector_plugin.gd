@tool
class_name ObufInspectorPlugin
extends EditorInspectorPlugin

## Editor inspector panel that previews OmniBufPacket wire size, Field #0 schema, and blind JSON.


func _can_handle(object: Object) -> bool:
	return object is OmniBufPacket


func _parse_begin(object: Object) -> void:
	var pkt: OmniBufPacket = object as OmniBufPacket
	if pkt == null:
		return
	var panel := VBoxContainer.new()
	panel.add_theme_constant_override("separation", 6)

	var header := Label.new()
	header.text = "OmniBuf Packet (%d bytes)" % pkt.raw_bytes.size()
	panel.add_child(header)

	var meta_res: OmniBufWire.Result = OmniBufDecoder.read_field0_schema_meta(pkt.raw_bytes)
	if meta_res.ok and meta_res.value != null:
		var meta: OmniBufWire.SchemaMeta = meta_res.value as OmniBufWire.SchemaMeta
		var meta_label := Label.new()
		var tname: String = str(meta.type_name) if meta.type_name is String else "(binary)"
		meta_label.text = ("Field #0 Schema: %s (%d named fields)" % [tname, meta.fields.size()])
		panel.add_child(meta_label)

	var preview := TextEdit.new()
	preview.editable = false
	preview.custom_minimum_size = Vector2(0, 160)
	preview.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	var json_res: OmniBufWire.Result = pkt.to_blind_json()
	if json_res.ok:
		var parsed: Variant = JSON.parse_string(json_res.value as String)
		if parsed != null:
			preview.text = JSON.stringify(parsed, "  ")
		else:
			preview.text = json_res.value as String
	else:
		preview.text = "Blind decode note: %s" % json_res.error
	panel.add_child(preview)
	add_custom_control(panel)
