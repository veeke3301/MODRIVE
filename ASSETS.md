# MODRIVE · реестр ресурсов

## В составе 0.0.1–0.0.3 Alpha

| Компонент | Источник и размещение | Лицензия и уведомление |
| --- | --- | --- |
| Barlow Condensed Bold Italic | [Barlow Project](https://github.com/jpt/barlow) · [файл](art/fonts/barlow/BarlowCondensed_700Bold_Italic.ttf) | SIL OFL 1.1 · [OFL.txt](art/fonts/barlow/OFL.txt) |
| Inter Regular | [Inter Project](https://github.com/rsms/inter) · [файл](art/fonts/inter/Inter_400Regular.ttf) | SIL OFL 1.1 · [OFL.txt](art/fonts/inter/OFL.txt) |
| Manrope Bold | [Manrope Project](https://github.com/googlefonts/manrope) · [файл](art/fonts/manrope/Manrope_700Bold.ttf) | SIL OFL 1.1 · [OFL.txt](art/fonts/manrope/OFL.txt) |
| Godot 4.8 Standard и компоненты шаблона Android | [Godot 4.8 stable](https://github.com/godotengine/godot/releases/tag/4.8-stable) · [установка в CI](tools/install_ci.sh) | MIT для движка, лицензии отдельных компонентов в [THIRD_PARTY.txt](THIRD_PARTY.txt) |

Для этапа 2 [генератор проверочных данных](tests/fixtures.py) формирует собственные минимальные сетки, PNG, блок DDS и тишину PCM. [Проверка плотной геометрии](tests/dense_geometry.py) математически строит эллипсоид для измерения нагрузки. Эти временные данные не поставляются в игре. Модели, материалы, звук и код коммерческих игр в проект не добавлены.

Расходы на новые ассеты на этом этапе — 0 ₽. В документации добавлен [кадр проверки Android](docs/android-0.0.1-alpha.png) из [запуска проекта](https://github.com/veeke3301/MODRIVE/actions/runs/52405642404) от 29 декабря 2026 года. Исходный PNG без изменений, в APK не входит.

Для шрифтов указаны проекты из локальных текстов OFL. Точные ссылки на первоначальные загрузки TTF и история изменений в репозитории не зафиксированы. В APK от `f041ccb` проверено наличие всех трёх OFL.txt и THIRD_PARTY.txt.

Тестовое купе, полигон и студия создаются кодом в [game/](game/). Значок и шейдеры лежат в [art/](art/) и [ui/](ui/). Внешние наборы машин, карт, HDRI и звуков в этой версии не заявлены. Пользовательские моды хранятся на устройстве и не входят в дистрибутив.

## Локальные проверки 0.0.3 Alpha · 29 декабря 2026 года

Внешние образцы из [Khronos glTF Sample Assets](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models) использованы только для проверки конвертации. Вариант каждого файла находится в `Models/<имя>/glTF-Binary/<имя>.glb`. Лицензии и авторы сверены по LICENSE.md и metadata.json каждого образца. Временная статическая форма создана в памяти. Исходные и сконвертированные модели в Git и APK не добавлялись. Стоимость 0 ₽.

| Образец и условия | Авторы по metadata.json | Лицензии и обозначения |
| --- | --- | --- |
| [CesiumMilkTruck](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/CesiumMilkTruck/LICENSE.md) | Cesium (2017) | CC-BY-4.0, LicenseRef-LegalMark-Cesium |
| [ToyCar](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/ToyCar/LICENSE.md) | Guido Odendahl (2020), Eric Chadwick (2020) | CC0-1.0 |
| [CesiumMan](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/CesiumMan/LICENSE.md) | Cesium (2017) | CC-BY-4.0, LicenseRef-LegalMark-Cesium |
| [RiggedFigure](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/RiggedFigure/LICENSE.md) | Cesium (2017) | CC-BY-4.0 |
| [RiggedSimple](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/RiggedSimple/LICENSE.md) | Cesium (2017) | CC-BY-4.0 |
| [AnimatedMorphCube](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/AnimatedMorphCube/LICENSE.md) | Microsoft (2017) | CC0-1.0 |
| [Fox](https://github.com/KhronosGroup/glTF-Sample-Assets/blob/main/Models/Fox/LICENSE.md) | PixelMannen (2014), tomkranis (2014), @AsoboStudio and @scurest (2017) | CC0-1.0, CC-BY-4.0 |

Архив G65 предоставлен владельцем для диагностики. Разрешение на распространение не предполагается. Архив, его файлы, скриншоты владельца и полученный из архива кэш не публикуются. В Android CI загружаются только собственные тестовые ZIP, созданные [генератором](tests/fixtures.py).

## Локальные проверки после 0.0.3

G65 проверен повторно на предоставленном ZIP, включая статическую геометрию, палитру и доступный WAV. Ни один файл, кадр или запись мода не включены в проект. Новые тесты генерируют искусственную конфигурацию, двухпозиционную сетку, одноцветную маску и четыре числовых отсчёта для проверки Float32. Новых расходов нет.

Дополнительные прогоны Godot 4.8 на Linux, только локально. Оба ZIP сверены с SHA-256 авторских релизов. Проверены установка, сохранность архива, открытие из нового хранилища и разгон на общем контроллере. Результат 2/2 для статической 3D-модели. Собственные звуки этих машин и их исходная физика не перенесены. Ничего из архивов в Git и APK не добавлено. Семь GLB из таблицы выше также заново проверены.

| Мод Assetto Corsa | ZIP, байт | Треугольники | Поверхности с цветовой текстурой | Условия автора |
| --- | ---: | ---: | ---: | --- |
| [E18X Vespera Ultra 0.10.7X](https://github.com/hahaNewman/FSEC-E18X-Ultra-AC/releases/tag/v0.10.7X-Ultra-124kW) | 137 704 636 | 1 111 226 | 113/113 | [hahaNewman, MIT](https://github.com/hahaNewman/FSEC-E18X-Ultra-AC) |
| [Kanachu Route Bus 1.0.0](https://github.com/poropi/ac-kanachu-route-bus/releases/tag/v1.0.0) | 16 748 965 | 231 870 | 714/719 | [poropi, MIT для оригинальных моделей, отдельные условия для обозначений и звуков](https://github.com/poropi/ac-kanachu-route-bus) |

## Перед добавлением ресурса

Подбирать бесплатные материалы по [правилам проекта](AGENTS.md). Возможные источники — [Poly Haven](https://polyhaven.com/), [ambientCG](https://ambientcg.com/) и [Godot Asset Library](https://godotengine.org/asset-library/asset). Само присутствие на сайте не подтверждает права на конкретный ресурс.

Для каждого нового файла указывать автора, страницу и версию источника, дату, стоимость, лицензию и её локальную копию, права на распространение оригинала в GitHub и производной версии в APK, сделанные изменения, назначение и путь. Предпочитать CC0. Для иных лицензий выполнить условия атрибуции. Проверять совместимость, память и качество на Android. Если публикация исходного файла не разрешена, не помещать его в публичный Git.

### Реальные файлы для разработки 0.0.4

- [Desert Highway 2021.12.29](https://www.beamng.com/resources/desert-highway.50/) — iheartmods, исходная работа Miura, полный список участников на странице автора. Получена бесплатно по ссылке владельца, проверена локально. Автор просит указать его при производных работах. Карта, изображения, звуки, модели и материалы в репозитории и APK не распространяются.
- v10_beast.zip предоставлен пользователем для частной проверки. Лицензия на публикацию не предполагается. Не добавлять файлы мода, звук и миниатюры в исходники, артефакты и выпуски.
- Модель GT, предоставленная владельцем для диагностики габаритов и материалов, проверена локально. Модель и снимок устройства в репозиторий и APK не добавлены. Затраты 0 ₽.
- PrioraBETA.zip предоставлен владельцем для частного теста. Проверялись 20 комплектаций и локальные материалы. Файлы и скриншот не публикуются. Новые испытания GLB и ZIP64 используют генерируемые данные. Расходы 0 ₽.

### Проверка импорта 0.0.6 Alpha

Архивы получены от авторов для локальной проверки, хранятся вне репозитория и не входят в APK. Расходы 0 ₽. Модели, текстуры, карты и аудио не перепубликовывались. Сетевой каталог содержит только ссылку на релиз Bussage, размер и контрольную сумму.

| Образец | Источник и условия | SHA-256 исходного ZIP |
| --- | --- | --- |
| Bussage and Chalford Open Edition 0.4.3 | [sdjayna](https://github.com/sdjayna/bussage-beamng/releases/tag/v0.4.3), [атрибуция](https://github.com/sdjayna/bussage-beamng/blob/v0.4.3/ATTRIBUTION.md). MIT для оригинальных элементов, данные © OpenStreetMap contributors и Overture по ODbL, ESA WorldCover и другие источники CC BY 4.0, британские данные OGL. | 21a1987bbcdbe1d9abae70568b3ad5a2857956c6e5e5344f26f602e5b6feff4e |
| Magliaso Pura 2.8 | [wintrymichi](https://github.com/wintrymichi/magliasinaNG/releases/tag/v2.8), [условия проекта](https://github.com/wintrymichi/magliasinaNG/blob/HEAD/LICENSE) CC BY-NC 4.0 с исключениями для сторонних материалов. Только локальный некоммерческий тест. | 96dd24dc7f5afadbc536ce32112bb69223778b8d879030b26fcecf97419c4f8d |
| Kwairk Helly | [vogon/bustleton-auto-bng](https://github.com/vogon/bustleton-auto-bng/tree/6c4004a58adae42e551005c90bedc2924ac5dd6e), MIT для репозитория, Camshaft Software Ltd CC BY-NC-SA 4.0 в DAE. Только локальный некоммерческий тест. | a5bd8fe3ab025a4381bef7940c92d36597911f007ec936eccc1c759219597d69 |
| Flieuwn Schoasp AWD | Тот же источник и ограничения, flieuwn_schoasp.zip. | 5864b8681025b5dd9a5123e65979f58fc3520ffc723d5a6dd5711b4aae95c1a2 |
| MagliasinaNG 3.7, magliaso_pura_v3.7.zip | [wintrymichi](https://github.com/wintrymichi/magliasinaNG/releases/tag/v3.7), те же условия локальной проверки. | e48745181e5b7e9d837fbd50103490e77592e2ea005a8c0efe1ebcffc5c3beb2 |

### Дополнительные локальные проверки 0.0.7 Alpha, сборка 2

Архивы использованы только для локальной диагностики в рабочей среде. Страницы для идентификации версий перечислены ниже. Право включать эти ресурсы в игру не подтверждено. В GitHub и APK нет файлов модов, обложек или кадров с их содержимым. Расходы 0 ₽.

| Образец | Страница | SHA-256 исходного ZIP |
| --- | --- | --- |
| ПАЗ Vector NEXT 7.6 | [PlayGround](https://www.playground.ru/beamng_drive/file/beamng_drive_vector_next_7_6-1902546) | 12c4c770e638778236b48ef912b7970b3ef13e2d3ad4cf2c950d3de29ff9b87d |
| Lexus LX 570 | [PlayGround](https://www.playground.ru/beamng_drive/file/beamng_drive_lexus_lx_570_cb_2_0_rework-1773588) | 6805e5f13e6b9a1fb1a4038da4713636108e67630f5f019cbc0600b6fd47249e |
| Lada Priora | [BeamNG](https://www.beamng.com/threads/lada-priora-vaz-2170.61390/) | 4e4253d6e813ea2e37985c864b9dcd62600c50c6380adbf5cf6a45496c650b2d |
| MAN TGS | [BeamNG](https://www.beamng.com/threads/man-tgs-fixed-0-38.108706/) | 92349d0d5ecf256d4ca85eeef04cb472bea6ab8bb3a81dc32979e2647101ec6c |
| Russian Province Town 3.0 | [PlayGround](https://www.playground.ru/beamng_drive/file/beamng_drive_karta_russian_province_town_v3_0-1256467) | 81121affd0f0012e1209f191319ff9fbb10710dc4d9f7ffc8863bbac5b59ed6f |
