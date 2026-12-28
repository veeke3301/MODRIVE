extends RefCounted
var error := ""
var notes: Array[String] = []

func fail(message: String) -> bool:
	if error.is_empty(): error = message
	return false

func warn(message: String) -> void:
	if message not in notes and notes.size() < 12:
		notes.append(message)

func describe() -> String:
	return "\n".join(([error] if error else []) + notes)

func foreign(files) -> bool:
	var found := {}
	for file in files:
		match file.get_extension().to_lower():
			"jbeam": found["BeamNG.drive · JBeam"] = true
			"dae": found["COLLADA · DAE"] = true
			"kn5", "acd": found["Assetto Corsa · KN5/ACD"] = true
			"dds": found["DDS"] = true
	if not found.is_empty():
		return fail("Нужна конвертация (%s). Импортируйте статическую модель GLB со встроенными PNG/JPEG." % ", ".join(found.keys()))
	return fail("Нужен GLB или ZIP с mod.json в корне.")
