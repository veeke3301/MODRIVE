extends SceneTree
# Python zipfile, force_zip64=True, DEFLATE, car.dae containing b"beam"*2048.
# The non-seekable writer sets bit 3 and puts final sizes in a descriptor.
const SEEKABLE := "UEsDBC0AAAAIAAAAIQCMzwp6//////////8HABQAY2FyLmRhZQEAEAAAIAAAAAAAAB8AAAAAAAAA7cOxCQAACAOwWy049v/VO4QEkp1GVVVVVVVVVX39AFBLAQItAy0AAAAIAAAAIQCMzwp6HwAAAAAgAAAHAAAAAAAAAAAAAACAAQAAAABjYXIuZGFlUEsFBgAAAAABAAEANQAAAFgAAAAAAA=="
const STREAMED := "UEsDBC0ACAAIAAAAIQAAAAAA//////////8HABQAY2FyLmRhZQEAEAAAAAAAAAAAAAAAAAAAAAAA7cOxCQAACAOwWy049v/VO4QEkp1GVVVVVVVVVX39AFBLBwiMzwp6HwAAAAAAAAAAIAAAAAAAAFBLAQItAy0ACAAIAAAAIQCMzwp6HwAAAAAgAAAHAAAAAAAAAAAAAACAAQAAAABjYXIuZGFlUEsFBgAAAAABAAEANQAAAHAAAAAAAA=="
const Archive := preload("res://mods/zip_stream.gd")
const Job := preload("res://mods/import_job.gd")
const Report := preload("res://mods/mod_diagnostics.gd")
var checks := 0
var failures := 0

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
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ",label," ",report.describe())

func _init() -> void:
	check(Marshalls.base64_to_raw(SEEKABLE),true,"ZIP64 local header")
	check(Marshalls.base64_to_raw(STREAMED),true,"ZIP64 descriptor")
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
		checks+=1
		var ok:bool=scan.items.size()==128 and not scan.report.error
		if count>128: ok=scan.items.is_empty() and scan.report.error.contains("128")
		if not ok:
			failures+=1
			print("FAIL variant limit ",count)
	print(checks," checks, ",failures," failures")
	quit(1 if failures else 0)
