# MODRIVE · реестр ресурсов

## В составе 0.0.1 и 0.0.2 Alpha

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

## Перед добавлением ресурса

Подбирать бесплатные материалы по [правилам проекта](AGENTS.md). Возможные источники — [Poly Haven](https://polyhaven.com/), [ambientCG](https://ambientcg.com/) и [Godot Asset Library](https://godotengine.org/asset-library/asset). Само присутствие на сайте не подтверждает права на конкретный ресурс.

Для каждого нового файла указывать автора, страницу и версию источника, дату, стоимость, лицензию и её локальную копию, права на распространение оригинала в GitHub и производной версии в APK, сделанные изменения, назначение и путь. Предпочитать CC0. Для иных лицензий выполнить условия атрибуции. Проверять совместимость, память и качество на Android. Если публикация исходного файла не разрешена, не помещать его в публичный Git.
