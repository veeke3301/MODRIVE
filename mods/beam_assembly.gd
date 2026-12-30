extends RefCounted
## A part can be installed in more than one slot. Keep placement and numeric
## variables on each path, never on the shared part definition.
const Numbers=preload("res://mods/beam_numbers.gd")
const Fields=preload("res://mods/material_converter.gd")
const COMMANDS:=["nodeRotate","nodeOffset","nodeMove"]
var numbers:Numbers
var unresolved:=0

func _init(defaults:Dictionary) -> void:
	numbers=Numbers.new(defaults)

static func modifiers(dest:Dictionary,source:Dictionary) -> void:
	for name in source:
		if name=="disable" or name=="ignoreNodeOffset":
			dest[name]=source[name]
			continue
		if not name is String or not name.begins_with("node"): continue
		var field:String=name
		if field.right(1).is_valid_int(): field=field.left(-1)
		if field in COMMANDS:
			# A more specific slot replaces the whole command, not one axis.
			dest[field if name.ends_with("0") else name]=source[name]

func vector(raw,local:Dictionary,base:=Vector3.ZERO,prefix:="") -> Vector3:
	var result:=base
	if not raw is Dictionary and not (raw is Array and raw.size()==3): return result
	for i in 3:
		var value=raw.get(prefix+"xyz"[i]) if raw is Dictionary else raw[i]
		if value==null: continue
		var v:=numbers.number(value,local)
		if is_finite(v): result[i]=v
		else: unresolved+=1
	return result

static func rotation(degrees:Vector3) -> Basis:
	# https://documentation.beamng.com/modding/vehicle/sections/flexbodies/
	return Basis.from_euler(degrees*(PI/180.0),EULER_ORDER_ZXY)

func frame(point:Vector3,options:Dictionary,local:Dictionary) -> Transform3D:
	# https://documentation.beamng.com/modding/vehicle/sections/slots/
	# Intrinsic transforms in numeric order, around authored pivot points.
	var result:=Transform3D.IDENTITY
	if not options: return result
	for i in 10:
		var suffix:=str(i) if i else ""
		var rot=options.get("nodeRotate"+suffix)
		if rot is Dictionary or rot is Array:
			var pivot:=vector(rot,local,Vector3.ZERO,"p") if rot is Dictionary else Vector3.ZERO
			var basis:=rotation(vector(rot,local))
			result*=Transform3D(basis,pivot-basis*pivot)
		if options.has("nodeOffset"+suffix) and not Fields.flag(options.get("ignoreNodeOffset")):
			var delta:=vector(options["nodeOffset"+suffix],local)
			delta.x*=signf(point.x)
			result=result.translated_local(delta)
		if options.has("nodeMove"+suffix):
			result=result.translated_local(vector(options["nodeMove"+suffix],local))
	return result
