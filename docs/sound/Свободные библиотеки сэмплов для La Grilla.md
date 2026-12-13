# Свободные библиотеки сэмплов для La Grilla

Исследование от 10.12.2026. Код не менялся. Цель — найти записанные мультисэмпловые библиотеки (желательно стерео), которые лицензия разрешает **встроить в платное iOS-приложение или раздавать из него паками**. Нужен звук «как в жизни» вместо «детского MIDI».

Как проверял: читал официальные страницы, файлы `LICENSE`/`README` в репозиториях, метаданные archive.org и страницы Freesound. Технические параметры уже скачанных источников (`/home/user/sound-sources`) снял по заголовкам WAV/FLAC/OGG. Больших файлов не качал. Ушами ничего не слушал: оценки качества — по описаниям, отзывам и параметрам записи.

Пометки в таблицах:

- **БРАТЬ** — лицензия однозначно разрешает. CC0 — без условий. CC BY — с атрибуцией.
- **СПРОСИТЬ** — лицензия неоднозначна или проставлена не автором. До письма автора не брать.
- **НЕЛЬЗЯ** — запрет на коммерцию или на распространение сэмплов, либо сомнительное происхождение.

---

## 0. Коротко

1. **Главная причина «игрушечного» звука — не лицензии, а сборка.** Часть источников уже в приложении и хороша, но звучит хуже, чем могла бы.
   - **Meta Piano, Meta Nylon и Meta Steel собраны из веб-превью.** Это моно-Opus 48 кГц в `.ogg`, проверено `ffprobe` в `sound-sources/meta-open-sound@514c926efecd`. При этом в релизах того же репозитория лежат **WAV 48 кГц / 24 бит стерео**: «Source quality (24-bit / 48 kHz for the instruments), for production use». Лицензия та же (CC0), а звук лучше в разы. Значит, `piano-v2`, `steel-guitar` и `nylon-guitar-v2` сейчас моно и с потерями даже в полных паках.
   - **Ядро в IPA тоже сильно упрощено**: моно, 32 кГц, AAC 128, ноты через 2–4 полутона, 1–3 слоя, без round robin и релизов (см. `docs/SOUND_LIBRARY.md`). Если тестер играл без скачанных паков, он слышал именно это.
   - **Часть источников записана в моно.** Это гитары, басы и виолончель Karoryfer, а также Weresax и War Tuba. Для баса это нормально, для гитар и виолончели нужен стереозал (реверберация или импульсный отклик) в движке.
2. **Новые сильные кандидаты, которые лицензия разрешает:**
   - Accurate-Salamander Grand Piano (CC BY 3.0) — лучший свободный рояль: 16 слоёв, 48/24, стерео.
   - VCSL Steinway B (CC0) — лучший рояль без атрибуции.
   - Black And Blue Basses (CC0) — бас пальцами и медиатором.
   - FreePats FSBS Clean (CC0, стерео 48/24) — уже скачан, но не используется.
   - jSteelDrum (Unlicense, стерео, 5 слоёв). В приложении стил-пэн сейчас синтезом, а для тестера-хэндпаниста это близкий тембр.
   - AliExpress Erhu (CC0). Эрху сейчас тоже синтезом.
   - Greg Sullivan Wurlitzer (CC BY 4.0).
   - MTG Solo Sax (CC BY), в том числе сопрано-саксофон. Сопрано сейчас синтезом.
3. **Чего нет среди свободных записей приличного качества:**
   - хор («а/у»);
   - настоящий Hammond;
   - струнные и медь с legato;
   - живая медная секция;
   - хороший Wurlitzer;
   - хэндпан в нескольких строях.

   Варианты: заказная запись с передачей прав (особенно хэндпан — тестер сам играет) или синтез. Для Hammond синтез даже лучше сэмплов.
4. **Нельзя, хотя звучит отлично:**
   - Sonatina Symphonic Orchestra;
   - Virtual Playing Orchestra;
   - сэмплы Philharmonia;
   - всё с Pianobook;
   - Spitfire LABS и BBC SO Discover;
   - Maestro Concert Grand (без письма автора);
   - Splendid Grand (происхождение);
   - Arachno.

   Подробности — в разделе 5.

---

## 1. Как лицензии работают в приложении

| Лицензия | Можно в платное приложение? | Что обязательно |
|---|---|---|
| **CC0 / Unlicense / «public domain» с явным текстом** | Да | Ничего. Строка благодарности — по желанию. |
| **CC BY 3.0 / 4.0** | Да | Атрибуция в «Благодарностях»: автор, название, ссылка на работу и лицензию, пометка «сэмплы конвертированы/изменены». Текст лицензии положить в пак (`LICENSES/`). |
| **CC BY-SA 3.0 / 4.0** | Да, с условием | То же, что для CC BY. Плюс **наши переработанные сэмплы** (обрезанные, сконвертированные в AAC) должны распространяться под той же CC BY-SA. Код приложения это не затрагивает: приложение — сборник, а не переработка. Проще всего выложить такой пак публично под CC BY-SA. |
| **GPL (v2/v3)** | Избегать | Известный конфликт GPL с условиями App Store. Касается FreePats FSS Steel, Flame Studios и GPL-китов Hydrogen. |
| **CC Sampling Plus 1.0** | Нет | Распространение работы целиком — только некоммерческое. Лицензия выведена из употребления (CC, 2011). |
| **«Бесплатно для музыки, сэмплы не распространять»** (Philharmonia, Pianobook, EULA Spitfire и Decent Samples) | Нет | Приложение распространяет сэмплы как инструмент — это ровно то, что запрещено. |
| **CC BY-NC, BY-NC-SA** | Нет | Коммерческое использование запрещено. |
| **Явное разрешение без формальной лицензии** (Iowa MIS) | Да, с оговоркой | Сохранить снимок страницы. Желательно получить письменное подтверждение. |

**Два нюанса CC BY, о которых надо помнить.**

1. **Атрибуция в треках пользователей.** По CC BY песня, в которой звучат сэмплы, формально считается «переработкой» (Adapted Material). Тогда атрибуция нужна и при публикации трека пользователем. Как поступают авторы:
   - jRhodes3d прямо снимает это требование: «License for musicians using this to make music: CC0».
   - AVL Drumkits тоже: «You are free to distribute or sell any music you create with these kits without attribution».
   - DrumGizmo, наоборот, требует кредит и в композициях: «any context in which other credits (e.g. to performers) are presented must include an attribution». У MuldjordKit с 2021 года это строка «Drum samples provided by DrumGizmo.org».
   - Salamander, Naked Drums, Headroom, MTG и Greg Sullivan ничего не говорят. Действует голая CC BY.

   Риск на практике небольшой, но он есть. Лучший выход — попросить авторов письменно об исключении «для музыки», как у jRhodes.
2. **Запрет DRM (Effective Technological Measures)** есть в CC BY 3.0/4.0 и BY-SA. FairPlay шифрует только исполняемый файл. Ресурсы в IPA и паки — обычный `tar` + AAC, и они не зашифрованы. **Паки не шифровать и не обфусцировать**, иначе будет нарушение.

---

## 2. Что уже есть в приложении: состояние источников

| Источник в приложении | Лицензия | Что используется сейчас | Что есть в оригинале | Что делать |
|---|---|---|---|---|
| Meta Piano, Nylon и Steel | CC0 | Веб-превью в `.ogg`: Opus, **моно**, 48 кГц, с потерями | WAV 48/24 **стерео**. Piano — 88 нот × 4 слоя; Nylon — 6 струн × 3 слоя (2 медиатором + 1 пальцами); Steel — 125 пар струна/нота × 3 слоя. Оценка по длительности: Piano ≈0,9 ГБ, Steel ≈0,84 ГБ, Nylon ≈0,55 ГБ | Перекачать WAV из релизов (`gh release download meta-piano-v1.0.0` и т. п.) и пересобрать. |
| VSCO 2 CE | CC0 | Ядро: 2 слоя, моно | Стерео 44,1 кГц / 16–24 бит; 2–5 слоёв; RR 2–4 на коротких | В паках — всё. Legato в источнике нет. |
| VCSL | CC0 | Рояли, маллеты, перкуссия | Стерео 44,1/48 кГц, 16/24 бит | В паках — всё. Steinway B (3 слоя, 24 бит) лучше Kawai (16 бит). |
| Karoryfer (басы, гитары, виолончель, Weresax, War Tuba) | CC0 | Ядро — моно | **Сам источник моно** (DI или близкий микрофон), 24 бит, RR 2–4 | Нормально для баса. Гитарам и виолончели нужен стереозал в движке. |
| Big Rusty, Swirly, Virtuosity | CC0 | Ядро: 3 слоя × 3 RR | Многомикрофонные (близкие моно + стерео OH/room); RR до 4 (Rusty, Swirly) и до 8 (Virtuosity); Virtuosity 48/24 | В паках всё сведено в стерео. Проверить на слух баланс микрофонов. |
| jRhodes3d | CC BY 4.0 | Есть | Запись с выхода (моно). «Стерео» — искусственное: дублирование со сдвигом высоты на 2 цента в M/S | Оставить. **Флаг:** каталог sfzinstruments.github.io пишет «CC-BY-NC-4.0», но `LICENSE` в репозитории (master) — CC BY 4.0 на сэмплы и CC0 для музыкантов. Каталог устарел; снимок `LICENSE` на коммите у нас уже есть. |
| FreePats Drawbar Organ | CC0 | Есть | Это не запись органа, а рендер синтезатора setBfree: моно, 16 бит, 16 файлов | См. раздел 4, орган. |
| FreePats Hang D minor | CC0 | Ядро: 1 × 2 | 9 нот (A3 D4 E4 F4 G4 A4 B♭4 C5 D5) × 5–7 случайных дублей; Zoom H1, стерео 44,1/24 | Один строй. Лучше своя запись. |

---

## 3. Таблицы по семействам

Колонки: **Лицензия** — с ключевой цитатой. **Формат** — формат · стерео/моно · частота/бит. **Слои / RR / релизы** — слои силы, round robin и релиз-сэмплы. **Размер** — размер скачивания исходника.

### 3.1. Рояль, пианино, электропиано (приоритет 1)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| [Accurate-Salamander Grand Piano v6.2e](https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/) (Chisato Yamauchi, на основе Salamander Grand Piano A. Holm) | CC BY 3.0: «CC-by (same licence as the original version)» | Да: Holm + Yamauchi, ссылка, «изменено» | SFZ + WAV/FLAC · стерео (пара AKG C414 AB) · 48/24 | 16 слоёв / нет RR / 3 слоя резонанса струн + шум молоточков + педаль | Sustain, педаль, полупедаль (SFZ) | 0,8 ГБ FLAC (1,6 ГБ WAV) на банк | Лучший свободный рояль (Yamaha C5). В v6 перенастроены все 88 нот и выровнена динамика — главные претензии к оригиналу | **БРАТЬ (CC BY)** |
| [Salamander Grand Piano V3](https://archive.org/details/SalamanderGrandPianoV3) (Alexander Holm) | CC BY 3.0: «This work is licensed under a Creative Commons Attribution 3.0 Unported License» | Да | SFZ + WAV/FLAC · стерео · 48/24 (есть 44,1/16) | 16 слоёв, ноты через малую терцию / нет / да (как выше) | Sustain, педаль | 707 МБ FLAC; 1,18 ГБ WAV 48/24; 394 МБ 44,1/16 | Классика. **Флаг:** hilbricht.net пишет «Public Domain from 2022-03-04», но archive.org до сих пор показывает CC BY 3.0, и подтверждения я не нашёл. Считать CC BY | БРАТЬ (CC BY); лучше Accurate-версию |
| [VCSL — Grand Piano, Steinway B](https://versilian-studios.com/vcsl/) (Versilian Studios) | CC0 | Нет | WAV/SFZ · стерео · 44,1/24 | 3 слоя, 42 ноты (через тон) / нет / релизы на 33 нотах; sus + nosus | Педаль вкл./выкл. | 1,34 ГБ | Лучший рояль под CC0. Слоёв мало — нужна кривая скорости | **БРАТЬ** |
| VCSL — Grand Piano, Kawai | CC0 | Нет | WAV · стерео · 44,1/16 | 4 слоя, 40 нот / нет / релизы | Sustain | 0,46 ГБ | Уже в P02 | БРАТЬ (есть) |
| [Meta Piano](https://github.com/facebookincubator/Meta-open-sound) (Meta Creative Audio) | CC0: «use them commercially, change them, and redistribute them, and you don't need to credit anyone» | Нет | **WAV в релизе** · стерео · 48/24 (в репозитории — моно-превью Opus) | 4 слоя × 88 нот хроматически / нет / нет | Sustain | ≈0,9 ГБ WAV (оценка) | Тёплое пианино. Сейчас в приложении — из моно-превью | **БРАТЬ (WAV)** |
| VCSL — Upright Yamaha / Upright Knight | CC0 | Нет | WAV · стерео · 44,1/24 | Yamaha: 3 слоя × 2 RR + релизы. Knight: 2 слоя, ноты через тон, шумы педали | Sustain, релизы | 0,25 / 0,42 ГБ | Записи для VSCO 2 Pro (Knight сэмплировал Simon Dalzell) | БРАТЬ |
| [Osiris Piano](https://shop.karoryfer.com/pages/free-osiris-piano) (Karoryfer + Versilian) | CC0 (`LICENSE` в репозитории) | Нет | SFZ + FLAC · 3 микрофона · 16 бит | Нет данных / нет данных / да (релизы по зонам) | «Тихое» пианино, шумовой слой | 460 МБ, 1 200+ сэмплов | Характерное мягкое пианино, бета 0.925 | БРАТЬ как «тихое пианино» |
| [Headroom Piano](https://github.com/sfzinstruments/BengtNilsson.HeadroomPiano) (Bengt Nilsson; SFZ — kinwie) | CC BY 4.0 (`LICENSE` в репозитории). README: «with the author's permission as long keeping the original instrument name» | Да | SFZ + FLAC · 2 позиции (close + Decca tree) | 5 слоёв, 300 сэмплов / нет / — | Sustain | 156 МБ FLAC (875 МБ WAV) | Хороший Yamaha C3 с комнатой. **Флаг:** CC BY проставил переупаковщик; на страницах автора лицензии не нашёл | **СПРОСИТЬ** |
| [Upright Piano KW](https://freepats.zenvoid.org/Piano/acoustic-grand-piano.html) (FreePats) | CC0 | Нет | SFZ/SF2 · стерео | 2 слоя | Sustain | 32 МБ FLAC | Слабее остальных | Запас |
| [University of Iowa — Piano](https://theremin.music.uiowa.edu/MISpiano.html) (Steinway B) | Нет формальной лицензии: «may be downloaded and used for any projects, without restrictions» | Нет (желательно) | AIFF · стерео (2 × KM84) · 44,1/16 | pp/mf/ff, хроматически / нет / нет | Sustain | ≈0,5 ГБ (оценка) | Ровно, но сухо; уступает VCSL | РЕШИТЬ (см. раздел 7) |
| [jRhodes3d](https://github.com/sfzinstruments/jlearman.jRhodes3d) (Jeff Learman) | CC BY 4.0 на сэмплы: «To distribute the samples themselves, such as in an application… licensed under CC BY 4.0». Для музыки — CC0 | Да: «state that samples are from… jRhodes3d — URL» | SFZ + FLAC · моно + искусственное стерео · 44,1/16 | 5 слоёв, каждая 4-я белая клавиша / нет / полные хвосты до 25 с | Mono, stereo, stereo-vibrato | 90 МБ | Rhodes Mark I 1977. Хорош, но записан с эквализацией автора | БРАТЬ (уже есть) |
| [Greg Sullivan E-Pianos](http://www.sullivang.net/) (Wurlitzer EP203W, Yamaha CP80, Hohner Pianet T) | CC BY 4.0: «All these instruments I host here now have Creative Commons Attribution 4.0 International licensing». SFZ-репак [GregSullivan.E-Pianos](https://github.com/sfzinstruments/GregSullivan.E-Pianos) — CC BY 3.0 | Да | Gig → SFZ + FLAC | Wurli: 4 слоя (pp, mp, f, ff) | Sustain | 21,5 МБ на все три; Wurli 8,7 МБ без сжатия | Единственный пригодный Wurlitzer. Старый (1999–2004) и маленький: качество скромное | БРАТЬ (CC BY), временно |
| [Maestro Concert Grand](https://github.com/sfzinstruments/MatsHelgesson.MaestroConcertGrandPiano) (Mats Helgesson) | Своя: «You may not sell this sound set or any of the samples… You may not modify and spread this soundfont without the author's written permission» | — | SFZ + FLAC · стерео XY KM84 | 5 слоёв, хроматически, 452 сэмпла | Педаль, шумы | 268 МБ | Очень достойный Yamaha CF-3 | **НЕЛЬЗЯ** без письма автора |
| [Splendid Grand Piano](https://github.com/sfzinstruments/SplendidGrandPiano) | «released as public domain in early 2000 by Akai company» — подтверждения нет | — | SFZ + FLAC | 4 слоя | — | 77 МБ | Происхождение не доказано | **НЕЛЬЗЯ** |
| YDP Grand Piano (FreePats) | CC BY 3.0; исходные сэмплы Zenph Studios | Да | SF2 | — | — | 36 МБ | Низкое разрешение; происхождение через третьи руки | Не нужен |

### 3.2. Акустические барабаны (приоритет 2)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| [Virtuosity Drums](https://github.com/sfzinstruments/virtuosity_drums) (Versilian + Karoryfer) | CC0 | Нет | SFZ + WAV · 6 микрофонных позиций (моно близкие + стерео) · 48/24 (перкуссия 44,1/16) | Много слоёв / **до 8 RR** / — | Бочка с подзвучкой и без; малый: центр, off-center, стикшот, римшот, кросс-стик, глушение, флэм, buzz, дробь; томы; хэт в 5 положениях; райд, купол, flat ride; крэш; перкуссия | 1,47 ГБ | Джазовый «клубный» кит палочками, запись как живой концерт. Уже `kit-studio` | **БРАТЬ** (есть) |
| [Big Rusty Drums](https://shop.karoryfer.com/pages/free-big-rusty-drums) (Karoryfer) | CC0: «All our free sample libraries are under a Creative Commons Zero license» | Нет | SFZ + WAV · многомикрофонная · 44,1/16 | Много слоёв / RR 3–4 / шумы педалей | Центр, обод, корпус, **щётки**, мягкие палочки, шумы педалей | 2,3 ГБ | «nice and rough» — грубый польский кит 80-х, рок | БРАТЬ (есть) |
| [Swirly Drums](https://shop.karoryfer.com/pages/free-swirly-drums) (Karoryfer) | CC0 | Нет | SFZ + WAV · многомикрофонная · 44,1/16 | Много слоёв / RR 4 / шумы | **Щётки**: stir long/short, flutter, dig; хэт в 6 положениях; кахон как бочка; джембе, бонго, дарбука | 1,6 ГБ (у нас 1,8 ГБ) | Единственный полноценный brush-кит под CC0. Звук инди/панк, не классический джаз | **БРАТЬ** (есть) |
| [Naked Drums](https://github.com/sfzinstruments/WilkinsonAudio.NakedDrums) (Wilkinson Audio; SFZ — kinwie) | CC BY 4.0 (`LICENSE` в репозитории) | Да | SFZ + FLAC · 16 каналов (direct, OH, close room, far room, M/S, wide OH) · 44,1 (оригинал 24 бит) | До 5 слоёв / **10 RR** / — | 2 малых, 5 томов, сплэши, крэши, чайны, райд, хэт | 1,3 ГБ | Студийный кит (Yamaha Recording Custom, преампы Neve). **Флаг:** лицензию проставил переупаковщик; у автора не подтверждено | **СПРОСИТЬ** |
| [DrumGizmo DRSKit](https://drumgizmo.org/wiki/doku.php?id=kits:drskit) / [SFZ-порт](https://github.com/sfzinstruments/DrumGizmo.DRSKit) | CC BY 4.0 + «any context in which other credits… are presented must include an attribution» | Да, **и в треках пользователей** | Оригинал многоканальный (13 микрофонов); SFZ-порт стерео FLAC 44,1 | Много попаданий с выбором по силе / есть / — | Кит «от джаза до рока»; по словам пользователя форума, есть щётки («whiskers») | SFZ: 754 МБ | Хорош. Требование кредита перекладывается на пользователей | БРАТЬ только при согласии на атрибуцию |
| [DrumGizmo MuldjordKit](https://www.drumgizmo.org/wiki/doku.php?id=kits:muldjordkit) (+ [стереоверсия FreePats](https://freepats.zenvoid.org/Percussion/acoustic-drum-kit.html)) | CC BY 4.0; с 2021 года кредит «Drum samples provided by DrumGizmo.org» в композициях | Да, и в треках | 16 каналов; FreePats — стерео | Слои + рандом / есть / — | 2 бочки, 4 тома, 2 крэша, 2 райда, чайна | FreePats 157 МБ FLAC; SFZ 347 МБ | Рок | Как DRSKit |
| DrumGizmo CrocellKit | CC BY 4.0 (как выше) | Да, и в треках | 15 каналов | — | Метал-кит | 5,5 ГБ | Тяжёлый метал | Как DRSKit |
| [AVL Drumkits](http://www.bandshed.net/avldrumkits/) (Glen MacArthur): Black Pearl, Red Zeppelin, Blonde Bop (джаз-боп кит, палочки), Buskman's Holiday | CC BY-SA 3.0 + «You are free to distribute or sell any music you create with these kits without attribution» | Да (в приложении); в музыке не нужна | SFZ, Hydrogen, SF2, LV2 | 5–10 слоёв / — / — | 4–5 предметов; ручная перкуссия | 14–21 МБ zip на кит | «Resource efficient», отзывы смешанные: Blonde Bop HR «overly processed» | БРАТЬ (CC BY-SA), если устраивает share-alike |
| [Salamander Drumkit](https://archive.org/details/SalamanderDrumkit) (A. Holm) | CC BY-SA 3.0 (archive.org); «PD 2022» по hilbricht.net не подтверждено | Да | SFZ + WAV | — | Кит + 9 тарелок | 370 МБ | Гаражная запись | Низкий приоритет |
| [SM Drums](https://smmdrums.wordpress.com/) (S. McLean, T. Stillwell, S. Ali) | Неясно: каталог sfzinstruments — «Public Domain», сайт — «free, as is this drum library», пресса — «Creative Commons Royalty-Free» | ? | SFZ/Kontakt + WAV · многомикрофонная | «many velocity layers», «plenty of round robins» | — | 2,2 ГБ | Глубоко сэмплирован | **СПРОСИТЬ** |
| [Hydrogen drumkits](http://www.hydrogen-music.org/feeds/drumkit_list.php) | Каша: GSCW — «Do not redistribute or publish the included samples»; JazzFunkKit — «All Rights Reserved»; киты Artemiy Pavlov без лицензии; часть GPL | — | h2drumkit | — | — | — | — | **НЕЛЬЗЯ**, кроме AVL (CC BY-SA) |
| Frankensnare / Unruly Drums (Karoryfer) | CC0 | Нет | SFZ + WAV | — | Наборы малых | 0,9 / 2 ГБ | Доп. малые барабаны | По желанию |
| [Ethan Winer — Snare Brushed](https://ethanwiner.com/ewsf2.html) | «use in any way you'd like, royalty free… commercial projects, with no attribution required» | Нет | SF2 · стерео | — | Удары и дробь щётками | Мало | Маленький, старый | По желанию |

### 3.3. Контрабас и бас-гитара (приоритет 3)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| [Meatbass](https://shop.karoryfer.com/pages/free-meatbass) (Karoryfer) | CC0 | Нет | SFZ + WAV · моно · 44,1/24 | Несколько слоёв / RR 2 / — | **Arco, pizz**, шумы; варианты на 3 и 6 голосов | 242 МБ | Контрабас Otto Rubner 1958 г., фолк/поп. Уже `upright-pizz` и `upright-arco` | **БРАТЬ** (есть) |
| [Sneakybass](https://github.com/sfzinstruments/karoryfer.sneakybass) (Karoryfer) | CC0 (`LICENSE`) | Нет | SFZ + WAV | — | Тихое pizz | 324 МБ | Для джазовых баллад | БРАТЬ |
| [D. Smolken's Double Bass](https://github.com/sfzinstruments/dsmolken.double-bass) | CC0 (`LICENSE`) | Нет | SFZ + WAV | — | — | н/д | Первая библиотека разработчика Karoryfer | Запас |
| VSCO 2 CE — Solo Contrabass | CC0 | Нет | WAV/SFZ · стерео · 44,1 | 2 слоя / RR 2 на pizz и spic | Pizz, spic, sus NV, sus vib, trem | 148 МБ | Оркестровый | БРАТЬ (есть) |
| [Iowa MIS — Double Bass 2012](https://theremin.music.uiowa.edu/MIS.html) | «without restrictions» | Нет | AIFF · стерео · 44,1/24 | В новой серии в основном ff | Arco, pizz по струнам | ≈0,2 ГБ (оценка) | Безэховая камера, очень сухо | РЕШИТЬ |
| [Black And Blue Basses](https://shop.karoryfer.com/pages/free-black-and-blue-basses) (Karoryfer) | CC0: «Open source, released under CC-0 license» | Нет | SFZ + WAV | 2000+ сэмплов | **Пальцами** (5-струнный полуакустик), **медиатором** (5-струнный солидбоди) | 961 МБ | Новый кандидат. **Флаг:** в корне репозитория `LICENSE` не найден — проверить внутри архива | **БРАТЬ** (после проверки `LICENSE`) |
| Growlybass, Swagbass, Fashionbass, Pastabass, Big Little Bass (Karoryfer) | CC0 | Нет | SFZ + WAV · моно DI · 44,1/24–32 | 3 слоя / RR / — | Пальцами; Bass VI | 138–302 МБ | Уже частично в приложении | БРАТЬ |
| [FreePats Bass YR](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-bass.html) | CC0 | Нет | SFZ · моно · 44,1/24 | — | Медиатором, пальцами | 6 МБ | Только 13 нот (E1–E2) | Не нужен |
| Rickenbacker 4001 (Project 16) | CC BY-NC-SA 3.0 | — | — | — | — | 508 МБ | — | **НЕЛЬЗЯ** |

### 3.4. Гитары (приоритет 4)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| Meta Nylon Guitar (WAV-релиз) | CC0 | Нет | WAV · **стерео** · 48/24 | 3 слоя (2 медиатором + 1 пальцами) × 6 зон струн / нет / нет | Pick, finger | ≈0,55 ГБ | Сейчас — из моно-превью | **БРАТЬ (WAV)** |
| Meta Steel Guitar (WAV-релиз) | CC0 | Нет | WAV · **стерео** · 48/24 | 3 слоя (различаются тембром) × 125 пар струна/нота / нет / нет | Pick | ≈0,84 ГБ | Сейчас — из моно-превью | **БРАТЬ (WAV)** |
| [FreePats Spanish Classical Guitar](https://freepats.zenvoid.org/Guitar/acoustic-guitar.html) | CC0 | Нет | SFZ/SF2 · AKG Perception 120 | — | — | 5 МБ | «Recording conditions were far from ideal», шум отфильтрован | Не нужен |
| [FreePats FSS Steel-String](https://freepats.zenvoid.org/Guitar/steel-acoustic-guitar.html) | GPL-3.0+ с исключением FreePats (сэмплы Flame Studios) | — | SFZ/SF2 | — | — | 13 МБ | GPL и App Store | Избегать |
| [FreePats FSBS Electric Guitar Clean](https://freepats.zenvoid.org/ElectricGuitar/clean-electric-guitar.html) | CC0 | Нет | SFZ + WAV · **стерео** · 48/24 | Слои / RR / — | Чистый звук через комбик | 133 МБ | Уже скачан, не используется | **БРАТЬ** |
| FreePats FSBS Direct | CC0 | Нет | моно DI · 48/24 | 2 слоя × 4 RR | DI | 330 МБ | Сырьё для симулятора усилителя в движке | БРАТЬ (есть, `electric-di`) |
| FreePats FSBS Distorted #1 | CC0 | Нет | **стерео** · 48/24 | Слои / RR | Перегруз | 315 МБ | Уже `electric-overdrive` | БРАТЬ (есть) |
| [Black And Green Guitars](https://shop.karoryfer.com/pages/free-black-and-green-guitars) (Karoryfer) | CC0 | Нет | SFZ + WAV · моно · 44,1/24 | 3 слоя / **RR 4** | Два полуакустика: открытые, глушёные | 500 МБ | Хороший джазовый клин | БРАТЬ (есть) |
| Shinyguitar, Emilyguitar (Karoryfer) | CC0 | Нет | моно · 44,1/24 | 3 слоя | Архтоп, простая гитара | 352 / 125 МБ | — | БРАТЬ (есть) |
| Flame Studios (гитары, басы) | GPLv3+ с переопределением | — | Gig/SF2/SFZ | — | — | — | GPL | Избегать |

### 3.5. Струнные (приоритет 5)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| [VSCO 2 CE](https://versilian-studios.com/vsco-community/) (Versilian) | CC0: «Licensed under CC0… you can do whatever you want with these samples» | Нет | SFZ + WAV · стерео · 44,1/16–24 | 2 слоя (у виолончелей sus — 2 из 3) / **RR 2** на spic и pizz / нет | Секции скрипок, альтов и виолончелей: sus vib, spic, pizz, trem. Скрипка соло: arco vib, pizz, spic, trem. Контрабас соло. **Legato нет** | Струнные 0,72 ГБ (вся библиотека 3 ГБ) | Лучший оркестр под CC0, но бедный по динамике | **БРАТЬ** (есть) |
| [Karoryfer × bigcat Cello](https://shop.karoryfer.com/pages/free-karoryfer-x-bigcat-cello) | CC0 | Нет | SFZ + WAV · моно (близкий микрофон) · 44,1/24 | Несколько слоёв / RR 2–4 / — | Sustain (без вибрато), staccato, pluck, флажолеты-глиссандо, шумы; ноты через малую терцию | 126 МБ | Единственная CC0 солирующая виолончель | **БРАТЬ** (есть) |
| [Iowa MIS — Violin, Viola, Cello, Bass (2012)](https://theremin.music.uiowa.edu/MIS-Pitches-2012/MISViolin2012.html) | «may be downloaded and used for any projects, without restrictions» | Нет | AIFF · стерео · 44,1/24 (старая серия — моно 16 бит, pp/mf/ff) | Новая серия в основном ff / нет / нет | Arco и pizz по каждой струне; в старой серии vib и non-vib | ≈0,1–0,2 ГБ на инструмент (оценка) | Безэховая камера: сухо, нужен зал | РЕШИТЬ |
| [MTG good-sounds — violin, cello](https://freesound.org/people/MTG/packs/) | Freesound: **CC BY 3.0**. Тот же датасет на Zenodo — **CC BY-NC 4.0**, на CORA (2025) — CC BY 4.0 | Да | WAV · моно · 48/24 (Neumann U87) | Отдельные ноты / — / — | Отдельные ноты и гаммы | Сотни МБ | **Флаг:** противоречивые лицензии | СПРОСИТЬ или брать только с Freesound |
| Ethan Winer — Cello | Разрешительная (см. выше) | Нет | SF2 | Малые терции, несколько слоёв | Sustain | Мало | Старый | Низкий приоритет |
| String Cyborgs (Karoryfer) | CC0 | Нет | SFZ | — | Синтез из петель смычковых | — | Не реализм | По желанию |

### 3.6. Медные и саксофоны (приоритет 6)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| VSCO 2 CE — Trumpet, F Horn, Tenor Trombone, Tuba, Old Trombone | CC0 | Нет | SFZ + WAV · стерео · 44,1/16 | Труба 2–3, валторна sus 4, Old Trombone sus 5 / RR 2–4 на стаккато / нет | Труба: sus, sus vib, straight mute, harmon mute, stac. Валторна: sus, stac, mute. Тромбон: sus, vib, stac. Туба: sus, stac. Old Trombone: sus, short, buzz, fall | 0,61 ГБ (без Old Trombone 0,32) | Нормально, без legato | **БРАТЬ** (есть) |
| [War Tuba](https://shop.karoryfer.com/pages/free-war-tuba) (Karoryfer) | CC0 | Нет | моно · 44,1/16 | 1 000+ сэмплов | Фолк-панк туба | 104 МБ | — | БРАТЬ (есть) |
| Iowa MIS — Trumpet, Horn, Tenor/Bass Trombone, Tuba | «without restrictions» | Нет | AIFF · 2012: стерео 24 бит; старая серия: моно, pp/mf/ff | — | Sustain | ≈0,1–0,2 ГБ на инструмент | Сухо | РЕШИТЬ |
| [Weresax](https://shop.karoryfer.com/pages/free-weresax) (Karoryfer) — альт | CC0 | Нет | SFZ + WAV · моно · 44,1/24 | 2 динамики × 2 микрофона (конденсаторный/динамический) | Sustain + бонус «saxcordion» и «sxnth» | 200 МБ | — | БРАТЬ (есть) |
| VCSL — Tenor Saxophone | CC0 | Нет | WAV · **стерео** · 48/24 | Слои / — | Vibrato, non-vibrato, staccato | 140 МБ | Лучший CC0 тенор | **БРАТЬ** (есть) |
| [Bear Sax](https://shop.karoryfer.com/pages/free-bear-sax) (Karoryfer) — баритон | CC0 | Нет | моно | — | — | 145 МБ | Conn 1926 г. | БРАТЬ (есть) |
| [MTG Solo Sax](https://github.com/sfzinstruments/MTG.SoloSax) (Music Technology Group, UPF; SFZ — kinwie) | Репак: CC BY 4.0. Исходники на [Freesound](https://freesound.org/people/MTG/packs/20251/): CC BY 3.0 | Да | SFZ + FLAC · моно · 48/24 | 2 слоя (баритон 3) / «3 RR» из соседних нот / петли | **Сопрано**, альт, тенор, баритон; шумы дыхания и клапанов | 110 МБ | Закрывает сопрано-сакс (сейчас синтез). **Флаг:** на Zenodo датасет под NC — опираться на лицензию Freesound | БРАТЬ (CC BY) |
| Northern Trumpets (VG Trumpet) | Платная (€16,87), условия не опубликованы | — | SFZ · 48/24 | До 7 слоёв | Open, harmon | 887 МБ | — | **НЕЛЬЗЯ** |
| Медная **секция** | — | — | — | — | — | — | Свободной записанной секции нет. Собирать наложением в движке | Пробел |

### 3.7. Деревянные духовые (приоритет 7)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| VSCO 2 CE — Flute, Clarinet (+ Oboe, Bassoon, Piccolo) | CC0 | Нет | SFZ + WAV · стерео · флейта 44,1/24, кларнет 44,1/16 | Флейта: sus NV 3, stac 4 × RR 2. Кларнет: sus 3, stac 3 × RR 2 | Флейта: sus NV, sus vib, exp vib, stac. Кларнет: sus long, stac | Флейта 116 МБ, кларнет 64 МБ | Достойно | **БРАТЬ** (есть) |
| Iowa MIS — Flute, Alto/Bass Flute, B♭/E♭/Bass Clarinet, Oboe, Bassoon | «without restrictions» | Нет | AIFF · старая серия моно 16 бит, pp/mf/ff; 2012 — стерео 24 бит | — | Vibrato и non-vibrato | ≈0,1–0,3 ГБ на инструмент | Сухо, полный диапазон | РЕШИТЬ |
| [FreePats Clarinet](https://freepats.zenvoid.org/Reed/clarinet.html) (T. и K. Dence) | CC0 | Нет | SFZ/SF2 · AT873R | — | Sustain | 6,7 МБ | Небольшой | Запас |
| MTG good-sounds — flute, clarinet, trumpet | CC BY 3.0 (Freesound); на Zenodo NC | Да | моно 48/24 | Отдельные ноты | — | — | Как MTG выше | СПРОСИТЬ |

### 3.8. Хэндпан/ханг, калимба, маллеты, стил-пэн (приоритет 8; тестер — хэндпанист)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| [FreePats Hang D minor](https://freepats.zenvoid.org/ChromaticPercussion/hang.html) (Gonzalo, Roberto; исполнитель — Mar) | CC0: «Published under the terms of the Creative Commons CC0 1.0 public domain dedication» | Нет | SFZ + FLAC/WAV, SF2, H2 · стерео (Zoom H1) · 44,1/24 | Без слоёв силы / 5–7 случайных дублей на ноту / естественное затухание | 9 нот: A3 D4 E4 F4 G4 A4 B♭4 C5 D5. Звучат только ноты инструмента | 13 МБ FLAC / 23 МБ WAV | Живая запись на портативный рекордер. Один строй, одна сила удара | **БРАТЬ** (есть) |
| [Freesound «HandPan 1st model»](https://freesound.org/people/GAMEDRIX974/packs/33041/) (GAMEDRIX974) | CC0 (на каждом звуке) | Нет | WAV · стерео · 44,1/16, по 8 с | 18 тонов / — / — | Строй и ноты не указаны | ≈20 МБ | **Флаг:** нет описания записи, автор неизвестен — проверить на слух и спектр | Можно после прослушивания |
| Прочие хэндпаны: Pianobook; Joonas Ylänne (PWYW, Decent Sampler); Venus Theory forms:steel; SampleScience Virtual Handpan; LABS | Свои EULA, распространение сэмплов не разрешено | — | — | — | — | — | — | **НЕЛЬЗЯ** |
| **Своя запись хэндпана тестера** | Договор: CC0 или передача прав, плюс согласие исполнителя | — | Стереопара, 48/24 | 3–4 силы × 4–6 RR на ноту + приглушённые и «slap»-удары | По строям инструмента | ~50–150 МБ на строй | Лучший вариант по качеству и правам | **РЕКОМЕНДУЮ** |
| [jSteelDrum](https://github.com/sfzinstruments/jlearman.SteelDrum) (Jeff Learman) | **Unlicense** (общественное достояние): «Anyone is free to copy, modify, publish, use, compile, sell, or distribute… for any purpose, commercial or non-commercial» | Нет | SFZ + FLAC · **стерео (M/S)** · 44,1/16 | **5 слоёв** / 3–4 сэмпла на зону / полные хвосты | 24 ноты хроматически, C4–B5 | 44 МБ | Тенор-пэн ручной работы (Тринидад), запись 2021 г. Близкий к хэндпану тембр; стил-пэн в приложении сейчас синтезом | **БРАТЬ** |
| VCSL — Kalimba (Kenya, Tanzania), Mbira ×2, Nyunga Nyunga | CC0 | Нет | WAV · стерео · 48/24 | До 3 слоёв × 2 RR | Щипок | 19–37 МБ каждая | Уже есть | БРАТЬ (есть) |
| [FreePats Kalimba](https://freepats.zenvoid.org/Ethnic/kalimba.html) | CC0 | Нет | SFZ · стерео (Zoom H1) | RR | — | 10 МБ | Запасная | По желанию |
| VCSL — Vibraphone | CC0 | Нет | WAV · стерео · 44,1/16 | Слои | Жёсткие и мягкие палочки, смычок | 95 МБ | Уже есть | БРАТЬ (есть) |
| VCSL — Marimba (+ Xylophone, Glockenspiel, Tubular Bells) | CC0 | Нет | WAV · стерео · 44,1/24 | soft/med/loud | Удар | 31 МБ | Уже есть | БРАТЬ (есть) |
| [Iowa MIS — Vibraphone 2013](https://theremin.music.uiowa.edu/MIS-Pitches-2012/MISVibraphone2012.html), Marimba, Xylophone, Crotales, Bells | «without restrictions» | Нет | AIFF · стерео · 44,1/24 | Только ff | Вибрафон: sustain, dampen, short sustain, bow | ≈0,1 ГБ | Сухо | РЕШИТЬ |
| [AliExpress Erhu](https://github.com/sfzinstruments/aliexpress-erhu) | CC0 (`LICENSE`) | Нет | SFZ | — | — | н/д | Недорогой эрху. Бонус: эрху в приложении сейчас синтезом | Проверить на слух |

### 3.9. Орган Hammond и хор (приоритет 9)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| [FreePats Drawbar / Percussive / Rock Organ](https://freepats.zenvoid.org/Organ/electric-organ.html) | CC0 | Нет | SFZ/SF2 · моно · 44,1/16 | Петли | 3 регистровки | 5,8 + 12 + 12 МБ | **Это рендер синтезатора setBfree, а не запись Hammond.** Без «живого» Лесли | БРАТЬ как временное |
| **Синтез в движке** (аддитивный tonewheel + модель Лесли) | Свой код (setBfree — GPLv2, код не копировать) | — | — | — | Любые регистровки, перкуссия, chorus/vibrato, медленный и быстрый Лесли | ~0 МБ | Hammond — по сути аддитивный синтезатор; хорошая модель звучит лучше сэмплов | **РЕКОМЕНДУЮ** |
| HamOrg Lite (Michael Picher) | Freeware, лицензия не найдена | — | SFZ · 24 бит | 22 сэмпла | — | Мало | — | СПРОСИТЬ / не нужен |
| Orchestral Tools Clutch | EULA, только SINE Player | — | — | — | — | 691 МБ | — | **НЕЛЬЗЯ** |
| VCSL — Pipe Organ, Renaissance Organ; VSCO 2 CE — Organ | CC0 | Нет | WAV · стерео | 1–2 слоя | Церковный | — | Уже есть | БРАТЬ (есть) |
| **Хор «а/у»** | — | — | — | — | — | — | Пригодных свободных записей не нашёл: | **Пробел** |
| ↳ Dave Choir (Decent Samples) | EULA Decent Samples | — | — | 1 слой, 16 сэмплов (баритон, ah/oh) | — | 68 МБ | Один голос; распространение по EULA не разрешено | **НЕЛЬЗЯ** |
| ↳ «Choir Choral Aahhs» (polyphone.io) | «Public domain», автор «Unknown» | — | SF2 | — | — | 5 МБ | Происхождение неизвестно | **НЕЛЬЗЯ** |
| ↳ ARR1_choir3 (Freesound) | — | — | AIFF | — | — | — | Ресэмпл Fairlight CMI — чужие права | **НЕЛЬЗЯ** |
| ↳ Spitfire LABS (Micah's Choir, Choir) | EULA: лицензия только на музыку | — | — | — | — | — | — | **НЕЛЬЗЯ** |

### 3.10. Ручная перкуссия (приоритет 10)

| Библиотека (автор) | Лицензия | Атрибуция | Формат | Слои / RR / релизы | Артикуляции | Размер | Качество и флаги | Вердикт |
|---|---|---|---|---|---|---|---|---|
| VCSL — Agogo, Bongos, Conga, Cajon, Cabasa, Claves, Cowbells, Darbuka, Frame Drum, Guiro, Shakers, Tambourines, Triangles, Woodblock, Slit Drum и др. | CC0 | Нет | WAV · стерео · 44,1/16–24 | Слои × RR (например, конга v1–v2 × rr1–2) | Много приёмов | ≈1,3 ГБ вся ударная часть VCSL (перкуссия — часть) | Основа `kit-hand-percussion` | **БРАТЬ** (есть) |
| [FreePats World Percussion](https://freepats.zenvoid.org/Percussion/world-and-rare-percussion.html) | CC0 | Нет | SFZ/H2 · стерео (Zoom H1) | RR + рандом | Кахон фламенко, бонго, шейкер-яйцо, тамбурин, хлопок, клавес, кастаньеты, конга, маракасы, дарбука | 6,6 МБ FLAC | Компактно | БРАТЬ |
| [Gogodze Phu Vol I](https://shop.karoryfer.com/pages/free-gogodze-phu-vol-i) (Karoryfer) | CC0 | Нет | моно · 44,1/16 | RR | 5 барабанов бобобо (Гана) + кахон | 89 МБ | Уже есть | БРАТЬ (есть) |
| Swirly Drums — джембе, бонго, дарбука | CC0 | Нет | см. 3.2 | RR 4 | — | — | — | БРАТЬ (есть) |
| [body_percussion](https://github.com/sfzinstruments/body_percussion) | CC0 (`LICENSE`) | Нет | SFZ | — | Хлопки, шлепки | н/д | — | По желанию |
| [Dim Cabasa](https://github.com/sfzinstruments/kinwie.dim-cabasa) (kinwie) | CC BY 4.0 | Да | FLAC 48/24, 250 сэмплов | — | Кабаса | 12 МБ | — | По желанию |
| AVL Buskman's Holiday | CC BY-SA 3.0 + исключение для музыки | Да | SFZ | — | Перкуссия уличного музыканта | 21 МБ | — | По желанию |
| Ethan Winer — Claves, Shakers, Tambourine, Temple Blocks, Triangle, Turtle Drum и др. | «use in any way you'd like, royalty free» | Нет | SF2 · стерео | До 4 слоёв | — | 17 МБ всё | Старое, но чистое | По желанию |

---

## 4. Шорт-лист: лучший пригодный выбор на семейство

«Исходник» — объём скачивания для конвейера сборки. Пак в приложении (AAC 256 стерео) примерно в 6–9 раз меньше WAV.

| # | Семейство | Выбор | Лицензия | Исходник | Комментарий |
|---|---|---|---|---|---|
| 1 | Рояль | **Accurate-Salamander v6.2e** | CC BY 3.0 | 0,8 ГБ FLAC | Без атрибуции — **VCSL Steinway B** (CC0, 1,34 ГБ) |
| 1 | Пианино | **Meta Piano, WAV-релиз** | CC0 | ≈0,9 ГБ | Заменить нынешнее моно-превью |
| 1 | Rhodes | **jRhodes3d** | CC BY 4.0 | 0,09 ГБ | Уже есть |
| 1 | Wurlitzer | **Greg Sullivan EP203W** | CC BY 4.0 | 0,01 ГБ | Временно. Качество скромное |
| 2 | Студийный кит | **Virtuosity Drums** | CC0 | 1,47 ГБ | Уже есть; в паке использовать все микрофоны |
| 2 | Джаз щётками | **Swirly Drums** | CC0 | 1,6–1,8 ГБ | Уже есть |
| 2 | Рок (доп.) | Big Rusty Drums | CC0 | 2,3 ГБ | Уже есть, у нас подмножество 0,7 ГБ |
| 3 | Контрабас | **Meatbass** (arco + pizz) | CC0 | 0,24 ГБ | Уже есть; для баллад — Sneakybass |
| 3 | Бас-гитара | **Black And Blue Basses** (пальцами + медиатором) | CC0 | ≈0,96 ГБ | Новое; проверить `LICENSE` в архиве |
| 4 | Нейлон | **Meta Nylon, WAV** | CC0 | ≈0,55 ГБ | Новое качество, та же лицензия |
| 4 | Сталь | **Meta Steel, WAV** | CC0 | ≈0,84 ГБ | То же |
| 4 | Чистая электро | **FreePats FSBS Clean** (стерео) + Black And Green (джаз) | CC0 | 0,13 + 0,5 ГБ | Clean уже скачан |
| 4 | Перегруз | **FreePats FSBS Distorted #1** | CC0 | 0,32 ГБ | Уже есть |
| 5 | Струнные | **VSCO 2 CE** (секции + скрипка соло) | CC0 | 0,72 ГБ | Legato — только скриптом в движке |
| 5 | Виолончель соло | **Karoryfer × bigcat Cello** | CC0 | 0,13 ГБ | Моно — нужен зал |
| 6 | Медные | **VSCO 2 CE** (труба, валторна, тромбон, туба) + War Tuba | CC0 | 0,61 + 0,1 ГБ | Секция — наложением |
| 6 | Саксофоны | **VCSL Tenor**, **Weresax** (альт), Bear Sax (баритон) | CC0 | 0,14 + 0,2 + 0,15 ГБ | Сопрано — MTG Solo Sax (CC BY, 0,11 ГБ) |
| 7 | Флейта, кларнет | **VSCO 2 CE** | CC0 | 0,18 ГБ | Уже есть |
| 8 | Хэндпан | **FreePats Hang D minor** + **своя запись** | CC0 | 0,02 ГБ | Свою запись — заказать |
| 8 | Стил-пэн | **jSteelDrum** | Unlicense | 0,04 ГБ | Новое, вместо синтеза |
| 8 | Калимба, маллеты | **VCSL** Kalimba Kenya, Vibraphone, Marimba | CC0 | 0,15 ГБ | Уже есть |
| 9 | Hammond | **Синтез в движке** (временно — FreePats renders) | — / CC0 | 0,03 ГБ | — |
| 9 | Хор | **Нет пригодного** | — | — | Заказная запись или синтез |
| 10 | Ручная перкуссия | **VCSL** + FreePats World Percussion + Gogodze Phu I | CC0 | ≈0,3 ГБ | Уже в основном есть |

**Итого исходников ≈ 11 ГБ** (с Accurate-Salamander, Virtuosity и Swirly, без Big Rusty целиком).

- Уже лежит в `/home/user/sound-sources`: VSCO, VCSL, Karoryfer, Virtuosity, FreePats.
- **Докачать ≈ 4,2 ГБ:**
  - Accurate-Salamander — 0,8 ГБ;
  - три WAV-релиза Meta — ≈2,3 ГБ;
  - Black And Blue Basses — ≈1 ГБ;
  - Greg Sullivan, jSteelDrum, FreePats World Percussion — ≈0,07 ГБ.
- Если пользователь скачает **все** паки из шорт-листа, это примерно **1,3–1,8 ГБ**.

---

## 5. Отличное качество, но использовать нельзя

| Библиотека | Почему нельзя (цитата) |
|---|---|
| **Sonatina Symphonic Orchestra** (Mattias Westlund, сейчас развивает Peter Eastman; есть legato, маркато, col legno) | `LICENSE`: «may be used and distributed under the terms of the Creative Commons Sampling Plus 1.0 license». В деед: распространение работы целиком — «for noncommercial purposes». Лицензия выведена из употребления в 2011 г. По вторичным источникам, SSO собран в том числе из сэмплов Philharmonia и Iowa. |
| **Virtual Playing Orchestra** (Paul Battersby) | «I do not feel it is right to repackage and sell this library in part or in whole for profit». Внутри Sonatina (Sampling Plus), No Budget Orchestra и Philharmonia. Чистые части (VSCO 2, Iowa) брать из первоисточников. |
| **Philharmonia Orchestra sound samples** | «You are free to use these samples as you wish, including releasing them as part of a commercial work. The only restriction is that they must not be sold or made available 'as is' (i.e. as samples or as a sampler instrument)». Инструмент в приложении — это и есть «sampler instrument». |
| **No Budget Orchestra** | Заявлена CC BY-SA 4.0 (по документации VPO), но это сборка из чужих библиотек; происхождение неясно. |
| **Pianobook** (любые паки, в том числе хэндпаны, Church Steinway, Wurli) | FAQ: «It is forbidden to sell or redistribute the sample libraries that you do not own the copyright to». Лицензия — только на композиции. |
| **Piano in 162** (Ivy Audio), **Estate Grand LE** (Production Voices) | Свои условия: бесплатно для музыки, права на распространение сэмплов нет. |
| **Spitfire LABS**, **BBC SO Discover** | EULA Spitfire: роялти-фри только записи, сделанные с библиотекой. Распространять сэмплы нельзя. |
| **Decent Samples** (бесплатные), **SampleScience**, **Venus Theory** | EULA и Pay-What-You-Want без права на распространение. |
| **Maestro Concert Grand** (Mats Helgesson) | «You may not sell this sound set or any of the samples… You may not modify and spread this soundfont without the author's written permission». Можно попробовать получить письменное разрешение. |
| **Splendid Grand Piano** | «released as public domain… by Akai company» — подтверждения от Akai нет. |
| **Arachno SoundFont** | Лицензии нет; сайт: «Any reproduction is forbidden without authorization». Звуки из Roland, Korg, Yamaha, Fairlight, E-MU. |
| **GeneralUser GS** | Формально можно («Please feel free to use it in your software projects»), но автор пишет: «I cannot be 100% sure where all of the samples originated». И это GM-банк — не «как в жизни». |
| **GSCW-киты, Roland MC-307-киты (Hydrogen)** | «Do not redistribute or publish the included samples». |
| **JazzFunkKit (Hydrogen)** | «Copyright 2008 Orange Tree Samples, All Rights Reserved». |
| **Rickenbacker 4001, MF Tin Whistle** | CC BY-NC-SA. |
| **Good-sounds dataset с Zenodo** | CC BY-NC 4.0. Те же записи на Freesound — CC BY 3.0, см. MTG выше. |
| **Northern Trumpets и другие VG Trumpet** | Платные. |
| **Unreal Instruments, TKDrums** | Custom/freemium без права распространения. |

---

## 6. Атрибуции для экрана «Благодарности»

Обязательные строки, если брать шорт-лист. Плюс текст каждой лицензии — в `LICENSES/` пака.

```
Rhodes samples from jRhodes3d by Jeff Learman — https://github.com/sfzinstruments/jlearman.jRhodes3d (CC BY 4.0)
Grand piano: Accurate-Salamander Grand Piano by Chisato Yamauchi, based on Salamander Grand Piano by Alexander Holm — https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/ — CC BY 3.0 (https://creativecommons.org/licenses/by/3.0/). Samples were edited and converted.
Wurlitzer electric piano samples by Greg Sullivan — http://www.sullivang.net/ — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Samples were edited and converted.
```

Если взять опциональные:

```
Soprano/alto/tenor/baritone saxophone samples: Music Technology Group, Universitat Pompeu Fabra (good-sounds.org), via Freesound — CC BY 3.0. SFZ mapping by kinwie (CC BY 4.0). Samples were edited and converted.
Naked Drums by Wilkinson Audio, SFZ by kinwie — CC BY 4.0. Samples were edited and converted.
Drum samples provided by DrumGizmo.org — CC BY 4.0.        ← та же строка нужна и в треках пользователей
Headroom Piano by Bengt Nilsson — CC BY 4.0.
AVL Drumkits by Glen MacArthur — http://www.bandshed.net/avldrumkits/ — CC BY-SA 3.0. Converted samples are shared under CC BY-SA 3.0.
```

Строка вежливости для CC0 (не обязательна), обновлённая:

> Звуки: Versilian Studios (VCSL, VSCO 2 CE), Karoryfer Samples, Virtuosity Drums, FreePats, Meta Open Sound, jSteelDrum (Jeff Learman, Unlicense), ganjo — CC0 / public domain. Отдельные записи — University of Iowa Electronic Music Studios (если будут взяты).

Требования CC BY 3.0/4.0 к строке: имя автора, название, ссылка на работу, ссылка на лицензию, пометка об изменениях. Для 4.0 ещё сохранить имеющиеся уведомления об авторских правах и отказе от гарантий.

---

## 7. Что решить владельцу

1. **Пускать ли CC BY (и CC BY-SA) в приложение или остаться на CC0.**
   - Без CC BY рояль — VCSL Steinway B (3 слоя), а Wurlitzer — только синтез или запись.
   - С CC BY — Accurate-Salamander (16 слоёв): заметный скачок реализма.
2. **Как быть с атрибуцией в треках пользователей (CC BY).** Варианты:
   - (а) написать авторам — Accurate-Salamander/Holm, Greg Sullivan, Wilkinson Audio, MTG — с просьбой об исключении «для музыки», как у jRhodes;
   - (б) принять небольшой формальный риск;
   - (в) показывать подсказку при экспорте.

   DrumGizmo-киты брать, только если готовы к (в).
3. **University of Iowa MIS.** Раньше отклонён, но текст прямо разрешает: «used for any projects, without restrictions». Предлагаю написать в Electronic Music Studios и получить письменное подтверждение. После этого — сухие, но полные по диапазону деревянные, медные, сольные струнные и вибрафон.
4. **Пересборка с WAV Meta и стерео в ядре.**
   - Минимум — перекачать WAV-релизы Meta: тот же CC0, решения не требует.
   - Решить, давать ли ядру (IPA, бюджет ≤ 60 МБ, сейчас 43,9 МБ) **стерео и 44,1/48 кГц** хотя бы для рояля, пианино, гитар и ударных — или держать ядро маленьким и сразу предлагать полный пак.
5. **Заказная запись хэндпана тестера.** Это главный инструмент для тестера, и свободных записей мало: один строй D minor.
   - Предлагаю записать его инструмент(ы) стереопарой, 48/24: 3–4 силы × 4–6 RR на ноту, плюс приглушённые и «slap»-удары.
   - Подписать договор: CC0 или передача прав, плюс согласие исполнителя на использование записи.
   - Так же можно закрыть **хор** (несколько певцов, «а/у», 2–3 динамики) и **Wurlitzer**.
6. **Hammond:** синтез в движке (аддитивный tonewheel + модель Лесли) или оставить рендеры FreePats.
7. **Кому писать за подтверждением лицензии:**
   - Wilkinson Audio — Naked Drums;
   - Bengt Nilsson — Headroom Piano;
   - авторы SM Drums;
   - Mats Helgesson — Maestro Concert Grand;
   - Alexander Holm — подтвердить ли переход в общественное достояние в 2022 г.;
   - MTG/UPF — CC BY против NC.
8. **Объём паков и сервер.** Шорт-лист добавит порядка 0,5–1 ГБ к нынешним 1,11 ГБ паков, если перекодировать всё в стерео без урезания.

---

## 8. Ограничения исследования

- Размеры WAV-релизов Meta оценены по длительности превью (48 кГц × 24 бит × 2 канала): GitHub-страницы релизов закрыты прокси.
- Страницы Freesound и DrumGizmo местами отдают неполные данные без входа. Лицензии отдельных звуков проверены выборочно.
- Ничего не прослушано. Перед включением нужен проход на слух на устройстве, особенно для Freesound-хэндпана, AliExpress Erhu, Greg Sullivan Wurli и AVL.
- `LICENSE` проверены в ветке master/main на 10.12.2026. При скачивании — снова фиксировать коммит и снимок `LICENSE`, как уже делает `scripts/instruments/sources.json`.

## Источники (основные)

- Каталог SFZ Instruments: https://sfzinstruments.github.io/ и репозитории https://github.com/sfzinstruments
- Список hilbricht.net: https://hilbricht.net/foss-sampled-instruments/
- Karoryfer, бесплатные библиотеки и лицензия: https://shop.karoryfer.com/pages/free-samples
- Versilian: https://versilian-studios.com/vsco-community/ , https://versilian-studios.com/vcsl/
- Meta Open Sound: https://github.com/facebookincubator/Meta-open-sound
- FreePats: https://freepats.zenvoid.org/
- University of Iowa MIS: https://theremin.music.uiowa.edu/MIS.html
- Philharmonia: https://philharmonia.co.uk/resources/sound-samples/
- Virtual Playing Orchestra: https://virtualplaying.com/virtual-playing-orchestra/
- Sonatina: https://github.com/peastman/sso ; Sampling Plus: https://creativecommons.org/licenses/sampling+/1.0/
- Salamander на archive.org: https://archive.org/details/SalamanderGrandPianoV3 , https://archive.org/details/SalamanderDrumkit
- Accurate-Salamander: https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/
- DrumGizmo: https://drumgizmo.org/wiki/doku.php?id=kits
- AVL Drumkits: http://www.bandshed.net/avldrumkits/
- Список китов Hydrogen: http://www.hydrogen-music.org/feeds/drumkit_list.php
- Greg Sullivan: http://www.sullivang.net/
- GeneralUser GS: https://github.com/mrbumpy409/GeneralUser-GS
- Arachno: https://www.arachnosoft.com/main/soundfont.php
- Pianobook FAQ: https://www.pianobook.co.uk/faq/
- Freesound: https://freesound.org/people/MTG/packs/ , https://freesound.org/people/GAMEDRIX974/packs/33041/
- Ethan Winer: https://ethanwiner.com/ewsf2.html
