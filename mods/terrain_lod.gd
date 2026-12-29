extends RefCounted
## Quadtree of visible TER tiles. X/Y are page coordinates, Z is tile width
## in pages. The full-resolution physics square is excluded at every scale.
var tiles:={}
var wanted:={}
var pending:Array[Vector3i]=[]
var focus:Vector2i
var detail:int
var reach:int
var side:int
var divisions:=16
var loaded:=0
var failed:=0

func plan(pages,center:Vector2i,radius:int,metres:int,scale:float) -> void:
	focus=center
	detail=radius
	side=ceili(float(pages.size-1)/pages.CELLS)
	reach=mini(side,ceili(float(metres)/(pages.CELLS*pages.step*scale))+1)
	divisions=8 if pages.level.pack.job.budget<128*1048576 else 16
	wanted.clear()
	pending.clear()
	var span:=1
	while span<side: span*=2
	if reach>detail: select(Vector2i.ZERO,span)
	for key in tiles.keys():
		if not wanted.has(key):
			tiles[key].free()
			tiles.erase(key)
	# pop_back consumes nearby pages first.
	pending.sort_custom(func(a,b): return wanted[a]>wanted[b])

func select(origin:Vector2i,span:int) -> void:
	if origin.x>=side or origin.y>=side: return
	var end:=(origin+Vector2i.ONE*(span-1)).min(Vector2i.ONE*(side-1))
	var delta:=(focus-focus.clamp(origin,end)).abs()
	var near:=maxi(delta.x,delta.y)
	if near>reach: return
	var far:=(focus-origin).abs().max((focus-end).abs())
	if maxi(far.x,far.y)<=detail: return
	# Split regions intersecting the physics ring or occupying a large
	# angle at the viewer. Depth is logarithmic even on 65536² terrain.
	if span>1 and (near<=detail or near<span*3):
		var half:=span/2
		for off in [Vector2i.ZERO,Vector2i.RIGHT,Vector2i.DOWN,Vector2i.ONE]:
			select(origin+off*half,half)
		return
	var key:=Vector3i(origin.x,origin.y,span)
	wanted[key]=near
	if not tiles.has(key): pending.append(key)

func stream(parent:Node3D,pages,materials) -> void:
	if not pending: return
	var until:=Time.get_ticks_usec()+2200
	for i in 3:
		if not pending or (i>0 and Time.get_ticks_usec()>=until): break
		var key:=pending.pop_back() as Vector3i
		var chunk:=Node3D.new()
		if not pages.build_distant(chunk,key,materials,divisions):
			chunk.free()
			failed+=1
			pages.level.pack.report.warn("Ошибка чтения дальнего участка TER · "+str(key))
			continue
		parent.add_child(chunk)
		tiles[key]=chunk
		loaded+=1
