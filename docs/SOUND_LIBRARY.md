# Библиотека звуков La Grilla (сборка 59)

Ядро записанных инструментов внутри IPA и полные паки по запросу. Всё — CC0 (общественное достояние), кроме сэмплов jRhodes3d (CC BY 4.0 на распространение сэмплов в приложении) и, с 65, Accurate-Salamander (CC BY 3.0); у CC BY в приложении указан автор. Лицензии относятся к самим сэмплам; музыка, которую делает человек, — его собственная, приложение не назначает ей лицензию. Документ собран из рецептов `scripts/instruments/recipes/`, таблиц `Resources/Instruments/core/*.json`, `manifest.json` и `packs.json`.

## Коротко

- **Ядро:** 66 инструментов, 8 наборов ударных и 10 текстур — всего банков: 84; ещё 17 инструментов есть только в паках. Плюс два инструмента сборки 58 (`piano-v2`, `steel-guitar`) остаются в `Resources/FactoryInstruments`: вместе 68 записанных инструментов.
- **Размер ядра:** 40,68 МБ банков и таблиц + 3,22 МБ превью = **43,90 МБ** (бюджет ≤ 60 МБ). IPA ≈ 58 МБ (сборка 58 ≈ 14 МБ). В памяти все банки вместе — 195,19 МБ Int16; песня берёт только свои.
- **Полные паки:** 20 (P01–P20), загрузка 1,11 ГБ, на iPhone после распаковки в Int16 — 6,45 ГБ. Самый большой — 183 МБ (предел 250 МБ).
- **Формат ядра:** моно, 32 кГц, AAC-LC 128 кбит/с, один `.m4a` на инструмент + таблица зон `LGS3` (`<id>.json`).
- **Формат паков:** несжатый ustar `.tar`; внутри `pack.json`, по инструменту `<id>.m4a` (стерео AAC 256 кбит/с, моно 128 кбит/с) и `<id>.json`, затем `LICENSES/`. Адрес: `https://packs-production-6306167c.up.railway.app/v1/<file>`, каталог — `/v1/packs.json`.

## Как устроено

### Ядро (`Resources/Instruments/`)

| Файл | Что внутри |
|---|---|
| `core/<id>.m4a` | Все зоны инструмента подряд, между ними 2 048 кадров тишины (чтобы перекрытие кодека не задевало соседа). |
| `core/<id>.json` | Таблица зон `LGS3`: `pitch, velocityTop, variant, kind, offset, frames, loopStart, loopEnd, tuneCents, gainDB` плюс `rate`, `channels`, `priming`, `flags`, источник и sha256 каждого исходного файла, уровень и замеры каждой зоны. |
| `previews/<id>.m4a` | Превью 4 с через ядро приложения (`lgs_lab render` линкует `GrillaKernel.cpp`), −16 LUFS, AAC 64 кбит/с моно. |
| `manifest.json` | По каждому банку: файлы, байты, sha256, `pcmSha256`, RAM, уровень, источник, лицензия, строка автора, sha256 всех исходных файлов, sha256 рецепта; эталон уровня; итоги. |
| `packs.json` | Каталог паков (тот же файл лежит на сервере паков). |
| `LICENSES/<collection>.txt` | Текст лицензии каждой коллекции на закреплённом коммите. |

- `offset` считает кадры декодированного потока **после** priming (ffmpeg и AudioToolbox оба учитывают edit list).
- Петли: зона кончается ровно на `loopEnd` (`loopEnd == frames`), поэтому правило LGS2 «петля = [loopStart, frames)» тоже верно. Точки петли рассчитаны под соглашение ядра: последние 256 кадров перед концом зоны смешиваются с `[loopStart, loopStart + 256)`, дальше игра идёт с `loopStart + 256`. Сам стык ещё и запечён равномощным кроссфейдом 120–200 мс. **Ядру v3 нужно сохранить 256-кадровое соглашение** — иначе петли придётся пересчитать.
- Флаги `LG_V3_*`: 1 — звучит после отпускания (без петель), 2 — Hermite, 4 — кит. Флаг 8 (стриминг) ставит установщик паков.
- `gainDB` зоны — подтяжка громкости (до +3 дБ), когда потолок пика PCM (−1 dBFS) не дал выставить уровень целиком; применяется ядром v3 во float. С 84 к ней прибавляется уровень из рецепта (`fileGain`, ниже); вместе не больше ±12 дБ.
- `tuneCents`: подстройка автора SFZ, а для папок без SFZ — измеренная YIN (если ошибка 3–30 центов).
  - Наборы Karoryfer (Swirly Drums, Gogodze) опускают всё на октаву (`<global> tune=-1200`) и поднимают обратно контроллером `tune_oncc` со значением по умолчанию 63. Подстройку по контроллерам конвейер не читает, поэтому в рецептах `kit-brushes`, `kit-lofi`, `kit-african` и `kit-cajon` у этих программ стоит `"tune": 1200`: пэды звучат на записанной высоте.
  - Панораму (`pan`) конвейер с 84 читает вместе с контроллерами: они стоят там, где их оставляет программа (`set_cc`) или рецепт (`parse.cc`). Если удар всё равно целиком остаётся в одном ухе, сборка останавливается. В паках `kit-african` и `kit-brushes` (кроме бочки), собранных раньше, удары лежат только в левом канале. Ядро приложения играет запись, которая звучит в одном канале, по центру и с той же громкостью (`placeVoice`), поэтому и установленные паки звучат верно без загрузки.
  - `build.py verify` не пропускает пэд набора с подстройкой больше 100 центов.
  - С 84 измерен каждый дубль. Поправки лежат в рецепте: `parse.fileTune` (центы по имени файла, прибавляются к подстройке автора), `parse.keycenter` (какая нота записана, если программа её не называет или считает октавы иначе), `parse.exclude` и `parse.layerExclude` (дубль не играет совсем или не играет в одном слое силы), `parse.fileGain` (уровень в дБ по образцу имени файла, если запись громче или тише соседних нот; `full.fileGain` — то же только для пака) и `layerFillDB` (на сколько тише звучит громкий дубль в мягком слое, если мягкого в источнике нет; не больше 12 дБ). `build.py retune` переносит их в готовые таблицы ядра, а с `--packs` — в новые версии паков, без исходников и без перекодирования, и записывает эти версии в `packs.json` репозитория. Повторный запуск ничего не меняет. Прежняя подстройка автора остаётся в строке как `libraryCents`.
  - `verify` и `check-packs` не пропускают ноту короче 0,05 с, файл, чьё имя называет другую ноту, чем `pitch`, и таблицу, которая расходится со своим рецептом в ноте, подстройке или уровне. `verify` не пропускает и банк, который весь звучит выше или ниже больше чем на 15 центов, а `check-packs` — дубль, который в паке играет другую ноту, чем в ядре, или дальше 10 центов от неё, и поправку для файла, которого нет (`verify` её не заметит: списка записей, которые есть лишь в паках, в репозитории нет, поэтому `check-packs` нужен перед каждой загрузкой). Чего они не видят: неверную подстройку дубля, которого нет ни в рецепте, ни в ядре (3 602 из 8 562 нот паков), и запись, которая тиха сама по себе. Если программа не говорит, какая нота записана, сборка останавливается и просит `parse.keycenter`. Тесты: `scripts/instruments/test_tuning.py`.

### Каталог в приложении

`build.py catalog` пишет `Packages/MusicDomain/Sources/MusicDomain/InstrumentCatalog+Generated.swift` — `InstrumentCatalog.generated: [InstrumentEntry]`, по строке `InstrumentEntry.generated(...)` на инструмент (контракт шага 0, типы — группа C): ядро (`CoreAsset`, папка `Instruments`, формат `LGS3`), полная версия (`PackRef`: id пака, слои, RR, релизы, размер на iPhone, зон, стерео), источник и лицензия (`SourceCredit`; строка автора — только у jRhodes3d), семейство, роли, программа GM (киты — программа GS: Standard 0, Room 8, Power 16, Brush 40, Orchestra 48), диапазон, артикуляции, жанры, запасной звук. Строки `piano-v2` и `steel-guitar` дают двум записям сборки 58 их полные версии. `Instruments.strings` (RU/EN): `instrument.<id>` — название, `instrument.<id>.tags` — слова поиска, `pad.<kit>.<pad>` — подписи пэдов.

### Как выбираются зоны

- **Ядро:** сетка через 2–4 полутона по диапазону (рецепт `core.step`), 1–3 слоя силы (`velocityTop` 88/127 или 60/104/127), 1 вариант (киты — до 3 RR), хвосты 1,5–5 с, у тянущихся звуков — петли. Если у ноты меньше слоёв, недостающий слой берётся у ближайшего слоя той же ноты. Банк не больше потолка яруса (hero 3,0 / standard 1,5 / looped 0,75 / kit 2,3 / percussion 1,1 МБ на диске).
- **Пак:** всё, что есть в источнике: каждая нота, все слои (до 8), все RR (до 16), релиз-сэмплы (`kind` 1), частота источника 44,1/48 кГц, стерео, если источник стерео (многомикрофонные киты сведены в стерео с панорамами SFZ).
- **Уровень:** один гейн на инструмент. Зона, которую играет сила 100 на опорной ноте, по K-взвешенной громкости первой секунды равна эталону — `piano-v2` C♯4, средний слой (-33.0 LUFS). Проверка через ядро (`verify --render`): та же нота силой 100 — в пределах ±1,5 дБ от `piano-v2`. Паки выставлены тем же способом, что и ядро.

## Ядро: список


### Клавишные

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `accordion` | Аккордеон (Accordion) | FreePats accordion | 47–82 | 1 × 1 | 11 | да | 0,18 | P03 |
| `harmonica` | Губная гармошка (Harmonica) | VCSL | 60–96 | 2 × 1 | 20 | да | 0,31 | P03 |
| `harpsichord` | Клавесин (Harpsichord) | VCSL | 29–87 | 1 × 1 | 20 | — | 0,47 | P03 |
| `grand-steinway` | Концертный рояль (Concert grand) | VCSL | 21–107 | 3 × 1 | 87 | — | 2,76 | P01 |
| `upright-piano` | Пианино (Upright piano) | VCSL | 21–108 | 2 × 1 | 60 | — | 1,35 | P02 |
| `honky-tonk` | Расстроенное пианино (Honky-tonk piano) | FreePats honky tonk | 21–108 | 1 × 1 | 31 | — | 0,75 | P02 |
| `organ-church` | Церковный орган (Church organ) | VCSL | 36–96 | 2 × 1 | 42 | да | 0,74 | P03 |
| `organ-drawbar` | Электроорган (Drawbar organ) | FreePats drawbar organ | 36–96 | 1 × 1 | 16 | да | 0,27 | P03 |
| `rhodes` | Электропиано Rhodes (Rhodes electric piano) | jRhodes3d | 28–99 | 3 × 1 | 45 | — | 1,16 | P20 |

### Гитары

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `electric-overdrive` | Гитара с перегрузом (Overdrive guitar) | FreePats guitar dist | 36–85 | 2 × 1 | 34 | — | 0,74 | P05 |
| `archtop-guitar` | Гитара-архтоп (Archtop guitar) | Karoryfer shinyguitar | 37–84 | 3 × 1 | 48 | — | 1,07 | P05 |
| `electric-muted` | Глушёная электрогитара (Muted electric guitar) | Karoryfer black and green | 40–86 | 1 × 1 | 17 | — | 0,14 | P05 |
| `nylon-guitar-v2` | Нейлоновая гитара (Nylon guitar) | Meta Open Sound | 40–83 | 3 × 1 | 48 | — | 1,14 | P04 |
| `electric-clean` | Чистая электрогитара (Clean electric guitar) | Karoryfer emilyguitar | 40–86 | 3 × 1 | 48 | — | 1,04 | P05 |

### Басы

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `bass-finger` | Бас пальцами (Finger bass) | Karoryfer growlybass | 28–57 | 3 × 1 | 33 | — | 0,69 | P06 |
| `bass-flatwound` | Бас с плоской навивкой (Flatwound bass) | Karoryfer swagbass | 28–67 | 3 × 1 | 45 | — | 0,92 | P06 |
| `bass-vintage` | Винтажный бас (Vintage bass) | Karoryfer fashionbass | 28–69 | 3 × 1 | 45 | — | 0,87 | P06 |
| `upright-pizz` | Контрабас пиццикато (Upright bass) | Karoryfer meatbass | 28–62 | 3 × 1 | 36 | — | 0,62 | P06 |

### Струнные

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `violas` | Альты (Violas) | VSCO 2 CE | 48–88 | 2 × 1 | 24 | да | 0,40 | P07 |
| `cellos` | Виолончели (Cellos) | VSCO 2 CE | 36–76 | 2 × 1 | 26 | да | 0,44 | P07 |
| `cello-solo` | Виолончель соло (Solo cello) | Karoryfer bigcat cello | 45–84 | 2 × 1 | 26 | да | 0,43 | P07 |
| `contrabass` | Контрабас (оркестр) (Contrabass) | VSCO 2 CE | 28–62 | 2 × 1 | 22 | да | 0,36 | P07 |
| `upright-arco` | Контрабас смычком (Bowed double bass) | Karoryfer meatbass | 28–67 | 2 × 1 | 30 | да | 0,61 | P06 |
| `violin-solo-pizz` | Скрипка пиццикато (Solo violin pizzicato) | VSCO 2 CE | 55–96 | 1 × 1 | 10 | — | 0,09 | P07 |
| `violin-solo` | Скрипка соло (Solo violin) | VSCO 2 CE | 55–99 | 1 × 1 | 11 | да | 0,19 | P07 |
| `violins` | Скрипки (Violins) | VSCO 2 CE | 55–89 | 2 × 1 | 20 | да | 0,32 | P07 |
| `strings-pizz` | Струнные пиццикато (Pizzicato strings) | VSCO 2 CE | 36–89 | 2 × 1 | 30 | — | 0,27 | P07 |
| `strings-spiccato` | Струнные спиккато (Spiccato strings) | VSCO 2 CE | 36–89 | 2 × 2 | 64 | — | 0,39 | P07 |
| `strings-tremolo` | Струнные тремоло (Tremolo strings) | VSCO 2 CE | 36–90 | 2 × 1 | 20 | да | 0,35 | P07 |
| `strings-ensemble` | Струнный ансамбль (String ensemble) | VSCO 2 CE | 36–89 | 2 × 1 | 32 | да | 0,63 | P07 |

### Медные

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `french-horn` | Валторна (French horn) | VSCO 2 CE | 34–77 | 2 × 1 | 22 | да | 0,34 | P08 |
| `brass-section` | Медная секция (Brass section) | VSCO 2 CE | 36–86 | 2 × 1 | 30 | да | 0,51 | P08 |
| `trombone` | Тромбон (Trombone) | VSCO 2 CE | 34–68 | 2 × 1 | 18 | да | 0,32 | P08 |
| `trumpet` | Труба (Trumpet) | VSCO 2 CE | 54–86 | 2 × 1 | 20 | да | 0,31 | P08 |
| `trumpet-muted` | Труба с сурдиной (Muted trumpet) | VSCO 2 CE | 55–84 | 2 × 1 | 16 | да | 0,23 | P08 |
| `trumpet-staccato` | Труба стаккато (Trumpet staccato) | VSCO 2 CE | 54–86 | 2 × 1 | 20 | — | 0,13 | P08 |
| `tuba` | Туба (Tuba) | Karoryfer war tuba | 28–58 | 1 × 1 | 10 | да | 0,34 | P08 |

### Деревянные

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `sax-alto` | Альт-саксофон (Alto sax) | Karoryfer weresax | 49–81 | 2 × 1 | 24 | да | 0,39 | P09 |
| `sax-baritone` | Баритон-саксофон (Baritone sax) | Karoryfer bear sax | 36–69 | 2 × 1 | 24 | да | 0,64 | P09 |
| `recorder` | Блокфлейта (Recorder) | VCSL | 65–91 | 1 × 1 | 9 | да | 0,14 | P09 |
| `oboe` | Гобой (Oboe) | VSCO 2 CE | 58–91 | 1 × 1 | 9 | да | 0,15 | P09 |
| `clarinet` | Кларнет (Clarinet) | VSCO 2 CE | 50–91 | 2 × 1 | 22 | да | 0,32 | P09 |
| `ocarina` | Окарина (Ocarina) | VCSL | 66–81 | 1 × 1 | 6 | да | 0,09 | P09 |
| `piccolo` | Пикколо (Piccolo) | VSCO 2 CE | 75–107 | 1 × 1 | 5 | да | 0,08 | P09 |
| `sax-tenor` | Тенор-саксофон (Tenor sax) | VCSL | 44–76 | 2 × 1 | 24 | да | 0,37 | P09 |
| `bassoon` | Фагот (Bassoon) | VSCO 2 CE | 34–72 | 1 × 1 | 12 | да | 0,19 | P09 |
| `concert-flute` | Флейта (Flute) | VSCO 2 CE | 60–96 | 1 × 1 | 10 | да | 0,16 | P09 |

### Малеты и колокола

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `balafon` | Балафон (Balafon) | VCSL | 58–84 | 1 × 1 | 5 | — | 0,05 | P10 |
| `vibes` | Вибрафон (Vibraphone) | VCSL | 53–89 | 2 × 1 | 22 | — | 0,60 | P10 |
| `glockenspiel` | Глокеншпиль (Glockenspiel) | VCSL | 79–108 | 2 × 1 | 14 | — | 0,26 | P10 |
| `xylophone` | Ксилофон (Xylophone) | VCSL | 65–108 | 2 × 1 | 16 | — | 0,14 | P10 |
| `timpani` | Литавры (Timpani) | VCSL | 38–60 | 3 × 1 | 15 | — | 0,48 | P12 |
| `concert-marimba` | Маримба (Marimba) | VCSL | 45–96 | 3 × 1 | 27 | — | 0,36 | P10 |
| `hand-chimes` | Ручные колокольчики (Hand chimes) | VCSL | 57–96 | 1 × 1 | 14 | — | 0,39 | P10 |
| `tubular-bells` | Трубчатые колокола (Tubular bells) | VCSL | 60–77 | 2 × 1 | 14 | — | 0,50 | P10 |

### Арфы и щипковые

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `banjo` | Банджо (Banjo) | ganjo | 39–74 | 1 × 1 | 13 | — | 0,14 | P11 |
| `folk-harp` | Кельтская арфа (Folk harp) | VCSL | 36–95 | 2 × 1 | 40 | — | 0,81 | P11 |
| `concert-harp` | Концертная арфа (Concert harp) | VCSL | 25–103 | 2 × 1 | 46 | — | 0,94 | P11 |
| `psaltery` | Псалтерий (Psaltery) | VCSL | 67–88 | 1 × 1 | 8 | — | 0,16 | P11 |
| `strumstick` | Страмстик (Strumstick) | VCSL | 50–81 | 2 × 1 | 22 | — | 0,39 | P11 |
| `ukulele` | Укулеле (Ukulele) | FreePats ukulele | 58–86 | 1 × 1 | 12 | — | 0,25 | P11 |

### Инструменты мира

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `dan-tranh` | Дан чань (Đàn tranh) | VCSL | 47–86 | 2 × 1 | 26 | — | 0,47 | P11 |
| `didgeridoo` | Диджериду (Didgeridoo) | VCSL | 31–43 | 1 × 3 | 3 | да | 0,08 | P11 |
| `kalimba` | Калимба (Kalimba) | VCSL | 56–81 | 1 × 1 | 9 | — | 0,17 | P11 |
| `mbira` | Мбира (Mbira) | VCSL | 43–79 | 1 × 1 | 13 | — | 0,31 | P11 |
| `hang` | Ханг (Hang drum) | FreePats hang | 57–74 | 1 × 2 | 18 | — | 0,49 | P11 |

### Установки

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `kit-rock` | Большая рок-установка (Big rock kit) | Karoryfer big rusty | 0–15 | 3 × 3 | 99 | — | 1,61 | P17 |
| `kit-brushes` | Джазовые щётки (Jazz brushes) | Karoryfer swirly drums | 0–15 | 3 × 3 | 99 | — | 1,54 | P16 |
| `kit-lofi` | Лоу-фай установка (Lo-fi kit) | Karoryfer gogodze 2 | 0–15 | 3 × 3 | 72 | — | 0,81 | P18 |
| `kit-studio` | Студийная акустика (Studio acoustic kit) | virtuosity drums | 0–15 | 3 × 3 | 114 | — | 1,59 | P15 |

### Перкуссия

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `kit-african` | Африканские барабаны (African drums) | Karoryfer gogodze 1, Karoryfer swirly drums | 0–15 | 2 × 2 | 32 | — | 0,29 | P14 |
| `kit-cajon` | Кахон (Cajón kit) | Karoryfer gogodze 1, VCSL | 0–15 | 2 × 2 | 28 | — | 0,23 | P14 |
| `kit-orchestral` | Оркестровая перкуссия (Orchestral percussion) | VCSL | 0–15 | 2 × 1 | 24 | — | 0,40 | P12 |
| `kit-hand-percussion` | Ручная перкуссия (Hand percussion) | VCSL | 0–15 | 2 × 2 | 48 | — | 0,38 | P14 |

### Текстуры

| id | Название | Источник | Диапазон | Слои × RR | Зон | Петли | МБ | Пак |
|---|---|---|---|---|---|---|---|---|
| `tex-sleigh-bells` | Бубенцы (Sleigh bells) | VCSL | 58–64 | 1 × 1 | 3 | — | 0,08 | P19 |
| `tex-bowed-vibes` | Вибрафон смычком (Bowed vibraphone) | VCSL | 53–89 | 1 × 1 | 5 | да | 0,11 | P19 |
| `tex-glock-gliss` | Глиссандо глокеншпиля (Glockenspiel glissando) | VSCO 2 CE | 58–66 | 1 × 1 | 3 | — | 0,08 | P19 |
| `tex-bell-tree` | Колокольное дерево (Bell tree) | VCSL | 58–70 | 1 × 1 | 5 | — | 0,14 | P19 |
| `tex-nepalese-bells` | Непальские колокольчики (Nepalese bells) | VCSL | 58–66 | 1 × 1 | 3 | — | 0,06 | P19 |
| `tex-ocean-drum` | Океан-драм (Ocean drum) | VCSL | 60–66 | 1 × 1 | 2 | — | 0,10 | P19 |
| `tex-wine-glasses` | Поющие бокалы (Singing glasses) | VCSL | 72–84 | 1 × 1 | 3 | да | 0,07 | P19 |
| `tex-gong` | Там-там (Tam-tam) | VCSL | 46–50 | 2 × 1 | 2 | — | 0,09 | P19 |
| `tex-bowed-cymbal` | Тарелка смычком (Bowed cymbal) | VCSL | 58–68 | 1 × 1 | 4 | — | 0,15 | P19 |
| `tex-flexatone` | Флексатон (Flexatone) | VCSL | 58–66 | 1 × 1 | 4 | — | 0,14 | P19 |

### Пэды наборов ударных

Пэды 0–15 — как в `Compiler.padNames` (Kick, Snare, Closed hat, Open hat, Clap, Rim, Low/Mid/High tom, Crash, Ride, Tambourine, Cowbell, Clave, Shaker, Perc). Набор занимает только перечисленные пэды; остальные играют свои сэмплы дорожки.

- **Большая рок-установка** (`kit-rock`): 0 Бочка, 1 Малый, 2 Закрытый хэт, 3 Открытый хэт, 5 Кросс-стик, 6 Низкий том, 7 Средний том, 8 Высокий том, 9 Крэш, 10 Райд, 15 Купол райда. Чок: [[2, 3]].
- **Джазовые щётки** (`kit-brushes`): 0 Бочка, 1 Малый, 2 Закрытый хэт, 3 Открытый хэт, 5 Край малого, 6 Низкий том, 7 Средний том, 8 Высокий том, 9 Крэш, 10 Райд, 12 Ковбелл, 15 Щётка по кругу. Чок: [[2, 3]].
- **Лоу-фай установка** (`kit-lofi`): 0 Бочка, 1 Малый, 2 Закрытый хэт, 3 Открытый хэт, 5 Сайд-стик, 6 Низкий том, 7 Средний том, 8 Высокий том. Чок: [[2, 3]].
- **Студийная акустика** (`kit-studio`): 0 Бочка, 1 Малый, 2 Закрытый хэт, 3 Открытый хэт, 5 Римшот, 6 Низкий том, 8 Высокий том, 9 Крэш, 10 Райд, 11 Тамбурин, 12 Ковбелл, 13 Клавес, 14 Шейкер, 15 Купол райда. Чок: [[2, 3]].
- **Африканские барабаны** (`kit-african`): 0 Бобобо · бас, 1 Бобобо · тенор, 6 Бобобо · тенор коротко, 7 Бобобо · дискант, 8 Бобобо · дискант коротко, 9 Дарбука, 10 Джембе, 15 Бобобо · дискант 2.
- **Кахон** (`kit-cajon`): 0 Кахон · бас, 1 Кахон · шлепок, 2 Кахон · пальцы, 4 Кахон · призрачный, 5 Кахон · край, 6 Кахон · бас правой, 11 Тамбурин, 14 Шейкер.
- **Оркестровая перкуссия** (`kit-orchestral`): 0 Большой барабан, 1 Малый барабан, 2 Треугольник, 3 Подвесная тарелка, 5 Малый без струн, 6 Низкий том, 8 Высокий том, 9 Парные тарелки, 10 Гонг, 11 Тамбурин, 12 Бубенцы, 13 Вудблок, 14 Трещотка, 15 Хлопушка.
- **Ручная перкуссия** (`kit-hand-percussion`): 0 Тумба, 1 Конга, 2 Малый шейкер, 3 Тамбурин, 4 Хлопок, 5 Вудблок, 6 Низкий бонго, 7 Кинто, 8 Высокий бонго, 9 Треугольник, 10 Агого, 11 Гуиро, 12 Ковбелл, 13 Клавес, 14 Большой шейкер, 15 Кабаса.

## Полные паки

| Код | id | Файл | Загрузка, МБ | На iPhone, МБ | Инструменты | sha256 |
|---|---|---|---|---|---|---|
| P01 | `steinway-full` | `steinway-full-v1.tar` | 51.2 | 310 | grand-steinway | `a598a4962018d27e3d332e1125bcba183d6fb0cd102d70a8403bcfc102da257c` |
| P02 | `pianos-full` | `pianos-full-v1.tar` | 183.3 | 1088 | piano-v2, upright-piano, honky-tonk, grand-kawai, upright-yamaha | `31a65ae88381ca25e444916c2a0752ff1155002e5cd845379d748c730e7e7afa` |
| P03 | `keys-full` | `keys-full-v1.tar` | 67.2 | 383 | harpsichord, organ-church, organ-drawbar, harmonica, accordion, harpsichord-flemish, harpsichord-english, harpsichord-italian, organ-renaissance, fm-piano-tx81z, clavisynth-tx81z | `24a0286c0da527878274de7633dae8b33b98d7f854021bff9de8a66fc1cdbf2d` |
| P04 | `acoustic-guitars-full` | `acoustic-guitars-full-v1.tar` | 148.2 | 870 | steel-guitar, nylon-guitar-v2 | `254717e64da3c9b483714ecf02a9a980f1f57cc9461dbdc2233f52af78fd262f` |
| P05 | `electric-guitars-full` | `electric-guitars-full-v1.tar` | 159.2 | 917 | electric-clean, electric-muted, electric-overdrive, archtop-guitar, hollowbody-guitar, electric-di | `1f1270597c2318136b793f7de4de5eadc19b623f16d74bc931643952a8b905c1` |
| P06 | `basses-full` | `basses-full-v1.tar` | 81.0 | 441 | bass-finger, bass-flatwound, bass-vintage, upright-pizz, upright-arco | `c7479ccac4cb6b7bbfc884dca9ee941f5629ca239c08a92d44002456a4cc43b0` |
| P07 | `strings-full` | `strings-full-v1.tar` | 72.3 | 409 | violins, violas, cellos, contrabass, strings-ensemble, strings-pizz, strings-tremolo, strings-spiccato, violin-solo, violin-solo-pizz, cello-solo | `f70f629a997b279cdcbd822156db44b1b4a3aa49ac2b85050f57a4b6d2c407f2` |
| P08 | `brass-full` | `brass-full-v1.tar` | 38.8 | 222 | trumpet, trumpet-staccato, trumpet-muted, trombone, french-horn, brass-section, tuba | `dd0c29c2b9673cc8cbbe87156fcb4f57c7ddf06eb81e44482dfbcb538576aef6` |
| P09 | `woodwinds-full` | `woodwinds-full-v1.tar` | 76.5 | 430 | concert-flute, piccolo, clarinet, oboe, bassoon, sax-alto, sax-tenor, sax-baritone, recorder, ocarina, saxello, recorder-soprano, recorder-tenor, recorder-bass | `d0cc43b0b5e42db01d297bacdb4a62a117b14014b87bbd995cd74b8584bc2bc7` |
| P10 | `mallets-full` | `mallets-full-v1.tar` | 23.8 | 141 | concert-marimba, vibes, xylophone, glockenspiel, tubular-bells, hand-chimes, balafon | `85e861114aec5a18c85f77d53e5f59f6f74f9e1af1939c851463d979e74cb6e5` |
| P11 | `world-full` | `world-full-v1.tar` | 53.6 | 314 | concert-harp, folk-harp, psaltery, strumstick, kalimba, mbira, hang, dan-tranh, didgeridoo, ukulele, banjo, kalimba-tanzania, nyunga-nyunga, psaltery-bowed | `391166a398d39ef17d3ca9ddf02add6180d49c89a7870c3adefe84bc8a41fec2` |
| P12 | `orchestral-percussion-full` | `orchestral-percussion-full-v1.tar` | 12.6 | 72 | timpani, kit-orchestral | `ce04bf4211c8d3106e0922c6adde9eeb224778ceab18b556275f173daf86bf35` |
| P13 | `metal-full` | `metal-full-v1.tar` | 4.3 | 25 | tex-gong, tex-bowed-cymbal, tex-bell-tree, tex-sleigh-bells, tex-flexatone | `cecc1698046fe8232f98cf7f7f1c256efb0de6ac971d4774f5298c1b188aa7ce` |
| P14 | `percussion-full` | `percussion-full-v1.tar` | 9.8 | 58 | kit-hand-percussion, kit-cajon, kit-african | `42153e6848a03bb2a294fb258bfd4d1888aff249424dc8bcee16647d4a0f1b6e` |
| P15 | `kit-studio-full` | `kit-studio-full-v1.tar` | 18.8 | 111 | kit-studio | `f2ca67abb18ee2a4efff745f5f080ebc3d74687400397bf24d8e366d3e5a0a4b` |
| P16 | `kit-brushes-full` | `kit-brushes-full-v1.tar` | 36.0 | 227 | kit-brushes | `835ce0206124720763b79ddaa02c18e4db9ee87cfe6b44344bb8797a8b548f6a` |
| P17 | `kit-rock-full` | `kit-rock-full-v1.tar` | 34.2 | 198 | kit-rock | `61738a2333c05ab02ae68cdb96f3a7b40c45462eed48e8ca334d1ca475846d53` |
| P18 | `kit-lofi-full` | `kit-lofi-full-v1.tar` | 6.9 | 41 | kit-lofi | `632affbe70d8f9ec6f7cb3e5aaca00b74d0ce8887dfc727b518416531a13b346` |
| P19 | `textures-full` | `textures-full-v1.tar` | 5.6 | 32 | tex-wine-glasses, tex-ocean-drum, tex-bowed-vibes, tex-nepalese-bells, tex-glock-gliss | `04dc79052498ddfdd67a273184516c30b767f62c49d1af3984b234b1f55e81e1` |
| P20 | `rhodes-full` | `rhodes-full-v1.tar` | 26.3 | 158 | rhodes | `c4e85451747ecef47efa432e0bc64e519367a2ed2be8bcc38e9277af6714cd6d` |
| P21 | `salamander-grand-full` | `salamander-grand-full-v1.tar` | 57.3 | 420 | grand-salamander | `e6b504a142a5284d1d0af6ea2fc80f649ab1804832e0fda30ae103c0735c64e3` |
| P22 | `black-and-blue-basses-full` | `black-and-blue-basses-full-v1.tar` | 74.4 | 524 | bass-fivestring, bass-pick | `0f4efbcf97e1041c0e3f2a198f2892bc0e956b48f7e351d8fcda8803d32efaf3` |
| P23 | `clean-amp-guitar-full` | `clean-amp-guitar-full-v1.tar` | 31.3 | 220 | electric-clean-amp | `440242cf6949336d7ef083e6af49c67a22f798e8120b3e146af2864d1271f7df` |
| P24 | `steel-pan-full` | `steel-pan-full-v1.tar` | 22.6 | 122 | steel-pan | `a49c9d2ce931a6f08b0619532137296cdd7e663aab3b42d0e798017d959bb4fc` |

### Сборка 65: стерео без потерь (P21–P24)

Четыре новых пака — FLAC 16 бит на частоте источника, стерео там, где источник стерео; `minAppBuild` 65, поэтому сборки 59–64 их не ставят. Формат пака прежний: путь FLAC (`lg_pack_decode`, dr_flac) есть в приложении со сборки 59. Для FLAC в `pack.json` и таблице зон есть `pcmSha256`: sha256 всех зон в порядке таблицы (Int16 LE, чередование каналов). Установщик сверяет его с кэшем `.lgs3`, который написал декодер. Зоны подгоняются под пределы ядра до склейки, поток без праймера и без пауз. Это **новые id**: старые инструменты и паки не тронуты, сохранённые песни играют то же, что и раньше. Новый звук выбирается в браузере.

| id | Было (ближайший) | Стало | Слои × RR | Зон (релизы) | Ноты | Стерео side/mid | Загрузка / на iPhone, МБ |
|---|---|---|---|---|---|---|---|
| `grand-salamander` | `grand-steinway`: AAC 256k стерео 44,1k, 3 × 1, 193 зоны, −4,0 дБ, 51 / 310 | FLAC стерео 48k, каждый второй из 16 слоёв источника, хвосты до 10 с | 8 × 1 | 309 (69) | 30, через малую терцию | −2,5 дБ | 57 / 420 |
| `bass-fivestring` | `bass-finger`: AAC 128k моно 44,1k, 4 × 4, 208 зон, 13 нот, 20 / 110 | FLAC моно 44,1k (источник моно, DI) | 4 × 4 | 840 (168) | каждый полутон 23–64 | моно | 42 / 307 |
| `bass-pick` | `bass-vintage`: AAC 128k моно, 5 × 3, 255 зон, 17 нот | FLAC моно 44,1k | 2 × 8 | 492 | 41 | моно | 32 / 217 |
| `electric-clean-amp` | `electric-clean`: AAC 128k моно 44,1k, 4 × 5, 221 зона, 19 нот | FLAC стерео 48k | 2 × 4 | 120 | 19 (сетка 2–4 полутона, как в источнике) | −8,9 дБ | 31 / 220 |
| `steel-pan` | не было (синоним `concert-marimba`) | FLAC стерео 44,1k | 5 × 6 | 402 | 24 (60–83) | −10,8 дБ | 23 / 122 |

Замеры — `scripts/instruments/probe_packs.py` (установка и рендер через ядро на Linux: `Tools/InstrumentLab/pack_probe.cpp`). Пока ядро сводит стерео-зону в среднее L и R; ширину (side) включит группа ядра (`lg_track_realism`, width > 0).

Не пересобраны: `piano-v2`, `steel-guitar`, `nylon-guitar-v2` (WAV-релизы Meta Open Sound не скачались: прокси отказал в списке релизов GitHub), `electric-overdrive` (уже стерео 48k, все слои и RR источника), струнные, медь, саксофоны, флейта, кларнет, малеты (уже стерео AAC со всеми слоями VSCO 2 CE / VCSL; выигрыш был бы только в кодеке и хвостах).

### Только в паках

Эти инструменты есть только полной версией (ядра нет): в браузере — «Скачать, чтобы играть», превью 4 с есть в `Resources/Instruments/previews/`. В пак также входят полные версии `piano-v2` (P02) и `steel-guitar` (P04) сборки 58.

| id | Название | Источник | Пак | Слои × RR | Зон |
|---|---|---|---|---|---|
| `upright-yamaha` | Пианино Yamaha (Yamaha upright) | VCSL | P02 | 3 × 2 | 71 |
| `grand-kawai` | Рояль Kawai (Kawai grand) | VCSL | P02 | 4 × 1 | 210 |
| `fm-piano-tx81z` | FM-пиано (TX81Z) (FM piano (TX81Z)) | VCSL | P03 | 3 × 1 | 60 |
| `harpsichord-english` | Английский клавесин (English harpsichord) | VCSL | P03 | 1 × 1 | 56 |
| `harpsichord-italian` | Итальянский клавесин (Italian harpsichord) | VCSL | P03 | 1 × 1 | 63 |
| `clavisynth-tx81z` | Клависинт (TX81Z) (Clavisynth (TX81Z)) | VCSL | P03 | 3 × 1 | 51 |
| `organ-renaissance` | Ренессансный орган (Renaissance organ) | VCSL | P03 | 1 × 1 | 27 |
| `harpsichord-flemish` | Фламандский клавесин (Flemish harpsichord) | VCSL | P03 | 1 × 1 | 56 |
| `hollowbody-guitar` | Полуакустическая гитара (Hollowbody guitar) | Karoryfer black and green | P05 | 3 × 4 | 688 |
| `electric-di` | Электрогитара (DI) (Electric guitar (DI)) | FreePats guitar direct | P05 | 2 × 4 | 120 |
| `recorder-bass` | Басовая блокфлейта (Bass recorder) | VCSL | P09 | 1 × 1 | 12 |
| `saxello` | Саксэлло (Saxello) | VCSL | P09 | 2 × 1 | 16 |
| `recorder-soprano` | Сопрановая блокфлейта (Soprano recorder) | VCSL | P09 | 1 × 1 | 13 |
| `recorder-tenor` | Теноровая блокфлейта (Tenor recorder) | VCSL | P09 | 1 × 1 | 13 |
| `kalimba-tanzania` | Калимба (Танзания) (Tanzanian kalimba) | VCSL | P11 | 1 × 2 | 24 |
| `nyunga-nyunga` | Ньюнга-ньюнга (Nyunga nyunga) | VCSL | P11 | 1 × 2 | 19 |
| `psaltery-bowed` | Смычковый псалтерий (Bowed psaltery) | VCSL | P11 | 1 × 1 | 11 |
| `grand-salamander` | Рояль Salamander (Salamander grand) | Accurate-Salamander | P21 | 8 × 1 | 309 |
| `bass-fivestring` | 5-струнный бас (пальцы) (5-string finger bass) | Karoryfer black and blue | P22 | 4 × 4 | 840 |
| `bass-pick` | Бас медиатором (Pick bass) | Karoryfer black and blue | P22 | 2 × 8 | 492 |
| `electric-clean-amp` | Чистая гитара (усилитель) (Clean amp guitar) | FreePats guitar clean | P23 | 2 × 4 | 120 |
| `steel-pan` | Стил-пэн (Steel pan) | jSteelDrum | P24 | 5 × 6 | 402 |

**Контейнер для установщика (группа P).** Один пак — один несжатый POSIX ustar `.tar` с плоскими именами (только `LICENSES/` — подпапка). Первым идёт `pack.json`: `id`, `code`, `version`, `title {en, ru}`, `minAppBuild` (59), `instruments` (`id`, `file`, `zonesFile`, `rate`, `channels`, `layers`, `roundRobin`, `zones`, `releaseZones`, `installBytes`, `downloadBytes`), `files` (`path`, `bytes`, `sha256` каждого файла), `licences`, `credits`, `downloadBytes`, `installBytes`. Метаданные tar фиксированы (mtime 0, uid/gid 0), поэтому пересборка даёт тот же sha256. Разбор: 512-байтовые заголовки ustar, имя — байты 0…99 (+ префикс 345…499), размер — восьмеричный в 124…135, тип `0`; данные выровнены по 512. Порядок проверки: sha256 всего файла из `packs.json` → разбор → sha256 каждого файла из `pack.json` → декодирование AAC в Int16-кэш `.lgs3` по таблице зон (та же схема, что в ядре; `channels` 2 — стерео).

**`packs.json`** (сервер и `Resources/Instruments/packs.json` — один и тот же файл): `baseURL`, `container`, `minAppBuild`, `packs[]` (`id`, `code`, `version`, `title`, `file`, `url`, `bytes`, `sha256`, `manifestSha256` — sha256 `pack.json`, `installBytes`, `instruments[]`, `licences`, `credits`), `totals`. Загрузка на сервер — `scripts/instruments/upload_packs.py` (PUT с basic auth, пароль только из переменной окружения, проверка `?hash`, `packs.json` последним).

## Источники и лицензии

Каждая коллекция скачивается на закреплённом коммите вне репозитория (`/home/user/sound-sources/<id>@<commit>/`), лицензия проверяется по тексту файла `LICENSE` на этом коммите (строка-маркер в `sources.json`), sha256 каждого файла пишется при скачивании; `sources.lock.json` хранит доказательство лицензии и хэш списка файлов.

| Коллекция | Лицензия | Коммит | Файлов | МБ | Где используется |
|---|---|---|---|---|---|
| [FreePats accordion](https://freepats.zenvoid.org/Organ/accordion.html) | CC0-1.0 | `d70d16456fd9` | 38 | 5 | `accordion` |
| [FreePats bass yr](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-bass.html) | CC0-1.0 | `8dcb7ea9116f` | 29 | 6 | скачана, не используется |
| [FreePats drawbar organ](https://freepats.zenvoid.org/Organ/electric-organ.html) | CC0-1.0 | `20190712` | 18 | 7 | `organ-drawbar` |
| [FreePats guitar clean](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-guitar.html) | CC0-1.0 | `192cf0d9bf2c` | 140 | 133 | `electric-clean-amp` |
| [FreePats guitar direct](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-guitar.html) | CC0-1.0 | `4c1d54601836` | 126 | 330 | `electric-di` |
| [FreePats guitar dist](https://freepats.zenvoid.org/ElectricGuitar/distorted-electric-guitar.html) | CC0-1.0 | `bbae17f0ad16` | 126 | 315 | `electric-overdrive` |
| [FreePats hang](https://freepats.zenvoid.org/ChromaticPercussion/hang.html) | CC0-1.0 | `fdeca2ec981a` | 55 | 14 | `hang` |
| [FreePats honky tonk](https://freepats.zenvoid.org/Piano/honky-tonk-piano.html) | CC0-1.0 | `9707673c65d8` | 106 | 41 | `honky-tonk` |
| [FreePats ukulele](https://freepats.zenvoid.org/GuitarFamily/ukulele.html) | CC0-1.0 | `86d345f6f7b7` | 18 | 3 | `ukulele` |
| [ganjo](https://github.com/sfzinstruments/ganjo) | CC0-1.0 | `ccff5cd5cd3b` | 66 | 26 | `banjo` |
| [Accurate-Salamander v6.2e](https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/) (48 kHz, 24 бит, FLAC) | CC-BY-3.0 | `v6.2e` | 717 | 795 | `grand-salamander` |
| [jSteelDrum](https://github.com/sfzinstruments/jlearman.SteelDrum) | Unlicense | `dc15a36ad69a` | 378 | 43 | `steel-pan` |
| [jRhodes3d](https://github.com/sfzinstruments/jlearman.jRhodes3d) | CC-BY-4.0 | `4508215a0ec6` | 219 | 97 | `rhodes` |
| [Karoryfer bear sax](https://shop.karoryfer.com/pages/free-bear-sax) | CC0-1.0 | `7abb3c652525` | 831 | 145 | `sax-baritone` |
| [Karoryfer big rusty](https://karoryfer-samples.myshopify.com/pages/free-big-rusty-drums) | CC0-1.0 | `f07ce00df34a` | 4872 | 731 | `kit-rock` |
| [Karoryfer bigcat cello](https://shop.karoryfer.com/pages/free-karoryfer-x-bigcat-cello) | CC0-1.0 | `6fd75fbfc1db` | 535 | 145 | `cello-solo` |
| [Karoryfer black and blue](https://github.com/sfzinstruments/karoryfer.black-and-blue-basses) | CC0-1.0 | `6e7d674cdb41` | 1397 | 804 | `bass-fivestring`, `bass-pick` |
| [Karoryfer black and green](https://shop.karoryfer.com/pages/free-black-and-green-guitars) | CC0-1.0 | `b3b3249d37dc` | 1884 | 581 | `electric-muted`, `hollowbody-guitar` |
| [Karoryfer emilyguitar](https://shop.karoryfer.com/pages/free-emilyguitar) | CC0-1.0 | `b4920dc662fd` | 331 | 126 | `electric-clean` |
| [Karoryfer fashionbass](https://shop.karoryfer.com/pages/free-fashionbass) | CC0-1.0 | `0703973b300a` | 432 | 345 | `bass-vintage` |
| [Karoryfer frankensnare](https://karoryfer-samples.myshopify.com/pages/free-frankensnare) | CC0-1.0 | `9151c2d79fcb` | 4058 | 436 | скачана, не используется |
| [Karoryfer gogodze 1](https://shop.karoryfer.com/pages/free-gogodze-phu-vol-i) | CC0-1.0 | `7452f62060cd` | 580 | 93 | `kit-african`, `kit-cajon` |
| [Karoryfer gogodze 2](https://shop.karoryfer.com/pages/free-gogodze-phu-vol-ii) | CC0-1.0 | `69a0274cdc39` | 1834 | 494 | `kit-lofi` |
| [Karoryfer growlybass](https://shop.karoryfer.com/) | CC0-1.0 | `4f483268fc66` | 389 | 191 | `bass-finger` |
| [Karoryfer meatbass](https://shop.karoryfer.com/pages/free-meatbass) | CC0-1.0 | `ac9e859564bd` | 587 | 296 | `upright-arco`, `upright-pizz` |
| [Karoryfer shinyguitar](https://shop.karoryfer.com/pages/free-shinyguitar) | CC0-1.0 | `57243cca8527` | 871 | 460 | `archtop-guitar` |
| [Karoryfer swagbass](https://shop.karoryfer.com/pages/free-swagbass) | CC0-1.0 | `9d10fcae71af` | 348 | 174 | `bass-flatwound` |
| [Karoryfer swirly drums](https://karoryfer-samples.myshopify.com/pages/free-swirly-drums) | CC0-1.0 | `c40dafe0011c` | 5103 | 1827 | `kit-african`, `kit-brushes` |
| [Karoryfer war tuba](https://shop.karoryfer.com/pages/free-war-tuba) | CC0-1.0 | `5b62dd6ef6b0` | 1552 | 140 | `tuba` |
| [Karoryfer weresax](https://shop.karoryfer.com/pages/free-weresax) | CC0-1.0 | `a4d756b21d2a` | 302 | 204 | `sax-alto` |
| [Meta Open Sound](https://github.com/facebookincubator/Meta-open-sound) | CC0-1.0 | `514c926efecd` | 1092 | 91 | `nylon-guitar-v2`, `piano-v2`, `steel-guitar` |
| [VCSL](https://versilian-studios.com/vcsl/) | CC0-1.0 | `c1ea7bcc3c73` | 3853 | 5770 | `balafon`, `clavisynth-tx81z`, `concert-harp`, `concert-marimba`, `dan-tranh`, `didgeridoo` и ещё 45 |
| [virtuosity drums](https://github.com/sfzinstruments/virtuosity_drums) | CC0-1.0 | `9f04cf9a7345` | 5358 | 1489 | `kit-studio` |
| [VSCO 2 CE](https://versilian-studios.com/vsco-community/) | CC0-1.0 | `440300901dfe` | 3187 | 3238 | `bassoon`, `brass-section`, `cellos`, `clarinet`, `concert-flute`, `contrabass` и ещё 16 |

Сборка 65 (правило владельца: CC0, Unlicense и public domain считаются CC0, CC BY — с указанием автора в приложении; никогда NC, SA и «без распространения»; паки без шифрования и DRM). Проверено по тексту на закреплённой версии: Accurate-Salamander — `README.txt`: «CC-by (same licence as the original version) http://creativecommons.org/licenses/by/3.0/», `README.orig.txt` (Salamander, Alexander Holm): «CC-by http://creativecommons.org/licenses/by/3.0/» (в метаданных archive.org указано 4.0 — берём текст файлов, 3.0); sha1 архива совпал. Black And Blue — файла `LICENSE` в репозитории нет, лицензия только в PDF-руководстве (стр. 1): «This is free and open-source, with a CC 0 license.»; в пак идёт текстовая выдержка. jSteelDrum — `LICENSE` с полным текстом Unlicense.

Проверено по `LICENSE` (аналитик просил отдельно): Big Rusty, Gogodze Phu I и II, Growlybass, Swagbass, Black And Green, Bigcat Cello — во всех на закреплённом коммите полный текст CC0 1.0 Universal. Фрагмент `LICENSE` jRhodes3d: «To distribute the samples themselves, such as in an application … the jRhodes samples are licensed under CC BY 4.0 … License for musicians using this to make music: CC0».

**Не взято:**

- **Freesound (дождь, винил).** API отвечает 401 без ключа, оригиналы — только после входа; проверить лицензию каждого файла без ключа нельзя. Вместо них в текстурах — VCSL/VSCO (бубенцы, флексатон, глиссандо глокеншпиля). Ключ API Freesound можно добавить позже: рецепт `kind: archive` уже поддерживает файл-за-файлом с sha256.
- **Бас медиатором FreePats (Yamaha RBX).** Записано только 13 нот (E1–E2): честный диапазон вышел бы 28–42. Вместо него — Swagbass (Karoryfer, CC0) как `bass-flatwound`.
- **Ситар из Discord GM** (нет формального отказа от прав), Iowa MIS, SM Drums, Splendid Grand, Oculus Audio Pack (CC BY) — по решению менеджера и аналитику. Salamander в сборке 65 взят как Accurate-Salamander (CC BY 3.0, автор указан в приложении).
- **WAV-релизы Meta Open Sound** (пиано, нейлон, сталь; CC0) — в сборке 65 не скачаны: прокси отказал в списке релизов GitHub. `piano-v2`, `steel-guitar`, `nylon-guitar-v2` остались прежними.
- **Frankensnare** скачан и проверен (CC0), но в ядро и паки не вошёл: малые барабаны уже есть в Big Rusty и VCSL.

## Благодарности (строка для экрана «Благодарности»)

Обязательная строка (условие CC BY 4.0):

> Rhodes samples from jRhodes3d by Jeff Learman — https://github.com/sfzinstruments/jlearman.jRhodes3d (CC BY 4.0)

По-русски: «Сэмплы Rhodes — jRhodes3d, автор Jeff Learman, https://github.com/sfzinstruments/jlearman.jRhodes3d (CC BY 4.0)».

Сборка 65, обязательная строка (условие CC BY 3.0; дословно, как в отчёте о библиотеках):

> Grand piano: Accurate-Salamander Grand Piano by Chisato Yamauchi, based on Salamander Grand Piano by Alexander Holm — https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/ — CC BY 3.0 (https://creativecommons.org/licenses/by/3.0/). Samples were edited and converted.

Обе строки показываются в «Настройки › О La Grilla» (`InstrumentCatalog.acknowledgements`) и на экране «Источники звуков» (`SoundSources`, `SoundSourcesView`): у каждой CC BY-коллекции — название, автор, лицензия со ссылкой, сайт и строка; ниже благодарность CC0-коллекциям (Versilian Studios, Karoryfer Samples, Virtuosity Drums, FreePats, Meta Open Sound, jSteelDrum, ganjo). Слова экрана — в `Instruments.strings` (EN/RU, генерирует `catalog.py`). Остальные коллекции — CC0, указывать автора не обязательно; строка вежливости: «Звуки: VCSL и VSCO 2 CE (Versilian Studios), Karoryfer Samples, Virtuosity Drums, FreePats, Meta Open Sound, ganjo (itsclipping) — CC0». В каталоге у jRhodes `creditRequired: true`.

## Что осталось синтезом

Записей под CC0 нет — играют синтез и модальные модели 55–58, без подделок под запись: **хор** (формантный пэд `choir-pad`), **стил-пэн** (с 65 есть запись — пак P24, jSteelDrum), **челеста**, **эрху**, **уд**, **сопрано-сакс** (`soprano-sax` — прежний синтез-голос). Позже — свои записи с передачей прав.

## Пересборка

```
python3 scripts/instruments/build.py fetch            # ~17 ГБ в /home/user/sound-sources (LG_SOUND_SOURCES)
python3 scripts/instruments/build.py core -j 4        # ядро → Resources/Instruments/core, manifest, каталог
python3 scripts/instruments/build.py previews -j 4    # превью через ядро
python3 scripts/instruments/build.py pack -j 3        # паки → /home/user/sound-packs (LG_SOUND_PACKS) + packs.json
python3 scripts/instruments/build.py retune            # рецепты → готовые таблицы ядра (ноты, подстройка, уровни, исключённые дубли), без исходников
python3 scripts/instruments/build.py retune --packs basses-full   # то же для пака → следующая версия с тем же звуком, она же в packs.json репозитория
python3 scripts/instruments/build.py verify --render  # контракт без исходников
python3 scripts/instruments/build.py verify --rebuild all   # детерминизм: тот же sha256
python3 scripts/instruments/build.py report           # размеры и потолки
LA_GRILLA_PACKS_ADMIN_PASSWORD=… python3 scripts/instruments/upload_packs.py   # загрузка (делает ведущий)
```

Нужны Python 3.11+, ffmpeg/ffprobe (закреплён `ffmpeg version 6.1.1-3ubuntu5`: с другой сборкой AAC-байты расходятся, `verify --rebuild` тогда сверяет `pcmSha256` и пишет «encoder drift») и компилятор C++17 для `Tools/InstrumentLab/lgs_lab.cpp`. CI: `.github/workflows/instruments-verify.yml` (на push/PR) и `.github/workflows/instruments.yml` (вручную: паки → артефакты; `publish: true` — загрузка на сервер паков из секретов; хук `ba-package` для группы P).

## Контракт (что проверяется)

- sha256 и размер каждого банка, таблицы и превью против `manifest.json`; актуальность каталога и `Instruments.strings`; лицензии на месте.
- Правила таблицы (как `lg_sample_create_v2`): ≤ 384 зон, ≤ 8 000 000 кадров, ≤ 8 слоёв, верхний 127, варианты 0, 1, 2…, петля `loopStart ≤ frames − 1024`, без петель у звенящих банков, зоны не перекрываются.
- Покрытие диапазона: каждая высота каждого слоя не дальше ⌈шаг/2⌉ + 1 полутона от зоны (или `maxGap` рецепта, если источник реже).
- Пики зон ≤ −1 dBFS в PCM, декодированный поток ≤ −0,3 dBFS; громкость ±1,5 дБ к эталону (и через ядро с `--render`).
- Стыки петель на декодированном AAC: всплеск ВЧ ≤ +3 дБ над 90-м перцентилем петли, скачок ≤ 1,5× 95-го перцентиля, провал кроссфейда не глубже −3 дБ (`Tools/InstrumentLab/InstrumentMetrics.hpp`).
- `Tests/instrument_contract_test.cpp` доказывает эти метрики на синтетических банках через ядро (покрытие, клиппинг, уровень, петли, детерминизм).

## Что не проверено

- **Прослушивание.** Ни один банк не слушали ушами: всё проверено измерениями. Нужен проход на устройстве — особенно петли медных и смычковых, октавы VSCO/VCSL (имена файлов там по соглашению C3 = 60, выбрано по YIN) и баланс слоёв.
- Декодирование AudioToolbox на iPhone против ffmpeg (ожидаем те же кадры; проверка группы D в `AudioRuntimeQA`).
- Установка паков на устройстве (группа P) и стриминг полных версий (группы S и A).
- Киты: раскладка пэдов кахона выбрана по яркости удара (измерение), а не по описанию автора.
