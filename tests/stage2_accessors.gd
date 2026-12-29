extends "res://tests/stage2_vehicle.gd"

func _init() -> void:
	var base:="user://stage2-accessors-"+str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(base)
	var xml:=dae('<triangles count="1"><input semantic="VERTEX" source="#v"/><input semantic="TEXCOORD" source="#uv"/><p>0 1 3</p></triangles>')
	var reference:=convert_dae(base+"/reference.dae",xml)
	expect(reference!=null,"reference geometry")
	# Interleaved Z,X,Y with a leading value before each vertex. The last
	# vertex ends at the array boundary without padding after its Y value.
	var padded:=xml.replace('count="15">0 0 0 2 0 0 2 2 0 1 1 0 0 2 0','count="20">9 0 0 0 9 0 2 0 9 0 2 2 9 0 1 1 9 0 0 2')
	var original:='<accessor count="5" stride="3"/>'
	padded=padded.erase(padded.find(original),original.length()).insert(padded.find(original),'<accessor count="5" stride="4" offset="1"><param name="Z"/><param name="X"/><param name="Y"/></accessor>')
	padded=padded.replace('count="10">0 0 1 0 1 1 .5 .5 0 1','count="15">0 9 0 0 9 1 1 9 1 .5 9 .5 1 9 0')
	padded=padded.replace('<accessor count="5" stride="2"/>','<accessor count="5" stride="3"><param name="T"/><param/><param name="S"/></accessor>')
	var writer:=convert_dae(base+"/padded.dae",padded)
	expect(reference!=null and writer!=null and reference.binary==writer.binary,"named position and UV channels preserve GLB bytes")
	var streamed:=convert_dae(base+"/large.dae",padded.replace("<library_geometries>"," ".repeat(9*1048576)+"<library_geometries>"))
	expect(reference!=null and streamed!=null and reference.binary==streamed.binary,"same accessor layout on disk")
	var truncated:=padded.replace('offset="1"','offset="2"')
	expect(convert_dae(base+"/truncated.dae",truncated)==null,"reject missing final Y even for unreferenced vertex")
	print("stage2 accessors: ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
