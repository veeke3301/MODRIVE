extends RefCounted
## Numeric JBeam coordinates only. No script runtime, function calls, member
## access, string interpolation, assignments or recursive variable expansion.
const MAX_VALUE:=10000.0
const MAX_LENGTH:=192
const MAX_TOKENS:=48
var values:Dictionary
var symbols:Dictionary
var scanner:=RegEx.new()
var missing_case:=RegEx.new()
var tokens:=PackedStringArray()
var cursor:=0
var remaining:=250000

func _init(defaults:Dictionary) -> void:
	values=defaults
	scanner.compile('\\$[a-zA-Z_][a-zA-Z_0-9.]*|(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?|[-+*/()]|or\\b')
	# Old track-width selectors use this exact missing-value idiom.
	missing_case.compile('^case\\(\\s*(\\$[a-zA-Z_][a-zA-Z_0-9]*)\\s*==\\s*nil\\s*,\\s*([^,]+),\\s*\\1\\s*\\)$')

static func literal(value) -> float:
	if value is int or value is float:
		if is_finite(value) and absf(value)<MAX_VALUE: return value
	return NAN

func number(raw,local:Dictionary={}) -> float:
	if not raw is String: return literal(raw)
	if raw.length()>MAX_LENGTH or remaining<=0: return NAN
	var text:String=raw.strip_edges()
	if text.is_valid_float(): return literal(text.to_float())
	if text.begins_with("$") and not text.begins_with("$="):
		return literal(local.get(text,values.get(text)))
	if not text.begins_with("$="): return NAN
	text=text.substr(2).strip_edges()
	if text.begins_with("case("):
		var match_case:=missing_case.search(text)
		if not match_case: return NAN
		var key:=match_case.get_string(1)
		if local.has(key) or values.has(key): return literal(local.get(key,values.get(key)))
		text=match_case.get_string(2)
	symbols=local
	tokens.clear()
	cursor=0
	var offset:=0
	while offset<text.length():
		if text.unicode_at(offset)<=32:
			offset+=1
			continue
		remaining-=1
		if remaining<0 or tokens.size()>=MAX_TOKENS: return NAN
		var hit:=scanner.search(text,offset)
		if not hit or hit.get_start()!=offset: return NAN
		tokens.append(hit.get_string())
		offset=hit.get_end()
	var value:=expression(0,0)
	return literal(value) if cursor==tokens.size() else NAN

func expression(priority:int,depth:int) -> float:
	if depth>12 or cursor>=tokens.size(): return NAN
	var first:=tokens[cursor]
	cursor+=1
	var value:=NAN
	if first=="(":
		value=expression(0,depth+1)
		if cursor>=tokens.size() or tokens[cursor]!=")": return NAN
		cursor+=1
	elif first in ["-","+"]:
		value=expression(3,depth+1)
		if first=="-": value=-value
	elif first.begins_with("$"):
		value=literal(symbols.get(first,values.get(first)))
		if cursor+1<tokens.size() and tokens[cursor]=="or" and tokens[cursor+1]=="0":
			cursor+=2
			if not symbols.has(first) and not values.has(first): value=0.0
	elif first.is_valid_float(): value=first.to_float()
	if not is_finite(value): return NAN
	while cursor<tokens.size():
		var op:=tokens[cursor]
		var rank:=2 if op in ["*","/"] else (1 if op in ["+","-"] else 0)
		if rank<=priority: break
		cursor+=1
		var rhs:=expression(rank,depth+1)
		if not is_finite(rhs): return NAN
		match op:
			"+": value+=rhs
			"-": value-=rhs
			"*": value*=rhs
			"/":
				if rhs==0: return NAN
				value/=rhs
		if not is_finite(value): return NAN
	return value
