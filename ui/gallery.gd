extends RefCounted
## Touch layout shared between the archive review and the installed library.
const Ink=preload("res://ui/instruments.gd")
const GREEN:=Color("8ce1bf")
const DIM:=Color("202b37")
const RED:=Color("ff9880")
const HEAD:={"review":"Что установить?","mods":"Мои моды","delete":"Удаление модов",
	"manage":"Управление модом","complete":"Установка завершена",
	"alignment":"Положение модели","options":"Параметры импорта"}
var u
var b
var x:float
var y:float
var right:float
var w:float

func setup(view,browser) -> void:
	u=view
	b=browser

func draw() -> void:
	x=u.left_margin
	y=u.size.y*.5-365
	right=u.size.x-u.right_margin
	w=right-x
	u.draw_rect(Rect2(Vector2.ZERO,u.size),Color(.033,.049,.069,.962))
	u.button("home" if u.screen=="mods" else "browse_back",Rect2(x,y+15,68,64),"",false,"back")
	u.label(x+93,y+58,"Выбор замены" if u.screen=="review" and b.replacement else HEAD[u.screen],35)
	if u.screen in ["mods","review","complete"] and u.app.import_details:
		u.button("details",Rect2(right-(421 if u.screen=="mods" else 190),y+15,190,64),"Журнал импорта",false,"",18)
	match u.screen:
		"mods","review": grid()
		"manage": manage()
		"alignment": alignment()
		"complete": completed()
		"delete": confirm()
		"options": options()

func grid() -> void:
	var review:bool=u.screen=="review"
	var entries:Array=b.rows()
	var count:int=b.checked().size() if review else b.selected.size()
	var pages:=maxi(1,ceili(entries.size()/float(b.PAGE)))
	u.page=clampi(u.page,0,pages-1)
	if review:
		var hint:="Найдено · %d    /    Выбрано · %d" % [entries.size(),count]
		if b.failed: hint+="    /    Ошибок · "+str(b.failed)
		u.label(x,y+144,hint,22,Ink.MUTED,Ink.Text,w-246)
	else:
		u.button("import",Rect2(right-215,y+15,215,64),"Добавить",true,"plus",21)
		u.search.position=Vector2(x,y+104)
		u.search.size=Vector2(w-700,60)
		u.button("filter_kind",Rect2(right-684,y+104,190,60),b.TABS[b.category],false,"",19)
		u.button("sort",Rect2(right-478,y+104,234,60),b.SORT[b.sort_index],false,"",19)
	if entries and not b.replacement:
		var more:bool=entries.any(func(c):return c.kind!="model" and not c.duplicate and not c.selected) if review else entries.any(func(c):return not b.selected.has(c.id))
		u.button("all",Rect2(right-226,y+104,226,60),"Выбрать все" if more else "Снять выбор",false,"",19)
	var width:float=(w-40)/b.PAGE
	for index in range(u.page*b.PAGE,mini(entries.size(),(u.page+1)*b.PAGE)):
		var pos:=Vector2(x+(index%b.PAGE)*(width+20),y+194)
		card(Rect2(pos,Vector2(width,398)),entries[index],review,index)
	if not entries:
		u.symbol("mods",Vector2(x+w*.5,y+312),Ink.ORANGE,2)
		u.middle(Rect2(x,y+357,w,48),"Ничего не найдено" if b.query else "Модов пока нет",29)
		u.middle(Rect2(x,y+415,w,48),"Измени запрос или очисти поиск" if b.query else "Нажми «Добавить» и выбери файл на устройстве",21,Ink.MUTED,Ink.Text)
	u.draw_line(Vector2(x,y+615),Vector2(right,y+615),Ink.STROKE,1.5)
	var foot:=y+639
	if pages>1:
		if u.page: u.button("earlier",Rect2(x,foot,69,67),"",false,"prev")
		u.middle(Rect2(x+72,foot,117,67),"%d / %d" % [u.page+1,pages],21)
		if u.page+1<pages: u.button("later",Rect2(x+192,foot,69,67),"",false,"next")
	var start:=x+(286 if pages>1 else 0)
	if review:
		var hint:="Можно выбрать одну или несколько позиций"
		if b.replacement: hint="Замена · "+u.app.title(b.replacement)
		elif not count and entries.any(func(c):return c.kind=="model"): hint="Нажми «Выбрать тип» под моделью"
		elif not count: hint="Выбери новые моды для установки"
		u.label(start,foot+43,hint,20,Ink.MUTED,Ink.Text,right-390-start)
		var caption:="Заменить" if b.replacement else "Установить  ·  "+str(count)
		u.button("commit",Rect2(right-365,foot-4,365,76),caption,count>0,"done",23)
	else:
		u.label(start,foot+43,"Модов · %d    /    Занято %s" % [b.library.size(),String.humanize_size(b.total_bytes)],21,Ink.MUTED,Ink.Text,w-612)
		if count:
			u.button("delete_many",Rect2(right-305,foot,305,67),"Удалить выбранные · "+str(count),false,"close",18)
		else:
			u.label(right-315,foot+43,"Нажми на мод для настройки",19,Ink.MUTED,Ink.Text,315,HORIZONTAL_ALIGNMENT_RIGHT)

func photo(area:Rect2,item:Dictionary) -> void:
	u.box(area,DIM,12)
	if item.image:
		var dims:Vector2=item.image.get_size()
		var scale:=minf(area.size.x/dims.x,area.size.y/dims.y)
		u.draw_texture_rect(item.image,Rect2(area.get_center()-dims*scale*.5,dims*scale),false)
	else:
		u.symbol(item.kind,area.get_center()-Vector2(0,16),Ink.MUTED,1.8)
		u.middle(Rect2(area.position.x,area.get_center().y+19,area.size.x,45),"Без обложки" if item.tried else "Готовим превью…",18,Ink.MUTED,Ink.Text)

func card(area:Rect2,item:Dictionary,review:bool,index:int) -> void:
	var on:bool=item.selected if review else b.selected.has(item.id)
	var p:=area.position
	var width:=area.size.x
	var id:String=("mark:"+str(index)) if review else ("inspect_id:"+item.id)
	var dim:bool=item.duplicate and not b.replacement if review else item.id in b.store.disabled
	var border:=Ink.ORANGE if on else Ink.STROKE
	u.box(area,border,19)
	u.box(area.grow(-2),Color("263344") if u.pressed(id) or u.hover==id else Color("131c26"),17)
	var image:=Rect2(p+Vector2(10,10),Vector2(width-20,232))
	photo(image,item)
	var checkbox:=Rect2(area.end.x-65,p.y+22,43,43)
	u.box(checkbox,Ink.ORANGE if on else Ink.PANEL,13,Ink.MUTED if not on else Ink.ORANGE)
	if on: u.symbol("done",checkbox.get_center(),Ink.INK,1.1)
	if not review: u.hitboxes["mark_id:"+item.id]=checkbox.grow(11)
	u.label(p.x+21,p.y+284,item.title,25,Ink.WHITE,Ink.Bold,width-42)
	var type_name:String=u.KIND[item.kind]
	if review and not item.locked and not b.replacement:
		u.button("category:"+str(index),Rect2(p.x+17,p.y+310,width*.51,60),type_name,false,"rotate",18)
	else:
		u.symbol(item.kind,Vector2(p.x+34,p.y+341),Ink.MUTED,.85)
		u.label(p.x+61,p.y+348,type_name,19,Ink.MUTED,Ink.Bold,width*.54-56)
	var state:=String.humanize_size(item.bytes)
	if not review and b.store.labels.get_value("partial",item.id,false): state="Частично"
	if dim: state="Уже есть" if review else "Отключён"
	elif not review and b.store.status(item.id): state="Недоступен"
	u.label(p.x+width*.56,p.y+348,state,18,RED if dim else Ink.MUTED,Ink.Text,width*.44-18,HORIZONTAL_ALIGNMENT_RIGHT)
	u.hitboxes[id]=area

func manage() -> void:
	var id:String=b.focused
	var item:Dictionary=b.rows()[0]
	var enabled:bool=id not in b.store.disabled
	var problem:String=b.store.status(id)
	var left:=w*.466
	var start:=x+left+32
	var span:=right-start
	var half:=(span-14)*.5
	photo(Rect2(x,y+119,left,355),item)
	u.label(x,y+526,item.title,31,Ink.WHITE,Ink.Bold,left)
	u.label(x,y+570,u.KIND[item.kind]+"   ·   "+String.humanize_size(item.bytes),21,Ink.MUTED,Ink.Text,left)
	if item.date: u.label(x,y+610,"Установлен  "+Time.get_date_string_from_unix_time(int(item.date)),18,Ink.MUTED)
	u.label(start,y+160,"Включён" if enabled else "Отключён",23,GREEN if enabled else Ink.MUTED)
	u.button("switch:"+id,Rect2(right-218,y+115,218,65),"Отключить" if enabled else "Включить")
	u.label(start,y+225,problem if problem else "Файлы мода доступны",19,RED if problem else Ink.MUTED,Ink.Text,span)
	u.button("again",Rect2(start,y+258,half,70),"Переустановить",false,"",19)
	u.button("update",Rect2(start+half+14,y+258,half,70),"Заменить файл",false,"",19)
	if item.kind!="library":
		u.button("align",Rect2(start,y+345,span,73),"Размер и положение",false,"settings")
	if item.kind=="interior" and not problem:
		u.button("run_solo",Rect2(start,y+435,span,72),"Ехать только в салоне",false,"interior")
	u.button("delete_one",Rect2(start,y+612,half,76),"Удалить",false,"close")
	if item.kind!="library" and not problem:
		u.button("run_one",Rect2(start+half+14,y+612,half,76),"Начать заезд",true,"play")

func alignment() -> void:
	u.label(x,y+138,u.app.title(b.focused),23,Ink.MUTED,Ink.Text,w-335)
	u.button("precision",Rect2(right-304,y+91,304,66),"Мелкий шаг" if b.fine else "Обычный шаг",b.fine)
	var span:=(w-36)*.5
	var names:=["Масштаб","Сдвиг X","Сдвиг Y","Сдвиг Z","Наклон X","Поворот Y","Крен Z"]
	for i in 7:
		var start:float=x+(span+36 if i>=4 else 0)
		var top:=y+186+(i%4)*96
		u.box(Rect2(start,top,span,84),DIM,14)
		u.label(start+22,top+51,names[i],21,Ink.WHITE,Ink.Bold,span-346)
		u.button("less:"+str(i),Rect2(start+span-311,top+9,69,66),"−",false,"",31)
		var value:String=("%.3f×" if i==0 else ("%.2f м" if i<4 else "%.1f°"))%b.values[i]
		u.middle(Rect2(start+span-242,top,164,84),value,21,Ink.WHITE,Ink.Text)
		u.button("more:"+str(i),Rect2(start+span-78,top+9,69,66),"",false,"plus")
	u.button("flip",Rect2(right-span,y+474,span,84),"Развернуть на 180°",false,"rotate")
	u.button("reset_pose",Rect2(x,y+619,292,76),"Сбросить")
	u.button("save_pose",Rect2(right-363,y+619,363,76),"Сохранить",true,"done",22)

func completed() -> void:
	var single:bool=b.installed.size()==1
	var cabin:=false
	var playable:=false
	u.box(Rect2(x,y+119,w,408),Color("15212b"),22,Ink.STROKE)
	u.symbol("done",Vector2(x+52,y+177),GREEN,1.45)
	var summary:="Установлено · %d" % b.installed.size()
	if b.failed: summary+="     Ошибок · "+str(b.failed)
	u.label(x+98,y+188,summary,29,GREEN)
	for i in b.installed.size():
		var id:String=b.installed[i]
		var kind:String=b.store.catalog[id].type
		if kind=="interior": cabin=true
		if kind!="library": playable=true
		if i>=4: continue
		var line:float=y+258+51*i
		u.symbol(kind,Vector2(x+52,line-7),Ink.MUTED,.85)
		var partial:bool=b.store.labels.get_value("partial",id,false)
		u.label(x+94,line,("Частично · " if partial else "")+u.app.title(id),22,RED if partial else Ink.WHITE,Ink.Bold,w-366)
		u.label(right-216,line,u.KIND[kind],18,Ink.MUTED,Ink.Text,182,HORIZONTAL_ALIGNMENT_RIGHT)
	if b.installed.size()>4: u.label(x+94,y+471,"И ещё "+str(b.installed.size()-4),19,Ink.MUTED)
	if not single and playable: u.label(x,y+576,"Для заезда берётся первая установленная модель каждого типа.",20,Ink.MUTED,Ink.Text,w)
	u.button("mods",Rect2(x,y+619,298,80),"Мои моды",false,"mods")
	if cabin: u.button("run_new_solo",Rect2(x+317,y+619,351,80),"Ехать только в салоне",false,"interior")
	if playable: u.button("run_new",Rect2(right-395,y+619,395,80),"Начать заезд",true,"play",23)

func confirm() -> void:
	u.label(x,y+167,"Удалить выбранные моды · %d?" % b.pending_remove.size(),32)
	for i in mini(4,b.pending_remove.size()):
		u.label(x,y+239+52*i,u.app.title(b.pending_remove[i]),23,Ink.MUTED,Ink.Text,w-10)
	if b.pending_remove.size()>4: u.label(x,y+459,"И ещё "+str(b.pending_remove.size()-4),19,Ink.MUTED)
	u.label(x,y+519,"Игра удалит установленные копии и кэш. Исходные файлы останутся на устройстве.",21,Ink.WHITE,Ink.Text,w)
	if b.affected: u.label(x,y+563,"Зависимые моды станут недоступны · "+str(b.affected),21,RED,Ink.Bold,w)
	u.button("cancel_delete",Rect2(x,y+620,286,80),"Отмена")
	u.button("remove_confirmed",Rect2(right-338,y+620,338,80),"Удалить",true,"close",23)

func options() -> void:
	u.label(x,y+176,"Качество импортируемых текстур",30)
	u.label(x,y+244,"В режиме «Авто» игра учитывает доступную память устройства.",22,Ink.MUTED,Ink.Text,w)
	u.label(x,y+285,"«Максимум» сохраняет больше деталей, если хватает памяти.",22,Ink.MUTED,Ink.Text,w)
	u.label(x,y+326,"Изменение применяется при следующем импорте.",22,Ink.MUTED,Ink.Text,w)
	u.button("maximum",Rect2(x,y+402,422,88),"Максимум" if b.store.maximum else "Авто",b.store.maximum,"settings",24)
