extends RefCounted
## Split long segments before assigning them to pages. Adjacent spans share sections.
const Pages=preload("res://mods/terrain_pages.gd")
var terrain
var spans:={}
var samples:=0

func index(data) -> bool:
	terrain=data
	var level=terrain.level
	var limit:=mini(300000,level.pack.job.budget/512)
	for r in level.roads:
		if level.pack.job.cancelled(): return false
		if r.mat.to_lower().contains("blanktex"): continue
		var distance:=0.0
		var pts:PackedVector3Array=r.points
		for i in pts.size()-1:
			var a:=pts[i]
			var b:=pts[i+1]
			var length:=a.distance_to(b)
			if length<.01: continue
			var n:=ceili(length/clampf(terrain.step*4,4,24))
			samples+=n
			if samples>limit: return level.pack.report.fail("Превышен бюджет участков дорог.")
			for k in n:
				var span:=[r,i,k,n,distance,length]
				var cross:=section(span,(k+.5)/n)
				var key:Vector2i=terrain.cell_key((cross[0]+cross[1])*.5)
				if not spans.has(key): spans[key]=[]
				spans[key].append(span)
			distance+=length
	return true

func section(row:Array,t:float) -> Array:
	var r:Dictionary=row[0]
	var i:int=row[1]
	var pts:PackedVector3Array=r.points
	var a:=pts[i]
	var b:=pts[i+1]
	var along:=(b-a).normalized()
	var prev:=(a-pts[maxi(0,i-1)]).normalized()
	var after:=(pts[mini(pts.size()-1,i+2)]-b).normalized()
	var start:=(along+prev).normalized()
	var end:=(along+after).normalized()
	if start.is_zero_approx(): start=along
	if end.is_zero_approx(): end=along
	var up:=Vector3.UP
	if r.solid: up=Vector3(r.ups[i]).lerp(r.ups[i+1],t).normalized()
	var dir:=start.lerp(end,t).normalized()
	var side:=dir.cross(up).normalized()
	var w:=lerpf(r.widths[i],r.widths[i+1],t)*.5
	var mid:=a.lerp(b,t)
	# Cubic Hermite with unit tangent lengths keeps long, straight highway runs straight.
	if not r.solid:
		var len:float=row[5]
		mid=a.lerp(b,t*t*(3-2*t))+len*t*(1-t)*((1-t)*start-t*end)
	return [mid-side*w,mid+side*w,(row[4]+t*row[5])/r.repeat,up*lerpf(r.depths[i],r.depths[i+1],t)]

func quad(batch:Array,a:Vector3,b:Vector3,c:Vector3,d:Vector3,v0:float,v1:float,solid:bool,faces:PackedVector3Array) -> void:
	var normal:=(b-a).cross(c-a).normalized()
	if normal.y<0: normal=-normal
	var base:int=batch[0].size()
	for p in [a,b,c,d]:
		batch[0].append(p)
		batch[1].append(normal)
	for uv in [Vector2(0,v0),Vector2(1,v0),Vector2(0,v1),Vector2(1,v1)]: batch[2].append(uv)
	for k in [0,1,2,2,1,3]:
		batch[3].append(base+k)
		if solid: faces.append(batch[0][base+k])

func build(parent:Node3D,key:Vector2i,materials) -> bool:
	var groups:={}
	var faces:=PackedVector3Array()
	var work:=0
	for row in spans.get(key,[]):
		var r:Dictionary=row[0]
		if not groups.has(r.mat): groups[r.mat]=[PackedVector3Array(),PackedVector3Array(),PackedVector2Array(),PackedInt32Array()]
		var batch:Array=groups[r.mat]
		var n:int=row[3]
		var div:=1 if r.solid else ceili(row[5]/n/clampf(terrain.step*.65,1,4))
		var across:=1 if r.solid else clampi(ceili(maxf(r.widths[row[1]],r.widths[row[1]+1])/terrain.step),1,8)
		work+=div*across
		if work>12000: return terrain.level.pack.report.fail("Слишком много наложенных дорог в одном участке.")
		var start:=section(row,float(row[2])/n)
		for j in div:
			var end:=section(row,(row[2]+float(j+1)/div)/n)
			if r.solid:
				quad(batch,start[0],start[1],end[0],end[1],start[2],end[2],true,faces)
				for m in 2:
					quad(batch,start[m],start[m]-start[3],end[m],end[m]-end[3],start[2],end[2],true,faces)
			else:
				for x in across:
					var pts:=[]
					for pair in [start,end]:
						for u in [x,x+1]:
							var p:Vector3=pair[0].lerp(pair[1],float(u)/across)
							p.y=terrain.elevation(p)+.045
							if is_finite(p.y): pts.append(p)
					if pts.size()!=4: continue
					quad(batch,pts[0],pts[1],pts[2],pts[3],start[2],end[2],false,faces)
					for k in 4: batch[2][batch[2].size()-4+k].x= float(x+k%2)/across
			start=end
	var mesh:=ArrayMesh.new()
	for mat in groups:
		var b:Array=groups[mat]
		if b[0].is_empty(): continue
		var arrays:=[]
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX]=b[0]
		arrays[Mesh.ARRAY_NORMAL]=b[1]
		arrays[Mesh.ARRAY_TEX_UV]=b[2]
		arrays[Mesh.ARRAY_INDEX]=b[3]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		mesh.surface_set_material(mesh.get_surface_count()-1,materials.material(mat,true))
	Pages.geometry(parent,mesh,faces)
	return true

# Project a spawn onto a nearby road. Ignore narrow fences and buried road meshes.
func spawn(point:Vector3,forward:Vector3) -> Transform3D:
	var best:=INF
	var found:=Transform3D.IDENTITY
	for r in terrain.level.roads:
		var pts:PackedVector3Array=r.points
		if "blanktex" in r.mat.to_lower(): continue
		for i in pts.size()-1:
			if r.widths[i]<3.0: continue
			var a:=pts[i]
			var b:=pts[i+1]
			var p:=Geometry3D.get_closest_point_to_segment(point,a,b)
			var score:=p.distance_to(point)
			if score>70: continue
			var h:float=terrain.elevation(p)
			if r.solid:
				if absf(p.y-point.y)>6 or (is_finite(h) and h>p.y+.15): continue
				h=p.y
			if not is_finite(h): continue
			if not r.solid:
				var length:=a.distance_to(b)
				if length<.01: continue
				var pair:=section([r,i,0,1,0.0,length],a.distance_to(p)/length)
				p=(pair[0]+pair[1])*.5
				h=terrain.elevation(p)
				if not is_finite(h): continue
				score=p.distance_to(point)
				if score>70: continue
			if "asphalt" in r.mat.to_lower(): score-=10
			if score>=best: continue
			var dir:=(b-a).slide(Vector3.UP).normalized()
			if dir.is_zero_approx(): continue
			if dir.dot(forward)<-.3: dir=-dir
			best=score
			p.y=h
			found=Transform3D(Basis.looking_at(dir,Vector3.UP),p)
	if is_inf(best):
		point.y=terrain.elevation(point)
		var heading:=forward.slide(Vector3.UP).normalized()
		found=Transform3D(Basis.looking_at(heading if heading else Vector3.FORWARD),point)
	return found
