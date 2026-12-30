extends RefCounted
## MeshRoads retain physical deck/side/underside geometry. DecalRoads are
## clipped onto the actual TER triangles; never create their own collisions.
const Pages=preload("res://mods/terrain_pages.gd")
var terrain
var spans:={}
var decals:={}
var decks:={}
# Per authored segment: road index, node index, subdivision count and
# original metre offsets. Each page keeps only 64-bit (segment, sample)
# pairs. Materialize the row only while drawing a loaded page.
var segments:=PackedInt32Array()
var lengths:=PackedFloat64Array()
var samples:=0
var span_references:=0
var needs_decks:=false
# Compact index charges are separate from the CPU limit. Two packed columns
# use 28 bytes per authored segment, then each page owns one 8-byte reference
# per intersecting span. Reserve room for buffer growth and dictionary keys.
const SEGMENT_BYTES:=64
const REFERENCE_BYTES:=16
const PAGE_BYTES:=256
const MAX_SAMPLES:=8000000
const MAX_REFERENCES:=32000000
var index_bytes:=0
var index_budget:=0
var references:=0
var sample_limit:=0

static func invisible(mat:String) -> bool:
	var key:=mat.strip_edges().to_lower()
	return "blanktex" in key or key in ["invisible","road_invisible"]

func index(data) -> bool:
	terrain=data
	var level=terrain.level
	index_budget=level.pack.job.budget/3
	sample_limit=int(level.pack.job.limits.get("road_samples",0))
	if sample_limit<=0: sample_limit=MAX_SAMPLES
	sample_limit=mini(sample_limit,MAX_SAMPLES)
	for r in level.roads:
		if r.get("over_objects",false): needs_decks=true
	for road_id in level.roads.size():
		var r:Dictionary=level.roads[road_id]
		if level.pack.job.cancelled(): return false
		if not r.solid and (not r.get("render",true) or invisible(r.mat)): continue
		var distance:=0.0
		var pts:PackedVector3Array=r.points
		for i in pts.size()-1:
			var delta:=pts[i+1]-pts[i]
			# Non-solid roads are projected on TER. Inconsistent authored Z
			# cannot create thousands of invisible vertical subdivisions.
			if not r.solid and not r.get("over_objects",false): delta.y=0
			var length:=delta.length()
			if length<.01: continue
			# Keep samples in world metres and add slices at bends (including banked
			# MeshRoad). A bounded Hermite spline avoids extreme overshoot when
			# author node intervals differ by orders of magnitude.
			var n:=maxi(1,ceili(length/clampf(terrain.step*(2 if r.solid else 3),2,8 if r.solid else 16)))
			var t0:=tangent(pts,i,r.solid)
			var t1:=tangent(pts,i+1,r.solid)
			var bend:=rad_to_deg(t0.angle_to(t1)) if t0 and t1 else 0.0
			n=maxi(n,ceili(bend/clampf(r.get("break_angle",3.0),1,30)))
			samples+=n
			if samples>sample_limit:
				return level.pack.report.fail("Сечения дорог · нужно не менее %d, предел %d · дорога %d."%[samples,sample_limit,road_id+1])
			index_bytes+=SEGMENT_BYTES
			if index_bytes>index_budget: return index_limit()
			if not segment_check(road_id,i): return false
			# Consecutive samples share one cross-section. Evaluate both
			# endpoint tangents once per authored segment.
			var segment:=segments.size()/3
			segments.append(road_id)
			segments.append(i)
			segments.append(n)
			lengths.append(distance)
			lengths.append(length)
			var row:=[r,i,0,n,distance,length]
			var start:=section(row,0.0,t0,t1)
			for k in n:
				if (samples-n+k)%256==0 and level.pack.job.cancelled(): return false
				var span:=(segment<<32)|k
				var end:=section(row,float(k+1)/n,t0,t1)
				if r.solid:
					var key:Vector2i=terrain.cell_key((start[0]+start[1]+end[0]+end[1])*.25)
					if not append_reference(spans,key,span): return false
					if needs_decks:
						# Reference only the original top triangles, for overObjects
						# projection; this does not add a second road collision.
						if not index_overlap(decks,span,start,end): return false
				elif not index_overlap(decals,span,start,end): return false
				start=end
			distance+=length
	return true

func span_data(span:int) -> Array:
	var segment:=span>>32
	var base:=segment*3
	return [terrain.level.roads[segments[base]],segments[base+1],span&0xffffffff,
		segments[base+2],lengths[segment*2],lengths[segment*2+1]]

func segment_check(road_id:int,node:int) -> bool:
	if (segments.size()/3)%16384: return true
	var job=terrain.level.pack.job
	if job.cancelled(): return false
	if not job.headroom(mini(index_budget,8*1048576)): return index_limit()
	job.step("Дороги · %d / %d · узел %d"%[road_id+1,terrain.level.roads.size(),node+1],86+8*road_id/maxi(terrain.level.roads.size(),1))
	return true

func index_limit() -> bool:
	return terrain.level.pack.report.fail("Недостаточно памяти для индекса дорог · %s из %s · сечений %d, ссылок %d."%[
		String.humanize_size(index_bytes),String.humanize_size(index_budget),samples,references])

func append_reference(target:Dictionary,key:Vector2i,row:int) -> bool:
	references+=1
	if references>MAX_REFERENCES:
		return terrain.level.pack.report.fail("Слишком много пересечений дорог с участками карты · %d."%references)
	var fresh:=not target.has(key)
	index_bytes+=REFERENCE_BYTES+(PAGE_BYTES if fresh else 0)
	if index_bytes>index_budget: return index_limit()
	if fresh: target[key]=PackedInt64Array()
	target[key].append(row)
	return true

func index_overlap(target:Dictionary,row:int,start:Array,end:Array) -> bool:
	var minimum:=Vector2i(2147483647,2147483647)
	var maximum:=Vector2i(-2147483647,-2147483647)
	for p in [start[0],start[1],end[0],end[1]]:
		var k:Vector2i=terrain.cell_key(p)
		minimum=Vector2i(mini(minimum.x,k.x),mini(minimum.y,k.y))
		maximum=Vector2i(maxi(maximum.x,k.x),maxi(maximum.y,k.y))
	var last:=int(ceil(float(terrain.size-1)/terrain.CELLS))-1
	minimum=Vector2i(maxi(0,minimum.x),maxi(0,minimum.y))
	maximum=Vector2i(mini(last,maximum.x),mini(last,maximum.y))
	for y in range(minimum.y,maximum.y+1):
		if maximum.x-minimum.x>64 and terrain.level.pack.job.cancelled(): return false
		for x in range(minimum.x,maximum.x+1):
			span_references+=1
			if not append_reference(target,Vector2i(x,y),row): return false
	return true

static func tangent(pts:PackedVector3Array,i:int,solid:bool) -> Vector3:
	var before:=(pts[i]-pts[maxi(0,i-1)])
	var after:=(pts[mini(pts.size()-1,i+1)]-pts[i])
	if not solid:
		before.y=0
		after.y=0
	var result:=(before.normalized()+after.normalized()).normalized()
	if result.is_zero_approx(): result=after.normalized() if after else before.normalized()
	return result

func section(row:Array,t:float,start:=Vector3.ZERO,end:=Vector3.ZERO) -> Array:
	var r:Dictionary=row[0]
	var i:int=row[1]
	var pts:PackedVector3Array=r.points
	var a:=pts[i]
	var b:=pts[i+1]
	if not start: start=tangent(pts,i,r.solid)
	if not end: end=tangent(pts,i+1,r.solid)
	var len:=a.distance_to(b) if r.solid else a.slide(Vector3.UP).distance_to(b.slide(Vector3.UP))
	var mid:=a.lerp(b,t*t*(3-2*t))+len*t*(1-t)*((1-t)*start-t*end)
	var dir:=(6*t*(1-t)*(b-a)+len*((3*t*t-4*t+1)*start+(3*t*t-2*t)*end)).normalized()
	if not r.solid:
		mid.y=lerpf(a.y,b.y,t)
		dir=dir.slide(Vector3.UP).normalized()
	if dir.is_zero_approx(): dir=start.lerp(end,t).normalized()
	if dir.is_zero_approx(): dir=Vector3.FORWARD
	var up:=Vector3.UP
	if r.solid:
		up=Vector3(r.ups[i]).lerp(r.ups[i+1],t).normalized()
		if up.is_zero_approx(): up=Vector3.UP
	var side:=dir.cross(up).normalized()
	if side.is_zero_approx(): side=dir.cross(Vector3.FORWARD).normalized()
	if side.is_zero_approx(): side=Vector3.RIGHT
	# The exact authored normal is retained for depth; the orthogonalized
	# width direction avoids shearing the deck on slopes.
	var w:=lerpf(r.widths[i],r.widths[i+1],t)*.5
	return [mid-side*w,mid+side*w,(row[4]+t*row[5])/r.repeat,up*lerpf(r.depths[i],r.depths[i+1],t)]

static func batch_for(groups:Dictionary,mat:String) -> Array:
	if not groups.has(mat): groups[mat]=[PackedVector3Array(),PackedVector3Array(),PackedVector2Array(),PackedInt32Array(),PackedFloat32Array()]
	return groups[mat]

# Godot's front faces use clockwise winding. Match normals and winding on
# every surface (including banked sides/undersides), skip zero-area triangles.
static func triangle(batch:Array,a:Vector3,b:Vector3,c:Vector3,u:Vector2,v:Vector2,w:Vector2,normal:Vector3,faces:PackedVector3Array,solid:bool) -> void:
	var geometric:=(c-a).cross(b-a)
	if geometric.length_squared()<.00000001: return
	if geometric.dot(normal)<0:
		var p:=b
		b=c
		c=p
		var uv:=v
		v=w
		w=uv
	if solid: faces.append_array(PackedVector3Array([a,b,c]))
	if not batch: return
	var base:int=batch[0].size()
	batch[0].append_array(PackedVector3Array([a,b,c]))
	batch[1].append_array(PackedVector3Array([normal,normal,normal]))
	batch[2].append_array(PackedVector2Array([u,v,w]))
	batch[3].append_array(PackedInt32Array([base,base+1,base+2]))
	var tangent:=Vector3.ZERO
	var bitangent:=Vector3.ZERO
	var delta1:=v-u
	var delta2:=w-u
	var det:=delta1.cross(delta2)
	if absf(det)>.0000001:
		tangent=((b-a)*delta2.y-(c-a)*delta1.y)/det
		bitangent=((c-a)*delta1.x-(b-a)*delta2.x)/det
	var t:=tangent.slide(normal).normalized()
	if not t: t=(Vector3.RIGHT if absf(normal.x)<.9 else Vector3.FORWARD).slide(normal).normalized()
	var hand:=-1.0 if normal.cross(t).dot(bitangent)<0 else 1.0
	for j in 3: batch[4].append_array(PackedFloat32Array([t.x,t.y,t.z,hand]))

static func quad(batch:Array,a:Vector3,b:Vector3,c:Vector3,d:Vector3,v0:float,v1:float,u0:float,u1:float,hint:Vector3,solid:bool,faces:PackedVector3Array) -> void:
	var normal:=(c-a).cross(b-a).normalized()
	if normal.dot(hint)<0: normal=-normal
	if normal.is_zero_approx(): normal=hint.normalized()
	triangle(batch,a,b,c,Vector2(u0,v0),Vector2(u1,v0),Vector2(u0,v1),normal,faces,solid)
	var other:=(c-b).cross(d-b).normalized()
	if other.dot(hint)<0: other=-other
	triangle(batch,c,b,d,Vector2(u0,v1),Vector2(u1,v0),Vector2(u1,v1),other if other else normal,faces,solid)

static func road_surface(groups:Dictionary,road:Dictionary,mat:String) -> Array:
	# Invisible deck materials and disabled rendering still carry physical
	# surfaces. Never substitute a grey visible strip for the hidden faces.
	if not road.get("render",true) or invisible(mat): return []
	return batch_for(groups,mat)

func solid_span(row:Array,groups:Dictionary,faces:PackedVector3Array,collision:bool) -> void:
	var r:Dictionary=row[0]
	var n:int=row[3]
	var start:=section(row,float(row[2])/n)
	var end:=section(row,float(row[2]+1)/n)
	var up:Vector3=(start[3].normalized()+end[3].normalized()).normalized()
	var across:=1+int(r.get("subdivisions",0))
	var top:=road_surface(groups,r,r.mat)
	for x in across:
		var u0:=float(x)/across
		var u1:=float(x+1)/across
		quad(top,start[0].lerp(start[1],u0),start[0].lerp(start[1],u1),end[0].lerp(end[1],u0),end[0].lerp(end[1],u1),start[2],end[2],u0,u1,up,collision,faces)
	var side_mat:=road_surface(groups,r,r.get("side_mat",r.mat))
	var bottom:=road_surface(groups,r,r.get("bottom_mat",r.mat))
	quad(bottom,start[0]-start[3],start[1]-start[3],end[0]-end[3],end[1]-end[3],start[2],end[2],0,1,-up,collision,faces)
	for m in 2:
		var outward:Vector3=(start[m]-start[1-m]+end[m]-end[1-m]).normalized()
		quad(side_mat,start[m],start[m]-start[3],end[m],end[m]-end[3],start[2],end[2],0,1,outward,collision,faces)
	# Caps only at author road endpoints, never at stream/span boundaries.
	# A near-flush terrain approach must not acquire an invisible cross-wall.
	var pts:PackedVector3Array=r.points
	for which in 2:
		if (which==0 and (row[1]!=0 or row[2]!=0)) or (which==1 and (row[1]!=pts.size()-2 or row[2]!=n-1)): continue
		var pair:=start if which==0 else end
		var middle:Vector3=(pair[0]+pair[1])*.5
		var h:float=terrain.elevation(middle)
		var cap_collision:=collision and (not is_finite(h) or middle.y-h>.25)
		var outward:Vector3=((start[0]+start[1])-(end[0]+end[1])).normalized()*(1 if which==0 else -1)
		quad(side_mat,pair[0],pair[1],pair[0]-pair[3],pair[1]-pair[3],0,1,0,1,outward,cap_collision,faces)

# Sutherland-Hodgman polygon clipping in grid coordinates. Vertices carry
# interpolated road UVs, then receive the exact target triangle height.
static func clip_edge(poly:Array,a:Vector2,b:Vector2,sign_value:float) -> Array:
	if poly.is_empty(): return []
	var out:=[]
	var previous:Array=poly[-1]
	var d0:=sign_value*(b-a).cross(Vector2(previous[0])-a)
	for current in poly:
		var d1:=sign_value*(b-a).cross(Vector2(current[0])-a)
		if (d0>=-.000001)!=(d1>=-.000001):
			var t:=clampf(d0/(d0-d1),0,1)
			out.append([Vector2(previous[0]).lerp(current[0],t),Vector2(previous[1]).lerp(current[1],t)])
		if d1>=-.000001: out.append(current)
		previous=current
		d0=d1
	return out

func clip_triangle(batch:Array,poly:Array,a:Vector3,b:Vector3,c:Vector3,bias:float) -> int:
	var ga:Vector2=terrain.grid(a)
	var gb:Vector2=terrain.grid(b)
	var gc:Vector2=terrain.grid(c)
	var det:=(gb-ga).cross(gc-ga)
	if absf(det)<.0000001: return 0
	var sign_value:=signf(det)
	var clipped:=clip_edge(poly,ga,gb,sign_value)
	clipped=clip_edge(clipped,gb,gc,sign_value)
	clipped=clip_edge(clipped,gc,ga,sign_value)
	if clipped.size()<3: return 0
	var normal:=(c-a).cross(b-a).normalized()
	if normal.y<0: normal=-normal
	var vertices:=PackedVector3Array()
	for item in clipped:
		var at:=Vector2(item[0])-ga
		var u:=at.cross(gc-ga)/det
		var v:=(gb-ga).cross(at)/det
		var p:=a+(b-a)*u+(c-a)*v
		p.y+=bias
		vertices.append(p)
	for i in range(1,clipped.size()-1):
		triangle(batch,vertices[0],vertices[i],vertices[i+1],clipped[0][1],clipped[i][1],clipped[i+1][1],normal,PackedVector3Array(),false)
	return clipped.size()-2

func project_span(row:Array,key:Vector2i,page_data:Dictionary,groups:Dictionary) -> int:
	var r:Dictionary=row[0]
	var batch:=batch_for(groups,r.mat)
	var n:int=row[3]
	var start:=section(row,float(row[2])/n)
	var end:=section(row,float(row[2]+1)/n)
	var a:Vector2=terrain.grid(start[0])
	var b:Vector2=terrain.grid(start[1])
	var c:Vector2=terrain.grid(end[0])
	var d:Vector2=terrain.grid(end[1])
	var poly:=[ [a,Vector2(0,start[2])],[b,Vector2(1,start[2])],[d,Vector2(1,end[2])],[c,Vector2(0,end[2])] ]
	var low:=Vector2i(Vector2(minf(minf(a.x,b.x),minf(c.x,d.x)),minf(minf(a.y,b.y),minf(c.y,d.y))).floor())
	var high:=Vector2i(Vector2(maxf(maxf(a.x,b.x),maxf(c.x,d.x)),maxf(maxf(a.y,b.y),maxf(c.y,d.y))).floor())
	var origin:Vector2i=key*terrain.CELLS
	var w:int=page_data.w
	var h:int=page_data.h
	low=Vector2i(maxi(low.x,origin.x),maxi(low.y,origin.y))
	high=Vector2i(mini(high.x,origin.x+w-2),mini(high.y,origin.y+h-2))
	var bias:=.035+float(r.get("priority",0)+64)*.0004+float(r.get("order",0)%17)*.0001+float(r.get("bias",0))
	var count:=0
	var pts:PackedVector3Array=page_data.points
	for y in range(low.y,high.y+1):
		for x in range(low.x,high.x+1):
			var i:int=x-origin.x+(y-origin.y)*w
			if page_data.paint[i]==255: continue
			count+=clip_triangle(batch,poly,pts[i],pts[i+w],pts[i+1],bias)
			count+=clip_triangle(batch,poly,pts[i+1],pts[i+w],pts[i+w+1],bias)
	# overObjects: at minimum preserve projection onto imported MeshRoad decks.
	# No raycasts or fake geometry for unsupported TSStatic/decal receiver data.
	if r.get("over_objects",false):
		var bounds_a:=Vector2(origin)
		var bounds_b:=Vector2(origin+Vector2i(w-1,h-1))
		var clipped:=clip_edge(poly,bounds_a,Vector2(bounds_b.x,bounds_a.y),1)
		clipped=clip_edge(clipped,Vector2(bounds_b.x,bounds_a.y),bounds_b,1)
		clipped=clip_edge(clipped,bounds_b,Vector2(bounds_a.x,bounds_b.y),1)
		clipped=clip_edge(clipped,Vector2(bounds_a.x,bounds_b.y),bounds_a,1)
		if clipped:
			var height:float=(start[0].y+start[1].y+end[0].y+end[1].y)*.25
			for span in decks.get(key,[]):
				var solid:=span_data(span)
				var s:=section(solid,float(solid[2])/solid[3])
				var e:=section(solid,float(solid[2]+1)/solid[3])
				if absf((s[0].y+s[1].y+e[0].y+e[1].y)*.25-height)>4: continue
				count+=clip_triangle(batch,clipped,s[0],s[1],e[0],bias)
				count+=clip_triangle(batch,clipped,e[0],s[1],e[1],bias)
	return count

static func build_mesh(groups:Dictionary,materials,decal:bool) -> ArrayMesh:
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
		arrays[Mesh.ARRAY_TANGENT]=b[4]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		mesh.surface_set_material(mesh.get_surface_count()-1,materials.material(mat,true,false,{},"",decal))
	return mesh

func build(parent:Node3D,key:Vector2i,materials,collision:=true) -> bool:
	var groups:={}
	var faces:=PackedVector3Array()
	var work:=0
	for span in spans.get(key,[]):
		var row:=span_data(span)
		work+=4+int(row[0].get("subdivisions",0))
		if work>12000: return terrain.level.pack.report.fail("Слишком много наложенных дорог в одном участке.")
		solid_span(row,groups,faces,collision)
	Pages.geometry(parent,build_mesh(groups,materials,false),faces)
	groups={}
	var page_data:Dictionary=terrain.page(key)
	if page_data:
		for span in decals.get(key,[]):
			work+=project_span(span_data(span),key,page_data,groups)
			if work>60000: return terrain.level.pack.report.fail("Слишком много треугольников дорожных декалей в одном участке.")
	var mesh:=build_mesh(groups,materials,true)
	if mesh.get_surface_count():
		var part:=MeshInstance3D.new()
		part.mesh=mesh
		part.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(part)
	return true

# Project a spawn onto a nearby road. Ignore narrow fences and buried road meshes.
func spawn(point:Vector3,forward:Vector3) -> Transform3D:
	var best:=INF
	var found:=Transform3D.IDENTITY
	for r in terrain.level.roads:
		var pts:PackedVector3Array=r.points
		if not r.solid and (not r.get("render",true) or invisible(r.mat)): continue
		for i in pts.size()-1:
			if r.widths[i]<3.0: continue
			var a:=pts[i]
			var b:=pts[i+1]
			# As in the decal mesh, terrain determines height. Arbitrary
			# authored Z must not bias the horizontal nearest-point search.
			if not r.solid:
				a.y=point.y
				b.y=point.y
			var p:=Geometry3D.get_closest_point_to_segment(point,a,b)
			var score:=p.distance_to(point)
			if score>70: continue
			var length:=a.distance_to(b)
			if length<.01: continue
			var pair:=section([r,i,0,1,0.0,length],a.distance_to(p)/length)
			p=(pair[0]+pair[1])*.5
			var h:float=terrain.elevation(p)
			if r.solid:
				if absf(p.y-point.y)>6 or (is_finite(h) and h>p.y+.15): continue
				h=p.y
			if not is_finite(h): continue
			p.y=h
			score=p.distance_to(point)
			if score>70: continue
			if "asphalt" in r.mat.to_lower(): score-=10
			if score>=best: continue
			var dir:=(b-a).slide(Vector3.UP).normalized()
			if dir.is_zero_approx(): continue
			if dir.dot(forward)<-.3: dir=-dir
			best=score
			found=Transform3D(Basis.looking_at(dir,Vector3.UP),p)
	if is_inf(best):
		point.y=terrain.elevation(point)
		var heading:=forward.slide(Vector3.UP).normalized()
		found=Transform3D(Basis.looking_at(heading if heading else Vector3.FORWARD),point)
	return found
