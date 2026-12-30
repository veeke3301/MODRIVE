extends SceneTree
# Python zipfile, force_zip64=True, DEFLATE, car.dae containing b"beam"*2048.
# The non-seekable writer sets bit 3 and puts final sizes in a descriptor.
const SEEKABLE := "UEsDBC0AAAAIAAAAIQCMzwp6//////////8HABQAY2FyLmRhZQEAEAAAIAAAAAAAAB8AAAAAAAAA7cOxCQAACAOwWy049v/VO4QEkp1GVVVVVVVVVX39AFBLAQItAy0AAAAIAAAAIQCMzwp6HwAAAAAgAAAHAAAAAAAAAAAAAACAAQAAAABjYXIuZGFlUEsFBgAAAAABAAEANQAAAFgAAAAAAA=="
const STREAMED := "UEsDBC0ACAAIAAAAIQAAAAAA//////////8HABQAY2FyLmRhZQEAEAAAAAAAAAAAAAAAAAAAAAAA7cOxCQAACAOwWy049v/VO4QEkp1GVVVVVVVVVX39AFBLBwiMzwp6HwAAAAAAAAAAIAAAAAAAAFBLAQItAy0ACAAIAAAAIQCMzwp6HwAAAAAgAAAHAAAAAAAAAAAAAACAAQAAAABjYXIuZGFlUEsFBgAAAAABAAEANQAAAHAAAAAAAA=="
const STREAMED32 := "UEsDBBQACAAIAAAAIQAAAAAAAAAAAAAAAAAHAAAAY2FyLmRhZe3DsQkAAAgDsFstOPb/1TuEBJKdRlVVVVVVVVV9/QBQSwcIjM8Keh8AAAAAIAAAUEsBAhQDFAAIAAgAAAAhAIzPCnofAAAAACAAAAcAAAAAAAAAAAAAAIABAAAAAGNhci5kYWVQSwUGAAAAAAEAAQA1AAAAVAAAAAAA"
# One byte carried by three compressed bytes.
const TINY := "UEsDBBQAAAAIAAAAIQCDFtyMAwAAAAEAAAAHAAAAY2FyLmRhZasAAFBLAQIUAxQAAAAIAAAAIQCDFtyMAwAAAAEAAAAHAAAAAAAAAAAAAACAAQAAAABjYXIuZGFlUEsFBgAAAAABAAEANQAAACgAAAAAAA=="
const Archive := preload("res://mods/zip_stream.gd")
const Job := preload("res://mods/import_job.gd")
const Report := preload("res://mods/mod_diagnostics.gd")
var checks := 0
var failures := 0

class LowMemory extends "res://mods/import_job.gd":
	func headroom(required:int) -> bool:
		return required<=0

func expect(ok:bool,label:String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",label)

func check(data:PackedByteArray, valid:bool, label:String) -> void:
	var file := FileAccess.create_temp(FileAccess.READ_WRITE, "modrive", "zip")
	file.store_buffer(data)
	file.flush()
	var archive := Archive.new()
	var report := Report.new()
	var opened := archive.open(file.get_path(),file,Job.new(),report)
	var ok := opened == valid
	if valid and opened:
		ok = archive.read("car.dae",8192) == "beam".repeat(2048).to_utf8_buffer()
	elif not valid:
		ok = ok and report.error.contains("car.dae") and archive.entries.is_empty()
	expect(ok,label+" "+report.describe())

func budgets() -> void:
	var file := FileAccess.create_temp(FileAccess.READ_WRITE,"modrive","zip")
	file.store_buffer(Marshalls.base64_to_raw(TINY))
	file.flush()
	var archive := Archive.new()
	var report := Report.new()
	expect(not archive.open(file.get_path(),file,LowMemory.new(),report) and "ОЗУ" in report.error and archive.entries.is_empty(),"index RAM before parsing")
	var job := Job.new()
	job.budget=2
	report=Report.new()
	expect(archive.open(file.get_path(),file,job,report),"open tiny ZIP")
	for i in 2:
		expect(archive.read("car.dae",1)=="x".to_utf8_buffer(),"valid tiny read")
	expect(archive.read("car.dae",1).is_empty() and "бюджет" in report.error,"cumulative compressed bytes in memory")
	archive.report=Report.new()
	archive.stream_budget=5
	var sink := FileAccess.create_temp(FileAccess.READ_WRITE,"modrive","dae")
	archive.read("car.dae",1,sink)
	expect(not archive.report.error and sink.get_position()==1,"valid tiny extraction")
	archive.read("car.dae",1,sink)
	expect("бюджет" in archive.report.error and sink.get_position()==1,"cumulative compressed bytes to disk")

func descriptors(encoded:String, start:int, width:int) -> void:
	var original := Marshalls.base64_to_raw(encoded)
	var directory := start+8+width*2
	var label := "descriptor %d-bit" % (8*width)
	check(original,true,label)
	# Both signed and unsigned data descriptors are legal. Move the
	# directory back in the end record as we remove bytes in front of it.
	var unsigned := original.slice(0,start)+original.slice(start+4)
	unsigned.encode_u32(unsigned.size()-6,directory-4)
	check(unsigned,true,label+" without signature")
	var missing := original.slice(0,start)+original.slice(directory)
	missing.encode_u32(missing.size()-6,start)
	check(missing,false,label+" missing")
	for offset in [4,8,8+width]:
		var damaged := original.duplicate()
		damaged[start+offset] ^= 1
		check(damaged,false,label+" corrupt +%d" % offset)

func unicode_names() -> void:
	# Two headers, one legacy code page alias and a UTF-8 Unicode Path field.
	var raw:=PackedByteArray([0x8e])+"ar.dae".to_ascii_buffer()
	var unicode:="Оar.dae"
	var extra:=PackedByteArray([0x75,0x70,13,0,1,0,0,0,0])+unicode.to_utf8_buffer()
	extra.encode_u32(5,0x4bf25541)
	expect(Archive.unicode_path(raw,extra)==unicode,"Unicode Path v1")
	expect(not Archive.unicode_path(raw,extra+extra),"ambiguous Unicode Path")
	var damaged:=extra.duplicate()
	damaged[5]^=1
	expect(not Archive.unicode_path(raw,damaged),"legacy filename CRC")
	var traversal:=extra.slice(0,9)+"../a.dae".to_ascii_buffer()
	expect(not Archive.unicode_path(raw,traversal),"unsafe Unicode path")
	var disguised:=extra.slice(0,9)+"Оar.exe".to_utf8_buffer()
	expect(not Archive.entry_name(raw,disguised,0),"Unicode path changes extension")
	for mismatch in [false,true]:
		var data:=Marshalls.base64_to_raw(TINY)
		var central:=data.decode_u32(data.size()-6)
		var local:=data.slice(0,30)+raw+extra+data.slice(37,central)
		var directory:=data.slice(central,central+46)+raw+extra
		local.encode_u16(28,extra.size())
		directory.encode_u16(30,extra.size())
		if mismatch: local[37+9+2]=98
		var end:=data.slice(data.size()-22)
		end.encode_u32(12,directory.size())
		end.encode_u32(16,local.size())
		var file:=FileAccess.create_temp(FileAccess.READ_WRITE,"unicode","zip")
		file.store_buffer(local+directory+end)
		file.flush()
		var archive:=Archive.new()
		var report:=Report.new()
		var opened:=archive.open(file.get_path(),file,Job.new(),report)
		expect(not opened if mismatch else opened and archive.read(unicode,1)=="x".to_ascii_buffer(),"matching Unicode records "+report.describe())

func _init() -> void:
	unicode_names()
	budgets()
	check(Marshalls.base64_to_raw(SEEKABLE),true,"ZIP64 local header")
	descriptors(STREAMED,88,8)
	descriptors(STREAMED32,68,4)
	var extra := 30 + "car.dae".length()
	for offset in [0,2,4,12]:
		var data := Marshalls.base64_to_raw(SEEKABLE)
		# Corrupt the tag, field length, uncompressed or compressed size.
		data[extra + offset] ^= 1
		check(data,false,"corrupt ZIP64 field +%d" % offset)
	for count in [128,129]:
		var scan:=preload("res://mods/discovery.gd").new()
		scan.path="res://project.godot"
		scan.task=Job.new()
		scan.report=Report.new()
		scan.zip={"names":["vehicles/test/car.dae"]}
		for i in count: scan.zip.names.append("vehicles/test/stock %d.pc"%i)
		scan.index_archive()
		var ok:bool=scan.items.size()==128 and not scan.report.error
		if count>128: ok=scan.items.is_empty() and scan.report.error.contains("128")
		expect(ok,"variant limit "+str(count))
	print(checks," checks, ",failures," failures")
	quit(1 if failures else 0)
