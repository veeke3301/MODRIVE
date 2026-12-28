extends Control
## Canvas symbols and typography in the project's 1440 × 810 design space.
const Bold = preload("res://art/fonts/manrope/Manrope_700Bold.ttf")
const Text = preload("res://art/fonts/inter/Inter_400Regular.ttf")
const Display = preload("res://art/fonts/barlow/BarlowCondensed_700Bold_Italic.ttf")
const WHITE := Color("f6f7fa")
const MUTED := Color("b0bfce")
const ORANGE := Color("ff672a")
const INK := Color("100f11")
const PANEL := Color(0.07,0.09,0.12,0.88)
const STROKE := Color(1,1,1,0.135)
var boxes := {}

func box(rect:Rect2, color:Color, radius:=13, border:=Color.TRANSPARENT) -> void:
	var key := str(color)+str(radius)+str(border)
	if not boxes.has(key):
		var style := StyleBoxFlat.new()
		style.bg_color = color
		style.set_corner_radius_all(radius)
		if border.a>0:
			style.border_color = border
			style.set_border_width_all(1)
		boxes[key] = style
	draw_style_box(boxes[key],rect)

func label(x:float, y:float, value:String, px:int, color:=WHITE, font:Font=Bold, length:float=-1, align:=HORIZONTAL_ALIGNMENT_LEFT) -> void:
	value = value.replace("\n"," ")
	if length>0 and font.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x>length:
		value=value.left(100)
		while value.length()>1 and font.get_string_size(value+"…",HORIZONTAL_ALIGNMENT_LEFT,-1,px).x>length:
			value=value.left(-1)
		value+="…"
	draw_string(font,Vector2(x,y),value,align,length,px,color)

func middle(r:Rect2, value:String, px:int, color:=WHITE, font:Font=Bold) -> void:
	label(r.position.x+5,r.get_center().y+px*0.36,value,px,color,font,r.size.x-10,HORIZONTAL_ALIGNMENT_CENTER)

func logo(pos:Vector2) -> void:
	for i in 3:
		var q := pos+Vector2(i*15,0)
		draw_colored_polygon([q,q+Vector2(17,-32),q+Vector2(28,-32),q+Vector2(11,0)],ORANGE if i!=2 else WHITE)
	label(pos.x+68,pos.y,"MODRIVE",49,WHITE,Display)

func symbol(id:String,p:Vector2,c:=WHITE,scale_by:=1.0) -> void:
	draw_set_transform(p,0,Vector2.ONE*scale_by)
	var lines := []
	match id:
		"garage","car":
			lines=[[-14,5,-14,-2,-10,-5,-7,-11,7,-11,10,-5,14,-2,14,7,-14,7,-14,5],[-10,-4,10,-4],[-14,5,-14,11,-10,11,-10,7],[14,5,14,11,10,11,10,7],[-10,1,-6,2],[6,2,10,1]]
		"maps","map":
			lines=[[-13,-9,-5,-13,5,-9,13,-13,13,9,5,13,-5,9,-13,13,-13,-9],[-5,-13,-5,9],[5,-9,5,13]]
		"mods","library":
			lines=[[-13,-7,0,-14,13,-7,13,7,0,14,-13,7,-13,-7,0,0,13,-7],[0,0,0,14],[-7,-10,6,-3]]
		"settings":
			draw_arc(Vector2.ZERO,10.5,0,TAU,36,c,2.1,true)
			draw_arc(Vector2.ZERO,4,0,TAU,20,c,2.1,true)
			for i in 8:
				var u := Vector2.from_angle(PI*i/4.0)
				draw_line(u*10,u*14,c,3.6,true)
		"play":
			draw_colored_polygon([Vector2(-7,-12),Vector2(12,0),Vector2(-7,12)],c)
		"plus": lines=[[-10,0,10,0],[0,-10,0,10]]
		"next": lines=[[-4,-7,3,0,-4,7]]
		"prev": lines=[[4,-7,-3,0,4,7]]
		"back": lines=[[0,-9,-9,0,0,9],[-9,0,12,0]]
		"arrow": lines=[[3,-8,11,0,3,8],[-11,0,11,0]]
		"done": lines=[[-9,0,-2,7,11,-7]]
		"rotate":
			draw_arc(Vector2.ZERO,11,-1.27,3.39,32,c,2.2,true)
			lines=[[-5,-9,-11,-3,-16,-10]]
		"camera":
			lines=[[-13,-7,-7,-7,-4,-11,4,-11,7,-7,13,-7,13,9,-13,9,-13,-7]]
			draw_arc(Vector2.ZERO,5,0,TAU,24,c,2.1,true)
		"pause": lines=[[-4,-9,-4,9],[4,-9,4,9]]
		"flag":
			lines=[[-10,14,-10,-11,11,-11,11,4,-10,4]]
			for i in 4:
				for j in 3:
					if (i+j)%2==0: draw_rect(Rect2(-10+5.25*i,-11+j*5,5.25,5),c)
		"interior":
			draw_arc(Vector2.ZERO,12,0,TAU,36,c,2,true)
			lines=[[-11,-2,-3,1,0,12,3,1,11,-2,-11,-2]]
		"close": lines=[[-8,-8,8,8],[-8,8,8,-8]]
	for coords in lines:
		var pts := PackedVector2Array()
		for j in range(0,coords.size(),2): pts.append(Vector2(coords[j],coords[j+1]))
		draw_polyline(pts,c,3.7 if id=="pause" else 2.2,true)
	draw_set_transform(Vector2.ZERO)
