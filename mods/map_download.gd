extends "res://mods/import_job.gd"
## Only the explicit download button creates this job. Archive strings,
## manifests and file-picker paths never become network destinations.
const CATALOG := {
	"Bussage Open.zip": {
		"url":"https://github.com/sdjayna/bussage-beamng/releases/download/v0.4.3/bussage-open-v0.4.3.zip",
		"bytes":297528089,
		"sha":"21a1987bbcdbe1d9abae70568b3ad5a2857956c6e5e5344f26f602e5b6feff4e"
	}
}
const CDN := "https://release-assets.githubusercontent.com/"
const IDLE_MS := 45000

func connect_server(client:HTTPClient,host:String) -> Error:
	return client.connect_to_host(host,443,TLSOptions.client())

func wait_for(client:HTTPClient,states:Array,report) -> bool:
	var start:=Time.get_ticks_msec()
	while client.get_status() in states:
		if cancelled(): return report.fail("Загрузка отменена.")
		if Time.get_ticks_msec()-start>IDLE_MS: return report.fail("Сервер карты не отвечает.")
		if client.poll()!=OK: return report.fail("Ошибка защищённого соединения с сервером карты.")
		if client.get_status() in states: OS.delay_msec(4)
	return true

static func redirect(headers:PackedStringArray) -> String:
	for line in headers:
		if line.get_slice(":",0).to_lower()!="location": continue
		var url:=line.substr(line.find(":")+1).strip_edges()
		if url.begins_with(CDN) and not url.contains("\r") and not url.contains("\n"): return url
	return ""

func copy(source:String,dest:String,report) -> bool:
	if not CATALOG.has(source): return report.fail("Карта отсутствует в каталоге.")
	if not headroom(8*MIB): return report.fail("Недостаточно свободной ОЗУ для загрузки.")
	var asset:Dictionary=CATALOG[source]
	var folder:=DirAccess.open(dest.get_base_dir())
	if not folder or not fits_disk(folder.get_space_left(),asset.bytes):
		return report.fail("Недостаточно места для ZIP карты и резерва 128 МиБ.")
	step("Соединение с сервером карты",0)
	var url:String=asset.url
	for hop in 2:
		if cancelled(): return report.fail("Загрузка отменена.")
		var client:=HTTPClient.new()
		client.read_chunk_size=256*1024
		var host:=url.trim_prefix("https://").get_slice("/",0)
		if connect_server(client,host)!=OK: return report.fail("Не удалось подключиться к серверу карты.")
		if not wait_for(client,[HTTPClient.STATUS_RESOLVING,HTTPClient.STATUS_CONNECTING],report): return false
		if client.get_status()!=HTTPClient.STATUS_CONNECTED:
			return report.fail("Проверьте интернет и сертификат сервера карты.")
		if client.request(HTTPClient.METHOD_GET,url.trim_prefix("https://"+host),["Accept-Encoding: identity","User-Agent: MODRIVE"])!=OK:
			return report.fail("Ошибка запроса ZIP карты.")
		if not wait_for(client,[HTTPClient.STATUS_REQUESTING],report): return false
		if not client.has_response(): return report.fail("Нет ответа сервера карты.")
		var code:=client.get_response_code()
		if hop==0 and code in [301,302,303,307,308]:
			url=redirect(client.get_response_headers())
			client.close()
			if not url: return report.fail("Недопустимый адрес перенаправления карты.")
			continue
		if code!=200: return report.fail("Сервер карты вернул HTTP %d. Можно выбрать локальный ZIP."%code)
		return receive(client,dest,asset,folder,report)
	return report.fail("Не удалось загрузить карту.")

func receive(client,dest:String,asset:Dictionary,folder:DirAccess,report) -> bool:
	if client.get_response_body_length() not in [-1,asset.bytes]:
		return report.fail("Размер ZIP отличается от опубликованного.")
	var output:=FileAccess.open(dest,FileAccess.WRITE)
	var hash:=HashingContext.new()
	if not output or hash.start(HashingContext.HASH_SHA256)!=OK:
		return report.fail("Не удалось подготовить загрузку карты.")
	var received:=0
	var last:=Time.get_ticks_msec()
	while client.get_status()==HTTPClient.STATUS_BODY:
		if cancelled(): return report.fail("Загрузка отменена.")
		if client.poll()!=OK: return report.fail("Соединение прервано.")
		var block:PackedByteArray=client.read_response_body_chunk()
		if block.is_empty():
			if Time.get_ticks_msec()-last>IDLE_MS: return report.fail("Загрузка остановилась. Проверьте соединение.")
			OS.delay_msec(4)
			continue
		last=Time.get_ticks_msec()
		if block.size()>asset.bytes-received: return report.fail("Превышен размер ZIP карты.")
		if received==0 or received/(8*MIB)!=(received+block.size())/(8*MIB):
			if not fits_disk(folder.get_space_left(),asset.bytes-received):
				return report.fail("Мало свободного места для карты.")
		if not output.store_buffer(block) or hash.update(block)!=OK: return report.fail("Ошибка записи ZIP карты.")
		received+=block.size()
		step("Загрузка · %d / %d МиБ"%[received/MIB,asset.bytes/MIB],40*received/asset.bytes)
	output.flush()
	if output.get_error()!=OK or received!=asset.bytes or output.get_length()!=received:
		return report.fail("Загружен неполный ZIP карты.")
	if hash.finish().hex_encode()!=asset.sha: return report.fail("Контрольная сумма SHA-256 карты не совпала.")
	fingerprint=asset.sha
	return true
