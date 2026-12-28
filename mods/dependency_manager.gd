extends RefCounted
## Resolve transitively on every selection, import or change of enabled state.
func check(id:String, catalog:Dictionary, disabled:Array, stack:=[]) -> String:
	if id in stack: return "Цикл зависимостей · "+id
	if not catalog.has(id): return "Не установлен · "+id
	if id in disabled: return "Отключён · "+id
	if stack.size()>=24: return "Слишком длинная цепочка зависимостей"
	for dep in catalog[id].get("dependencies",[]):
		var reason := check(dep,catalog,disabled,stack+[id])
		if reason: return reason
	return ""
