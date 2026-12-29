extends RefCounted
## Pure data for the selected vehicle. No evaluation of JBeam expressions.
var paint_slots:=[{}, {}, {}]
var variables:={}
var wheel_groups:={}
var masks:={}
var eye=null

func configure(info:Dictionary, spec:Dictionary, pc:Dictionary) -> void:
	var palette=info.get("paints",{})
	var overrides=pc.get("paints",[])
	if pc.get("vars") is Dictionary: variables=pc.vars
	for i in 3:
		if overrides is Array and i<overrides.size() and overrides[i] is Dictionary:
			paint_slots[i]=overrides[i]
			continue
		var field:="defaultPaintName"+str(i+1)
		var fallback=spec.get("defaultPaintName","") if not i else ""
		var key=spec.get(field,info.get(field,fallback))
		if key is String and palette is Dictionary and palette.get(key) is Dictionary:
			paint_slots[i]=palette[key]
			continue
		var colors=pc.get("colors",[])
		if colors is Array and colors.size()>i and colors[i] is Array and colors[i].size()>=3:
			paint_slots[i]={"baseColor":colors[i]}
		elif i==0:
			var table=info.get("colors",{})
			var label=spec.get("default_color",info.get("default_color",""))
			if label is String and table is Dictionary and table.get(label) is String:
				paint_slots[i]={"baseColor":preload("res://mods/legacy_materials.gd").color(table[label])}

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

func cameras(rows) -> void:
	if eye!=null or not rows is Array: return
	for row in rows:
		if not row is Array or row.size()<4 or row[0] not in ["dash","driver"]: continue
		var x=coordinate(row[1],0)
		var y=coordinate(row[2],1)
		var z=coordinate(row[3],2)
		if x!=null and y!=null and z!=null:
			eye=[-x,z,y] # Beam vehicle space (left, back, up) to MODRIVE.
			return

func remember_group(mesh:String,index:int,groups) -> void:
	if not groups is Array or groups.size()>64: return
	var id:=""
	for group in groups:
		if not group is String: continue
		var token:String=group.to_lower()
		if token.get_slice("_",0) not in ["wheel","rim","tire","tyre"]: continue
		if token.count("_")!=1: continue
		var side:=token.get_slice("_",1)
		if side not in ["fl","fr","rl","rr"]: continue
		if id and id!=side: return
		id=side
	if not id: return
	if not wheel_groups.has(mesh): wheel_groups[mesh]={}
	wheel_groups[mesh][index]=id

func label(mesh:String,index:int,name:String) -> String:
	var id:String=wheel_groups.get(mesh.to_lower(),{}).get(index,"")
	return "wheel_"+id+"_"+name if id else name

func apply_paint(desc:Dictionary, base:String, out:Dictionary, config) -> void:
	if desc.get("instanceDiffuse")!=true: return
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
