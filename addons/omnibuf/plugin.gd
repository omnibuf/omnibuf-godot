@tool
extends EditorPlugin

const ObufResourceLoaderScript := preload("res://addons/omnibuf/obuf_resource_loader.gd")
const ObufResourceSaverScript := preload("res://addons/omnibuf/obuf_resource_saver.gd")
const ObufInspectorPluginScript := preload("res://addons/omnibuf/obuf_inspector_plugin.gd")

var _loader: ResourceFormatLoader
var _saver: ResourceFormatSaver
var _inspector_plugin: EditorInspectorPlugin


func _enter_tree() -> void:
	_loader = ObufResourceLoaderScript.new()
	_saver = ObufResourceSaverScript.new()
	_inspector_plugin = ObufInspectorPluginScript.new()
	ResourceLoader.add_resource_format_loader(_loader)
	ResourceSaver.add_resource_format_saver(_saver)
	add_inspector_plugin(_inspector_plugin)


func _exit_tree() -> void:
	if _inspector_plugin != null:
		remove_inspector_plugin(_inspector_plugin)
		_inspector_plugin = null
	if _saver != null:
		ResourceSaver.remove_resource_format_saver(_saver)
		_saver = null
	if _loader != null:
		ResourceLoader.remove_resource_format_loader(_loader)
		_loader = null
