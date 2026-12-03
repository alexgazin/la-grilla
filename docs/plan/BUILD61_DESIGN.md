> Дизайн сборки 61 «Любая песня и вместе», 2 декабря 2026. Вход для плана менеджера. Цель владельца: закрыть все слабые места и вывести приложение на самый высокий уровень; 61 — последняя сборка перед финальным IPA. Основа — [аналитик 60, §3–§5, §11, §12.2](BUILD60_ANALYST.md). Всё, что опирается на сборку 60, помечено **[60]** и сверено с [дизайном 60](BUILD60_DESIGN.md), который появился во время работы над этим документом: id Grid и Микшера, Лаборатория задержки, «Слова под нотами» и первый экран взяты оттуда. Числа аналитика (размер модели, время разделения, цели громкости) помечены **[А]**: интерфейс берёт их из каталога паков, замеров и `MasterTarget`, а не из этого документа.

# Сборка 61: стемы, комната рядом, плагины вживую, iPad, мастеринг 2.0

Я прочитал BUILD60_ANALYST.md (сборка 61 и всё, на что она опирается), BUILD59_DESIGN.md, BUILD58_LIQUID_GLASS.md, DESIGN_SYSTEM_RU.md, `App/Theme.swift`, `App/DesignSystem.swift`, коммит 6ceb2d8 (уроки CI сборки 58) и экраны `AudioTracksView` и `PluginsView` (`Build54Views.swift`), `MixerView`, `StudioMixSheet`, `MasterAssistView`, `ExportView`, `SoundPacksView`, `InstrumentBrowser`, `PracticePlayerView`, `JamView`, `GridView`, `StudioView`, Настройки (`Editors.swift`), `WhatsNewView`, `GettingStartedView`, `AppStartView`, `ProjectsView`, `Session.mergeCopy`, `App/Info.plist`, `project.yml`. Код не менял.

Дизайн собран из готовых компонентов: `luzGlass`, `LuzGlassGroup`, `luzFloatingAction(prominent:)`, `LuzPlayKey`, `luzSheet`, `StudioSegments(surface:)`, `LuzSlideToConfirm`, `LuzEmptyState(art:)`, `LuzNotice`, `CapsuleLabel`, `SmallHeading`, `ArtPlate`, `LuzArtTile`, `SelectableTile`, `ABCompare`, `AuditionBar`, `ChipFlow`, `LoadingSkeleton`, `LuzLevelMeter`, `TierBadge`, `PackStorageMeter`, `holdToPreview`, `LuzKnob`.

Новых компонентов дизайн-системы шесть:
- `ParticipantBadge` — участник комнаты: кольцо цвета, инициалы и фигура (§2.6);
- `PresenceOutline` — рамка «здесь правит Аня» поверх сетки, не ловит касаний;
- `StemRow` — строка стема: обложка, имя, M и S, громкость, метр;
- `WaveformOverview` — обзор волны с петлёй A–B и ручками 44 pt;
- `LoudnessMeterStack` — четыре прибора мастеринга на базе `LuzLevelMeter`;
- `luzPanel(isPresented:)` — шторка на iPhone и боковая панель на iPad (§4.6).

Расчёт под 375 pt (iPhone SE) с полями 16 pt; проверка на 393, 402 и 440 pt. iPad — 11″ (820–834 × 1180–1210) и 13″ (1024–1032 × 1366–1376).

**Шесть правил сборки**
1. **Совместимость.** Все новые поля проекта опциональны: `nil` значит «как в 60». Песни 57–60 открываются и звучат без изменений. Каждое применённое действие отменяется одной отменой.
2. **Честно о размере, времени и правах.** У модели два числа: «Скачать 81 МБ · займёт 81 МБ» [А]. Место под стемы песни считается до старта по её длине. Время — сначала диапазон по классу iPhone, потом уточнение по замеру первых кусков. Строка о правах стоит у импорта, в экспорте и в комнате. Слов «бета», «идеально» и процентов точности нет.
3. **Всё на этом устройстве.** Разделение, ноты из стема и мастеринг считаются на iPhone. Комната работает без интернета и аккаунтов. Claude получает только аккорды и форму, и только если человек сам попросил.
4. **Стекло — с учётом CI сборки 58** (коммит 6ceb2d8):
   - **никакого `interactive` у стекла, внутри которого кнопки или меню.** В новом коде 61 `luzGlass(interactive: true)` нет ни разу: интерактивное стекло забирало касание, и в прогоне 58 упали 76 случаев;
   - **никакого `GlassEffectContainer` на весь экран.** Свой контейнер у каждой плавающей панели и не больше одного на панель: общий контейнер ронял SwiftUI в `SDFLayer`;
   - **один доступный элемент на сегмент.** Сегмент — одна кнопка с id `<префикс>.N`, внутри нет отдельных доступных подписей, у контейнера `.contain`. Касается `StudioSegments`, чипов скорости, выбора стема, целей мастеринга;
   - **плавающие панели не закрывают элементы управления.** Только `safeAreaBar`, который сдвигает контент, и никогда `overlay` поверх контента. Боковая панель iPad сужает холст, а не ложится на него. Клавиатура на экране плагина стоит под его видом, а не на нём.
   - Плюс правила 58: на экране не больше одной лаймовой кнопки; Jam, Perform и Караоке — сплошные, без стекла и размытия; стекла нет внутри прокрутки.
5. **Доступность не только цветом.** У участника есть цвет, фигура и инициалы. У петли — время текстом. У метра — значение словами. У конфликта — фраза, а не красный цвет. Цели ≥ 44 pt, кегль ≥ 11 pt.
6. **Без устройства — честная подпись, а не метка «бета».** Скорость разделения, задержка плагинов и Wi-Fi в зале проверяются только на iPhone. В интерфейсе стоят честные слова и запасной путь (§14).

Функциональная графика рисуется кодом: волна, петля, метры, полоса прогресса, QR-код, рамки присутствия. Декоративная — только картинки OpenArt (§10).

## 0. Карта экранов

| Экран | Откуда | Как открывается | Вид |
|---|---|---|---|
| **«Любая песня»** (`StemsHomeView`): импорт, недавние, прогресс | Проекты › «Из песни…»; Новый проект › «Любая песня»; меню инструментов Grid; Команды; «Открыть в La Grilla» из Files и меню «Поделиться»; первый экран 61 | новый `Session.Sheet.stems` | `.large`, `luzSheet(.content)` |
| Песня: проверка и настройки разделения | «Любая песня» › выбранный файл | push | — |
| Разделение: прогресс | «Разделить» | на месте той же страницы | — |
| **Пульт стемов** (`StemMixSheet`) | ярлыки аудиодорожек стемов в Grid, меню Grid, баннер первого открытия | `Session.Sheet.stemMix` | `.medium`/`.large`, `.glass`; iPad — боковая панель |
| **Караоке** (`KaraokeView`) | Пульт стемов, Команды | `fullScreenCover`, как Perform | сплошной |
| **Практика 2.0** (вырастает из `PracticePlayerView`) | Пульт стемов, «Любая песня», прежний вход `practicePlayer` | `Session.Sheet.practicePlayer` | `.large`, `.content` |
| **Аккорды и ноты из стема** (`StemNotesView`) | Пульт стемов, меню строки стема | `Session.Sheet.stemNotes`; разбор — компоненты «Голоса в MIDI» 59 | `.large`, `.content` |
| **Комната рядом** (`RoomView`): знакомство, создать, войти | Проекты › «Играть вместе рядом»; Экспорт › «Позвать в комнату»; Команды | новый `Session.Sheet.room` | `.large`, `.content` |
| **Панель комнаты** (`RoomPanel`) | полоса комнаты в шапке | `Session.Sheet.roomPanel` | `.medium`/`.large`, `.glass`; iPad — боковая панель |
| **Плагины-инструменты** | браузер инструментов › плитка «Плагины AUv3»; «Плагины…» в Микшере | push в навигации «Звука» | как браузер 59 |
| **Экран плагина** (`PluginScreen` 2.0) | «Звук» дорожки › «Экран плагина» | шторка | `.large`, `.content` |
| **Мастеринг 2.0** (вырастает из `MasterAssistView`) | Микшер › мастер › «Мастеринг…», Экспорт, Команды | `Session.Sheet.master` | `.large`, `.content` |
| **What's New 61** | после обновления | `Session.Sheet.whatsNew` | как 58 |
| **Первый экран** («четыре пути») | первый запуск | шторка `AppStartView` | `.content` |

Новые случаи `Session.Sheet`: `stems`, `stemMix`, `karaoke`, `stemNotes`, `room`, `roomPanel`. В `luzSheetStyle` значение `.glass` получают `stemMix` и `roomPanel` (обе открываются на частичном детенте), остальные — `.content`.

## 1. Стемы

### 1.1 Входы

| Вход | Что видит человек | Id |
|---|---|---|
| Проекты | строка «Из песни…» / "From a song…" (`waveform.badge.plus`) между «Импорт проекта» и «Открыть пример» | `project.from-song` |
| Новый проект | плитка «Любая песня» / "Any song" рядом с шаблонами | `project.template.any-song` |
| Grid › меню инструментов | «Песня на стемы…» / "Song to stems…" рядом с «Record audio» | `grid.stems` |
| Команды | «Стемы», «Караоке», «Практика» | `command.stems`, `command.karaoke`, `command.practice` |
| Files или «Поделиться» › La Grilla | диалог «Что сделать с «song.mp3»?» (1.3) | `stems.open-in` |
| Первый экран 61 | карточка «Разобрать песню» (§6.2) | `welcome.path.song` |

- **Импорт всегда создаёт новую песню.** Открытая песня не трогается: перед переходом она сохраняется, как при смене проекта. Вариант «добавить в открытую песню» — во второй очереди (§17).
- **«Поделиться» без расширения.** В `CFBundleDocumentTypes` добавляются `public.audio` и `public.movie` с `LSHandlerRank = Alternate`. Тогда La Grilla сама появляется в ряду приложений меню «Поделиться» и в «Открыть в…». Отдельная цель Share Extension не нужна: на бесплатном аккаунте она тратит App ID (аналитик 60, §9.4).

### 1.2 «Любая песня» — главная (`StemsHomeView`)

Навигация «Любая песня» / "Any song", слева «Готово» (`stems.done`). `ScrollView`, поля 16, сверху вниз:

1. `ArtPlate("stems-hero", height: 120)` — пока нет ни одного импорта. Потом скрыта ради места.
2. Заголовок `title`: «Разберите любую песню» / "Take any song apart". Под ним callout:
   - RU: «Голос, барабаны, бас и всё остальное — на отдельных дорожках. Убирайте голос для караоке, свой инструмент для практики, замедляйте без смены высоты.»
   - EN: "Vocals, drums, bass and everything else on their own tracks. Mute the vocals for karaoke or your own part for practice, slow down without changing pitch."
3. **Лаймовая кнопка** 48 pt на всю ширину: «Выбрать песню» / "Choose a song" (`stems.import`) → `fileImporter` (`.audio`, `.mp3`, `.wav`, `.aiff`, `.mpeg4Audio`, FLAC, `.movie`). Подпись caption: «MP3, M4A, WAV, AIFF, FLAC или видео · до 10 минут» / "MP3, M4A, WAV, AIFF, FLAC or a video · up to 10 minutes" [60: длина аудио].
4. **Права** (caption, `c.circle`, всегда под кнопкой; `stems.rights`): «Для личной практики. Делитесь только тем, на что у вас есть права.» / "For personal practice. Share only what you have the rights to."
5. **Модель** (матовая `StudioSurface`, только пока модель не скачана; `stems.model-card`): обложка 52 `pack-stems-model`; «Модель разделения» / "Separation model"; «Скачать 81 МБ · займёт 81 МБ» / "Download 81 MB · uses 81 MB" [А]; caption «Скачается один раз, когда вы выберете песню. Работает без интернета.» / "Downloads once, when you choose a song. Works offline." Ссылка «Подробнее ›» (`stems.model-card.more`) открывает деталь пака push-ем. Своей лаймовой кнопки у карточки нет.
6. **Недавние** / "Recent" (`SmallHeading`) — строки 68 pt (1.2.1), до 10, новые сверху.
7. **Подвал** (caption): «Стемы песен занимают 1,2 ГБ · Хранилище ›» / "Song stems use 1.2 GB · Storage ›" (`stems.storage`).

**Строка недавней песни** `stems.recent.<id>`:

| Элемент | Размер | Что показывает |
|---|---|---|
| Обложка | 52×52, радиус 10 | `LuzArtTile(asset: "stem-other", symbol: "waveform")` |
| Текст | 187 pt на 375, 252 на 440 | название (headline, 2 строки); мета (caption, muted): «3:42 · 92 BPM · Ре минор»; состояние (caption, символ + текст, таблица ниже) |
| Действие | 44×44 | по состоянию |

| Состояние | RU | EN | Кнопка 44 pt | Id кнопки |
|---|---|---|---|---|
| стемы готовы | «4 стема · 170 МБ» | "4 stems · 170 MB" | `chevron.right` (открыть песню) | `stems.recent.<id>.open` |
| голос и минус | «Голос и минус · 85 МБ» | "Vocals and backing · 85 MB" | `chevron.right` | `.open` |
| не разделена | «Не разделена» | "Not separated" | `wand.and.rays` | `stems.recent.<id>.separate` |
| разделяется | «Разделяю · 42 % · ~1 мин» | "Separating · 42% · ~1 min" | кольцо прогресса (открыть прогресс) | `stems.recent.<id>.progress` |
| остановлено | «Остановлено на 64 %» | "Stopped at 64%" | `arrow.clockwise` | `stems.recent.<id>.resume` |
| ждёт модель | «Ждёт модель · 42 %» | "Waiting for the model · 42%" | кольцо | `.progress` |
| звук удалён | «Стемы удалены · оригинал на месте» | "Stems removed · original kept" | `wand.and.rays` | `.separate` |

Контекстное меню строки: «Открыть», «Практика», «Караоке», «Удалить стемы (оригинал останется)» / "Remove stems (keep the original)", «Удалить совсем» (разрушительное, последним). Удаление стемов подтверждается `confirmationDialog` с размером: «Освободится 170 МБ. Песню можно разделить снова.»

**Пусто** (недавних нет): `LuzEmptyState(art: "empty-stems", symbol: "waveform", title: «Пока ни одной песни», detail: «Выберите файл — разделение займёт пару минут прямо на iPhone.»)` без кнопки: лаймовая уже выше. `stems.empty`.

**Раскладка 440 pt:** то же, ширина текста строки 252. **В ландшафте iPhone** — колонка шириной не больше 560 pt по центру.

### 1.3 Песня: проверка и настройки

push после выбора файла, или сразу из «Открыть в La Grilla». Пока файл читается (обычно меньше 1 с; скелетон показывается только после 300 мс): `LoadingSkeleton(caption: «Читаю песню…» / "Reading the song…")`.

**Из «Поделиться»** сначала стоит `confirmationDialog` «Что сделать с «song.mp3»?» / "What should La Grilla do with “song.mp3”?":
- «Разделить на стемы» / "Separate into stems" (`stems.open-in.separate`);
- «Практика без разделения» / "Practice without separating" (`stems.open-in.practice`);
- «Отмена».

Сверху вниз:

1. **Шапка**: обложка 64 (`stem-other`), название из метаданных или имени файла (title3, 2 строки), под ним «3:42 · MP3 · 44,1 кГц · 7,8 МБ» (caption, моно для чисел).
2. **Что получить** — `StudioSegments(title: "Result", identifier: "stems.mode")`, два сегмента по 167 pt (200 на 440):
   - «4 стема» / "4 stems" (`stems.mode.0`) — подпись «Голос, барабаны, бас и остальное — четыре дорожки.» / "Vocals, drums, bass and everything else: four tracks.";
   - «Голос и минус» / "Vocals + backing" (`stems.mode.1`) — подпись «Голос и всё остальное — для караоке. Места вдвое меньше, время то же.» / "Vocals and everything else, for karaoke. Half the space, same time."
   - В размерах доступности вместо сегментов — `Picker(.menu)`.
3. **Отрезок** (`stems.range`) — только если песня не помещается: длиннее 10 минут [60] или длиннее 128 тактов при найденном темпе (`maximumSongBars`, §15 п. 2). Строка «Взять отрезок 0:00–4:16 ›» / "Take 0:00–4:16 ›" и caption «Песня длиннее, чем помещается в проект: 128 тактов при 120 BPM.» / "The song is longer than a project holds: 128 bars at 120 BPM." Push — `WaveformOverview` во всю ширину с двумя ручками и кнопкой «Взять этот отрезок» (`stems.range.apply`).
4. **Сразу найти** (`SmallHeading`), три переключателя, по умолчанию включены:
   - «Темп и сетку тактов» / "Tempo and bar grid" (`stems.detect.tempo`);
   - «Тональность» / "Key" (`stems.detect.key`);
   - «Аккорды · черновик» / "Chords · draft" (`stems.detect.chords`).
   Подвал: «Найденное ляжет в песню как обычные правимые данные.» / "What's found goes into the song as normal, editable data."
5. **Оценка** — матовая карточка из `LabeledContent` (`stems.estimate`):
   - «Время на этом iPhone» / "Time on this iPhone" — «около 2–3 мин» / "about 2–3 min" [А, по классу устройства, §1.5];
   - «Стемы займут» / "Stems will use" — «≈ 170 МБ» (4 стема) или «≈ 85 МБ» (голос и минус), формула из длины песни и формата хранения [А];
   - «Свободно» / "Free" — «23,4 ГБ»;
   - «Модель» / "Model" — «скачана» / "downloaded" или «скачать 81 МБ» / "download 81 MB".
   Подвал: «Песня никуда не отправляется: всё считается на этом iPhone.» / "The song never leaves this iPhone: everything runs on it."
6. **Права** — та же строка, что в 1.2. При первом импорте над ней один раз появляется `LuzNotice(.info, symbol: "c.circle")` (`stems.rights-intro`):
   - RU: «Стемы для практики, караоке и разбора. Публикуя результат, соблюдайте авторские права.» [Понятно]
   - EN: "Stems are for practice, karaoke and learning. Respect copyright when you publish the result." [Got it]
7. **Нижняя панель** (`safeAreaBar`, лайм — одна кнопка):
   - модель есть: «Разделить» / "Separate" (`stems.start`);
   - модели нет: «Скачать модель и разделить · 81 МБ» / "Download model and separate · 81 MB" (тот же id). Подпись над кнопкой: «Разделение начнётся само, как только модель скачается.» / "Separation starts on its own once the model is downloaded."

**Ошибки чтения** (на месте карточки, `LuzEmptyState`; id `stems.error.<kind>`):

| Случай | Заголовок RU / EN | Детали RU / EN | Действие |
|---|---|---|---|
| защищённый файл (Apple Music и подобные) | «Эта песня защищена» / "This song is protected" | «Песни из подписки не открываются. Подойдут MP3, M4A, WAV, AIFF или FLAC без защиты.» / "Subscription songs can't be opened. Unprotected MP3, M4A, WAV, AIFF or FLAC files work." | «Выбрать другой» |
| формат не читается | «Файл не открылся как звук» / "This file didn't open as audio" | «Попробуйте MP3, M4A, WAV, AIFF, FLAC или видео со звуком.» / "Try MP3, M4A, WAV, AIFF, FLAC or a video with sound." | «Выбрать другой» |
| в видео нет звука | «В этом видео нет звука» (текст `AudioExtraction`) | — | «Выбрать другой» |
| короче 10 с | «Слишком коротко» / "Too short" | «Для стемов нужна хотя бы 10-секундная запись.» / "Stems need at least 10 seconds." | «Выбрать другой» |
| длиннее 10 мин | «Длиннее 10 минут» / "Longer than 10 minutes" | «Возьмите отрезок до 10 минут.» / "Take a part up to 10 minutes." | «Выбрать отрезок» |
| не хватает места | «Не хватает места» / "Not enough space" | «Нужно 0,7 ГБ: стемы 170 МБ, модель 81 МБ и запас 500 МБ. Свободно 0,4 ГБ.» / "Needs 0.7 GB: 170 MB of stems, the 81 MB model and 500 MB to spare. 0.4 GB is free." | «Хранилище» |

Формула места — как у паков 59: стемы + модель (если её нет) + 500 МБ запаса.

### 1.4 Модель разделения — пак

Модель ставится через систему паков 59 (`PackManager`, `SoundPacksView`) и в IPA не входит.

- **Строка** в «Звуковых паках» — как у любого пака (`packs.row.stems-model`; id пака [А]): обложка `pack-stems-model`, название «Разделение на стемы» / "Stem separation", подписи состояний — таблица 3.4 сборки 59 без изменений. Пак не относится ни к одному инструменту, поэтому в «Для этой песни» он попадает только с фокусом из «Любой песни».
- **Деталь** (`packs.detail.stems-model`) отличается от инструментального пака тремя блоками:
  - «Что внутри» / "Inside": «Модель HTDemucs v4 · 4 стема: голос, барабаны, бас, остальное» / "HTDemucs v4 model · 4 stems: vocals, drums, bass, other". Прослушиваний нет.
  - «Где работает» / "Where it runs": «Только на этом iPhone. Звук никуда не отправляется.» / "Only on this iPhone. No audio is sent anywhere."
  - «Источник» / "Source": «Demucs (Meta AI) и порт demucs.cpp · MIT. Модель обучена на открытом наборе MUSDB18-HQ и песнях, которые авторы не раскрыли.» / "Demucs (Meta AI) and the demucs.cpp port · MIT. Trained on the open MUSDB18-HQ set and songs its authors didn't disclose." Формулировку подтверждает владелец (аналитик 60, §13 п. 5).
- **Размеры** — те же строки, что у пака 59: «Скачать» 81 МБ, «Займёт на iPhone» 81 МБ, «Во время установки ещё» до 81 МБ, «Свободно сейчас» [А].
- **Загрузка из «Любой песни»** идёт на месте, без перехода: в карточке оценки строка «Модель» превращается в «Скачивается · 42 % · 34 из 81 МБ» с полосой 4 pt. Политика сотовой сети и диалоги — из 59 (`packs.cellular.allow`, `.wait`). 81 МБ меньше порога «спрашивать для больших» (200 МБ), поэтому по умолчанию диалога нет; при «Только Wi-Fi» подпись — «Ждёт Wi-Fi · 81 МБ».
- **Нет сети и нет модели**: `LuzNotice(.info, symbol: "wifi.slash")` «Нет интернета: модель скачается, когда он появится. Песня подождёт в «Недавних».» / "Offline: the model downloads when you're back online. The song waits in Recent." Песня встаёт в «Недавние» со статусом «Ждёт модель».

### 1.5 Разделение: прогресс и фон

На месте страницы 1.3 после «Разделить». Сверху вниз:

1. `ArtPlate("stems-separating", height: 120)` — неподвижная картинка.
2. «Разделяю «Song»» / "Separating “Song”" (title3).
3. Полоса прогресса 6 pt, непрозрачная, лайм на `raised`, на всю ширину. Справа над ней — «42 %» (title2, моно, `luzNumeric`). `stems.progress`, value — «42 процента, осталось около минуты».
4. **Шаги** — четыре строки с символом слева (`circle` → кольцо → `checkmark.circle.fill`):
   - «Читаю песню» / "Reading the song";
   - «Разделяю на стемы · кусок 12 из 31» / "Separating · chunk 12 of 31";
   - «Сохраняю дорожки» / "Saving the tracks";
   - «Ищу темп, тональность и аккорды» / "Finding tempo, key and chords" — только если включено.
5. **Время** (callout, `stems.eta`):
   - до замера: «Считаю, сколько осталось…» / "Working out the time left…";
   - после 3 кусков: «Осталось около 1 мин 40 с» / "About 1 min 40 s left". До минуты время округляется до 10 с, после — до 30 с. Секундного отсчёта нет: он обещал бы точность, которой нет.
6. **Баннеры** (`LuzNotice`, по одному, матовые):

| Случай | RU | EN | Id |
|---|---|---|---|
| iPhone нагрелся (`thermalState ≥ .serious`) | «iPhone нагрелся — разделяю медленнее, чтобы не перегреть.» | "Your iPhone is warm, so I'm going slower to keep it cool." | `stems.notice.thermal` |
| энергосбережение | «Режим энергосбережения: займёт дольше.» | "Low Power Mode is on, so this takes longer." | `stems.notice.low-power` |
| заряд < 20 %, не заряжается | «Заряд 15 % — для длинной песни лучше подключить зарядку.» | "15% battery: plug in for a long song." | `stems.notice.battery` |
| медленный класс (A13, 3 ГБ ОЗУ) | «На этом iPhone разделение медленнее обычного.» | "Separation is slower than usual on this iPhone." | `stems.notice.slow-device` |

7. **Фон** (caption, `stems.background-note`):
   - с `BGContinuedProcessingTask` (iOS 26; API и идентификатор сверяет архитектор): «Можно свернуть La Grilla — iOS покажет прогресс и даст закончить.» / "You can leave La Grilla: iOS shows the progress and lets it finish.";
   - без него или после отказа системы: «Если свернуть, iOS может приостановить разделение. Оно продолжится с того же места, когда вы вернётесь.» / "If you leave, iOS may pause the separation. It continues from the same place when you're back."
   - **Системный прогресс** (заголовок и подзаголовок задачи): «La Grilla: стемы «Song»» / «42 % · около 1 мин». Отмена из системного интерфейса — то же, что «Остановить».
8. **Нижняя панель** — две стеклянные кнопки, лайма нет:
   - «Свернуть» / "Minimize" (`stems.minimize`) — закрывает шторку, разделение идёт дальше;
   - «Остановить» / "Stop" (`stems.cancel`) — `confirmationDialog` «Остановить разделение? Готовые куски сохранятся — продолжить можно позже.» / "Stop separating? Finished chunks are kept; you can continue later." [Остановить] (`stems.cancel.confirm`).

**Уведомление.** При первом «Свернуть» спрашивается разрешение на уведомления: только здесь и только один раз. Текст уведомления: «Стемы «Song» готовы» / "Stems for “Song” are ready". Отказ ничего не ломает.

**Свёрнутое разделение в студии.** Матовый `LuzNotice(.info, symbol: "waveform")` в области баннеров `StudioView.notices` (`studio.stems-progress`): «Разделяю «Song» · 42 % · ~1 мин» / "Separating “Song” · 42% · ~1 min" [Открыть] (`studio.stems-progress.open`). Стекла нет: это баннер, а не панель. Строка в «Недавних» показывает то же.

**Готово.** Шаги получают галочки, символ меняется (`symbolEffect(.replace)`), хаптика `success`. Под шагами: «Готово за 2 мин 12 с» / "Done in 2 min 12 s". Нижняя панель становится:
- лайм «Открыть песню» / "Open the song" (`stems.open-song`);
- под ней тихие ссылки «Караоке» и «Практика» (`stems.done.karaoke`, `stems.done.practice`).

**Ошибки разделения** (коралл только у ошибок; id `stems.error.<kind>`):

| Случай | RU | EN | Действие |
|---|---|---|---|
| не хватило памяти | «Не хватило памяти. Закройте другие приложения — я попробую меньшими кусками.» | "Not enough memory. Close other apps and I'll try smaller chunks." | [Ещё раз] `stems.retry` |
| остановлено системой | «Разделение остановилось на 64 %.» | "Separation stopped at 64%." | [Продолжить] `stems.resume` |
| файл исчез во время работы | «Файл песни пропал. Выберите его снова.» | "The song file is gone. Choose it again." | [Выбрать] |
| модель повреждена | «Файлы модели повреждены — скачаю заново (81 МБ).» | "The model files are damaged; I'll download them again (81 MB)." | [Скачать] `packs.repair.stems-model` |
| результат почти пустой (инструментал) | `LuzNotice(.info)`: «Голоса почти нет — похоже, это инструментал. Дорожка «Голос» тихая.» | "There's hardly any voice; it sounds like an instrumental. The Vocals track is quiet." | — |
| темп не нашёлся | `LuzNotice(.info)`: «Темп не нашёлся: сетка выключена, стемы играют как есть.» | "No steady tempo found: the grid is off and the stems play as they are." | [Задать темп] |

**Оценка времени [А]** (до замера, на песню в 3 минуты; масштабируется по длине):

| Класс | Пример | Подпись |
|---|---|---|
| A17 и новее | iPhone 15 Pro, 16, 17 | «около 1–2 мин» |
| A15–A16 | iPhone 13, 14 | «около 2–3 мин» |
| A13–A14 | iPhone 11, SE 2, 12 | «около 3–6 мин» |

### 1.6 Результат: стемы как дорожки

Открывается новая песня. Имя — название трека; в «Проектах» подпись «стемы · 92 BPM · Ре минор».

- **Дорожки.** Четыре аудиодорожки (или две в режиме «Голос и минус») во всю длину. Это аудиодорожки 2.0 [60]: стерео, до 10 минут. Предел ассета 32 МБ нужно поднять (§14). Цвета по смыслу Luz:

| Стем | RU | EN | Цвет | Обложка |
|---|---|---|---|---|
| vocals | Голос | Vocals | `mint` (мелодия) | `stem-vocals` |
| drums | Барабаны | Drums | `drums` | `stem-drums` |
| bass | Бас | Bass | `bass` | `stem-bass` |
| other | Остальное | Other | `harmony` | `stem-other` |
| backing (режим 2) | Минус | Backing | `harmony` | `stem-other` |

  Коралл не используется.
- **Сетка.** BPM и первый сильный удар найдены — такты Grid совпадают с песней. Тональность ставится в проект. Черновик аккордов ложится на дорожку аккордов с отметками уверенности, как в 59. Часть одна — «Песня» / "Song", её можно делить как обычно.
- **Grid.** Ярлыки аудиодорожек стемов (`grid.audio-track.N`) открывают Пульт стемов, а не прежний `AudioTracksView`. M и S на ярлыке — прежние (`grid.audio-mute.N`, `grid.audio-solo.N`).
- **Удержание ярлыка** (контекстное меню 60 плюс два пункта): «Пульт стемов» / "Stems panel", «Аккорды и ноты…» / "Chords and notes…", затем пункты 60 «Обработка…» и «Лучший дубль…». «Записать сюда» у стема скрыт.
- **Микшер.** Стемы — полосы аудиодорожек 60 после MIDI-каналов (`mixer.audio.N`, `mixer.audio-mute.N`, `mixer.audio-solo.N`; BUILD60_DESIGN §1.7). M и S в Микшере, в Grid и в Пульте стемов — одно состояние. Обработка стема (EQ, комната) — инспектор 60 через `mixer.audio.N.fx`.
- **Баннер первого открытия** — `LuzNotice(.info, symbol: "waveform")` (`stems.welcome`):
  - RU: «Это стемы песни. В «Стемах» можно убрать голос, замедлить или найти аккорды.» [Стемы] (`stems.welcome.open`) · [Понятно]
  - EN: "These are the song's stems. In Stems you can mute the vocals, slow down or find the chords." [Stems] · [Got it]
- **Дальше.** Если аккорды найдены — в Пульте стемов карточка «Аккорды есть — можно сыграть свою подложку» / "Chords found: you can play your own backing" [Подложка] (`stems.backing`). Она открывает прежний Backing. Claude там получает только аккорды и форму.

### 1.7 Пульт стемов (`StemMixSheet`)

Стеклянная шторка `.medium`/`.large`, навигация «Стемы» / "Stems", «Готово» (`stem-mix.done`). На iPad — боковая панель (§4.6).

1. **Быстро** — `ChipFlow` из трёх чипов 44 pt (матовые, `CapsuleLabel`-стиль):
   - «Убрать голос» / "Mute vocals" (`stem-mix.preset.no-vocals`);
   - «Только голос» / "Vocals only" (`stem-mix.preset.vocals-only`);
   - «Всё вернуть» / "Back to all" (`stem-mix.preset.all`).
   Каждый чип — одна правка микшера с одной отменой. Выбранного состояния у чипов нет: состояние видно в строках.
2. **Строки** `StemRow` — матовая карточка, строки по 92 pt (`stem-mix.row.<stem>`):
   - строка 1: обложка 40 (радиус 10) · имя (headline) и мета (caption, muted): «−6 дБ · по центру» · M 44×44 (`speaker.slash.fill` / `speaker.wave.2.fill`; `stem-mix.mute.<stem>`) · S 44×44 (буква «S», заливка лаймом при включении; `stem-mix.solo.<stem>`);
   - под именем — метр 3 pt (непрозрачный, 15 Гц из снимка, как `LevelBar`);
   - строка 2: `Slider` громкости −40…+6 дБ шагом 1 (`stem-mix.volume.<stem>`) и значение «−6 дБ» (моно, 52 pt).
   - На 375 pt ширина текста — 171 pt, на 440 — 236.
   - В VoiceOver строка — контейнер `.contain`; M, S и громкость — по одному элементу. Действия: «Только этот», «Громче на 3 дБ», «Тише на 3 дБ».
3. **Меню строки** (контекстное): «Аккорды и ноты из этого стема…» / "Chords and notes from this stem…" (`stem-mix.row.<stem>.notes`), «Только этот», «Сбросить громкость», «Экспорт стема…», «Удалить стем» (разрушительное, последним; подтверждение с размером).
4. **Аккорды и ноты** — тихая кнопка во всю ширину «Аккорды и ноты из стема…» / "Chords and notes from a stem…" (`stem-mix.notes`).
5. **Подвал** (caption): права (1.2) и «Стемы занимают 170 МБ · удалить можно в Настройках › Хранилище.» / "Stems use 170 MB · remove them in Settings › Storage."
6. **Нижняя панель** (`safeAreaBar`): две стеклянные кнопки поровну — «Караоке» / "Karaoke" (`stem-mix.karaoke`, `music.mic`) и «Практика» / "Practice" (`stem-mix.practice`, `metronome`). Лайма нет: на шторке нет главного действия.

**Крупный шрифт:** строка в столбик (обложка скрыта, M и S под именем), чипы переносятся.

### 1.8 Караоке (`KaraokeView`)

`fullScreenCover`, сплошной (`luzSolidChrome = true`): это поверхность реального времени, как Perform. Стекла и размытия нет; плавной прокрутки текста нет (§8 DESIGN_SYSTEM_RU).

**Раскладка, портрет 375 pt:**
1. **Верхняя полоса** 52 pt, `panel`: слева «Готово» (`karaoke.done`); по центру название (headline, 1 строка); справа меню «Aa» — размер текста «Обычный · Крупный · Огромный» (`karaoke.text-size`).
2. **Текст** — всё свободное место, по центру, поля 24:
   - прошлая строка — `muted`, 60 %;
   - **текущая** — `title` semibold expanded (крупный — `largeTitle`, огромный — 40 pt), `studioText`; текущее слово или слог (если текст привязан) — лаймовое подчёркивание 3 pt и лаймовый текст;
   - две следующие строки — `muted`;
   - над текстом `SmallHeading` с именем части («ПРИПЕВ»), если текст лежит по частям.
   - Подсветку двигает маленький вид, который один читает тик транспорта, как `PlayingHighlight`. Остальной экран тик не читает.
3. **Нижняя панель** — непрозрачная, `panel`, шов сверху:
   - строка позиции: «1:12» · `Slider` перемотки (`karaoke.scrub`) · «3:42» (моно);
   - «Голос» / "Vocals" — `StudioSegments(identifier: "karaoke.voice")`: «Выкл · Тихо · Как есть» / "Off · Quiet · As is" (`karaoke.voice.0…2`). «Тихо» — голос на −15 дБ как подсказка;
   - транспорт: «−10 с» (44, `karaoke.back`) · `LuzPlayKey` 58 (сплошной лайм, `karaoke.play`) · «+10 с» (44, `karaoke.forward`);
   - справа от транспорта — «Тональность −2…+2» (`Stepper` 44, `karaoke.key`), подпись «Сдвиг для вашего голоса» / "Shift for your voice" (вторая очередь, §17);
   - тихая коралловая кнопка «Спеть и записать» / "Sing and record" (`karaoke.record`) — запись в аудиодорожку «Мой голос» через вокальную студию [60].
4. **Ландшафт iPhone:** текст слева (60 %), панель справа колонкой (40 %).

**Состояния текста:**

| Состояние | Что видно | Id |
|---|---|---|
| текста нет | `LuzEmptyState(art: "empty-lyrics", symbol: "text.quote", title: «Текста пока нет» / "No lyrics yet", detail: «Вставьте или наберите текст — La Grilla не ищет тексты в интернете.» / "Paste or type them: La Grilla doesn't look lyrics up online.", action: «Добавить текст» / "Add lyrics")` → `LyricsView` | `karaoke.empty`, `karaoke.add-lyrics` |
| текст есть, не привязан | текст по частям, листается сам по смене части. Над текстом `LuzNotice(.info)`: «Строки не привязаны ко времени. Привязать к голосу из стема?» / "Lines aren't timed. Fit them to the vocal stem?" [Привязать] | `karaoke.sync-notice`, `karaoke.align` |
| привязываю | `LoadingSkeleton(caption: «Слушаю голос… 30 %» / "Listening to the vocals… 30%")` вместо баннера | `karaoke.aligning` |
| привязан | строки и слоги идут за песней; итог тостом: «Привязал 182 из 196 слогов. Отмеченные строки стоит проверить.» / "Fitted 182 of 196 syllables. Check the marked lines." Строки с неуверенными слогами — пунктирное подчёркивание слоновой костью | `karaoke.aligned` |
| режим «Голос и минус» | то же, «Голос» управляет стемом «Голос» | — |

**Привязка** = «Голос в MIDI» 59 на стеме «Голос» (мелодия) с включёнными «Словами под нотами» сборки 60 (`voice.words`, BUILD60_DESIGN §6.2): слоги текста части ложатся по началам спетых нот, распознавания речи нет. Получившаяся дорожка «Голос нотами» заглушена и в песне не звучит. Одна отмена убирает и её, и привязку. Править слоги можно в Piano Roll (`notes.tools.syllables`, 60).

**VoiceOver.** Текущая строка — один элемент `karaoke.line` с действием «Прочитать строку». Смена строки объявляется не чаще раза в 4 с и только при включённом «Читать строки вслух» в меню «Aa».

### 1.9 Практика 2.0

Прежний `PracticePlayerView` («Work out a song», I42) становится общей «Практикой»: работает и со стемами, и с файлом без разделения. Навигация «Практика» / "Practice", «Готово». Шторка `.large`, `.content`.

1. **Источник** (`practice.source`): «Song · 4 стема» или «Song · без разделения [Разделить ›]» (`practice.separate`). Для обычной песни La Grilla — её название и «вся песня».
2. **Обзор** — `WaveformOverview`, 72 pt, непрозрачный инструмент (`practice.wave`):
   - волна суммы (слоновая кость 60 %), отметки частей, плейхед слоновой кости 2 pt;
   - петля — лаймовая заливка 16 % и две лаймовые черты 2 pt с ручками 44×72 (`practice.loop.start`, `practice.loop.end`). Ручки липнут к тактам, если сетка есть;
   - под обзором: «Петля 1:12–1:28 · 8 тактов» / "Loop 1:12–1:28 · 8 bars" (моно; `practice.loop.label`);
   - чипы: «Эта часть» / "This part" (`practice.loop.part`), «4 такта» (`practice.loop.4`), «8 тактов» (`practice.loop.8`), «Вся песня» / "Whole song" (`practice.loop.all`);
   - сдвиг петли «‹ Такт» / «Такт ›» (44, `practice.loop.earlier`, `.later`).
3. **Скорость** (`SmallHeading` «Скорость» / "Speed"):
   - крупно «75 %» (title2, моно);
   - `Slider` 50…100 шагом 5 (`practice.speed`, id 42 сохранён);
   - чипы «50» «70» «85» «100» (`practice.speed.50`, `.70`, `.85`, `.100`) — каждый одна кнопка;
   - caption «Высота не меняется» / "Pitch stays the same";
   - переключатель «Разгоняться самому: +5 % каждые 2 круга до 100 %» / "Speed up on its own: +5% every 2 loops up to 100%" (`practice.ramp`; вторая очередь).
4. **Я играю** (`SmallHeading` «Я играю» / "I'm playing"; только со стемами):
   - `ChipFlow`: «Голос», «Барабаны», «Бас», «Остальное», «Ничего» (`practice.mine.vocals|drums|bass|other|none`); выбранный чип — лаймовая обводка и галочка;
   - `StudioSegments(identifier: "practice.mine-level")`: «Выключить · Тихо» / "Off · Quiet" (`practice.mine-level.0…1`), caption «Тихо — на 15 дБ, чтобы слышать подсказку.» / "Quiet is 15 dB down, so you still hear a guide."
   - Без стемов на месте блока: `LuzNotice(.info)` «Чтобы убрать свой инструмент, разделите песню на стемы.» [Разделить] (`practice.separate`).
5. **Тональность** — `Stepper` ±6 полутонов (`practice.pitch`), подпись «Под ваш инструмент или голос» / "To suit your instrument or voice".
6. **Счёт** — «Отсчёт перед кругом» / "Count-in before each loop" (`practice.count-in`) и «Метроном» / "Click" (`practice.click`). Без сетки оба неактивны, подпись «Нужен темп песни» / "Needs the song's tempo".
7. **Подвал**: «Скорость, петля и тональность — только для практики: песня и экспорт не меняются.» / "Speed, loop and key are for practice only: the song and exports don't change."
8. **Нижняя панель**: лайм «Играть петлю» / "Play loop" ↔ «Стоп» / "Stop" (`practice.play`, id 42 сохранён). Одна лаймовая кнопка на экране.

В песне со стемами практика идёт через транспорт студии: MIDI-дорожки следуют скорости, аудио растягивается без смены высоты (Signalsmith, MIT). Для файла без разделения остаётся `PracticePlayer`. Скорость практики в проект не пишется.

### 1.10 Аккорды и ноты из стема (`StemNotesView`)

Шторка `.large`, навигация «Аккорды и ноты» / "Chords and notes".

1. **Из какого стема** — сетка 2×2 из `SelectableTile` с обложкой 44 (`stem-notes.source.<stem>`).
2. **Что получить** — зависит от стема, `StudioSegments(identifier: "stem-notes.kind")`:

| Стем | Варианты | Куда ляжет | Основа |
|---|---|---|---|
| Голос | «Мелодия» | новая мелодическая дорожка «Голос нотами» | «Голос в MIDI» 59, режим «Мелодия», с изгибами и вибрато |
| Бас | «Басовая линия» | дорожка баса | 59, «Мелодия», диапазон баса |
| Остальное (Минус) | «Аккорды» (по умолчанию) · «Верхний голос» | дорожка аккордов / мелодии | 59, «Аккорды» (`ChordTranscriber`) |
| Барабаны | «Ритм · черновик» | новый дубль на ударных | онсеты и классы «бочка · малый · хэт» |

3. **Где** (`stem-notes.range`): «Вся песня» / "Whole song" · «Петля 1:12–1:28» · «Часть «Припев»».
4. **Точность** (caption, `info.circle`; `stem-notes.accuracy`):
   - мелодия: «Лучше всего на чистом голосе. Бэк-вокал и эффекты дают ноты под вопросом — они отмечены.» / "Works best on a clean voice. Backing vocals and effects give unsure notes; they're marked.";
   - аккорды: «Лучше всего, когда гитара или клавиши звучат ровно. У каждого аккорда видно, насколько я уверен.» / "Works best when guitar or keys play steadily. Each chord shows how sure I am.";
   - ритм: «Черновик: бочка, малый и хэты. Сбивки проверьте сами.» / "A draft: kick, snare and hats. Check the fills yourself."
5. **Нижняя панель**: лайм «Найти аккорды» / "Find chords" или «Найти ноты» / "Find notes" (`stem-notes.run`).
6. **Анализ**: `LoadingSkeleton(caption: «Слушаю «Остальное»… 40 %» / "Listening to “Other”… 40%")`, «Отмена» в тулбаре.
7. **Разбор** — компоненты результата «Голоса в MIDI» 59: полоса аккордов с точками уверенности, мини-ролл с изгибами, привязка, «Слушать как…». Источник подписан «Из стема «Остальное»» / "From the “Other” stem" (`stem-notes.from`). Лайм — «Поставить аккорды» / "Use chords" или «Добавить мелодию» / "Add melody" (`stem-notes.apply`). Подпись: «Аккорды лягут на дорожку аккордов; стем не изменится. Одна отмена вернёт прежнее.» / "Chords go on the chord track; the stem stays as it is. One Undo brings back what was there."

### 1.11 Права

| Где | Текст RU | Текст EN | Id |
|---|---|---|---|
| под кнопкой импорта, всегда | «Для личной практики. Делитесь только тем, на что у вас есть права.» | "For personal practice. Share only what you have the rights to." | `stems.rights` |
| первый импорт, один раз | «Стемы для практики, караоке и разбора. Публикуя результат, соблюдайте авторские права.» | "Stems are for practice, karaoke and learning. Respect copyright when you publish the result." | `stems.rights-intro` |
| Экспорт аудио, если в песне есть импортированный звук | `LuzNotice(.info, symbol: "c.circle")`: «В песне есть звук из импортированной записи. Публикуйте, только если у вас есть права.» | "This song contains audio from an imported recording. Publish only if you have the rights." | `export.rights-notice` |
| ремикс-ссылка | caption: «Ссылка не содержит звук песни — только ваши ноты и аккорды.» | "The link doesn't carry the song's audio, only your notes and chords." | `remix.no-audio` |
| комната | §2.9 | §2.9 | `room.stems-offer` |
| квитанция экспорта | «Источник: ваш импорт «song.mp3», стемы сделаны на этом iPhone» | "Source: your import “song.mp3”, stems made on this iPhone" | `RenderReceipt.source` |
| Благодарности | «Разделение на стемы: Demucs (Meta AI) и demucs.cpp — MIT» | "Stem separation: Demucs (Meta AI) and demucs.cpp, MIT" | `settings.acknowledgements` |

Экспорт ничего не блокирует: предупреждение — информация, а не запрет.

### 1.12 Хранилище стемов

Настройки › Хранилище:
- «Модель разделения» / "Separation model" — «81 МБ» › деталь пака (`settings.storage.stems-model`);
- «Стемы песен» / "Song stems" — «1,2 ГБ» › список (`settings.storage.stems`).

Список: строки «Song · 170 МБ · 2 дня назад», смахивание «Удалить стемы» / "Remove stems". Подвал: «Оригинал остаётся: песню можно разделить снова. Проект и ваши правки не меняются.» / "The original stays, so you can separate again. The project and your edits don't change." После удаления дорожки стемов в песне тихие: ярлык с капсулой «звук удалён» / "audio removed" и кнопкой «Разделить снова» в Пульте стемов (`stem-mix.reseparate`).

### 1.13 Id стемов (сводно)

- Главная и импорт: `stems.done`, `stems.import`, `stems.rights`, `stems.rights-intro`, `stems.model-card`, `.more`, `stems.recent.<id>` (`.open`, `.separate`, `.progress`, `.resume`), `stems.empty`, `stems.storage`, `stems.open-in.separate`, `stems.open-in.practice`, `stems.mode.0…1`, `stems.range`, `stems.range.apply`, `stems.detect.tempo|key|chords`, `stems.estimate`, `stems.start`, `stems.error.<kind>`.
- Прогресс: `stems.progress`, `stems.eta`, `stems.notice.thermal|low-power|battery|slow-device`, `stems.background-note`, `stems.minimize`, `stems.cancel`, `stems.cancel.confirm`, `stems.retry`, `stems.resume`, `stems.open-song`, `stems.done.karaoke`, `stems.done.practice`.
- Студия: `studio.stems-progress`, `.open`, `stems.welcome`, `.open`, `stems.backing`, `grid.stems`, `grid.audio-track.N`.
- Пульт: `stem-mix.done`, `stem-mix.preset.no-vocals|vocals-only|all`, `stem-mix.row.<stem>`, `stem-mix.mute.<stem>`, `stem-mix.solo.<stem>`, `stem-mix.volume.<stem>`, `stem-mix.row.<stem>.notes`, `stem-mix.notes`, `stem-mix.karaoke`, `stem-mix.practice`, `stem-mix.reseparate`.
- Караоке: `karaoke.done`, `karaoke.text-size`, `karaoke.line`, `karaoke.scrub`, `karaoke.voice.0…2`, `karaoke.back`, `karaoke.play`, `karaoke.forward`, `karaoke.key`, `karaoke.record`, `karaoke.empty`, `karaoke.add-lyrics`, `karaoke.sync-notice`, `karaoke.align`, `karaoke.aligning`, `karaoke.aligned`.
- Практика: `practice.source`, `practice.separate`, `practice.wave`, `practice.loop.start|end|label|part|4|8|all|earlier|later`, `practice.speed` (42), `practice.speed.50|70|85|100`, `practice.ramp`, `practice.mine.<stem>|none`, `practice.mine-level.0…1`, `practice.pitch`, `practice.count-in`, `practice.click`, `practice.play` (42), `practice.load` (42, для файла без стемов).
- Аккорды и ноты: `stem-notes.source.<stem>`, `stem-notes.kind.N`, `stem-notes.range`, `stem-notes.accuracy`, `stem-notes.run`, `stem-notes.from`, `stem-notes.apply`.
- Входы: `project.from-song`, `project.template.any-song`, `command.stems|karaoke|practice`.
- Права и хранилище: `export.rights-notice`, `remix.no-audio`, `settings.storage.stems-model`, `settings.storage.stems`; пак — id 59 (`packs.row.stems-model` и другие).

### 1.14 Движение

- Прогресс — `.linear(0.2)` на каждое обновление; при Reduce Motion меняется только значение.
- Шаги — галочка через `symbolEffect(.replace)`; при Reduce Motion — только `replace`.
- Готово — хаптика `success` остаётся при любых настройках.
- Строки Пульта — без анимации: это инструмент.
- Караоке: смена строки — наплыв 0,15 с; при Reduce Motion строка меняется сразу, без сдвига и масштаба. Подсветка слова — мгновенная всегда.
- Ручки петли — `Luz.Motion.drag` за пальцем; при Reduce Motion без пружины.
- Баннеры — `Luz.Transition.drop`; при Reduce Motion — наплыв.

### 1.15 UI-тесты стемов

`UITests/Build61StemsUITests.swift` (аргументы — §12):
1. `testImportSeparateOpen` (`--stems-fixture=ready`, `--stems-model=installed`): `project.from-song` → фикстура-файл → `stems.mode.0` → `stems.start` → `stems.progress` доходит до 100 → `stems.open-song` → в Grid 4 аудиодорожки; `grid.audio-track.0` открывает `stem-mix.row.vocals`.
2. `testModelDownloadThenSeparate` (`--stems-model=none`, `--pack-source=fixture`): в `stems.start` текст «Download model and separate · 81 MB» → загрузка → разделение начинается само.
3. `testMinimizeAndNotice` (`--stems-fixture=slow`): `stems.minimize` → в студии `studio.stems-progress` → `.open` возвращает прогресс.
4. `testCancelAndResume` (`slow`): `stems.cancel` → `stems.cancel.confirm` → в «Недавних» `stems.recent.<id>.resume` → продолжает с того же процента.
5. `testErrors`: `protected` → `stems.error.protected`; `too-short` → `stems.error.short`; `no-space` → `stems.error.space`; `oom` → `stems.error.memory` → `stems.retry`.
6. `testLongSongRange` (`long-140-bars`): `stems.range` виден → `stems.range.apply` → песня 128 тактов.
7. `testStemMixPresets`: `stem-mix.preset.no-vocals` → value `stem-mix.mute.vocals` = «On»; одна отмена возвращает.
8. `testRightsNotices`: `stems.rights` виден на главной; Экспорт WAV песни со стемами → `export.rights-notice`.
9. `testVocalsBackingMode`: `stems.mode.1` → 2 дорожки «Vocals» и «Backing».

`UITests/Build61PracticeKaraokeUITests.swift`:
1. `testPracticeLoopAndSpeed`: `stem-mix.practice` → `practice.loop.8` → `practice.loop.label` содержит «8 bars»; `practice.speed.70` → value `practice.speed` = 70 %; `practice.play` играет; после закрытия темп проекта не изменился.
2. `testMineMute`: `practice.mine.bass` → `practice.mine-level.0` → в Пульте value `stem-mix.mute.bass` = «On» только во время практики; после «Готово» — «Off».
3. `testPracticeWithoutStems` (файл без разделения): `practice.load` → `practice.separate` виден; блок «Я играю» заменён баннером.
4. `testKaraokeEmptyLyrics`: `stem-mix.karaoke` → `karaoke.empty` → `karaoke.add-lyrics` открывает текст.
5. `testKaraokeAlign` (`--stems-fixture=vocals-lyrics`): `karaoke.align` → `karaoke.aligned`; `karaoke.voice.0` глушит голос.
6. `testStemNotesChords` (`--voice-fixture=chords`): `stem-mix.notes` → `stem-notes.source.other` → `stem-notes.run` → полоса `voice.chord.0` → `stem-notes.apply` → аккорды на дорожке; одна отмена.
7. `testKaraokeReduceMotion` (`--reduce-motion`): смена строки без анимации (кадр сразу после смены уже показывает новую строку).

## 2. Комната рядом

Локальная совместная работа на iPhone и iPad в одной комнате: Network framework, Bonjour и одноранговый Wi-Fi, хост — источник правды, `ProjectMerge` при возвращении (аналитик 60, §4.3). Без интернета, аккаунтов и сервера. До 4 человек [А].

### 2.1 Входы

| Вход | RU | EN | Id |
|---|---|---|---|
| Проекты | «Играть вместе рядом» (`person.2.wave.2`) | "Play together nearby" | `room.open` |
| Экспорт, рядом с ремикс-ссылкой | «Позвать в комнату» | "Invite to a room" | `export.room` |
| Команды | «Комната рядом» | "Room nearby" | `command.room` |
| QR-код хозяина, снятый системной Камерой | ссылка `lagrilla://room?…` открывает приложение и сразу вход (2.4) | — | — |

На первом экране и в онбординге комнаты нет: поиск устройств вызвал бы системный запрос «Локальная сеть» без объяснения.

### 2.2 Знакомство и локальная сеть

Первый раз — страница знакомства (`room.intro`), шторка `.large`:
1. `ArtPlate("room-hero", height: 120)`.
2. «Сочиняйте вместе рядом» / "Write together, side by side" (title).
3. Три строки с символами:
   - `person.2` «До четырёх iPhone и iPad в одной комнате правят одну песню: аккорды, бит, мелодию, текст.» / "Up to four iPhones and iPads in one room edit one song: chords, beat, melody, lyrics.";
   - `play.circle` «Общий Play и темп: все слышат один такт.» / "Shared Play and tempo: everyone hears the same bar.";
   - `lock.shield` «Без интернета и аккаунтов: устройства связаны напрямую, связь зашифрована.» / "No internet, no accounts: devices talk directly, encrypted."
4. Блок «Сначала iOS спросит про локальную сеть» / "First, iOS will ask about the local network" (`room.permission-explain`, матовая карточка, `ArtPlate("room-local-network", height: 96)`):
   - RU: «Так La Grilla найдёт устройства рядом в вашей Wi-Fi-сети или напрямую. Нажмите «Разрешить» в окне iOS. В интернет ничего не уходит.»
   - EN: "That's how La Grilla finds devices near you on your Wi-Fi or directly. Tap Allow in the iOS prompt. Nothing goes to the internet."
5. Нижняя панель: лайм «Продолжить» / "Continue" (`room.intro.continue`) — запускает поиск и тем самым системный запрос; тихая «Не сейчас» / "Not now" в тулбаре.

**Строка `NSLocalNetworkUsageDescription`:**
- RU: «La Grilla ищет iPhone и iPad рядом, чтобы вы сочиняли вместе в одной комнате. В интернет ничего не уходит.»
- EN: "La Grilla looks for iPhones and iPads nearby so you can write together in the same room. Nothing goes to the internet."

`NSBonjourServices`: `_lagrilla-room._tcp` [А].

**Доступ запрещён.** API статуса у iOS нет: признак — `policyDenied` у браузера. Экран `room.denied`:
- `LuzEmptyState(art: "room-local-network", symbol: "wifi.exclamationmark", title: «Нет доступа к локальной сети» / "No local network access")`;
- детали: «Включите: Настройки › Конфиденциальность и безопасность › Локальная сеть › La Grilla.» / "Turn it on: Settings › Privacy & Security › Local Network › La Grilla.";
- действие «Открыть Настройки» / "Open Settings" (`room.denied.settings`), второе «Проверить снова» / "Check again" (`room.denied.retry`).

### 2.3 Экран комнаты: создать или войти (`RoomView`)

Навигация «Комната рядом» / "Room nearby", «Готово». Сверху вниз:

1. **Имя** (один раз, `alert` с полем; `room.name`): «Как подписать вас в комнате?» / "What name should the room show?" По умолчанию «Музыкант» / "Musician". Имя устройства iOS не отдаёт, поэтому спрашиваем. Позже имя меняется в Настройках.
2. **Создать** — матовая карточка (`room.create-card`):
   - «Песня: «Лето» ›» / "Song: “Summer” ›" (`room.song`) — по умолчанию открытая песня, меню проектов;
   - строка «12 МБ со звуками · откроется у гостей копией» / "12 MB with sounds · guests get a copy";
   - кнопка лайм «Открыть комнату» / "Open a room" (`room.host`) — одна лаймовая на экране.
3. **Рядом** / "Nearby" (`SmallHeading` с маленьким `ProgressView`, пока идёт поиск). Строки 64 pt (`room.nearby.<id>`):
   - `ParticipantBadge` хозяина 32 · «Комната Ани» / "Anya's room" (headline) · «Лето · 2 из 4» (caption);
   - справа «Войти» / "Join" — тихая кнопка 44 (`room.join.<id>`);
   - полная комната: «4 из 4 · заполнена», кнопка неактивна; закрытая хозяином: «вход закрыт».
4. **Пусто** (`room.nearby.empty`, `LuzEmptyState(art: "empty-room", symbol: "dot.radiowaves.left.and.right")`):
   - «Рядом пока никого» / "No one nearby yet";
   - «Попросите друга открыть «Комната рядом» на своём iPhone. Wi-Fi и Bluetooth должны быть включены; роутер не обязателен.» / "Ask a friend to open Room nearby on their iPhone. Wi-Fi and Bluetooth must be on; a router isn't needed."
5. **По QR-коду** (caption, `qrcode`): «Или наведите камеру iPhone на QR-код на экране хозяина.» / "Or point your iPhone camera at the QR code on the host's screen."
6. **Подвал приватности** (всегда, 2.13).

### 2.4 Вход: код и подтверждение

**Гость:**
1. Касание «Войти» → `confirmationDialog`: «Войти в комнату Ани? Песня «Лето» · 12 МБ» / "Join Anya's room? “Summer” · 12 MB" [Войти] (`room.join.confirm`).
2. Ожидание (`room.waiting`): «Ждём, пока Аня пустит» / "Waiting for Anya to let you in". Под ним код крупно — «4 7 1 9» (title, моно, разрядка) — и «Этот же код видит Аня» / "Anya sees the same code". [Отмена] (`room.waiting.cancel`).
3. Получение песни (`room.receiving`): полоса и «Получаю песню · 3 из 12 МБ» / "Getting the song · 3 of 12 MB". Звуки передаются один раз, по sha256.
4. Студия открывает копию «Лето (комната Ани)» / "Summer (Anya's room)". Своя открытая песня перед этим сохраняется и не меняется.

**Хозяин** — системный `alert`: «Борис хочет войти · код 4719» / "Boris wants to join · code 4719", кнопки «Пустить» / "Let in" (`room.admit`) и «Не пускать» / "Decline" (`room.decline`). Отказ у гостя: «Аня не пустила в комнату.» / "Anya didn't let you in."

**QR** (панель комнаты, «Показать QR-код», `room.qr`):
- код 220×220, нарисованный кодом (CoreImage), на светлой плашке с полями 16;
- подпись «Наведите камеру iPhone — откроется La Grilla» / "Point an iPhone camera at it; La Grilla opens";
- в коде одноразовый ключ, поэтому вход без подтверждения. У хозяина тост «Борис вошёл по QR-коду» / "Boris joined with the QR code".

### 2.5 В комнате: полоса комнаты (`RoomStrip`)

В `topBar` студии, под шапкой (слот `tourCard`). Своя стеклянная капсула высотой 44 в контейнере верхней панели. Стекло не интерактивное: внутри одна кнопка, которая открывает панель комнаты (`room.strip`). На Jam — сплошная, как вся оболочка.

Состав слева направо:
- стопка `ParticipantBadge` по 28 pt с перекрытием 8 (до 4);
- «Комната Ани» (subheadline semibold, 1 строка);
- статус (caption) — таблица ниже;
- `chevron.down`.

| Статус | Символ | RU | EN |
|---|---|---|---|
| всё хорошо | — | «вместе» | "together" |
| догоняю правки | кольцо | «догоняю…» | "catching up…" |
| связь слабая (RTT > 80 мс или потери) | `wifi` | «связь слабая» | "weak connection" |
| нет связи | `wifi.exclamationmark` | «нет связи · пробую снова» | "offline · retrying" |
| кто-то нажал Play | `play.fill` | «▶ Борис» на 2 с | "▶ Boris" for 2 s |

**375 pt:** капсула во всю ширину минус 32; имя комнаты обрезается раньше статуса. **Ландшафт iPhone:** только стопка значков и статус-символ в компактной шапке. В VoiceOver полоса — одна кнопка: «Комната Ани, 3 участника, вместе. Открыть панель комнаты».

### 2.6 Участники и цвета (`ParticipantBadge`)

Цвет даёт хозяин при входе, и он одинаков на всех устройствах. Лайм (игра и главное действие) и коралл (запись и опасность) людям не достаются. Цвет никогда не единственный признак: у каждого участника ещё фигура и инициалы.

| Порядок входа | Токен | Фигура | Пример |
|---|---|---|---|
| 1 (хозяин) | `studioText` (слоновая кость) | `circle.fill` | «А» |
| 2 | `harmony` (янтарь) | `square.fill` | «Б» |
| 3 | `drums` (лаванда) | `triangle.fill` | «В» |
| 4 | `bass` (бирюза) | `diamond.fill` | «Г» |

- Значок: круг 28–32 pt, кольцо 2 pt цвета участника (2,5 pt при Increase Contrast), инициалы (caption2 semibold, `studioText`), фигура 10 pt в правом нижнем углу.
- Ваш значок подписан «вы» / "you" в панели комнаты.
- Ярлыки и рамки присутствия **никогда не заливают** дорожки цветом участника — только обводка и капсула с именем. Поэтому янтарная рамка над ударной дорожкой не спорит с цветом дорожки.

### 2.7 Кто что правит

Присутствие — эфемерные сообщения «фокус участника» не чаще 5 раз в секунду. В песню они не пишутся.

- **Grid.** Выделение или клип, который трогает участник, — `PresenceOutline`: обводка 2 pt цвета участника и над ней капсула `CapsuleLabel` с именем и фигурой («▲ Вера»). Касаний не ловит (`allowsHitTesting(false)`). Своё выделение — прежнее.
- **Ярлыки дорожек** — маленький значок 20 pt участника, который правит эту дорожку.
- **Микшер** — значок над каналом, чей фейдер тянут; фейдер у вас движется сам.
- **Шторки** — в панели комнаты у участника подпись: «правит аккорды · Припев» / "editing chords · Chorus", «в Piano Roll · Мелодия», «слушает» / "listening".
- **Подсказка при встрече.** Если вы начинаете править такты, которые правит другой, в полосе подсказок Grid появляется чип на 4 с (`room.presence-hint`): «Вера сейчас правит такты 9–12» / "Vera is editing bars 9–12". Ничего не блокируется.

### 2.8 Общий транспорт и темп

- **Play/Stop** у любого участника запускает всех с одного такта (смещение часов по соединению; рассинхрон ≤ 5 мс [А]). Отсчёт общий.
- Хозяин может включить «Транспорт только у меня» / "Only I control the transport" (`room.transport-host-only`). Тогда у гостей Play неактивен, подпись «Транспортом управляет Аня» / "Anya controls the transport".
- **Темп и тональность** меняет любой, хозяин упорядочивает правки. У остальных тост `room.tempo-changed`: «Борис: 96 BPM» / "Boris: 96 BPM".
- **Отмена — только своё.** Подпись в панели: «Отмена отменяет только ваши правки.» / "Undo undoes only your own changes." Если ваше место уже изменил другой — тост «Не получилось отменить: Вера уже изменила это место.» / "Couldn't undo: Vera has already changed that spot."
- **Живая игра звучит на своём устройстве; записанное появляется у всех.** Дубль, ноты и аккорды становятся правкой после остановки записи. Живого обмена нотами в 61 нет (§17).

### 2.9 Где звучит песня

В панели комнаты (только хозяин): `StudioSegments(identifier: "room.sound")` «Везде · Только у хозяина» / "Everywhere · Host only" (`room.sound.0…1`). Подписи:
- «Везде — каждый слышит песню со своего устройства.» / "Everywhere: each device plays the song.";
- «Только у хозяина — удобно, если хозяин подключён к колонке.» / "Host only: handy when the host is on a speaker."

Гость может «Заглушить у меня» / "Mute on my device" (`room.mute-me`); на песню это не влияет.

**Стемы и тяжёлые звуки.** Стемы автоматически не передаются. В панели хозяина есть строка `room.stems-offer`:
- RU: «Стемы остаются у хозяина. Отправить участникам · 170 МБ? Делитесь, только если у вас есть права.» [Отправить]
- EN: "Stems stay on the host. Send them to guests · 170 MB? Share only if you have the rights." [Send]

Пока стемов у гостя нет, его дорожки стемов тихие, ярлык с капсулой «звук у хозяина» / "audio on host's device".

### 2.10 Конфликты — мягко

| Случай | Что видно | Id |
|---|---|---|
| вы и другой изменили одно поле почти одновременно; хозяин принял чужое | тост: «Вера изменила этот аккорд чуть раньше — сейчас Am7.» [Вернуть мой · Am9] | `room.conflict`, `room.conflict.mine` |
| удалили клип, который вы правите | тост: «Борис удалил этот клип. Ваши правки в нём сохранены в «Версиях».» [Показать] | `room.conflict.deleted` |
| вы в Piano Roll, а часть удалили | шторка остаётся открытой с `LuzNotice(.caution)`: «Этой части больше нет в комнате. Закройте редактор — ваши ноты сохранены в «Версиях».» | `room.conflict.gone` |

Красного нет: это не ошибка. «Вернуть мой» — новая правка поверх, а не откат чужой.

### 2.11 Обрыв, возвращение, слияние

1. **Связь пропала.** Полоса — «нет связи · пробую снова». Под шапкой `LuzNotice(.caution, symbol: "wifi.exclamationmark")` (`room.offline`): «Нет связи с комнатой. Правьте дальше — правки вернутся в комнату сами.» / "Lost the room. Keep editing; your changes go back to the room on their own." Транспорт комнаты для вас останавливается, песня играет локально.
2. **Связь вернулась** (до 10 минут [А]): ваша копия сливается с комнатой через `ProjectMerge`. База — последняя общая ревизия, «моё» — комната, «их» — ваша копия. При конфликте остаётся версия комнаты, ваша сохраняется в «Версиях» как «Моё до слияния».
3. **Отчёт** — шторка `.medium` (`room.merge-report`), `ArtPlate("room-merge", height: 96)`:
   - RU: «Вы снова в комнате. Ваши 6 правок добавлены. 1 место меняли оба — темп: остался 96 BPM комнаты, ваши 92 — в «Версиях».»
   - EN: "You're back in the room. Your 6 changes were added. 1 spot was changed by both, the tempo: the room's 96 BPM stays; your 92 is in Versions."
   - [Показать мою версию] / [Show my version] (`room.merge-report.versions`) · [Понятно] / [Got it] (`room.merge-report.done`).
   - Без конфликтов — тостом «Вы снова в комнате · 6 правок добавлены».
4. **Комнату закрыли, пока вас не было**: «Комната закрыта. Ваша копия «Лето (комната Ани)» сохранена со всеми правками.» / "The room is closed. Your copy “Summer (Anya's room)” is saved with all your changes." (`room.closed-away`).
5. **Свернули приложение.** iOS останавливает сеть в фоне, если не играет звук. Гость при возвращении переподключается и сливается (п. 2). Если свернул хозяин — у гостей полоса «Аня свернула La Grilla — комната ждёт» / "Anya left La Grilla; the room is waiting" (`room.host-away`), правки копятся локально.

### 2.12 Выход и закрытие

- **Гость** — тихая разрушительная кнопка в контенте панели «Выйти из комнаты» / "Leave the room" (`room.leave`) → `confirmationDialog`: «Выйти? Песня останется у вас копией «Лето (комната Ани)». Вернуться можно, пока комната открыта.» / "Leave? You keep a copy, “Summer (Anya's room)”. You can come back while the room is open." [Выйти] (`room.leave.confirm`).
- **Хозяин** — «Закрыть комнату» / "Close the room" (`room.close`) → «Закрыть комнату для всех? У каждого останется копия.» / "Close the room for everyone? Everyone keeps a copy." [Закрыть] (`room.close.confirm`). Подтверждение сдвигом не нужно: ничего не теряется.
- Хозяин может «Удалить из комнаты» участника (меню строки, `room.participant.<n>.remove`). У того: «Аня удалила вас из комнаты. Копия песни у вас.»

### 2.13 Приватность

Подвал на экране комнаты и в панели, всегда (`room.privacy`, символ `lock.shield`):
- RU: «Только эта комната: устройства связаны напрямую, без интернета и аккаунтов. Ноты, правки и звуки песни получают только участники. Связь зашифрована ключом из кода.»
- EN: "Only this room: devices connect directly, with no internet or accounts. Only participants get the notes, edits and sounds. The connection is encrypted with a key from the code."

И строка про Claude, если кто-то им пользуется: «Claude в комнате работает с устройства того, кто попросил, и получает только ноты и аккорды.» / "In a room, Claude runs from the device of whoever asked and gets only notes and chords."

### 2.14 Панель комнаты (`RoomPanel`)

Стеклянная шторка `.medium`/`.large`; iPad — боковая панель. Навигация «Комната Ани», «Готово» (`room-panel.done`).

1. Статус (`room.status`): «3 из 4 · вместе» / "3 of 4 · together".
2. **Участники** — строки 56 pt (`room.participant.<n>`): значок 32 · имя и пометка «хозяин» / «вы» · занятие (caption, 2.7) · у хозяина меню «…» (44): «Удалить из комнаты».
3. **Позвать ещё**: «Показать QR-код» (`room.qr`); caption «или пусть откроют «Комната рядом» на своём iPhone».
4. **Хозяину**: «Где звучит песня» (2.9), «Транспорт только у меня», «Впускать новых» / "Let new people in" (`room.lock`), строка стемов (если есть).
5. **Гостю**: «Заглушить у меня».
6. «Отмена отменяет только ваши правки.»
7. «Выйти» или «Закрыть» (2.12), приватность (2.13).

Лаймовой кнопки нет.

### 2.15 Состояния комнаты (сводно)

| Состояние | Где | RU | EN | Id |
|---|---|---|---|---|
| поиск | «Рядом» | спиннер у заголовка | — | `room.nearby` |
| комната заполнена | строка | «4 из 4 · заполнена» | "4 of 4 · full" | `room.nearby.<id>` |
| другая версия приложения | диалог | «У Ани другая версия La Grilla. Обновитесь до одной сборки.» | "Anya has a different La Grilla version. Update to the same build." | `room.version-mismatch` |
| мало места для песни | диалог | «Для песни комнаты нужно 120 МБ. Свободно 80 МБ.» | "The room's song needs 120 MB. 80 MB is free." | `room.no-space` |
| у гостя нет плагина | баннер в студии (3.6) | — | — | `studio.plugin-missing` |
| хозяин ушёл | полоса | 2.11 | 2.11 | `room.host-away` |
| нет Wi-Fi и Bluetooth | «Рядом» | «Включите Wi-Fi и Bluetooth — так устройства найдут друг друга.» | "Turn on Wi-Fi and Bluetooth so devices can find each other." | `room.radios-off` |
| запись во время комнаты | — | запись разрешена, дубль уходит в комнату после остановки | — | — |

### 2.16 Id комнаты (сводно)

`room.open`, `export.room`, `command.room`, `room.intro`, `room.intro.continue`, `room.permission-explain`, `room.denied`, `.settings`, `.retry`, `room.name`, `room.create-card`, `room.song`, `room.host`, `room.nearby`, `room.nearby.<id>`, `room.join.<id>`, `room.nearby.empty`, `room.join.confirm`, `room.waiting`, `.cancel`, `room.receiving`, `room.admit`, `room.decline`, `room.qr`, `room.strip`, `room.status`, `room.participant.<n>`, `room.participant.<n>.remove`, `room.presence-hint`, `room.transport-host-only`, `room.tempo-changed`, `room.sound.0…1`, `room.mute-me`, `room.stems-offer`, `room.conflict`, `room.conflict.mine`, `room.conflict.deleted`, `room.conflict.gone`, `room.offline`, `room.merge-report`, `.versions`, `.done`, `room.closed-away`, `room.host-away`, `room.leave`, `.confirm`, `room.close`, `.confirm`, `room.lock`, `room.privacy`, `room-panel.done`, `room.version-mismatch`, `room.no-space`, `room.radios-off`.

### 2.17 Движение

- Значки участников появляются наплывом 0,2 с; при Reduce Motion — сразу.
- `PresenceOutline` переезжает за выделением участника `Luz.Motion.snap`; при Reduce Motion прыгает без анимации. Тик транспорта рамка не читает.
- «▶ Борис» в полосе — `contentTransition(.interpolate)`; при Reduce Motion — замена.
- Тосты — `.materialize` на стекле; при Reduce Motion — наплыв.
- Код «4 7 1 9» неподвижен. QR-код появляется наплывом.

### 2.18 UI-тесты комнаты

Настоящей сети в UI-тестах нет: `--room-transport=loopback` и бот-участник в том же процессе. Системное окно «Локальная сеть» тест не нажимает.

`UITests/Build61RoomUITests.swift`:
1. `testIntroAndDenied` (`--room-fixture=denied`): `room.open` → `room.intro.continue` → `room.denied` → `room.denied.settings` существует.
2. `testHostAdmitBot` (`peer-bot-join`): `room.host` → алерт с кодом → `room.admit` → в `room.strip` 2 значка; `room.participant.1` существует.
3. `testJoinNearby` (`host-nearby`): `room.join.<id>` → `room.join.confirm` → `room.waiting` с кодом → `room.receiving` → студия, имя проекта содержит «(Bot's room)».
4. `testSharedTempo` (`peer-bot-edits`): бот ставит 96 BPM → `room.tempo-changed`; темп шапки = 96.
5. `testPresenceHint`: бот выделяет такты 9–12 → выделить такт 10 → `room.presence-hint`.
6. `testGentleConflict` (`peer-bot-conflict`): правка аккорда → `room.conflict` → `room.conflict.mine` возвращает свой аккорд.
7. `testDropRejoinMerge` (`drop-rejoin`): обрыв → `room.offline` → правка темпа → возврат → `room.merge-report` с «1»; `.versions` открывает «Версии» с «Моё до слияния».
8. `testLeaveKeepsCopy`: `room.leave` → `room.leave.confirm` → в «Проектах» есть копия.
9. `testStemsNotSentByDefault` (хозяин со стемами): `room.stems-offer` виден; у бота дорожки «audio on host's device».
10. `testHostOnlyTransport`: `room.transport-host-only` → у бота Play неактивен (проверка через диагностику бота).

Отдельно (не UI): XCTest транспорта на двух симуляторах в macOS-джобе — рассинхрон ≤ 5 мс, 30 минут без потерянных правок (метрика аналитика).

## 3. AUv3-инструменты вживую

Плагин-инструмент становится звуком дорожки: играет живьём, с клавиатуры, пэдов и MIDI-контроллера, с компенсацией задержки. Экспорт звучит как живое. Офлайн-«бaунс» 54 остаётся вторым путём под именем «Заморозить звук» (3.7).

### 3.1 Где выбрать

- **Браузер инструментов**, режим `.assign`: плитка семейства «Плагины AUv3» / "AUv3 plugins" (`sound-bank.family.plugins`, обложка `family-plugins`, счёт «3 установлено» / "3 installed") — в сетке семейств перед «Свой звук». У ударной дорожки в плитке только плагины-драм-машины (по подтипу).
- **Страница семейства** — строки как 1.4 сборки 59 (`sound-bank.row.plugin.<component>`):
  - обложка 52 (`LuzArtTile(asset: "family-plugins", symbol: "puzzlepiece.extension")`);
  - имя и производитель («Model D · Moog»);
  - чипы `CapsuleLabel`: «MIDI 2.0», «MPE», если плагин их заявляет;
  - прослушивание 44 — первый раз «Загружаю плагин…», потом клип 4 с через плагин;
  - звезда.
- **Нижняя панель** — лайм «Взять «Model D»» / "Use “Model D”" (`sound-bank.apply`, id 59). Тост: «Дорожка «Бас» играет плагином «Model D»» / "The Bass track now plays “Model D”".
- **Пусто** (`sound-bank.plugins.empty`): `LuzEmptyState(art: "empty-plugins", symbol: "puzzlepiece.extension", title: «Плагинов-инструментов нет» / "No instrument plugins", detail: «Установите AUv3-инструменты из App Store — они появятся здесь.» / "Install AUv3 instruments from the App Store; they show up here.", action: «Открыть App Store» / "Open the App Store")`.
- **Микшер › мастер › «Плагины…»** (`PluginsView` 2.0):
  - раздел «Инструменты на дорожках» / "Instruments on tracks" — дорожки с плагинами, у каждой «Экран» и «Убрать»;
  - «Поставить плагин на дорожку…» / "Put a plugin on a track…" (`plugins.assign`) открывает браузер;
  - прежний «Bounce» переезжает в «Заморозить звук» (3.7);
  - раздел эффектов после микса не меняется.

### 3.2 «Звук» дорожки с плагином

Карточка инструмента 59 (`sound.banks`) показывает плагин:
- обложка, «Model D», бейдж `TierBadge` «Плагин · Moog» / "Plugin · Moog";
- строка задержки (3.5): «Задержка 5 мс · учтена» / "Latency 5 ms · compensated" (`sound.plugin.latency`).

Под карточкой три тихие кнопки в ряд:
- «Экран плагина» / "Plugin screen" (`sound.plugin.open`);
- «Сменить» / "Change" (браузер);
- «Убрать плагин» / "Remove plugin" (`sound.plugin.remove`) — вернёт прежний встроенный звук, одна отмена.

Ниже переключатель «Хранить звук плагина в песне» (3.7). Палитры встроенного звука для плагина скрыты.

### 3.3 Экран плагина (`PluginScreen` 2.0)

Шторка `.large`, `.content`. Навигация — имя плагина. В тулбаре:
- «Готово» (`plugin.done`, id 54);
- кнопка клавиатуры `pianokeys` (`plugin.keys`, переключатель);
- меню «…» (`plugin.more`): «Пресеты плагина ›» (заводские пресеты AU, `plugin.presets`), «Хранить звук в песне», «Перезапустить плагин» (`plugin.restart`).

**Раскладка, портрет 375 pt:**
1. **Вид плагина** — всё место над клавиатурой, `HostedController`. Предпочтительный размер плагина вписывается без растяжения, остаток — `ink`.
   - Плагин шире экрана → над видом `LuzNotice(.info, symbol: "rotate.right")` «Экран плагина шире — поверните iPhone.» / "The plugin's screen is wider; turn your iPhone." (`plugin.rotate-hint`).
2. **Клавиатура** — `safeAreaBar(edge: .bottom)`. Вид плагина сдвигается вверх, а не перекрывается (урок 58). Непрозрачная, 124 pt:
   - строка 28 pt: «Задержка 5,3 мс · учтена при записи» / "Latency 5.3 ms · compensated when recording" (`plugin.latency`) · «Октава −» и «+» по 44;
   - клавиатура из двух октав, 14 белых клавиш (24,5 pt на 375 и 29 pt на 440). Клавиши — `InstrumentKeyboard` в компактном виде, свет цветом дорожки;
   - выключенная клавиатура — полоса исчезает, вид плагина занимает место.
3. **Ландшафт iPhone:** вид плагина во весь экран, клавиатура в одну октаву справа колонкой 220 pt, либо скрыта.
4. **Нет своего экрана**: «У плагина нет своего экрана — звук работает.» / "This plugin has no screen of its own; its sound works." (`plugin.no-screen`), клавиатура остаётся.

### 3.4 Живая игра

- **Клавиатура** (`InstrumentKeyboard`, полноэкранная) на дорожке с плагином. В тулбаре капсула «Играет плагин «Model D» · +5 мс» / "Playing “Model D” · +5 ms" (`keyboard.plugin`).
- **Jam:**
  - ударная дорожка с плагином-драм-машиной — пэды Jam играют плагином нотами GM (36 бочка, 38 малый, 42 хэт…). Подписи пэдов — из плагина, если он их отдаёт, иначе GM;
  - мелодическая дорожка — поверхность лада Jam (57) и клавиатура.
- **MIDI-контроллеры** идут в плагин напрямую; MPE — если плагин его заявляет (`scheduleMIDIEventListBlock`).
- **Запись** живой игры в ноты — как с встроенным звуком. Задержка плагина компенсируется при записи (`AUAudioUnit.latency`).

### 3.5 Задержка

Строка задержки (`plugin.latency`, `sound.plugin.latency`) раскрывается касанием (поповер, `plugin.latency.detail`):
- «Плагин 5,3 мс + звук iPhone 10,7 мс = 16 мс» / "Plugin 5.3 ms + iPhone audio 10.7 ms = 16 ms";
- «Касание → звук ≈ 24 мс (замер в Лаборатории задержки)» / "Touch → sound ≈ 24 ms (measured in the Latency lab)" — если замер есть [60]. Иначе: «Касание → звук не измерено · Измерить ›» / "Touch → sound not measured · Measure ›" — открывает Лабораторию задержки 60 (`settings.latency.lab`);
- «Записанные ноты сдвигаются на эту задержку — они ложатся в такт.» / "Recorded notes are shifted by this latency, so they land on the beat."

| Итог | Подпись RU | EN |
|---|---|---|
| ≤ 20 мс | «хорошо для живой игры» | "good for playing live" |
| 20–40 мс | «заметно на быстрых партиях» | "noticeable on fast parts" |
| > 40 мс | `LuzNotice(.caution)`: «Плагин добавляет 42 мс — играть вживую будет тяжело. Запишите ноты и слушайте после: задержка учитывается.» | "The plugin adds 42 ms, which makes live playing hard. Record notes and listen back; the latency is compensated." |
| Bluetooth | + строка 59: «С Bluetooth звук опаздывает ещё на 150–250 мс.» | "Bluetooth adds another 150–250 ms." |

Рядом — переключатель «Режим низкой задержки» сборки 60 (то же значение, что `settings.audio.low-latency`).

### 3.6 Плагина нет на этом устройстве

Песня с другого iPhone, из комнаты, из ремикс-ссылки или после удаления плагина. Баннер `LuzNotice(.caution, symbol: "puzzlepiece.extension")` в области баннеров студии (`studio.plugin-missing`):
- с замороженным звуком: «Нет плагина «Model D» (Moog). Дорожка «Бас» играет сохранённым звуком плагина; ноты можно править, звук обновится там, где плагин есть.» / "“Model D” (Moog) isn't installed. The Bass track plays the plugin's saved sound; you can edit notes, and the sound updates where the plugin is installed.";
- без него: «Нет плагина «Model D» (Moog). Дорожка «Бас» играет похожим встроенным звуком «Синт-бас».» / "“Model D” (Moog) isn't installed. The Bass track plays a similar built-in sound, Synth Bass." [Найти в App Store] (`studio.plugin-missing.store`, поиск по имени) · [Не сейчас] (`.later`).
- несколько: «Не установлено 2 плагина — дорожки играют похожими встроенными звуками.» [Какие?]

Похожий звук выбирается по роли и подтипу (бас → «Синт-бас», клавишные → «Электропиано», драм-машина → установка «Pocket»). Настройки плагина (`fullState`) в песне сохраняются и вернутся, когда плагин появится. В Микшере слот звука показывает «Звук · замена» / "Sound · stand-in" (как 59).

**Экспорт** без плагина: `LuzNotice(.info)` над главной кнопкой (`export.plugin-missing`): «Дорожка «Бас» прозвучит заменой: плагина «Model D» нет на этом iPhone.» / "The Bass track will use a stand-in: “Model D” isn't on this iPhone."

### 3.7 Заморозить звук

Переключатель в «Звуке» (`sound.plugin.freeze`): «Хранить звук плагина в песне» / "Keep the plugin's sound in the song". Подпись:
- RU: «Чтобы песня звучала так же там, где плагина нет: на другом iPhone, в комнате, в экспорте. ≈ 9 МБ.»
- EN: "So the song sounds the same where the plugin isn't installed: another iPhone, a room, an export. ≈ 9 MB."

После правки нот появляется строка «Звук устарел после правок · Обновить» / "The sound is out of date after edits · Update" (`sound.plugin.freeze.refresh`). Обновление — офлайн-рендер с прогрессом, как бaунс 54.

### 3.8 Состояния плагина

| Случай | Что видно | Id |
|---|---|---|
| загружается | в карточке «Загружаю плагин…» со спиннером; песня играет прежним звуком до готовности | `sound.plugin.loading` |
| не загрузился | коралл: «Плагин не открылся — дорожка играет похожим встроенным звуком.» [Ещё раз] | `sound.plugin.error` |
| перестал отвечать (расширение упало) | `LuzNotice(.caution)` в студии: «Плагин «Model D» перестал отвечать. Дорожка «Бас» молчит, песня играет дальше.» [Перезапустить] | `studio.plugin-crashed`, `.restart` |
| не успевает (недогрузы растут) | `LuzNotice(.caution)`: «Плагин не успевает — iPhone отключил его на время. Попробуйте буфер побольше.» [Настройки звука] | `studio.plugin-overload` |
| нужна новая iOS или версия плагина | «Этот плагин требует обновления.» | `sound.plugin.outdated` |
| запись голоса во время игры плагином | плагин играет; подсказка 59 о наушниках | — |

### 3.9 Id, движение, UI-тесты

**Id:** `sound-bank.family.plugins`, `sound-bank.row.plugin.<component>`, `sound-bank.plugins.empty`, `plugins.assign`, `sound.plugin.latency`, `sound.plugin.open`, `sound.plugin.remove`, `sound.plugin.freeze`, `.refresh`, `sound.plugin.loading`, `sound.plugin.error`, `sound.plugin.outdated`, `plugin.done` (54), `plugin.keys`, `plugin.more`, `plugin.presets`, `plugin.restart`, `plugin.rotate-hint`, `plugin.latency`, `plugin.latency.detail`, `plugin.no-screen`, `keyboard.plugin`, `studio.plugin-missing`, `.store`, `.later`, `studio.plugin-crashed`, `.restart`, `studio.plugin-overload`, `export.plugin-missing`.

**Движение:**
- клавиатура плагина — инструмент: касание в кадре касания, свет гаснет `glowDecay`;
- появление и скрытие клавиатуры — `morph`; при Reduce Motion — сразу;
- баннеры — `drop` или наплыв.

**UI-тесты** (`UITests/Build61PluginsUITests.swift`; в симуляторе есть Apple AUSampler):
1. `testAssignLivePlugin` (`--auv3-fixture=apple-sampler`): «Звук» мелодии → `sound.banks` → `sound-bank.family.plugins` → `sound-bank.row.plugin.<sampler>` → `sound-bank.apply` → value карточки содержит «AUSampler».
2. `testPluginScreenKeyboardDoesNotCover`: `sound.plugin.open` → `plugin.keys` включена → кадр вида плагина не пересекается с клавиатурой (`frame.maxY ≤ keyboard.minY`).
3. `testLatencyDetail` (`latency-42ms`): `plugin.latency` → `plugin.latency.detail` с «42 ms» и предупреждением.
4. `testMissingPlugin` (`missing`): открыть песню-фикстуру → `studio.plugin-missing` → в Микшере «Sound · stand-in».
5. `testCrashRestart` (`crash`): `studio.plugin-crashed` → `.restart` → баннер исчезает.
6. `testFreeze`: `sound.plugin.freeze` → правка ноты → `sound.plugin.freeze.refresh`.
7. `testExportEqualsLive` (не UI, macOS CI): офлайн-рендер графа с AUSampler совпадает с живым по огибающей и громкости ±0,5 дБ.

## 4. iPad

### 4.1 Основа и классы ширины

- `TARGETED_DEVICE_FAMILY: '1,2'` (`project.yml`). Одно окно: `UIApplicationSupportsMultipleScenes` остаётся `false`. Окно в iPadOS 26 меняет размер свободно, поэтому раскладка выбирается по ширине окна, а не по модели устройства.
- Классы:

| Класс | Ширина окна | Где бывает | Раскладка |
|---|---|---|---|
| compact | < 700 pt | iPhone; узкое окно iPad | как iPhone |
| regular | 700–1099 pt | 11″ портрет (820–834); 13″ портрет (1024–1032); 13″ альбом пополам | средняя |
| wide | ≥ 1100 pt | 11″ альбом (1180–1210); 13″ альбом (1366–1376) | широкая |

- Боковая панель (4.6) стоит колонкой только при ширине окна ≥ 1000 pt. Уже — она открывается шторкой, как на iPhone.
- Ландшафтная правая колонка iPhone (транспорт справа) на iPad не нужна: высоты хватает, консоль остаётся внизу.

### 4.2 Оболочка

- **Шапка** (стекло, своя панель): во всю ширину, высота 56. Слева знак проекта, название, темп и тональность; справа группы Undo/Redo и Search/Export (`LuzGlassGroup`, не интерактивные). В комнате `RoomStrip` встаёт в шапку справа от названия, а не отдельной строкой.
- **Консоль** (стекло, своя панель, один контейнер): капсула по центру, не шире 720 pt.
  - wide — один ряд высотой 64: счётчик · Play 58 · Rewind/Record/Loop · вкладки;
  - regular — два ряда, как на iPhone.
- **Боковая панель** справа — 360 pt (regular с окном ≥ 1000) или 400 pt (wide). Матовая, с системным тулбаром; холст сужается (4.6).
- **Полоса подсказок и инструменты Grid** — по центру, не шире 720.
- Всё плавающее — через `safeAreaBar` и колонки: ни одна панель не лежит поверх дорожек, пэдов или фейдеров (урок 58).

### 4.3 Grid

| Параметр | iPhone (сейчас) | iPad regular | iPad wide |
|---|---|---|---|
| колонка ярлыков | 72 (96 в альбоме) | 132 | 148 |
| тактов на экране по умолчанию | до 4 | 8 | 16 |
| мин. ширина такта | `TimelineZoom` | 72 | 72 |
| дорожка аккордов / ударных / мелодии | 132 / 100 / 64 | 132 / 100 / 72 | 120 / 92 / 64 |

- **Ярлык дорожки 132 pt**: имя в 2 строки, M и S по 44, чип звука с тиром 59 (на iPhone чипа нет — места мало). У стемов — обложка 24.
- **Указатель:** наведение подсвечивает клип и ячейку; края клипа — зона изменения длины 8 pt (форма указателя — `pointerStyle`, если он есть в SDK 26, иначе только подсветка; §16 п. 9). Правый клик — контекстное меню, как долгое нажатие. Тяга указателем по линейке выделяет такты, ⇧-клик расширяет выделение.
- **Трекпад:** два пальца — прокрутка по тактам; щипок и ⌘ + прокрутка — масштаб.
- **Боковая панель Grid:** аккорд, часть, «Звук» дорожки, автоматизация (4.6).

### 4.4 Jam

Сплошной, без стекла (правило реального времени).

- **regular, портрет 11″ (834):** пэды 4×4 по 120 pt с зазором 12 — сетка 516 pt по центру. Ниже во всю ширину — шаги, дорожки битбокса или поверхность лада. Пэды больше 120 pt не растут: дальний пэд должен оставаться под большим пальцем.
- **regular, портрет 13″ (1032):** то же, пэды 132.
- **wide, альбом:** две колонки. Слева пэды 4×4 (110–132 pt). Справа — шаги на 16 долей (ячейка ≥ 44) и `DrumLayersView` под ними. Режим «Пэды · Шаги · Лад» показывает правую колонку, пэды остаются слева всегда.
- **Клавиатура** (`InstrumentKeyboard`) — 3 октавы в regular, 4 в wide.
- Наведения на пэдах нет: это инструмент.

### 4.5 Mixer

- Все каналы без горизонтальной прокрутки:
  - 13″ альбом — полосы по 120 pt (8 × 120 + 108 = 1068);
  - 13″ портрет — 104 (8 × 104 + 108 = 940);
  - 11″ альбом — 120 (1068 из 1180–1210);
  - 11″ портрет — 88 (8 × 88 + 100 = 804). Имена в одну строку с многоточием; полное имя читает VoiceOver.
- Полосы аудиодорожек и стемов (60, по 120 pt) — после MIDI-каналов. С ними 8 + 8 каналов не помещаются: аудиополосы на iPad получают ту же ширину, что MIDI-полосы в этой раскладке, а дальше — прокрутка, как на iPhone. Мастер закреплён справа всегда.
- **Низ (wide):** спектр и `LoudnessMeterStack` (§5.4) в один ряд.
- **Боковая панель:** студийный микс, мастеринг, эквалайзер, синт.
- **Указатель:** ⌥ + тяга фейдера — точная настройка (×0,1); двойной клик — сброс в 0 дБ, как двойной тап.

### 4.6 Шторки как боковые панели

Правило: всё, что правит холст и должно оставлять его видимым и играющим, на iPad стоит боковой панелью (`luzPanel` = `.inspector` при ширине окна ≥ 1000 pt и шторка уже). Полноэкранные редакторы остаются шторками размера формы или страницы.

| Экран | iPhone | iPad ≥ 1000 pt | iPad < 1000 pt |
|---|---|---|---|
| «Звук» дорожки, браузер инструментов | шторка `.large` | боковая панель 400 | шторка `.large` |
| Аккорд, часть, автоматизация | шторка | боковая панель | шторка |
| Студийный микс, эквалайзер, синт | шторка `.medium` | боковая панель | шторка `.medium` |
| Пульт стемов, панель комнаты | шторка `.medium`/`.large` | боковая панель | шторка |
| Плагины | шторка | боковая панель | шторка |
| Piano Roll, Голос в MIDI, Практика, Аккорды и ноты, Мастеринг | шторка `.large` | шторка `.page` (по центру, 700 pt) | `.page` |
| Экспорт, Проекты, Настройки, Звуковые паки | шторка | шторка `.form` (540 pt) | `.form` |
| Караоке, Perform | полный экран | полный экран | полный экран |
| Экран плагина | шторка `.large` | шторка `.page`, клавиатура 3 октавы | `.page` |

- Боковая панель матовая. Её тулбар системный (там «Готово» и действия). Нижняя панель действий — `safeAreaBar` внутри панели, со стеклянными кнопками.
- Открытая панель сужает холст. Grid пересчитывает такты на экране, Микшер — ширину полос.
- ⌘I открывает и закрывает последнюю панель (4.7).

### 4.7 Клавиатура и строка меню

Сочетания живут в `.commands` сцены, поэтому iPadOS 26 показывает их в строке меню и в подсказке при удержании ⌘. На iPhone с клавиатурой остаются скрытые кнопки `StudioKeyCommands`. Подписи не совпадают с видимыми кнопками, как сейчас: тесты и Full Keyboard Access не видят двух «Undo».

| Меню RU / EN | Команда RU | EN | Клавиши |
|---|---|---|---|
| Файл / File | Новая песня | New song | ⌘N |
| | Проекты | Projects | ⌘O |
| | Любая песня (стемы) | Any song (stems) | ⇧⌘O |
| | Экспорт… | Export… | ⌘E |
| Правка / Edit | Отменить последнее изменение / Повторить | Undo the last change / Redo | ⌘Z / ⇧⌘Z |
| | Повторить действие | Repeat the last action | ⌘Y |
| | Копировать / Вставить такты | Copy / Paste bars | ⌘C / ⌘V |
| | Дублировать | Duplicate | ⌘D |
| | Удалить клип | Delete clip | ⌫ |
| Песня / Song | Команды… | Commands… | ⌘K |
| | Темп… | Tempo… | ⌘T |
| | Мастеринг… | Mastering… | ⌥⌘M |
| Дорожка / Track | Заглушить / Соло выбранной | Mute / Solo selected | M / S |
| | Звук дорожки… | Track sound… | ⌥⌘S |
| Транспорт / Transport | Играть или остановить | Play or stop | Space |
| | Начать запись ударных | Start a drum take | R |
| | Петля вкл/выкл | Loop on or off | L |
| | К началу | Back to start | ↩ (Return) |
| | Такт назад / вперёд | Bar back / forward | ← / → |
| Вид / View | Grid / Jam / Mixer | Grid / Jam / Mixer | ⌘1 / ⌘2 / ⌘3 |
| | Боковая панель | Inspector | ⌘I |
| | Крупнее / мельче | Zoom in / out | ⌘+ / ⌘− |
| | Фокус на части | Focus the section | F |
| Комната / Room | Панель комнаты | Room panel | ⌘J |
| | Караоке / Практика | Karaoke / Practice | ⌥⌘K / ⌥⌘P |
| Справка / Help | Как всё устроено | How it all works | ⌘? |

- **Выделение в Grid:** ← → двигают выделение на такт, ⇧ ← → расширяют его, ⌥ ← → сдвигают клип на долю.
- **Клавиатура как пианино** — в Jam и на экране плагина: ряд A–K белые, W E T Y U чёрные, Z/X — октава. В Jam включается переключателем «Играть с клавиатуры» / "Play from the keyboard" (`jam.qwerty`). Пока он выключен, буквы — команды.
- **Конфликт R:** в Jam при включённом «Играть с клавиатуры» R — нота, а запись — ⌥R. Строка меню показывает актуальное сочетание.
- Строка «Звук дорожки» — ⌥⌘S, потому что ⌘S в приложениях привычно значит «Сохранить», а у нас сохранение автоматическое. По ⌘S — тост «Сохраняется само» / "Saves on its own".

### 4.8 Указатель и трекпад (сводно)

| Элемент | Наведение | Особое |
|---|---|---|
| кнопки, меню, чипы | системный `hoverEffect(.highlight)` | — |
| клип Grid | подсветка обводкой `outline` | края — изменение длины; правый клик — меню |
| ячейка аккорда | подсветка | двойной клик — ввод аккорда |
| пэды, клавиши, шаги | **нет** (инструмент) | касание указателем = удар с силой 100 |
| фейдер, ручка | курсор захвата | ⌥ — точно, двойной клик — сброс |
| волна практики | — | тяга ручек петли; ⇧ — без прилипания к тактам |
| строки списков | системная подсветка | правый клик — контекстное меню |

Apple Pencil работает как касание. Отдельных жестов карандаша в 61 нет.

### 4.9 Остальные экраны на iPad

- **Проекты** — сетка карточек в 2 колонки (regular) или 3 (wide) вместо списка; поиск — то же поле.
- **Первый экран, What's New, онбординг** — колонка 560 pt по центру. Плитки путей — в один столбец, 560 × 112.
- **Караоке** — текст по центру колонкой 720 pt, панель внизу во всю ширину. Ландшафт — как у iPhone.
- **Практика** — шторка `.page`, волна шире: 120 pt.
- **Комната** — список «Рядом» и карточка «Создать» в две колонки (wide).
- **Mac «Designed for iPad»** — только проверка запуска, сочетаний и указателя, без правок раскладки.

### 4.10 Id, движение, UI-тесты

**Id:** новые — только `jam.qwerty`, `ipad.inspector` (контейнер боковой панели), `ipad.inspector.close`. Остальные экраны сохраняют свои id: тесты iPhone проходят на iPad без правок.

**Движение:**
- открытие боковой панели — `morph`, холст сужается вместе с ней; при Reduce Motion — сразу;
- смена раскладки при изменении окна — без анимации;
- `hoverEffect` системный: Reduce Motion он учитывает сам.

**UI-тесты** (`UITests/Build61iPadUITests.swift`, симуляторы «iPad Pro 13-inch (M4)» и «iPad Air 11-inch (M3)» в `ios.yml`):
1. `testInspectorColumn` (13″ альбом): Grid → ячейка аккорда → редактор открыт как `ipad.inspector`; кадр сетки и панели не пересекаются.
2. `testInspectorSheetOnNarrow` (11″ портрет): тот же путь открывает шторку.
3. `testMixerAllChannelsVisible` (13″ альбом): `mixer.mute.0…7` и мастер видны без прокрутки (`isHittable`).
4. `testJamTwoColumnsWide`: пэды и шаги видны одновременно.
5. `testKeyboardShortcuts`: `typeKey(" ", [])` → Play; `typeKey("2", .command)` → Jam; `typeKey("i", .command)` → боковая панель.
6. `testFloatingBarsDoNotCover`: на 11″ и 13″ кадры консоли и полосы подсказок не пересекаются с последней дорожкой при прокрутке до конца.
7. `ScreenshotTests.testCaptureiPad` — набор скриншотов §13.

## 5. Мастеринг 2.0

### 5.1 Что меняется

`MasterAssistView` («Prepare for release», I15) становится экраном «Мастеринг» / "Mastering":
- цели: Стриминг, Apple Music, Клуб и новая Подкаст;
- четыре прибора;
- ручки «Склейка», «Ширина», «Характер» простыми словами;
- A/B при равной громкости.

Студийный микс 58 остаётся. «Склейка» здесь — та же склейка мастера: одно значение, два входа. Пункт меню мастера «Prepare for release…» переименован в «Мастеринг…» / "Mastering…" (`mixer.master.mastering`). Шторка `.large`, `.content`; iPad — `.page`.

### 5.2 Раскладка (375 pt)

1. `ArtPlate("master-hero", height: 120)` — только при первом открытии.
2. **Куда выпускаете** / "Where it's going" (`SmallHeading`) — сетка 2×2 из `SelectableTile` (165×88 на 375, 198×88 на 440; `master.target.<id>`):

| id | Обложка 32 | Заголовок RU / EN | Подпись RU / EN | Громкость | Пик |
|---|---|---|---|---|---|
| streaming | `master-streaming` | «Стриминг» / "Streaming" | «Spotify, YouTube» | −14 LUFS | −1 dBTP |
| appleMusic | `master-apple-music` | «Apple Music» | «и другие без потерь» / "and other lossless" | −16 LUFS | −1 dBTP |
| club | `master-club` | «Клуб» / "Club" | «диджей-сеты» / "DJ sets" | −9 LUFS [А] | −1 dBTP |
| podcast | `master-podcast` | «Подкаст» / "Podcast" | «голос и фон» / "voice and music" | −16 LUFS | −1 dBTP |

   Каждая плитка — один доступный элемент: «Стриминг, Spotify и YouTube, минус 14 LUFS, выбрано». В размерах доступности — одна колонка.
3. **Приборы** — `LoudnessMeterStack` (5.4), непрозрачная панель 168 pt.
4. Кнопка «Послушать всю песню» / "Measure the whole song" (`master.measure`; тихая после первого замера — «Измерить снова» / "Measure again"). Во время замера: `LoadingSkeleton(caption: «Слушаю всю песню… 40 %» / "Listening to the whole song… 40%")`.
5. **Ручки** (5.5) — матовая карточка.
6. **Сравнить** (5.6).
7. **Совет** — одна строка `LuzNotice` по итогу (5.7).
8. **Нижняя панель:** лайм «Применить к мастеру» / "Apply to the master" (`master.apply`, id 15) и стеклянная «Слушать» / "Listen" ↔ «Стоп» (`master.listen`). Подвал в контенте: «Одна отмена вернёт прежний мастер. Экспорт звучит так же.» / "One Undo brings the previous master back. Exports sound the same."

### 5.3 Цели — подробнее

- Выбор цели сразу пересчитывает предложение. Если песня уже измерена, второй замер не нужен.
- Цель сохраняется в песне (`masterFX.target`, опционально); Экспорт её показывает (5.8).
- Подкаст: «Для речи громкость меряется по всей записи. Музыкальные вставки звучат чуть тише голоса — это нормально.» / "For speech, loudness is measured over the whole recording. Music beds sit a little under the voice; that's normal."

### 5.4 Приборы (`LoudnessMeterStack`)

Четыре горизонтальных LED-прибора по правилу §7 DESIGN_SYSTEM_RU: сегменты, удержание пика, обновление из снимка 30 Гц, никогда из аудиопотока. Слева подпись простыми словами, справа значение моно.

| Прибор | Подпись RU / EN | Что показывает | Значение | Отметка цели |
|---|---|---|---|---|
| Громкость | «Громкость песни» / "Song loudness" | integrated LUFS по замеру; во время прослушивания — short-term | «−11,2 LUFS» | лаймовая черта на цели |
| Пик | «Самый громкий миг» / "Loudest moment" | true peak, dBTP | «−0,8 dBTP» | черта на −1; выше — коралловые 2 сегмента |
| Динамика | «Разница тихого и громкого» / "Quiet-to-loud range" | LRA, LU | «6 LU · живо» | — |
| Ширина | «Ширина и моно» / "Width and mono" | ширина % и корреляция | «72 % · в моно звучит» | черта на 0 корреляции |

Подписи значений:
- Динамика: «< 4 LU · плотно» / "dense"; «4–10 · живо» / "lively"; «> 10 · очень живо, в машине тихие места потеряются» / "very dynamic; quiet parts get lost in a car".
- Ширина: «в моно звучит» / "holds up in mono"; «в моно часть пропадает» / "some of it disappears in mono" (корреляция < 0).

Каждый прибор — один доступный элемент, value словами, обновление не чаще раза в секунду. До замера: приборы пустые, «—», подпись «Нажмите «Послушать всю песню»».

### 5.5 Ручки простыми словами

| Ручка | Контрол | RU (подпись) | EN | Id |
|---|---|---|---|---|
| Громкость | авто к цели, значение «+2,8 дБ» и кнопки −0,5 / +0,5 | «Подгоню под цель; можно чуть тише или громче.» | "I match the target; you can go a little quieter or louder." | `master.gain` |
| Склейка | `StudioSegments` «Выкл · Мягко · Средне · Плотно» | «Склеивает инструменты: тихое чуть громче, громкое чуть тише.» | "Glues the instruments: quiet parts up a little, loud parts down a little." | `master.glue.0…3` |
| Ширина | `Slider` 0–150 %, 100 % = как есть; переключатель «Бас всегда в центре» (ниже 120 Гц) | «Шире — просторнее; уже — плотнее и надёжнее в моно.» | "Wider feels roomier; narrower is denser and safer in mono." | `master.width`, `master.bass-mono` |
| Послушать в моно | тихая кнопка-переключатель | «Так песня звучит из одной колонки.» | "How the song sounds from one speaker." | `master.mono` |
| Характер | `ChipFlow` «Нейтрально · Тепло · Ярко · Плотно · Просторно» + `Slider` «Сила» 0–100 % | «Тепло — мягче верх; Ярко — чётче голос и тарелки; Плотно — больше середины; Просторно — больше воздуха.» | "Warm softens the top; Bright clarifies vocals and cymbals; Dense adds body; Spacious adds air." | `master.character.<id>`, `master.character.amount` |
| Как в образце | «Выбрать песню-образец…» (вторая очередь) | «Подгоню баланс частот под образец. Образец не попадает в песню и экспорт.» | "I match the tonal balance to a reference. The reference never goes into the song or exports." | `master.reference` |

В режиме «Простой» (U60) видны цель, громкость и A/B; остальные ручки — под «Показать ещё» (`master.show-more`).

### 5.6 A/B при равной громкости

- `ABCompare(a: "A · До" / "A · Before", b: "B · После" / "B · After", identifiers: ("master.a", "master.b", "master.stop"))`.
- Переключатель «Сравнивать при равной громкости» / "Compare at equal loudness" (`master.match-loudness`, id 15) — включён. Подпись: ««После» играет на громкости «До»: вы слышите только разницу в звуке, а не в громкости.» / "After plays at Before's loudness, so you hear the difference in sound, not volume."
- **Что слушать** — `StudioSegments(identifier: "master.passage")`: «Самое громкое · Эта часть · Вся песня» / "Loudest bit · This part · Whole song" (`master.passage.0…2`). «Самое громкое» — 8 тактов с наибольшей short-term громкостью, найденные при замере.
- Если выровнять за 0,5 LU не удалось — строка 58 `studio-mix.unmatched`: «Стороны звучат как есть: выровнять громкость не удалось.»

### 5.7 Советы и состояния

| Итог | `LuzNotice` RU | EN | Id |
|---|---|---|---|
| готово | `.info`, `checkmark.seal`: «Готово для стриминга: −14,1 LUFS, пик −1,0 dBTP.» | "Ready for streaming: −14.1 LUFS, peak −1.0 dBTP." | `master.advice.ready` |
| поднимаю | `.info`: «Мастер поднимется на 2,8 дБ, чтобы дойти до цели.» | "The master goes up 2.8 dB to reach the target." | `master.advice.louder` |
| опускаю | `.info`: «Мастер станет тише: сервис всё равно убавил бы песню.» | "The master comes down; the service would turn it down anyway." | `master.advice.quieter` |
| слишком громко для цели | `.caution`: «Для «Клуба» нужно сжать сильнее, чем звучит хорошо: остановился на 6 дБ. Сделайте тише громкие дорожки или выберите «Стриминг».» | "Club needs more squeezing than sounds good; I stopped at 6 dB. Turn the loud tracks down or choose Streaming." | `master.advice.too-loud` |
| пропадает в моно | `.caution`: «В моно часть звука пропадает — уменьшите ширину или включите «Бас всегда в центре».» | "Part of the sound disappears in mono; reduce the width or turn on Bass always centred." | `master.advice.mono` |
| тихая песня | `.info`: «Песня тихая — громкость поднимется сильно; послушайте, не стало ли шумно.» | "The song is quiet, so it goes up a lot; listen for noise." | `master.advice.quiet` |
| тишина | `LuzEmptyState`: «В песне тишина» / "The song is silent" | — | `master.advice.silent` |
| замер не удался | коралл: «Песню не удалось измерить. Попробуйте ещё раз.» (строка 15) | — | `master.error` |
| идёт запись | «Применить» неактивна, подпись «Закончите запись» | "Finish recording" | — |

### 5.8 Экспорт

- Над главной кнопкой WAV, AAC, видео и рингтона — строка `export.master-line`: «Мастер: стриминг · −14 LUFS · пик −1 dBTP › » / "Master: streaming · −14 LUFS · peak −1 dBTP ›". Касание открывает Мастеринг.
- Мастер не применён: «Мастер не настроен · громкость −19 LUFS ›» / "Master not set · loudness −19 LUFS ›".
- Стемы экспортируются без мастера, как сейчас (подвал 54 остаётся).
- Квитанция экспорта получает цель и измеренные числа.

### 5.9 Id, движение, UI-тесты

**Id:** `mixer.master.mastering`, `master.target.streaming|appleMusic|club|podcast`, `master.meter.loudness|peak|range|width`, `master.measure` (15), `master.gain`, `master.glue.0…3`, `master.width`, `master.bass-mono`, `master.mono`, `master.character.<id>`, `master.character.amount`, `master.reference`, `master.show-more`, `master.a`, `master.b`, `master.stop`, `master.match-loudness` (15), `master.passage.0…2`, `master.advice.<kind>`, `master.error`, `master.apply` (15), `master.listen`, `master.result` (15, итоговая строка), `export.master-line`. Прежний `master.target` (inline picker) заменяется плитками; тесты 15 правятся в той же правке (§12).

**Движение:**
- приборы — 30 Гц из снимка, пик держится 1 с; при Reduce Motion без изменений (это прибор);
- выбор плитки цели — обводка `snap`; при Reduce Motion — сразу;
- совет меняется `Luz.Transition.drop`; при Reduce Motion — наплыв.

**UI-тесты** (`UITests/Build61MasterUITests.swift`):
1. `testTargetsAndMeasure` (`--master-fixture=quiet`): `master.target.podcast` → `master.measure` → `master.meter.loudness` value содержит «LUFS»; `master.advice.quiet`.
2. `testTooLoudClub` (`loud`): `master.target.club` → `master.advice.too-loud`.
3. `testMonoWarning` (`wide-phase`): `master.advice.mono` → `master.bass-mono` → совет меняется.
4. `testMatchedAB`: `master.b` играет; `master.match-loudness` включён по умолчанию.
5. `testApplyUndo`: `master.apply` → тост «Master ready» → одна отмена возвращает прежний `project.master`.
6. `testExportMasterLine`: Экспорт WAV → `export.master-line` содержит цель.
7. `testSimpleLevel` (`--feature-level=simple`): видны `master.target.*` и `master.a`; `master.width` скрыт до `master.show-more`.

## 6. What's New 61 и онбординг

### 6.1 What's New 61

`WhatsNewView` берёт `whatsnew-61` (`ArtPlate(hero: true)`, единственный `backgroundExtensionEffect`). `WhatsNew.items` — не больше шести:

| Символ | Заголовок RU / EN | Текст RU / EN | Команда |
|---|---|---|---|
| `waveform.badge.plus` | «Любая песня — на четыре стема» / "Any song, four stems" | «Голос, барабаны, бас и остальное — прямо на iPhone, без интернета.» / "Vocals, drums, bass and the rest, right on your iPhone, offline." | `.stems` |
| `music.mic` | «Караоке и практика» / "Karaoke and practice" | «Уберите голос или свой инструмент, замедлите до 50 % без смены высоты, зациклите трудное место.» / "Mute the vocals or your own part, slow to 50% without changing pitch, loop the hard bit." | `.practicePlayer` |
| `person.2.wave.2` | «Комната рядом» / "A room nearby" | «Сочиняйте вместе на соседних iPhone — без интернета и аккаунтов.» / "Write together on iPhones side by side, with no internet or accounts." | `.room` |
| `puzzlepiece.extension` | «Плагины играют вживую» / "Plugins play live" | «AUv3-инструменты на дорожках: играйте с клавиатуры, пэдов и контроллера.» / "AUv3 instruments on tracks: play from the keyboard, pads and controllers." | `.plugins` |
| `gauge.with.dots.needle.67percent` | «Мастеринг 2.0» / "Mastering 2.0" | «Стриминг, Apple Music, клуб и подкаст; громкость, ширина и склейка — простыми словами.» / "Streaming, Apple Music, club and podcast; loudness, width and glue in plain words." | `.master` |
| `ipad.landscape` | «La Grilla на iPad» / "La Grilla on iPad" | «Большая сетка, панели сбоку, клавиатура и трекпад.» / "A bigger grid, side panels, keyboard and trackpad." | — (пункт только на iPad) |

На iPhone пунктов пять. Кнопки «Попробовать» (`whatsnew.try.N`) — как сейчас. «Попробовать» у комнаты открывает знакомство (2.2), а не поиск.

### 6.2 Первый экран: четыре пути

Основа — первый экран сборки 60 (BUILD60_DESIGN §9): знак 48 pt, `welcome.title`, вопрос «С чего начнём?» (`welcome.question`), три плитки путей 343 × 104 (408 × 112 на 440) с картинкой 80 pt слева, карточка «Песня целиком с Claude» (`welcome.whole-song`), ссылки «Покажи, как всё устроено» (`welcome.tour`) и «Что умеет La Grilla ›» (`welcome.more`), выбор «Просто / Полностью», тихая «Начать с пустой песни» (`welcome.start`). Лаймовой кнопки нет. 61 меняет три вещи.

1. **Четвёртая плитка** — тот же формат, после «Спеть»:

| Id | RU | EN | Строка RU / EN | Что происходит | Картинка |
|---|---|---|---|---|---|
| `welcome.path.song` | Разобрать песню | Take a song apart | «Стемы, караоке и практика из вашего файла» / "Stems, karaoke and practice from your file" | открывается «Любая песня» (1.2); модель не качается, пока не выбран файл | `onboard-any-song` |

   Вместо капсулы 60 «звучит через 30 с» у этой плитки `CapsuleLabel` «нужен файл песни» / "needs a song file": обещать звук через 30 секунд здесь нельзя. Плитка — одна кнопка и один доступный элемент.
2. **Высота на SE.** При высоте окна < 700 pt плитки становятся 343 × 88, картинка — 64 pt, строка — одна. Так четыре пути и «С чего начнём?» видны без прокрутки на 375 × 667. Остальное прокручивается.
3. **Строка о разрешениях** вместо прежней строки о микрофоне (callout, `welcome.permissions`):
   - RU: «Песни сохраняются на этом iPhone. Микрофон, локальная сеть и уведомления — только когда понадобятся, и всегда с объяснением.»
   - EN: "Songs save on this iPhone. Microphone, local network and notifications only when you need them, always with an explanation."

**iPad:** колонка 560 pt по центру, плитки 560 × 112 в один столбец. **Крупный шрифт:** как в 60 — картинка над текстом, один столбец. **Reduce Transparency:** фон — сплошной `ink`, без `LuzBackdrop`.

Пять страниц I87 живут на экране «Что умеет La Grilla» (`welcome.more`, сборка 60).

### 6.3 Разрешения вовремя

| Разрешение | Когда спрашиваем | Объяснение перед системным окном |
|---|---|---|
| Микрофон | первое «Записать» (как сейчас) | прежние строки |
| Локальная сеть | «Продолжить» на знакомстве с комнатой (2.2) | блок «Сначала iOS спросит…» |
| Уведомления | первое «Свернуть» при разделении (1.5) | нет отдельного экрана: системное окно сразу после касания, смысл понятен из действия |
| Камера | не нужна: QR снимает системная Камера | — |

Ни одно разрешение не спрашивается при запуске, в онбординге или в What's New.

### 6.4 Финальная полировка — чек-лист перед IPA

1. На каждом экране 0 или 1 лаймовая кнопка (аудит `audit_presentation.py`, новое правило для экранов 61).
2. `luzGlass(interactive: true)` в коде 61 — ноль случаев (новая проверка аудита по диффу).
3. `GlassEffectContainer` — не больше одного на плавающую панель и ни одного вокруг всего экрана (проверка аудита).
4. У каждого пустого состояния есть картинка OpenArt или осознанный символ: «Недавние», «Рядом», «Плагины», «Текст караоке», «Мастеринг до замера».
5. Нет слов «бета», «AI-магия», «идеально»; Claude везде назван по имени.
6. Все строки 61 есть в RU и EN; длинные русские подписи проверены на 375 pt (§13).
7. VoiceOver проходит каждый новый экран без «кнопка, кнопка»: у иконок есть метки.
8. Reduce Motion: у каждого нового движения есть форма без движения (§8).
9. Increase Contrast: рамки присутствия 2,5 pt, фигуры участников видны; метры — сплошные сегменты.
10. Тексты «Сделано в La Grilla» и квитанции экспорта — с источником для стемов.

### 6.5 Id и UI-тесты

**Id:** `welcome.path.compose|beat|sing|song`, `welcome.permissions`; прежние `welcome.title`, `welcome.start`, `welcome.tour`, `welcome.skip`, `welcome.level.*`, `whatsnew.try.N`, `whatsnew.done`.

**UI-тесты** (`UITests/Build61WelcomeUITests.swift`, `--show-welcome`):
1. `testFourPathsFitSE` (iPhone SE): четыре `welcome.path.*` и `welcome.start` видны без прокрутки (`isHittable`).
2. `testAnySongPath`: `welcome.path.song` → `stems.import`; модель не начала качаться (`packs.row.stems-model` в состоянии «available»).
3. `testNoPermissionPrompts`: от запуска до студии нет системных алертов (`springboard.alerts.count == 0`).
4. `testWhatsNew61iPhone` и `testWhatsNew61iPad`: 5 и 6 пунктов; `whatsnew.try.2` открывает `room.intro`.
5. `testWelcomeLargeType` (`--large-type`): пути — одна колонка, экран прокручивается до `welcome.start`.

## 7. Настройки

- **Хранилище:** «Модель разделения», «Стемы песен» (1.12).
- **Комната рядом** (новый раздел):
  - «Имя в комнате» / "Name in rooms" (`settings.room.name`);
  - подвал — строка приватности (2.13).
- **Плагины** (новый раздел, режим «Полный»):
  - «Хранить звук плагинов в песне» / "Keep plugin sound in songs" (`settings.plugins.freeze`, по умолчанию выключено);
  - подвал: «Песни займут больше места, зато прозвучат так же там, где плагинов нет.» / "Songs take more space but sound the same where the plugins aren't installed."
- **Уведомления:** «Сообщать, когда стемы готовы» / "Tell me when stems are ready" (`settings.notify.stems`) — открывает системные настройки, если разрешение не дано.
- **Благодарности:** строка Demucs и demucs.cpp (1.11), Signalsmith Stretch (MIT).
- **«Getting started»** (`settings.help`) открывает первый экран 60–61 с четырьмя путями.

## 8. Движение и Reduce Motion (сводно)

| Что | Движение | Reduce Motion |
|---|---|---|
| прогресс разделения и загрузки модели | `.linear(0.2)` на обновление | только значение |
| шаги разделения, «готово» | `symbolEffect(.replace)`, хаптика `success` | только `replace`, хаптика остаётся |
| время «осталось» | `numericText` при смене | без анимации |
| строки Пульта, метры стемов | без анимации (инструмент), 15 Гц | без изменений |
| строка караоке | наплыв 0,15 с | сразу |
| подсветка слова караоке | мгновенно | мгновенно |
| ручки петли, сдвиг петли | `Luz.Motion.drag`, `snap` | без пружины |
| значки участников, полоса комнаты | наплыв 0,2 с, `interpolate` | сразу, замена |
| рамка присутствия | `snap` за выделением | прыжок |
| тосты комнаты | `.materialize` | наплыв |
| клавиатура плагина | касание в кадре касания, `glowDecay` | касание в кадре, свет гаснет без анимации |
| появление клавиатуры плагина, боковой панели | `morph` | сразу |
| плитки целей, чипы | обводка `snap` | сразу |
| приборы мастеринга | 30 Гц из снимка, пик 1 с | без изменений (прибор) |
| баннеры | `Luz.Transition.drop` | наплыв |
| What's New, первый экран | `luzEntrance` для карточек (до 4 шагов по 40 мс) | без каскада |

Ни один эффект не читает тик транспорта, кроме двух маленьких изолированных видов: подсветки строки караоке и плейхеда волны практики. Уход в фон, отмена и закрытие останавливают всё необязательное.

## 9. Доступность

- **Цели ≥ 44 pt:** M и S стемов, ручки петли (44×72), чипы скорости и «Я играю», значки участников в панели, «Войти», кнопки задержки, плитки целей. Главные кнопки — 48 pt.
- **Кегль ≥ 11 pt:** подписи значков участников (инициалы — caption2 на 28 pt), капсулы присутствия, подписи приборов.
- **Не только цвет:**
  - участник — фигура, инициалы и имя;
  - конфликт — фраза;
  - петля — время и такты текстом;
  - пик выше цели — и коралловые сегменты, и слово «громче цели»;
  - выбранный чип — галочка.
- **Метки (примеры):**
  - строка стема: «Голос, минус 6 децибел», действия «Заглушить», «Соло», «Только этот», «Громче на 3 дБ», «Тише на 3 дБ»;
  - ручка петли: adjustable, «Начало петли, 1 минута 12 секунд, такт 33», шаг — такт;
  - полоса комнаты: «Комната Ани, 3 участника, вместе»;
  - рамка присутствия: «Вера правит такты 9–12» — в ротор «Участники» (новый ротор Grid);
  - прибор: «Громкость песни, минус 11 LUFS, цель минус 14»;
  - строка караоке: текущая строка целиком, без побуквенной подсветки.
- **Объявления:** события комнаты (вход, выход, Play другого, смена темпа) — не чаще раза в 3 с. Правки других не объявляются, если они не в вашем выделении. Прогресс разделения — каждые 25 %.
- **Крупный шрифт:** строки стемов в столбик; сегменты → `Picker`; плитки целей и путей — одна колонка; полоса комнаты — только значки и «3».
- **VoiceOver и плагины:** вид чужого плагина мы не контролируем. Перед ним элемент «Экран плагина «Model D». Доступность зависит от плагина; играть можно с клавиатуры ниже.» / "“Model D” plugin screen. Accessibility depends on the plugin; you can play from the keyboard below."
- **Full Keyboard Access на iPad:** все новые экраны проходятся Tab; у плитки и чипа видна фокусная обводка (`StudioQuietButtonStyle` уже рисует её лаймом).

## 10. Графика (OpenArt)

Префикс 58 и 59: *Minimal flat illustration on matte graphite #0E0F12; warm-ivory hairlines #F3F5F0; one luminous lime accent #D8F780; generous negative space. No text, letters, numbers, logos, people, hands, photorealism, chrome or neon.* Модель и качество — как в `Design/2026/openart-build59.json` (GPT Image 2.6 Sunburst, high). Провенанс — в новый `Design/2026/openart-build61.json`.

Форматы:
- 1:1 — 1024², в приложении 640² JPEG;
- 3:2 — 1536×1024, показ 96–120 pt (hero — 220 pt);
- для плиток 16:10 и 16:9 — *subject inside the central 60 %*.

Переиспользуются: `empty-lyrics` (караоке без текста), `packs-hero`, `studio-mix`, `family-*`, `instrument-*`. Где картинок нет: Grid, Jam, Микшер, пэды, клавиатура плагина, Караоке во время игры, приборы.

**П1 — стемы (8)**

| Ассет | Формат | Промпт (одна строка) |
|---|---|---|
| `stems-hero` | 3:2 | A single ivory hairline waveform splitting into four parallel streams like a river delta; one stream glowing lime. |
| `stems-separating` | 3:2 | A wide ivory hairline waveform passing through a thin vertical prism and leaving as four layered bands; the prism edge lime. |
| `empty-stems` | 3:2 | An empty shelf of four short ivory hairline track lines, one small lime dot waiting at the start of the first. |
| `pack-stems-model` | 1:1 | A closed sound case in ivory hairlines with four thin lines fanning out of its seam; one line lime. |
| `stem-vocals` | 1:1 | Concentric ivory hairline breath arcs rising from a small open circle; the innermost arc lime; no faces. |
| `stem-drums` | 1:1 | A snare head seen from above with ivory hairline lugs and three small impact rings; one ring lime. |
| `stem-bass` | 1:1 | One long slow ivory sine wave beneath a four-string bass bridge in hairlines; the wave's crest lime. |
| `stem-other` | 1:1 | Overlapping ivory hairline outlines of a guitar soundhole, three piano keys and a soft pad swell; one key lime. |

**П2 — караоке и практика (2)**

| Ассет | Формат | Промпт |
|---|---|---|
| `karaoke-hero` | 3:2 | A classic stage microphone in ivory hairlines beside three stacked empty lyric bars; the middle bar lime. |
| `practice-hero` | 3:2 | A looping ivory hairline track bracketed by two markers under a slow pendulum; the bracketed loop lime. |

**П3 — комната (4)**

| Ассет | Формат | Промпт |
|---|---|---|
| `room-hero` | 3:2 | Four small device outlines in ivory hairlines arranged in a loose circle, linked by fine arcs; one arc lime. |
| `room-local-network` | 3:2 | A simple house outline in ivory hairlines with two devices inside joined by a short lime arc; nothing crosses the walls. |
| `empty-room` | 3:2 | A single device outline in ivory hairlines sending faint concentric rings that fade into the dark; the device's dot lime. |
| `room-merge` | 3:2 | Two ivory hairline branches drifting apart and rejoining into one line; the joining point lime. |

**П4 — плагины (2)**

| Ассет | Формат | Промпт |
|---|---|---|
| `family-plugins` | 1:1 | A modular rack unit with a row of tiny knobs in ivory hairlines plugged into the edge of a short keyboard; one knob lime. |
| `empty-plugins` | 3:2 | An empty rack slot in ivory hairlines with two screw holes and one lime power dot. |

**П5 — мастеринг (5)**

| Ассет | Формат | Промпт |
|---|---|---|
| `master-hero` | 3:2 | A wide ivory hairline loudness curve settling under a thin horizontal target line; where they meet, a lime point. |
| `master-streaming` | 1:1 | Over-ear headphones in ivory hairlines around a small level bar; the bar's top segment lime. |
| `master-apple-music` | 1:1 | A single eighth note inside a soft ivory hairline circle above a calm level bar; the note head lime; no logos. |
| `master-club` | 1:1 | A speaker cone in ivory hairlines pushing out dense concentric rings; the innermost ring lime. |
| `master-podcast` | 1:1 | A desktop microphone on a short stand in ivory hairlines beside a speech-like waveform; one pulse lime. |

**П6 — What's New и онбординг (2)**

| Ассет | Формат | Промпт |
|---|---|---|
| `whatsnew-61` | 3:2 | Four ivory hairline stems rising from one waveform toward three small device outlines that share one lime beat line. |
| `onboard-any-song` | 1:1 (показ 64–88 pt) | A vinyl record in ivory hairlines with four thin rings lifting away from its grooves; one ring lime. |

Всего 23 картинки. Перед генерацией проверить цену через `openart_model_cost` (§16 п. 6). Без картинки `ArtPlate` и `LuzArtTile` показывают символ, поэтому П2, П4 и `room-merge` можно сдвинуть без поломки. На iPad 3:2 при 220 pt хватает 1536 px. На графитовой плите картинки скрыты от VoiceOver, как в 58.

## 11. Префиксы идентификаторов

| Префикс | Область | Раздел |
|---|---|---|
| `stems.` | «Любая песня»: импорт, прогресс, ошибки | 1.2–1.5 |
| `stem-mix.` | Пульт стемов | 1.7 |
| `karaoke.` | Караоке | 1.8 |
| `practice.` | Практика (id 42 сохранены) | 1.9 |
| `stem-notes.` | Аккорды и ноты из стема | 1.10 |
| `room.`, `room-panel.` | Комната | 2 |
| `sound.plugin.`, `plugin.`, `sound-bank.family.plugins` | Плагины | 3 |
| `ipad.`, `jam.qwerty` | iPad | 4 |
| `master.` (id 15 сохранены) | Мастеринг | 5 |
| `welcome.path.` | Первый экран | 6 |
| `studio.stems-progress`, `studio.plugin-*`, `export.rights-notice`, `export.room`, `export.plugin-missing`, `export.master-line`, `remix.no-audio`, `project.from-song`, `project.template.any-song`, `grid.stems`, `grid.audio-track.N`, `command.*`, `settings.storage.stems*`, `settings.room.name`, `settings.plugins.freeze`, `settings.notify.stems` | точки входа и общие места | 1–7 |

Полные списки — в конце каждого раздела.

## 12. UI-тесты: аргументы и правки

**Аргументы запуска** (по умолчанию при `--uitesting` всё новое выключено, и старые тесты не меняются):
- `--stems-model=<none|installed|downloading>`;
- `--stems-fixture=<ready|slow|vocals-lyrics|protected|too-short|no-space|oom|long-140-bars|instrumental|no-tempo>` — разделение подменяется готовыми стемами из фикстуры, скорость задаёт фикстура;
- `--room-transport=loopback`, `--room-fixture=<denied|peer-bot-join|host-nearby|peer-bot-edits|peer-bot-conflict|drop-rejoin|full|version-mismatch>`;
- `--auv3-fixture=<apple-sampler|missing|crash|latency-42ms>`;
- `--master-fixture=<quiet|loud|wide-phase|silent>`;
- `--reduce-motion` (новый; QA-переключатель, как `--large-type`);
- `--feature-level=simple`;
- прежние: `--pack-source=fixture`, `--voice-fixture=…`, `--route-fixture=…`, `--show-welcome`, `--large-type`, `--claude-stub`.

**Новые файлы:** `Build61StemsUITests`, `Build61PracticeKaraokeUITests`, `Build61RoomUITests`, `Build61PluginsUITests`, `Build61iPadUITests`, `Build61MasterUITests`, `Build61WelcomeUITests` (сценарии — в разделах).

**Существующие тесты, которые правятся в той же правке:**
- тесты I15 «Prepare for release» — `master.target` (inline picker) → `master.target.<id>`; заголовок «Mastering»;
- тесты I42 «Work out a song» — заголовок «Practice»; id `practice.load`, `practice.speed`, `practice.play` сохранены;
- welcome-тесты 60 — четвёртая плитка `welcome.path.song` и строка `welcome.permissions` вместо строки о микрофоне; `welcome.start`, `welcome.tour`, `welcome.skip` не меняются;
- тесты `AudioTracksView` — ярлык аудиодорожки стема открывает Пульт, у обычной аудиодорожки — прежний экран;
- `ScreenshotTests.testCaptureCompactScreens` — первый экран на SE.

**CI:** в `ios.yml` добавляются назначения «iPad Pro 13-inch (M4)» и «iPad Air 11-inch (M3)» для `Build61iPadUITests` и скриншотов iPad.

## 13. Скриншоты для ревью

Night и Light × EN и RU × iPhone SE (375 pt) и 16 Pro Max (440 pt); плюс iPad 11″ портрет и 13″ альбом для отмеченных ◆; плюс accessibility3 и Increase Contrast для отмеченных *.

1. «Любая песня»: первый раз (с картинкой и карточкой модели) и с «Недавними» во всех состояниях. *
2. Песня перед разделением: оценка, «Голос и минус», отрезок.
3. Прогресс: шаги, время, баннер нагрева; свёрнутый баннер в студии.
4. Ошибки: защищённый файл, нет места, нехватка памяти.
5. Grid со стемами и баннером первого открытия. ◆
6. Пульт стемов на 375 pt (RU — длинные подписи). * ◆
7. Караоке: без текста, не привязан, привязан; ландшафт iPhone. ◆
8. Практика: петля, скорость, «Я играю». *
9. Аккорды из стема: разбор с уверенностью.
10. Комната: знакомство, запрет сети, «Рядом» пусто и со строками. *
11. Вход: ожидание с кодом; алерт хозяина; QR.
12. Студия в комнате: полоса, рамка присутствия на Grid, конфликт-тост. * ◆
13. Отчёт слияния после обрыва.
14. Браузер: плитка «Плагины AUv3»; пусто.
15. Экран плагина с клавиатурой; предупреждение о задержке. ◆
16. Баннер «нет плагина»; «Звук · замена» в Микшере.
17. iPad: Grid с боковой панелью; Jam две колонки; Микшер все каналы; строка меню (⌘ удержан). ◆
18. Мастеринг: до замера, после, «слишком громко», моно. * ◆
19. Экспорт: права, мастер-строка, нет плагина.
20. What's New 61 (iPhone и iPad). ◆
21. Первый экран: четыре пути на SE и iPad; крупный шрифт. * ◆
22. Настройки › Хранилище и «Комната рядом».

## 14. Зависимости от сборки 60 и архитектуры

| Что нужно 61 | От кого | Если не будет |
|---|---|---|
| аудиодорожки 2.0: стерео, до 10 мин (`maximumDuration` 600,25 с), 8 дорожек — есть в BUILD60_DESIGN §1.8. **Предел ассета 32 МБ** (`AudioAssetRecord.byteCount`) в 60 не поднят | 60 / архитектор 61 | стем песни в 4 минуты в стерео WAV 16 бит — около 42 МБ: без подъёма предела или сжатия без потерь стемы не лягут дорожками |
| полосы аудиодорожек в Микшере (`mixer.audio.N`, BUILD60_DESIGN §1.7) | 60 | громкость стемов только в Пульте |
| «Слова под нотами» (`voice.words`, слоги по онсетам; BUILD60_DESIGN §6) | 60 | караоке без привязки: текст по частям |
| Лаборатория задержки (`settings.latency.lab`) и режим низкой задержки (`settings.audio.low-latency`) | 60 | строка задержки плагина без замера: «не измерено»; кнопки режима нет |
| первый экран «Сочинить / Бит / Спеть» и картинки `onboard-*` (BUILD60_DESIGN §9) | 60 | 61 добавляет только четвёртую плитку |
| `maximumSongBars = 128` | архитектор 61 | песни длиннее 128 тактов — только отрезком (1.3) |
| `BGContinuedProcessingTask` (iOS 26), идентификатор с шаблоном | архитектор 61 | запасной текст «iOS может приостановить…» (1.5) |
| формат хранения стемов (WAV 16 бит или сжатие без потерь) | архитектор 61 | влияет только на число «займут» |
| `Session.Sheet`: `stems`, `stemMix`, `karaoke`, `stemNotes`, `room`, `roomPanel`; `luzSheetStyle` | архитектор 61 | — |
| `CFBundleDocumentTypes` для аудио и видео, `NSLocalNetworkUsageDescription`, `NSBonjourServices` | архитектор 61 | без первого нет «Поделиться», без вторых нет комнаты |

## 15. Риски

1. **Длина песни и лимиты проекта.** 128 тактов при 120 BPM — это 4:16; многие песни длиннее. Нужно поднять `maximumSongBars` (например, до 256) или жить с отрезком. Дизайн готов к обоим, но отрезок — компромисс.
2. **Ассеты больше 32 МБ.** 60 поднимает длину до 600,25 с, но не предел байтов. Стем в 4 минуты в стерео WAV — около 42 МБ. Нужен подъём предела или хранение без потерь со сжатием (FLAC/ALAC).
3. **Скорость и память разделения** — оценка ±2× по Mac-замерам [А]. Если A13 окажется медленнее 8 минут на песню, на A13 по умолчанию ставится «Голос и минус» и пишется честное время.
4. **Фоновая работа.** Если `BGContinuedProcessingTask` недоступна или система откажет, разделение останавливается в фоне. Возобновление с куска обязательно, иначе «Свернуть» обманывает.
5. **Права на веса HTDemucs** — решение владельца (аналитик 60, §13 п. 5). Формулировка источника в детали пака зависит от него.
6. **Комната в реальном Wi-Fi.** Залы, гостиничные сети с изоляцией клиентов, AWDL при выключенном Bluetooth. Подписи «Wi-Fi и Bluetooth» и «связь слабая» — честные. Метрика рассинхрона проверяется только на устройствах.
7. **Цвета участников совпадают с цветами ролей дорожек.** Смягчено: только обводки и капсулы с именем и фигурой, без заливок. Проверить на скриншотах Grid.
8. **Чужие плагины.** IPC вне процесса, падения, неизвестная задержка, недоступный для VoiceOver UI. Всё видно в состояниях 3.8; проверка — только на устройстве.
9. **iPad и окна iPadOS 26.** Свободный размер окна даёт промежуточные ширины. Раскладка по ширине, а не по устройству, должна это покрыть; нужны скриншоты при 700, 1000 и 1100 pt.
10. **Строка меню и скрытые кнопки.** Двойные команды (меню + скрытые кнопки) дадут два элемента с одной подписью в тестах. На iPad скрытые кнопки отключаются, команды живут только в `.commands`.
11. **Усталость от баннеров.** В песне со стемами одновременно возможны баннеры стемов, плагина, комнаты и версий 59. Правило: не больше двух баннеров сразу, приоритет у ошибок; остальные — в «Ещё 2 сообщения».
12. **Русские строки.** «Скачать модель и разделить · 81 МБ», «Разница тихого и громкого», «Транспорт только у меня» — проверить на 375 pt. Кнопки в две строки допустимы, обрезка — нет.
13. **Бюджет OpenArt.** 23 картинки; П2, П4 и `room-merge` можно сдвинуть.
14. **Практика через транспорт студии** меняет скорость MIDI и аудио вместе. Нужен флаг «скорость практики» в рантайме, который не пишется в проект и не попадает в экспорт.

## 16. Открытые вопросы

1. **Лимит длины** (§15 п. 1): поднимаем `maximumSongBars` в 61 или оставляем отрезок?
2. **«Голос и минус»** — оставить как режим той же модели (тот же 81 МБ, то же время) или добавить быстрый пак MDX-Net 15 МБ [А] с неясными данными обучения? Дизайн рассчитан на первое.
3. **Размер комнаты:** 4 человека [А] — достаточно? Пятому понадобится пятый цвет, а свободного токена нет.
4. **Живой обмен нотами в комнате** (слышать чужие пэды без записи) — в 61 нет, в 62? Задержка Wi-Fi 10–50 мс даёт «флэм» с локальным звуком.
5. **Хозяин пропал** — переносить роль хозяина гостю или закрывать комнату? Дизайн закрывает: так проще и честнее.
6. **OpenArt:** 23 картинки — бюджет кредитов? Если мало — П1, П3 (без `room-merge`), П5 и П6 (19).
7. **Цель «Клуб»:** −9 LUFS (как сейчас в `MasterTarget`) или −8? И нужен ли пик −0,5 dBTP для клуба?
8. **«Как в образце»** в мастеринге — в 61 или позже? Дизайн держит его во второй очереди.
9. **`pointerStyle` на iPadOS 26** — есть ли форма указателя «изменить размер» в SDK 26.x? Если нет — только подсветка краёв.
10. **Экспорт «минусовки»** отдельным форматом не предлагается: минус получается глушением голоса и обычным экспортом. Оставляем так?

## 17. Что резать первым

1. «Как в образце» в мастеринге.
2. «Тональность» в караоке.
3. «Разгоняться самому» в практике.
4. «Ритм · черновик» из барабанов в «Аккордах и нотах».
5. QR-вход: остаётся вход через «Рядом» с кодом.
6. Заморозка звука плагина: остаётся похожий встроенный звук.
7. «Характер» в мастеринге: остаются цель, склейка и ширина.
8. «Добавить в открытую песню» — уже вынесено, в 61 не входит.
9. Карточки «Проекты» на iPad сеткой: остаётся список.
10. Картинки П2, П4 и `room-merge`.

**Не резать:**
- оба числа размера модели и место под стемы до старта;
- строки о правах у импорта и в экспорте;
- возобновление разделения с куска;
- объяснение до системного окна «Локальная сеть»;
- слияние при возвращении с отчётом и копией «Моё до слияния»;
- баннер «нет плагина» с честной заменой;
- боковые панели на iPad, которые не закрывают холст;
- A/B при равной громкости;
- четыре урока CI сборки 58.

Файлы, на которые опирается дизайн:
/home/user/la-grilla/docs/plan/BUILD60_ANALYST.md,
/home/user/la-grilla/docs/plan/BUILD59_DESIGN.md,
/home/user/la-grilla/docs/plan/BUILD58_LIQUID_GLASS.md,
/home/user/la-grilla/docs/DESIGN_SYSTEM_RU.md,
/home/user/la-grilla/App/Theme.swift,
/home/user/la-grilla/App/DesignSystem.swift,
/home/user/la-grilla/App/StudioView.swift,
/home/user/la-grilla/App/AppStartView.swift,
/home/user/la-grilla/App/Session.swift,
/home/user/la-grilla/App/Info.plist,
/home/user/la-grilla/Features/Build54Views.swift,
/home/user/la-grilla/Features/MixerView.swift,
/home/user/la-grilla/Features/StudioMixSheet.swift,
/home/user/la-grilla/Features/MasterAssistView.swift,
/home/user/la-grilla/Features/ExportView.swift,
/home/user/la-grilla/Features/SoundPacksView.swift,
/home/user/la-grilla/Features/InstrumentBrowser.swift,
/home/user/la-grilla/Features/PracticePlayerView.swift,
/home/user/la-grilla/Features/JamView.swift,
/home/user/la-grilla/Features/GridView.swift,
/home/user/la-grilla/Features/Editors.swift,
/home/user/la-grilla/Features/WhatsNewView.swift,
/home/user/la-grilla/Features/GettingStartedView.swift,
/home/user/la-grilla/Features/ProjectsView.swift,
/home/user/la-grilla/Packages/MusicDomain/Sources/MusicDomain/AudioTracks.swift,
/home/user/la-grilla/Packages/MusicDomain/Sources/MusicDomain/AudioAssets.swift,
/home/user/la-grilla/Packages/MusicDomain/Sources/MusicDomain/Model.swift,
/home/user/la-grilla/Packages/MusicDomain/Sources/MusicDomain/MasterAndExplain.swift,
/home/user/la-grilla/Packages/MusicDomain/Sources/MusicDomain/ProjectMerge.swift,
/home/user/la-grilla/Packages/MusicDomain/Sources/MusicDomain/SoundPacks.swift,
/home/user/la-grilla/Design/2026/openart-build59.json.
