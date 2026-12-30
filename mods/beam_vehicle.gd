extends RefCounted
## Pure vehicle data. Coordinates use the bounded numeric reader only.
var paint_slots:=[{}, {}, {}]
var variables:={}
var wheel_groups:={}
var masks:={}
var eye=null

func configure(info:Dictionary, spec:Dictionary, pc:Dictionary) -> void:
	var palette=info.get("paints",{})
	var overrides=pc.get("paints",[])
	if pc.get("vars") is Dictionary: variables=pc.vars.duplicate()
	for i in 3:
		if overrides is Array and i<overrides.size() and overrides[i] is Dictionary:
			paint_slots[i]=overrides[i]
			continue
		var colors=pc.get("colors",[])
		if colors is Array and colors.size()>i and colors[i] is Array and colors[i].size()>=3:
			paint_slots[i]={"baseColor":colors[i]}
			continue
		var field:="defaultPaintName"+str(i+1)
		var fallback=spec.get("defaultPaintName",info.get("defaultPaintName","")) if not i else ""
		var key=spec.get(field,info.get(field,fallback))
		if key is String and palette is Dictionary and palette.get(key) is Dictionary:
			paint_slots[i]=palette[key]
			continue
		if i==0:
			var table=info.get("colors",{})
			var label=spec.get("default_color",info.get("default_color",""))
			if label is String and table is Dictionary and table.get(label) is String:
				paint_slots[i]={"baseColor":preload("res://mods/legacy_materials.gd").color(table[label])}

# Accept only numeric defaults and exact variable names. Never evaluate
# expressions embedded in a table, even when some other cells are usable.
func defaults(rows) -> void:
	if not rows is Array: return
	var index:=-1
	for row in rows:
		if not row is Array or not row or not row[0] is String: continue
		if row[0]=="name":
			index=row.find("default")
			continue
		if index<0 or index>=row.size() or variables.has(row[0]): continue
		if row[0].begins_with("$") and (row[index] is int or row[index] is float):
			variables[row[0]]=row[index]

# Read just a literal coordinate or the exact exporter idiom
# "$=0.25 + ($dashCamX or 0)". No general-purpose expression parser.
func coordinate(value, index:int):
	if value is String:
		if value.length()>96: return null
		var name:="$dashCam"+"XYZ"[index]
		var text:String=value.strip_edges()
		var suffix:=" + ("+name+" or 0)"
		var offset=0
		if text.begins_with("$=") and text.ends_with(suffix):
			text=text.trim_prefix("$=").trim_suffix(suffix).strip_edges()
			offset=variables.get(name,0)
		if not text.is_valid_float() or not (offset is int or offset is float): return null
		value=text.to_float()+offset
	if (value is int or value is float) and is_finite(value) and absf(value)<=12: return value
	return null

func cameras(rows,assembly=null,options:={}) -> void:
	if eye!=null or not rows is Array: return
	for row in rows:
		if not row is Array or row.size()<4 or row[0] not in ["dash","driver"]: continue
		if assembly:
			var point:Vector3=assembly.vector([row[1],row[2],row[3]],options.get("variables",{}),Vector3.INF)
			if point.is_finite() and point.length()<20:
				point=assembly.frame(point,options,options.get("variables",{}))*point
				eye=[-point.x,point.z,point.y]
				return
		var x=coordinate(row[1],0)
		var y=coordinate(row[2],1)
		var z=coordinate(row[3],2)
		if x!=null and y!=null and z!=null:
			eye=[-x,z,y] # Beam vehicle space (left, back, up) to MODRIVE.
			return

static func wheel_side(raw:String) -> String:
	if raw.length()>32: return ""
	var token:=raw.to_lower()
	for prefix in ["wheel","rim","tire","tyre"]:
		if not token.begins_with(prefix): continue
		var code:=token.trim_prefix(prefix).trim_prefix("_")
		if code.begins_with("r_r") or code.begins_with("f_f"): code=code.substr(2)
		if code.left(2) not in ["fl","fr","rl","rr"]: return ""
		var number:=code.substr(2).trim_prefix("_")
		if not number or number=="1": return code.left(2)
		if number.length()==1 and number in "23456789": return code.left(2)+number
		break
	return ""

func remember_group(mesh:String,index:int,groups) -> void:
	if not groups is Array or groups.size()>64: return
	var id:=""
	for group in groups:
		if not group is String: continue
		var side:=wheel_side(group)
		if not side: side=preload("res://mods/car_loader.gd").wheel_id(group)
		if not side: continue
		if id and id!=side: return
		id=side
	if not id: return
	if not wheel_groups.has(mesh): wheel_groups[mesh]={}
	wheel_groups[mesh][index]=id

func label(mesh:String,index:int,name:String) -> String:
	var id:String=wheel_groups.get(mesh.to_lower(),{}).get(index,"")
	if not id: return name
	var axle:="axle"+id.right(1)+"_" if id.length()==3 else ""
	return "wheel_"+id.left(2)+"_"+axle+name

func apply_paint(desc:Dictionary, base:String, out:Dictionary, config) -> void:
	if not preload("res://mods/material_converter.gd").flag(desc.get("instanceDiffuse")): return
	var slot:=0
	var ref=desc.get("colorPaletteMap","")
	if ref is String and ref:
		var file:String=config.resolve(ref,base)
		if not file: return
		if not masks.has(file):
			masks[file]=-1
			if masks.size()<=64 and config.pack.byte_size(file)<=65536:
				var raw:PackedByteArray=config.pack.bytes(file,65536)
				masks[file]=config.builder.solid_channel(file,raw)
		slot=masks[file]
	if slot<0:
		config.report.warn("Сложная маска окраски · оставлен цвет материала.")
		return
	var paint:Dictionary=paint_slots[slot]
	var c=paint.get("baseColor")
	if not c is Array or c.size()<3: return
	var rgba:Array=out.get("color",[1.0,1.0,1.0,1.0]).duplicate()
	for i in 3:
		if not (c[i] is int or c[i] is float) or not is_finite(c[i]): return
		rgba[i]*=clampf(c[i],0,1)
	out["color"]=rgba
	for pair in [["metallic","metal"],["roughness","rough"]]:
		var val=paint.get(pair[0])
		if (val is int or val is float) and is_finite(val): out[pair[1]]=clampf(val,0,1)
