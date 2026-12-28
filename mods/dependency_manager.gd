extends RefCounted
## Resolve transitively on every selection, import or change of enabled state.
func check(id:String, catalog:Dictionary, disabled:Array) -> String:
	return visit(id,catalog,disabled,[],{})

func visit(id:String, catalog:Dictionary, disabled:Array, stack:Array, resolved:Dictionary) -> String:
	if id in stack: return "Цикл зависимостей · "+id
	if not catalog.has(id): return "Не установлен · "+id
	if id in disabled: return "Отключён · "+id
	if stack.size()>=24: return "Слишком длинная цепочка зависимостей"
	if resolved.has(id): return ""
	for dep in catalog[id].get("dependencies",[]):
		var reason := visit(dep,catalog,disabled,stack+[id],resolved)
		if reason: return reason
	resolved[id]=true
	return ""
