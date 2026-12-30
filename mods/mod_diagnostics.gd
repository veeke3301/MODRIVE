extends RefCounted
var error := ""
var partial:=false
var memory:=""
var notes: Array[String] = []

func fail(message: String) -> bool:
	if error.is_empty(): error = message
	return false

func warn(message: String) -> void:
	if message not in notes and notes.size() < 12:
		notes.append(message)

# Preserve the first concrete omission even when the ordinary warning
# list has already filled up with optional material or script notices.
func omitted(message:String) -> void:
	if not partial:
		partial=true
		notes.erase(message)
		notes.push_front(message)
		if notes.size()>12: notes.pop_back()
	else: warn(message)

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
		return fail("Не найдена модель автомобиля (%s). Нужны DAE, открытый KN5 или GLB." % ", ".join(found.keys()))
	return fail("Выберите GLB, DAE, открытый KN5 или ZIP с моделью.")
