class_name Settings
## Small persistent key/value store (user://settings.cfg). Static: no node needed.

static var path := "user://settings.cfg"
static var _cfg: ConfigFile


static func read(key: String, default: Variant) -> Variant:
	return _load().get_value("settings", key, default)


static func write(key: String, value: Variant) -> void:
	_load().set_value("settings", key, value)
	var err := _cfg.save(path)
	if err != OK:
		push_warning("Couldn't save settings: %s" % error_string(err))


static func _load() -> ConfigFile:
	if _cfg == null:
		_cfg = ConfigFile.new()
		_cfg.load(path)                 # missing file = defaults
	return _cfg
