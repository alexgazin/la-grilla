# Сборка 58‑LG: минимум iOS 26 и Liquid Glass в языке Luz

План архитектора и дизайнера, 2 декабря 2026. Владелец решил две вещи: минимальная ОС — iOS 26, оболочка приложения переходит на Liquid Glass. Ниже: проверенные API, принципы, токены, правки по экранам, миграция, Background Assets, разделение работ, QA и риски. Ссылки на документацию — в §12.

## 0. Исходная точка

- Приложение уже собирается в Xcode 26.3 с iOS SDK 26.2 (`.github/workflows/ios.yml:17`, `scripts/release/assert_sdk.py`). Ключа `UIDesignRequiresCompatibility` в `App/Info.plist` нет. Поэтому системная часть Liquid Glass **уже работает**:
  - тулбары и панели навигации шторок;
  - меню, контекстные меню, поповеры, алерты;
  - `Picker(.segmented)`, `Toggle`, `Slider`, `Stepper`;
  - формы: строки выше, заголовки секций без капса;
  - шторки на частичных детентах.
- Своё стекло у нас одно: `StudioNavigationSurface` (`App/Theme.swift:421-448`), и то за `#available(iOS 26.0, *)`.
- Остальной хром нарисован вручную и закрывает системное стекло. Глобально это делает `.presentationBackground(Color.panel)` в `App/StudioView.swift:144`.
- Что даёт минимум iOS 26:
  - ветки под iOS 18 удаляются;
  - FoundationModels линкуется обычным, а не weak, способом;
  - API 26 используются без проверок: `glassEffect`, `safeAreaBar`, `ToolbarSpacer`, `scrollEdgeEffectStyle`, `ConcentricRectangle`;
  - становятся доступны Apple-hosted Background Assets.
- API из SDK iOS 27 не используем, потому что остаёмся на Xcode 26.x: `toolbarMinimizationBehavior`, `ToolbarOverflowMenu`, `visibilityPriority`, `TabRole.prominent`.

## 1. Справка по API (сверено с документацией Apple)

| API | Точная форма | Как применяем |
|---|---|---|
| `glassEffect(_:in:)` | `func glassEffect(_ glass: Glass = .regular, in shape: some Shape = DefaultGlassEffectShape()) -> some View`; по умолчанию `.regular` и `Capsule`; ставится **после** модификаторов внешнего вида | только через `luzGlass` (§3) |
| `Glass` | `.regular`, `.clear`, `.identity`; `tint(Color?)`, `interactive(Bool)` | только `.regular`; `.tint(.mint)` — у главного действия; `.interactive()` — у нажимаемого |
| `GlassEffectContainer` | `init(spacing: CGFloat?, content:)`; формы рендерятся вместе (быстрее), сливаются и морфятся. Если spacing больше spacing внутреннего `HStack`, формы слиты и в покое | один контейнер на оболочку студии |
| `glassEffectID(_:in:)` + `@Namespace` | морфинг при появлении и исчезновении в контейнере; по умолчанию `matchedGeometry`, для далёких форм `glassEffectTransition(.materialize)` | нижняя панель Grid |
| `glassEffectUnion(id:namespace:)` | сливает в одну форму эффекты с одинаковыми формой, вариантом и id | не нужен: группы и так в одном `HStack` |
| `.buttonStyle(.glass)`, `.glass(_:)`, `.glassProminent` | iOS 26.0; `.glass(.clear)`, `.glass(.regular.tint(…))` | кнопки плавающего слоя |
| `ToolbarSpacer` | `init(_ sizing: SpacerSizing, placement:)`, `.fixed` / `.flexible`; система группирует элементы тулбара сама | разделять группы в шторках |
| `sharedBackgroundVisibility(_:)` | у `ToolbarContent`; `.hidden` выносит элемент из общей стеклянной группы | для статусов в тулбаре (не для кнопок) |
| `tabBarMinimizeBehavior(_:)`, `tabViewBottomAccessory(content:)`, `Tab(role: .search)` | только с `TabView` | не используем (§4.1). У `tabViewBottomAccessory(isEnabled:)` из 26.1 на форумах описана пустая зона под аксессуаром |
| `scrollEdgeEffectStyle(_:for:)` | `.automatic`, `.hard`, `.soft`; `scrollEdgeEffectHidden(_:for:)` убирает эффект | Grid — `.hard`, Jam — эффект скрыт |
| `safeAreaBar(edge:alignment:spacing:content:)` | iOS 26.0, перегрузки для `VerticalEdge` и `HorizontalEdge`; работает как `safeAreaInset` и продлевает scroll edge effect под свою панель | вместо `safeAreaInset` у всех плавающих панелей |
| `backgroundExtensionEffect()` | зеркалит и размывает вид в безопасные зоны; Apple советует применять с осторожностью и в одном экземпляре | только обложка What's New |
| `ConcentricRectangle` | `init(corners:isUniform:)`, `.concentric(minimum:)` | форма капсулы вкладок |
| `ButtonRole.close` / `.confirm` | iOS 26.0, глиф вместо текста | 66: `.close` — у «Закрыть» слева на шторках без подтверждения (`SheetCloseButton`, тесты ищут `<шторка>.close`); `.confirm` не вводим, «Готово» остаётся словом |

**Шторки.**
- На iOS 26 шторка частичной высоты по умолчанию стоит с отступом и стеклянным фоном. На полной высоте фон плавно становится непрозрачным.
- Apple советует убрать `presentationBackground`, чтобы показался материал. Корневой `.background(Color.ink)` закрывает стекло точно так же.
- Свой `presentationCornerRadius` ломает концентричность со скруглением экрана.

**Доступность.** Срабатывает автоматически у любого `glassEffect`:
- Reduce Transparency делает стекло «морознее»;
- Increase Contrast делает его почти чёрно-белым, с контрастной обводкой;
- Reduce Motion ослабляет эффекты и убирает упругость.

С iOS 26.1 пользователь может выбрать вид стекла Clear или Tinted. Мелкие стеклянные элементы сами переключаются между светлым и тёмным видом по тому, что под ними. Поэтому текст на стекле пишем иерархическими стилями (`.primary`, `.secondary`), а не фиксированными `Color.studioText` и `Color.muted`.

**Производительность.** Позиция Apple:
- много контейнеров и эффектов вне контейнеров снижают производительность;
- число одновременных эффектов нужно ограничивать;
- стекло не сэмплирует стекло, поэтому соседние элементы из разных контейнеров ведут себя непоследовательно;
- стекло на стекле запрещено: верхний слой рисуется заливками и вибрацией.

Числа Apple не называет. Наш бюджет — в §2.

## 2. Принципы

1. **Три слоя Luz остаются.**
   - **Стекло** — только плавающий слой управления: шапка студии, нижняя консоль, нижняя панель Grid, тост, тулбары, нижние панели действий шторок, сами шторки на частичном детенте.
   - **Контент** — матовый графит: карточки `StudioSurface`, списки, формы.
   - **Инструменты** непрозрачны, и стекла нет ни под ними, ни над ними в покое: дорожки, клипы, полоса формы, линейка, пэды, шаги, клавиши, Piano Roll, волна, дорожки фейдеров, метры.
2. **Jam и Perform — без стекла и размытия** (правило реального времени, §8 `docs/DESIGN_SYSTEM_RU.md`). На Jam оболочка сплошная (`luzSolidChrome`), scroll edge effect скрыт.
3. **Палитра.**
   - Графит `#0E0F12`, слоновая кость, лайм `#D8F780` (`Color.mint`).
   - Лайм как тинт стекла — только у главного действия: Play, «Применить», «Сделать…». Такая кнопка на экране одна.
   - Остальное стекло — `.regular` без тинта. `.clear` не используем: медиаподложки нет.
4. **Размеры.**
   - Цель касания ≥ 44 pt, главное действие ≥ 48 pt.
   - Кегль ≥ 11 pt (`scripts/audit_presentation.py:104-105`).
   - На стекле текст ≥ 4,5 : 1, глифы ≥ 3 : 1. Статически этого не проверить, проверяем по скриншотам (§9).
5. **Бюджет стекла.**
   - ≤ 10 форм на экране и ≤ 1 `GlassEffectContainer` в оболочке.
   - **Ноль стекла внутри прокручиваемого контента:** ни в строках, ни в ячейках, ни в `ForEach`.
   - Внутри стеклянной группы — заливка `Color.studioText.opacity(0.10)`; лаймовая шайба — тоже заливка.
6. **Системное — системе.** Тулбары, меню, алерты, сегменты, формы и шторки получают стекло сами. Своих фонов поверх них не рисуем.

## 3. Токены и компоненты

Весь код живёт в `App/Theme.swift`, раздел `// MARK: Liquid Glass`. Новых файлов нет, значит, перегенерация `project.pbxproj` не нужна и не столкнётся с миграцией.

```swift
extension EnvironmentValues {
    /// Jam и Perform: оболочка сплошная, без стекла и размытия.
    @Entry var luzSolidChrome = false
}

enum LuzGlass {
    /// Меньше межэлементного зазора (gap): формы в покое раздельны, при появлении морфятся.
    static let spacing: CGFloat = 8
    static let gap: CGFloat = 10
    static var dock: ConcentricRectangle {
        ConcentricRectangle(corners: .concentric(minimum: StudioMetrics.navigationRadius), isUniform: true)
    }
}

struct LuzGlassSurface<S: Shape>: ViewModifier {
    @Environment(\.luzSolidChrome) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var interactive = false
    var prominent = false
    @ViewBuilder func body(content: Content) -> some View {
        if solid {
            content.background(Color.panel, in: shape).overlay {
                shape.stroke(Color.outline, lineWidth: contrast == .increased ? 1.5 : 0.75).allowsHitTesting(false)
            }
        } else {
            content.glassEffect((prominent ? Glass.regular.tint(.mint) : .regular).interactive(interactive), in: shape)
        }
    }
}

extension View {
    func luzGlass(in shape: some Shape = Capsule(), interactive: Bool = false, prominent: Bool = false) -> some View {
        modifier(LuzGlassSurface(shape: shape, interactive: interactive, prominent: prominent))
    }
}
```

Своих запасных вариантов под Reduce Transparency и Increase Contrast больше нет: стекло адаптируется само (§1). Сплошная ветка нужна только для Jam и Perform.

**Кнопки.** `StudioActionStyle` (124 вызова) и `StudioQuietButtonStyle` (107) остаются кнопками контентного слоя. Массовый перевод на стекло нарушил бы HIG («Don't use Liquid Glass in the content layer») и бюджет. Для плавающего слоя — системные стили через один модификатор:

```swift
struct LuzFloatingAction: ViewModifier {
    @Environment(\.luzSolidChrome) private var solid
    var prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if solid { content.buttonStyle(StudioActionStyle(prominent: prominent)) }
        else if prominent { content.buttonStyle(.glassProminent).tint(Color.mint) }
        else { content.buttonStyle(.glass) }
    }
}
extension View {
    func luzFloatingAction(prominent: Bool = false) -> some View { modifier(LuzFloatingAction(prominent: prominent)) }
}
```

- Метка главной кнопки: `.foregroundStyle(Color.ink).frame(minHeight: StudioMetrics.actionHeight)`. `Color.ink` на лайме даёт ≈ 15 : 1 ночью и ≈ 7 : 1 днём (`#F5F4F0` на `#405900`).
- Иконки: `.frame(width: 44, height: 44)` и `.buttonBorderShape(.circle)`.
- `IconButton` (`Theme.swift:95-118`) получает `var onGlass = false` и передаёт `StudioQuietButtonStyle(radius: …, plate: !onGlass)`. На стекле нажатие показывает само стекло (`interactive`), серая подложка его не дублирует.

**Play на стекле.**

```swift
Button { session.togglePlay() } label: {
    Image(systemName: playing ? "stop.fill" : "play.fill").font(.title2.weight(.semibold))
        .contentTransition(.symbolEffect(.replace)).foregroundStyle(Color.ink).frame(width: 58, height: 58)
}
.buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(Color.mint)
```

При `luzSolidChrome` остаётся `TransportKeyStyle` (`App/DesignSystem.swift:150-170`). Тень-свечение у стеклянной кнопки убираем.

**StudioSegments** (`Theme.swift:291-349`) получает `var surface: Surface = .content` с `enum Surface { case content, onGlass, floating }`:
- `.content` — как сейчас: подложка `ink`, лаймовая шайба.
- `.onGlass` — в шторках и на стеклянных панелях. Вместо `ink` — `.background(Color.studioText.opacity(0.08), in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))`. Шайба — заливка `Color.mint`, текст выбранного сегмента `Color.ink`, остальных `.secondary`.
- `.floating` — поверх контента: `.luzGlass(in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))`, шайба — заливка.

Идентификаторы `<id>.N`, трейт `.isSelected` и удержание `SegmentHold` не меняются.

**Фон шторки.**

```swift
enum LuzSheetStyle { case glass, content }
extension View {
    @ViewBuilder func luzSheet(_ style: LuzSheetStyle) -> some View {
        switch style {
        case .glass: scrollContentBackground(.hidden)        // без presentationBackground и корневого фона
        case .content: presentationBackground(Color.panel)   // полноэкранные редакторы остаются графитом
        }
    }
}
extension Session.Sheet {
    var luzSheetStyle: LuzSheetStyle {
        switch self {
        case .backing, .studioMix, .bass, .commands, .continueIdea, .partVariants, .phraseBacking, .melodyWriter: .glass
        default: .content
        }
    }
}
```

`presentationCornerRadius` удаляется везде. На полной высоте стеклянная шторка становится системно непрозрачной. Это допустимо: графит держат карточки внутри.

**Нижняя панель действий шторки.** Вместо `safeAreaInset { … .background(Color.ink) }`:

```swift
.safeAreaBar(edge: .bottom) {
    Button(action: apply) {
        Text("Apply").foregroundStyle(Color.ink).frame(maxWidth: .infinity, minHeight: StudioMetrics.actionHeight)
    }
    .luzFloatingAction(prominent: true).padding(.horizontal, 16).padding(.bottom, 8)
}
```

Своего стекла у полосы нет. Читаемость даёт scroll edge effect, стеклянная только кнопка.

**Удалить.**
- `StudioNavigationPlate` (`Theme.swift:397-419`).
- Ветку `#if compiler(>=6.2)` с `#available` (`:437-447`).
- `StudioNavigationSurface` (`:421-448`) временно становится обёрткой над `luzGlass(in: RoundedRectangle(cornerRadius: StudioMetrics.navigationRadius, style: .continuous))`, после переноса вызовов удаляется.
- `StudioPill` (`DesignSystem.swift:396-419`): ноль вызовов.

## 3а. Движение и жесты стекла

Владелец попросил изучить [bilalgursen/liquid-glass](https://github.com/bilalgursen/liquid-glass) — библиотеку на React и WebGL2 под лицензией MIT. Её код не переносим, берём только идеи движения и жестов поверх нативного стекла iOS 26. **Числа пружин и растяжения ниже взяты из этой библиотеки (MIT).**

**Уже есть в системе, не переписываем:**
- линзирование, световой кант, тинт и «мороз» делает `glassEffect`;
- «слипание» двух форм через перемычку — это spacing `GlassEffectContainer` вместе с `glassEffectID` и `glassEffectUnion`;
- свет нажатия из точки касания даёт `.interactive()`;
- меню, вырастающие из кнопки, — системные меню iOS 26.

**Пружины.** В библиотеке они заданы через ω и ζ; в SwiftUI это `.spring(response: 2π/ω, dampingFraction: ζ)`. Токены добавляются в `Luz.Motion` (`App/DesignSystem.swift:9-18`).

| Движение | ω, ζ | SwiftUI | Токен |
|---|---|---|---|
| нажатие | 16, 0,6 | `response: 0.39, dampingFraction: 0.6` | новый `glassPress`, только для своего стекла без `.interactive()` |
| скольжение | 14, 0,75 | `0.45, 0.75` | новый `glassSlide`: шайба, чип; по темпу совпадает с `morph` |
| ведение пальцем | 40, 0,999 | `0.16, 1.0` | `drag`: токен сейчас нигде не используется, меняем значение |
| капля появляется | 13, 0,7 | `0.48, 0.7` | новый `glassIn`: подсказка, тост, панель выделения |
| капля уходит | 5, 0,72 | `1.26, 0.72` | новый `glassOut` |
| возврат после растяжения | — | `.spring(duration: 0.5, bounce: 0.42)` | новый `glassSettle` |

При Reduce Motion каждая пружина заменяется на `nil`, и элемент сразу встаёт в конечное положение. Для этого — `Luz.Motion.glass(_:reduceMotion:)`.

**Растяжение при перетаскивании** — только у перетаскиваемого стекла и его шайб.
- Вдоль жеста масштаб `1 + min(cap, 0.5 · |Δ| / size)`, где Δ — отставание стекла от пальца. `cap` равен 0,12, а для стекла ≤ 72 pt — 0,20.
- Поперёк жеста масштаб `1 / √(вдоль)`; применяется через `.scaleEffect(x:y:)` по оси жеста.
- Стекло догоняет палец с задержкой около 0,18 с (пружина `drag`). После отпускания оно успокаивается за 0,5 с с отскоком 0,42 (`glassSettle`).
- **Где:**
  - шайба `StudioSegments` и шайба вкладок;
  - выбранный чип варианта ИИ при переходе (`AIComponents.swift:341-352`, через `matchedGeometryEffect`).
- **Где не нужно:**
  - мини-транспорт сейчас не перетаскивается, и делать его таким не будем;
  - у системного `Slider` растяжение уже даёт iOS 26;
  - фейдеры микшера — инструмент.

**Нажатие.** Лёгкое набухание и свет, гаснущий примерно за 0,4 с, даёт `.interactive()`. Своё нажатие (`glassPress`, рост ≤ 3 %) — только у шайбы-заливки.

**Сдвиньте, чтобы подтвердить.** Компонент `LuzSlideToConfirm` живёт в `Theme.swift` (группа B).
- Дорожка — `luzGlass(in: Capsule())`, бегунок — заливка `Color.mint` с глифом.
- Порог — 85 % ширины. Отпущенный раньше бегунок возвращается назад (`glassSettle`).
- Для VoiceOver и UI-тестов — `accessibilityRepresentation { Button(…) }` с тем же идентификатором, то есть срабатывание одним касанием.
- **Где** (группа C):
  - ИИ-действия, заменяющие форму всей песни: `RestyleView` (`Build57Views.swift`) и Backing с охватом «Whole song» (`BackingViews.swift:514-524`);
  - разрушительные действия.

**Музыкальный контент остаётся сплошным.** Дорожки, пэды, Piano Roll и фейдеры не растягиваются, не набухают и не получают стекла.

## 4. Аудит хрома

| Место | Файл:строки | Решение |
|---|---|---|
| Вкладки консоли | `StudioView.swift:303-335` | **стекло**: капсула `LuzGlass.dock`, шайба — заливка |
| Транспорт | `StudioView.swift:283-302`, `TransportReadout` `:339-363` | **стекло**: капсула счётчика, Play `.glassProminent`, капсула Rewind/Record/Loop; на Jam **сплошной** |
| Ландшафтная колонка | `StudioView.swift:198-204` | **стекло**, `safeAreaBar(edge: .trailing)` |
| Шапка, компактная шапка | `StudioView.swift:217-274`, `:179-189` | заголовок — без подложки; Undo/Redo и Search/Export — **стекло**; знак проекта `:252-258` — **матовая** плитка (логотип) |
| Режим одной руки | `StudioView.swift:276-282` | **стекло** в консоли |
| QuickBar | `CommandPaletteView.swift:144-167` | одна **стеклянная** капсула |
| Тост | `StudioView.swift:76` | **стекло**, `.materialize` |
| Баннеры `LuzNotice` | `StudioView.swift:49-59`, `DesignSystem.swift:366-393` | **матовые** |
| Мини-транспорт шторок | `StudioView.swift:367-389` (`.background(.bar)` `:387`), вставка `:143` | `safeAreaBar`; Play — **стекло** prominent |
| Глобальный фон шторок | `StudioView.swift:144` | `luzSheet(sheet.luzSheetStyle)` |
| Полоса подсказок | `Build56Session.swift:98-148` | **стекло**, interactive |
| Ряд инструментов Grid | `GridView.swift:613-658` | **стекло** |
| Выделение тактов | `GridView.swift:924-957` | **стекло**, кнопки — заливки |
| Ввод аккорда | `GridView.swift:748-780` | **стекло** |
| Полоса формы, линейка, ярлыки и дорожки | `GridView.swift:817-845`, `:970-985`, `:665-694`, `:986-1115` | **непрозрачные** (инструмент) |
| Чипы секций, выбор клипов | `GridView.swift:299-338`, `:349-375` | **матовые** (контент в прокрутке) |
| `StudioSurface` (46 вызовов) | `Theme.swift:188-227` | **матовая**, кроме трёх мест Grid выше |
| `StudioSegments` (39) | `Theme.swift:291-349` | `.content`; `.onGlass` — Backing, Studio mix |
| `Picker(.segmented)` (12) | напр. `JamView.swift:201`, `MixerView.swift:746` | **системные** |
| Меню (103) | напр. `JamView.swift:94-111`, `GridView.swift:592-611`, `MixerView.swift:661-679` | **системные**: стекло рисуют сами; метки в контенте матовые |
| Чипы | `ChipFlow` `AIComponents.swift:433`, варианты `:341-352`, `QueryHintsRow` `AuditionBar.swift:110-130`, `GeneratorChip` `MelodyWriterViews.swift:7`, `CapsuleLabel` `Theme.swift:128-145` | **матовые** |
| Бейджи | `RouteBadge` `JamView.swift:322-334`, статус сохранения `StudioView.swift:226-237` | без подложки, как есть |
| Субтитры ударов | `ComfortCompanions.swift:50-66` (`.ultraThinMaterial` `:62`) | **сплошные** `Color.panel.opacity(0.92)`: обновляются 30 раз в секунду и лежат над Jam |
| `AuditionBar`, `ABAuditionBar`, `AuditionPanel` | `AuditionBar.swift:6-106` | **матовые** |
| `AIResultPanel`, `AIRunControls` | `AIComponents.swift:293-430`, `:109-172` | **матовые**; кнопки остаются `StudioActionStyle` |
| Клавиатура | `InstrumentKeyboard.swift:24` (`fullScreenCover`), тулбар `:131-143`, клавиатура `:628` | тулбар **системный**, клавиатура **непрозрачная** |
| Пэды, шаги, утилиты Jam | `JamView.swift:221-242`, `:204-213`, `:244-250`, `:93-118` | **непрозрачные** |
| Микшер | заголовок `MixerView.swift:58-110`, каналы `:112-135`, фейдер `:571`, спектр `:681` | **матовые / непрозрачные** |
| Нижние доки шторок | `TrackSoundPicker.swift:183-187`, `SoundBankView.swift:118-130`, `Editors.swift:69-71`, `HarmonyLabView.swift:48`, `:93-106`, `BandSheetViews.swift:32`, `AIComponents.swift:502`, `PadSampleEditor.swift:93`, `PadSampleLibraryView.swift:94`, `MelodicSamplerView.swift:90`, `LoopSlicerView.swift:57`, `PadLayersBuilder.swift:88` | `safeAreaBar`, **стеклянные** кнопки |
| Док Perform | `PerformView.swift:48` | **сплошной** (реальное время) |
| `presentationBackground` | `AppStartView.swift:60`, `StudioView.swift:144`, `GridView.swift:200-201`, `TrackSoundPicker.swift:192`, `LyricsView.swift:59`, `:63`, `AIComponents.swift:505` | у частичных детентов **убрать**, у полноэкранных → `luzSheet(.content)` |
| `ArtPlate` | `Build57Views.swift:532-543` | **матовая**; вариант `hero` для What's New |
| Пустые состояния, `SelectableTile`, `ABCompare` | `DesignSystem.swift:108-147`, `:312-356`, `:422-459` | **матовые** |

### 4.1 Своя панель вкладок или `TabView`

Оставляем свою, но собираем её из настоящих стеклянных примитивов. Почему не `TabView`:
- Транспорт с клавишей 58 pt и счётчиком не помещается в `tabViewBottomAccessory`. Аксессуар — низкая капсула, а в свёрнутом виде он встаёт в строку панели.
- В ландшафте iPhone системная панель остаётся внизу и съедает высоту сетки. У нас в ландшафте колонка справа (`StudioView.swift:198`).
- Блокировка записи и `contextActive` выключают вкладки. Сейчас экран пересоздаётся через `workspace.id(session.tab)`, а `TabView` держал бы живыми три тяжёлых экрана.
- Подписи системных вкладок мельче нашего порога 11 pt, и размер не настраивается.
- `tabBarMinimizeBehavior` сворачивал бы панель при прокрутке сетки — в редакторе это лишнее.
- На Jam системная панель всегда стеклянная, а правило реального времени требует сплошной.

Если когда-нибудь перейдём на `TabView`: Commands становится `Tab(role: .search)`, транспорт уходит в `tabViewBottomAccessory` и читает `tabViewBottomAccessoryPlacement`.

## 5. Экран за экраном

### 5.1 Оболочка студии (`App/StudioView.swift`, группа B)

```swift
GlassEffectContainer(spacing: LuzGlass.spacing) {
    workspaceStage
        .safeAreaBar(edge: .top) { if landscape { compactHeader } else { VStack(spacing: 6) { header; tourCard } } }
        .safeAreaBar(edge: .bottom) { if !landscape { dock } }
        .safeAreaBar(edge: .trailing) { if landscape { compactSidebar } }
}
.environment(\.luzSolidChrome, session.tab == 1)
```

**Шапка.**
- Название и темп с тональностью — без подложки: под ними работает scroll edge effect.
- `HStack { Undo; Redo }.luzGlass(in: Capsule(), interactive: true)`, то же для Search и Export; кнопки — `IconButton(onGlass: true)`.
- `contextMenu` и `luzZoomSource` остаются на кнопках.

**Консоль `dock`.** `VStack(spacing: 8)` из четырёх рядов:
1. `oneHandBar` (если включён), с тем же `accessibilityIdentifier("studio.one-hand-bar")`.
2. `QuickBar`.
3. Транспорт: `HStack(spacing: LuzGlass.gap) { кнопка-счётчик.luzGlass(interactive: true); Play; HStack { Rewind; Record; Loop }.luzGlass(interactive: true) }`.
4. Вкладки: `HStack { tab × 3 }.padding(4).luzGlass(in: LuzGlass.dock)`.

Шайба вкладки (`:326-332`) — `Capsule().fill(Color.studioText.opacity(0.12))` с лаймовой чертой; `matchedGeometryEffect` остаётся. Подписи — `.primary` или `.secondary`. Подложка записи `Color.record.opacity(0.16)` (`:297`) остаётся заливкой.

**Удалить.**
- Обвязку `AnyLayout` в `studioLayout` (`:30-47`): идентичность рабочей области теперь держат модификаторы, а условие U64 выполняется.
- `.background(Color.panel)` в `:189` и `:204`.
- Фоны групп в `:265` и `:271`.
- Разделитель `:307`.
- `StudioNavigationSurface` в `:310`.

**Тост, шторки, мелочи.**
- Тост (`:76`): `.luzGlass()` и `.glassEffectTransition(.materialize)`.
- Шторки (`:143-144`): `SheetMiniTransport` переезжает в `.safeAreaBar(edge: .bottom)`. Вместо `.presentationBackground(Color.panel).presentationCornerRadius(Luz.Radius.sheet)` ставим `.luzSheet(sheet.luzSheetStyle)`.
- `SheetMiniTransport` (`:367-389`): без `.background(.bar)`, Play — `.luzFloatingAction(prominent: !playing)`, идентификаторы `sheet.*` сохраняются.
- `App/AppStartView.swift:60` → `.luzSheet(.content)`.
- `App/ComfortCompanions.swift:62` → `Color.panel.opacity(0.92)`.
- Комментарии: `App/LuzMotion.swift:40` теряет «iOS 18»; `Features/GettingStartedView.swift:4-6` обещает стекло, но его там нет — исправить.

### 5.2 Grid (`Features/GridView.swift`, `Features/Build56Session.swift`, группа B)

**Нижние панели.**
- Блок `:190-193` переезжает из `VStack` в `.safeAreaBar(edge: .bottom)` вертикального `ScrollView` (`:148`). Внутри — `VStack(spacing: 6)` из двух слотов:
  - верхний: подсказка или выделение тактов, `glassEffectID("grid.rail", in: gridGlass)`;
  - нижний: ввод аккорда или инструменты, `glassEffectID("grid.tools", in: gridGlass)`.
- Переходы морфятся в общем контейнере оболочки. При `Luz.uiTesting` — `.glassEffectTransition(.identity)`.
- `ScrollView` (`:148`) получает `.scrollEdgeEffectStyle(.hard, for: .all)`: контент плотный, граница дорожек под панелями должна оставаться резкой.

**Инструменты** (`:613-658`).
- `.modifier(StudioSurface())` (`:630`, `:657`) → `.luzGlass(in: RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous))`.
- `.foregroundStyle(Color.mint)` (`:657`) → подписи `.primary`; лайм — только у активного режима.

**Выделение тактов** (`:924-957`).
- Фон `:952` → `.luzGlass(in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous), interactive: true)`.
- Капсулы кнопок `.background(Color.raised, in: Capsule())` (`:942`, `:955`) → заливка `Color.studioText.opacity(0.10)`.
- Горизонтальная прокрутка внутри стекла допустима: в ней заливки, не стекло.

**Ввод аккорда** (`:748-780`).
- `StudioSurface` (`:764`) → `luzGlass`.
- `Color.raised` (`:771`, `:780`) → заливка; выбранная длина — заливка `Color.mint`.

**Полоса подсказок** (`Build56Session.swift:137-148`).
- `Color.raised` и лаймовая обводка → `.luzGlass(in: chipShape, interactive: true)`.
- Смахивание, `contextMenu` и `.contain` остаются.

**Без изменений:** полоса формы, линейка, дорожки, клипы, кнопка «вписать часть» (`:887-889`).

**Шторки** `:200-201` → `.luzSheet(.content)`.

### 5.3 Jam (`Features/JamView.swift`, группа B)

- Оболочка становится сплошной сама (`luzSolidChrome`).
- `ScrollView` (`:30`) получает `.scrollEdgeEffectHidden(true, for: .all)`: размытия на Jam нет совсем.
- Пэды, шаги, утилиты, сегменты режима, `RouteBadge` — без изменений.
- После перехода на `safeAreaBar` проверить порог `geometry.size.height<500` (`:30`).
- `JamScaleSurface.swift` — инструмент, без правок.

### 5.4 Mixer (`Features/MixerView.swift`, группа C)

- Каналы, фейдеры, метры, спектр и кнопки заголовка — матовые: это контентный слой.
- `ScrollView` (`:44`) получает `.scrollEdgeEffectStyle(.hard, for: .bottom)`.
- Проверить `stripHeight` (`:42-43`): на 375 pt Mute, Solo и Pan должны оставаться видны.
- Шторка синта (`:718-767`) системная.

### 5.5 Шторки

| Шторка | Файл | Что сделать | Что убрать |
|---|---|---|---|
| Backing | `BackingViews.swift:33-55` | `.glass`. Сегменты страниц `:39` → `.safeAreaBar(edge: .top) { StudioSegments(…, surface: .onGlass) }`. Тулбар: `listenButton`, `ToolbarSpacer(.fixed, placement: .topBarTrailing)`, Done. `presentationBackgroundInteraction(.enabled(upThrough: .medium))` оставить | — |
| Согласие ИИ | `AIComponents.swift:481-520` | `buttons` → `safeAreaBar`, главная кнопка — `luzFloatingAction(prominent: true)` | `.background(Color.ink)` `:501`, `:517`; `presentationBackground` `:505` |
| Панель результата ИИ | `AIComponents.swift:293-430` | матовая карточка; порядок `AIScopeLine → параметры → AIRunControls → AIResultPanel → AIUndoNote` не трогаем | — |
| ИИ-экраны 57 на частичном детенте | `MelodyWriterViews.swift:118/126`, `PhraseBackingViews.swift:55/63`, `PartVariantsViews.swift:55/63`, `ContinueIdeaViews.swift:42/50` | `.glass` | корневой `.background(Color.ink)` |
| ИИ-экраны на полной высоте | `BarEditViews`, `ExplainSongViews`, `MixWordsViews`, `PublishTextViews`, `LyricsFormViews`, `DoctorViews`, `HarmonyTeacherViews`, `Build57Views.swift:402` | `.content`, только проверка | — |
| Рифмы (средний детент) | `RhymeViews.swift:88`, `LyricsView.swift:59`, `:63` | стекло | `.background(Color.ink)`, `presentationBackground` |
| Студийный микс | `StudioMixSheet.swift:38-71` | `.glass`; комната `:102` — `surface: .onGlass`; карточки `:130` матовые | `.background(Color.ink)` `:51` |
| Настройки | `Editors.swift:203-317` | `.content`, тулбар системный | — |
| Bass | `Editors.swift:376-392` | `.glass` (детент `.medium`) | — |
| Аккорд | `GridView.swift:200`, `Editors.swift:69-71` | `.content`; `chordActions` → `safeAreaBar` | `.background(Color.panel)` у полосы |
| Звук дорожки, банки | `TrackSoundPicker.swift:183-192`, `SoundBankView.swift:113-130` | «Применить» → `safeAreaBar` и `luzFloatingAction(prominent: true)` | фоны полос; `presentationBackground` `:192` |
| Команды | `CommandPaletteView.swift:62-68` | `.glass` | `.background(Color.ink)` `:62` |
| Настройки Claude | `ClaudeComposerView.swift:59-62` | форме добавить `.scrollContentBackground(.hidden)` | — |
| Harmony lab | `HarmonyLabView.swift:48`, `:93-106` | `actionDock` → `safeAreaBar`; A/B — `luzFloatingAction()`, «Применить» — prominent | фон и шов дока `:106` |
| Сэмплы, лупы, слои, лист группы | `PadSampleEditor:93`, `PadSampleLibraryView:94`, `MelodicSamplerView:90`, `LoopSlicerView:57`, `PadLayersBuilder:88`, `BandSheetViews:32` | доки → `safeAreaBar` | фоны доков |

### 5.6 What's New (`WhatsNewView.swift`, группа C)

- `ArtPlate(asset:height:hero: true)`: без скругления, с `.backgroundExtensionEffect()` и `.ignoresSafeArea(edges: .top)`. Обложка уходит под стеклянный тулбар.
- Это единственное применение `backgroundExtensionEffect`.

### 5.7 Projects (`ProjectsView.swift`)

- Код не меняем: `LuzAurora` лежит под системным стеклом тулбара, «New project» остаётся контентной кнопкой.
- Поиск остаётся своим полем: `.searchable` поменял бы раскладку и тесты.
- Проверить нагрузку: аврора 20 кадров в секунду под стеклом.

## 6. Миграция на iOS 26

| Файл | Изменение |
|---|---|
| `project.yml:5`, `:14` | `'18.0'` → `'26.0'` |
| `scripts/generate_project.py:20` | `'IPHONEOS_DEPLOYMENT_TARGET':'26.0'`; в `:68` `CreatedOnToolsVersion` 16.4 → 26.3 — по желанию |
| `LaGrilla.xcodeproj/project.pbxproj` | 8 строк (`2065`, `2099`, `2565`, `2591`, `2710`, `2736`, `2813`, `2835`), только перегенерацией: CI проверяет `git diff --exit-code` |
| `Packages/MusicDomain/Package.swift` | `swift-tools-version: 6.2` и `.iOS(.v26)`: кейс `.v26` появился в 6.2; `.macOS(.v13)` оставить для хостовых тестов |
| `App/Theme.swift:437-447` | убрать `#if compiler(>=6.2)` и `#available` |
| `AudioRuntime/AIComposerController.swift` | убрать `#if canImport(FoundationModels)` (`:4-6`, `:47-54`, `:59-77`, `:83-119`, `:128-141`, `:146-317`), четыре `if #available` и двенадцать `@available(iOS 26.0,*)`; удалить причины `.requiresSystem` и `.notIncluded` (`:24`, `:37-38`, `:74-76`); начальное значение `:27`, `:29` → `.unavailable` до первого `refresh` |
| `UITests/AIAvailabilityTests.swift:176-177` | две строки удалить |
| `Resources/{en,ru}.lproj/Localizable.strings` | удалить строки этих причин; паритет проверит аудит |
| `.github/workflows/xcode-compatibility.yml` (матрица Xcode живёт здесь) | удалить ввод `legacy_xcode_16_2` (`:4-9`), шаг iOS 18.2 (`:41-59`) и пути `:76-77`; матрица `:31` → `["26.0.1", "26.3"]` (нижняя и рабочая версии Xcode); `runs-on` `:22` → `macos-15-intel`. Взамен — необязательный ввод `minimum_runtime`: `xcodebuild -downloadPlatform iOS -buildVersion 26.0` |
| `scripts/release/audit_binary.py` | `:4-7` — текст; `:108` → `minimum == (26 << 16)`; `:110-150`: FoundationModels больше не weak — требовать одну зависимость `LC_LOAD_DYLIB`, проверки `N_WEAK_REF` и weak chained imports удалить. **Без этой правки упадёт `archive_unsigned.sh`.** `:157-163` — отчёт без «iOS 18» |
| `scripts/release/device_acceptance.py:21`, `:111`, `:113`, `:120`, `:135-136` | роль `minimum-ios18` → `minimum-ios26`, условие `major == 26` |
| `scripts/release/test_device_acceptance.py:24`, `docs/release/newdevice-receipt-template.json:16`, `:120` | то же |
| Документы | `README.md:11` («iOS 26+»), `docs/DEVELOPMENT.md`, `docs/release/{CURRENT,RELEASE,DEVICE_ACCEPTANCE}.md`, `DESIGN.md` (§Shared system), `docs/DESIGN_SYSTEM_RU.md` (§1: убрать «на iOS 18 — `.ultraThinMaterial`»; §7; «Состояние внедрения»). Исторические отчёты и `Builds/Testing/*.json` не трогаем |

**Уже верно, не трогаем:**
- `scripts/release/assert_sdk.py`;
- `audit_release.py:31-32` (SDK ≥ 26, Xcode ≥ 2600);
- `select_simulator.py:17`;
- `design26.yml:38`, `touch21.yml:42`, `native-gesture-diagnostic.yml:50`, `prepare_simulator_drag_service.py:204`.

Других `if #available` в коде нет: проверено поиском.

**Симулятор UI-тестов.** `ios.yml` вызывает `scripts/screenshots.sh`, а тот — `select_simulator.py`. Берётся iPhone 16 Pro Max на новейшей среде iOS 26.x не новее SDK; с Xcode 26.3 это 26.2. Компактный прогон идёт на iPhone SE (3rd generation) в той же среде. Оба устройства поддерживают iOS 26, минимум 26.0 ≤ 26.2, менять ничего не нужно.

## 7. Apple-hosted Background Assets

**Рекомендация.**
- **Не переносить** четыре заводских инструмента (`Resources/FactoryInstruments`, 8,7 МБ). Они звучат с первого запуска и без сети, а ещё участвуют в эталонных WAV и экспорте. Ради 9 МБ пак добавил бы расширение, App Group и загрузку при установке.
- **Переносить будущие необязательные банки** (59 и дальше: нейлон v2, кахон и шейкер VCSL, рояль с round-robin, оркестр). Повод — необязательный звук перерастает потолок IPA 25 МБ из сборки 58.
- Политика загрузки: `onDemand` для паков из магазина звуков, `prefetch` для одного «рекомендованного»; `essential` не используем.

**Устройство в коде.** `SoundPackStore` в `AudioRuntime` работает с `AssetPackManager.shared`:
- `assetPack(withID:)` и `ensureLocalAvailability(of:)` — получить пак;
- `statusUpdates(forAssetPackWithID:)` — прогресс в `SoundBankView`;
- `contents(at:)` — memory-mapped `Data` для загрузчика LGS2, без копирования в проект;
- `remove(assetPackWithID:)` — освободить место.

Песня хранит id инструмента и версию пака. Перед экспортом вызываем `ensureLocalAvailability`; если пака нет — честное сообщение, а не тихая подмена: правило «живое = экспорт». В `.grillapack` аудио пака не вкладывается.

**Настройка.**
1. **Расширение.** Цель Background Download с типом «Apple-Hosted, Managed». Добавить её в `scripts/generate_project.py` и `project.yml`.
2. **App Group.** Общая группа для приложения и расширения: два App ID, два профиля. Правки в `scripts/release/sign_and_export.sh` и `upload_testflight.sh`.
3. **`App/Info.plist`.** `BAAppGroupID`, `BAHasManagedAssetPacks = YES`, `BAUsesAppleHosting = YES`; другие ключи Background Assets не ставить.
4. **Манифест и архив.** `xcrun ba-package template -o Manifest.json` (`assetPackID`, `downloadPolicy`, `fileSelectors`, `platforms`), затем `xcrun ba-package Manifest.json -o Pack.aar`. Локально проверять через `ba-serve`; есть инструменты и для Linux.

**App Store Connect.**
- Пак загружается отдельно от сборки: Transporter, `xcrun altool --upload-asset-pack`, iTMSTransporter или API. Нужна роль Account Holder, Admin, App Manager или Developer.
- После обработки приходит письмо, номер версии пака растёт сам.
- Пак проверяется в TestFlight; для внешнего TestFlight и App Store он отправляется на ревью.
- Лимиты: 200 ГБ на все паки приложения и не больше 200 паков. При 80 % приходит предупреждение. Место освобождает архивирование пака.

**Противоречие.** Принцип 58 — «ничего не скачивается». Решает владелец (§11). При «да» — пилот: один `onDemand`-пак в сборке 59.

## 8. Разделение работ

Файлы групп не пересекаются.

| Группа | Владеет | Файлов |
|---|---|---|
| **A. Платформа, проверки, документы, «тихие» шторки** | миграция §6: `project.yml`, `generate_project.py`, `project.pbxproj`, `Package.swift`, `xcode-compatibility.yml`, `audit_binary.py`, `device_acceptance.py`, `test_device_acceptance.py`, `newdevice-receipt-template.json`, `AIComposerController.swift`, `AIAvailabilityTests.swift`, два `Localizable.strings`, `audit_presentation.py`; документы: `README.md`, `DESIGN.md`, `DESIGN_SYSTEM_RU.md`, `DEVELOPMENT.md`, `CURRENT.md`, `RELEASE.md`, `DEVICE_ACCEPTANCE.md`; шторки: `HarmonyLabView`, `LyricsView`, `PadSampleEditor`, `PadSampleLibraryView`, `MelodicSamplerView`, `LoopSlicerView`, `PadLayersBuilder`, `GettingStartedView` | 29 (14 кода и скриптов, 7 документов, 8 экранов) |
| **B. Дизайн-система и оболочка** | `App/Theme.swift`, `DesignSystem.swift`, `StudioView.swift`, `ComfortCompanions.swift`, `AppStartView.swift`, `LuzMotion.swift`; `Features/GridView.swift`, `Build56Session.swift`, `CommandPaletteView.swift`, `JamView.swift`; тесты `ScreenshotTests`, `StudioTests`, `InterfaceWaveUITests`, `DesignPresentationTests` | 14 |
| **C. Шторки и экраны 57/58** («горячие» после слияния 58) | `BackingViews`, `StudioMixSheet`, `MixerView`, `SoundBankView`, `TrackSoundPicker`, `Build57Views`, `AIComponents`, `MelodyWriterViews`, `PhraseBackingViews`, `PartVariantsViews`, `ContinueIdeaViews`, `RhymeViews`, `ClaudeComposerView`, `Editors`, `WhatsNewView`, `BandSheetViews`; тесты `Build57AIUITests`, `Build58SoundUITests`, `Build58StudioUITests`. Только проверка, без правок: `JamScaleSurface`, `InstrumentKeyboard`, остальные ИИ-экраны (§5.5) | 19 (+9 только проверка) |

**Порядок.**
1. **A, шаг 0** (блокирует всех, около половины дня): цель 26, `Package.swift`, CI совместимости, `audit_binary`, приёмка устройств, ветки ИИ, строки.
   - Ворота: `generate_project.py` без диффа; сборка `iphoneos` и `iphonesimulator`; `audit_release.py`; `archive_unsigned.sh` вместе с `audit_binary.py`.
2. **B, шаг 1** (около дня): токены §3 и §3а отдельным коммитом. Сюда входят пружины `Luz.Motion`, растяжение шайбы и `LuzSlideToConfirm`. API фиксирует этот план, поэтому A и C пишут против него сразу. Растяжение чипа и места для подтверждения сдвигом делает C.
3. **Параллельно.**
   - B — оболочка, Grid, Jam.
   - C — шторки. Дифф минимальный: фоны, детенты, доки, без перестройки экранов. Стартует после зелёного QA сборки 58 по своим файлам, иначе ребейз на её исправления.
   - A — «тихие» шторки, правила аудита, документы.
4. **Интеграция.** UI-тесты, скриншоты, Instruments, затем один прогон `ios.yml` → `distribution.yml`.

Новые пользовательские строки не нужны. Если появятся, каталоги сливает A.

## 9. QA

**Статические правила** в `scripts/audit_presentation.py` (группа A):
- `glassEffect`, `.glass`, `luzGlass` и `luzFloatingAction` запрещены в `JamView`, `PerformView`, `PadTouchSurface`, `JamScaleSurface`, `BeatMachineView`, `PianoRollView`, `MixerView`;
- `presentationCornerRadius` запрещён везде;
- `presentationBackground` запрещён в файлах с детентами `.medium` и `.height(`;
- `Glass.clear` и `.glass(.clear)` запрещены;
- в файле не больше 6 вызовов `glassEffect(` и `luzGlass(`.

**UI-тесты под риском.**
1. `ScreenshotTests.testCaptureCompactScreens` (`ScreenshotTests.swift:12`, `:27-31`) на SE 375 pt проверяет `isHittable` у `perform.transport`, Grid, Jam, Mixer и Play, у пэда «Perc», у `mixer.mute.0`, `mixer.solo.0`, `mixer.pan.0`. Геометрию меняет `safeAreaBar`. Тест должен проходить без правок.
2. Поиск по подписи: `app.buttons["Undo"]` — 93 раза, `"Stop"` — 33, `"Play"` — 25, `"Redo"` — 20, `"Projects"` — 12, вкладки (Grid, Jam, Mixer и русские) — около 30 вызовов в 10 файлах.
   - Стеклянные группы никогда не получают `accessibilityElement(children: .combine)`.
   - Подписи не меняются.
   - Где кнопка стала стеклянной — `.firstMatch`: система уже дублирует действия алертов (`RouteWarningUITests.swift:16`).
3. Тулбары: 161 запрос `navigationBars`/`toolbars`.
   - Заголовки не меняются.
   - После `ToolbarSpacer` и групп элемент может оказаться внутри группы — искать по идентификатору (`backing.close`, `studio-mix.close` с 66), а не по позиции.
   - На 375 pt проверить, что элементы не уходят в меню переполнения.
4. `studio.one-hand-bar` (`InterfaceWaveUITests.swift:116`) и `StudioTests.testLandscapeKeepsPadsAndTransportReachable` (`:181`) — проверка колонки `safeAreaBar(edge: .trailing)`.
5. Сегменты: идентификаторы `<id>.N` и `.isSelected`, например `Build57AIUITests.swift:144`.
6. «Применить» в доках `safeAreaBar` теперь видна всегда. Циклы `swipeUp` должны остановиться раньше — проверить.
7. `LuzSlideToConfirm`: тест нажимает кнопку из `accessibilityRepresentation`, а не тянет бегунок. При Reduce Motion пружины стекла не анимируются.

**Визуальная матрица.**
- Режимы: Night и Light × {обычный, Reduce Transparency, Increase Contrast, Liquid Glass Tinted (26.1+), Reduce Motion}, плюс `--large-type` (accessibility3), RU и ландшафт.
- Устройства: iPhone 16 Pro Max и SE (3rd generation).
- Сцены:
  - Grid при воспроизведении плотной песни: шапка и консоль над клипами, выделение, подсказка, ввод аккорда;
  - Jam при игре: в View Debugger ни одного стеклянного слоя;
  - Mixer;
  - Backing на `.medium`: сетка видна и откликается;
  - Studio mix, Melody writer и Bass на `.medium`;
  - Настройки, редактор аккорда, What's New, Projects.
- Что проверяем:
  - контраст «пипеткой» по скриншоту: текст ≥ 4,5 : 1, глифы ≥ 3 : 1;
  - цели 44 pt, кегль 11 pt;
  - конец прокрутки не прячется под панелью;
  - стекла над пэдами нет.
- Сцены Backing и Studio mix добавить в `testCaptureNativeScreens`.

**Производительность.** Instruments (SwiftUI и Animation Hitches) на iPhone класса 12 или SE:
- Grid при воспроизведении, вертикальной прокрутке и щипке — не хуже 58 при 120 Гц;
- не больше 10 стеклянных форм;
- контейнер вокруг рабочей области сравнить с вариантом «два контейнера и зазор ≥ 16 pt».

## 10. Риски

1. **Контраст стекла над пёстрой сеткой.** Клипы шампанского и лаванды под консолью могут переключить стекло в светлый вид.
   - Меры: только `.regular`; `.scrollEdgeEffectStyle(.hard)` на Grid; текст `.primary` и `.secondary`; акцентные глифы — только для состояния; проверка в Tinted и Increase Contrast.
   - Отступление: убрать `safeAreaBar` у Grid и вернуть панели в `VStack`, сохранив стекло. Тогда контент под ними не проходит.
2. **Производительность.**
   - Стекла в прокручиваемом контенте нет: это проверяет аудит.
   - Плейхед (30 Гц) и аврора (20 кадров в секунду) под стеклом заставляют его пересэмплировать каждый кадр. `.hard` сокращает видимую под панелью полосу.
   - Если Instruments покажет провалы — два контейнера и сплошная консоль во время воспроизведения.
3. **Своя панель вкладок против `TabView`.** Риск: выглядеть «не по-системному». Мера: настоящее стекло, `GlassEffectContainer` и морфинг. Аргументы — §4.1, пересмотр — при появлении API для своих аксессуаров.
4. **Геометрия `safeAreaBar`.** Пороги, считающие высоту: `MixerView.swift:42-43`, `JamView.swift:30`, `configureViewport` в Grid. Первым делом проверить на SE.
5. **Мятный тинт в системных тулбарах.** Если система рисует `.confirmationAction` как prominent-стекло цвета `tint`, белый текст на `#D8F780` не пройдёт AA. Тогда метке ставим `Color.ink` или тулбару — нейтральный `tint`.
6. **«Горячие» файлы 58.** Группа C ждёт QA сборки 58, правки точечные.
7. **26.0 и 26.x.** На форумах описаны задержка анимации `safeAreaBar` и ошибки `tabViewBottomAccessory` (его не используем). Прогнать smoke на среде 26.0.
   - При будущем переходе на Xcode 27: `.automatic` у scroll edge effect станет ближе к `.hard`, `@State` превратится в макрос — отдельная задача.
8. **Стекло на стекле в шторках.** У доков нет своего стекла, стеклянные только кнопки. Это системный шаблон: prominent-кнопка на стеклянной шторке.

## 11. Вопрос владельцу

Допустима ли загрузка звуковых паков через Apple-hosted Background Assets? Это отменяет принцип 58 «ничего не скачивается» для необязательных банков. При «да» нужен доступ к App Store Connect: App Group, второй профиль подписи и загрузка паков.

## 12. Источники

- Apple, SwiftUI:
  - [glassEffect(_:in:)](https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:))
  - [Glass](https://developer.apple.com/documentation/swiftui/glass)
  - [GlassEffectContainer](https://developer.apple.com/documentation/swiftui/glasseffectcontainer)
  - [glassEffectID(_:in:)](https://developer.apple.com/documentation/swiftui/view/glasseffectid(_:in:))
  - [glassEffectUnion(id:namespace:)](https://developer.apple.com/documentation/swiftui/view/glasseffectunion(id:namespace:))
  - [GlassEffectTransition](https://developer.apple.com/documentation/swiftui/glasseffecttransition)
  - [glassEffectTransition(_:)](https://developer.apple.com/documentation/swiftui/view/glasseffecttransition(_:))
  - [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)
  - [glass](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass)
  - [glass(_:)](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glass(_:))
  - [glassProminent](https://developer.apple.com/documentation/swiftui/primitivebuttonstyle/glassprominent)
  - [ToolbarSpacer](https://developer.apple.com/documentation/swiftui/toolbarspacer)
  - [sharedBackgroundVisibility(_:)](https://developer.apple.com/documentation/swiftui/toolbarcontent/sharedbackgroundvisibility(_:))
  - [tabBarMinimizeBehavior(_:)](https://developer.apple.com/documentation/swiftui/view/tabbarminimizebehavior(_:))
  - [tabViewBottomAccessory(content:)](https://developer.apple.com/documentation/swiftui/view/tabviewbottomaccessory(content:))
  - [TabRole.search](https://developer.apple.com/documentation/swiftui/tabrole/search)
  - [scrollEdgeEffectStyle(_:for:)](https://developer.apple.com/documentation/swiftui/view/scrolledgeeffectstyle(_:for:))
  - [ScrollEdgeEffectStyle](https://developer.apple.com/documentation/swiftui/scrolledgeeffectstyle)
  - [scrollEdgeEffectHidden(_:for:)](https://developer.apple.com/documentation/swiftui/view/scrolledgeeffecthidden(_:for:))
  - [backgroundExtensionEffect()](https://developer.apple.com/documentation/swiftui/view/backgroundextensioneffect())
  - [safeAreaBar (vertical)](https://developer.apple.com/documentation/swiftui/view/safeareabar(edge:alignment:spacing:content:)-9hwgb)
  - [safeAreaBar (horizontal)](https://developer.apple.com/documentation/swiftui/view/safeareabar(edge:alignment:spacing:content:))
  - [ConcentricRectangle](https://developer.apple.com/documentation/swiftui/concentricrectangle)
  - [presentationBackground(_:)](https://developer.apple.com/documentation/swiftui/view/presentationbackground(_:))
  - [ButtonRole.close](https://developer.apple.com/documentation/swiftui/buttonrole/close)
  - [ButtonRole.confirm](https://developer.apple.com/documentation/swiftui/buttonrole/confirm)
  - [ControlSize.extraLarge](https://developer.apple.com/documentation/swiftui/controlsize/extralarge) (на iOS равен `.large`)
  - [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui)
- Apple, общее:
  - [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
  - [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
  - [WWDC25 219 Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/) — доступность и стекло на стекле
  - [WWDC25 323 Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/) — шторки, `presentationBackground`, тулбары
- Background Assets:
  - [Creating managed asset packs](https://developer.apple.com/documentation/backgroundassets/creating-managed-asset-packs)
  - [Downloading Apple-hosted asset packs](https://developer.apple.com/documentation/backgroundassets/downloading-apple-hosted-asset-packs)
  - [Overview of Apple-hosted asset packs](https://developer.apple.com/help/app-store-connect/manage-asset-packs/overview-of-apple-hosted-asset-packs)
  - [Upload Apple-hosted asset packs](https://developer.apple.com/help/app-store-connect/manage-asset-packs/upload-apple-hosted-asset-packs)
  - [Size limits](https://developer.apple.com/help/app-store-connect/reference/apple-hosted-asset-pack-size-limits)
- Форумы и сторонние:
  - [bilalgursen/liquid-glass](https://github.com/bilalgursen/liquid-glass), MIT: источник чисел пружин и растяжения в §3а, код не переносится
  - [tabViewBottomAccessory в 26.1](https://developer.apple.com/forums/thread/806373)
  - [safeAreaBar: задержка анимации](https://developer.apple.com/forums/thread/800065)
  - [iOS 26.1 Clear/Tinted (MacRumors)](https://www.macrumors.com/how-to/ios-26-1-reduce-liquid-glass-effects/)
  - [`.iOS(.v26)` требует tools 6.2 (пример манифеста)](https://tangled.org/sparrowtek.com/CoreATProtocol/blob/main/Package.swift)
