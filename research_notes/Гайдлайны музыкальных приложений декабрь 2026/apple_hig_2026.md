# Apple platform design guidance for iPhone and iPad apps, December 2026 (iOS/iPadOS 26 Liquid Glass + iOS/iPadOS 27)

Scope note for the report writer. The primary sources are Apple's HIG pages (read via Apple's DocC JSON, current as of 2026-12-10), Apple's "What's new" design changelog, Apple developer "Updates" pages (SwiftUI, UIKit, App Intents, Foundation Models, Accessibility) and WWDC25/WWDC26 session pages. Press coverage is used only for user-facing settings (the Liquid Glass Clear/Tinted toggle and the iOS 27 slider) and is labelled. Version labels used throughout:
- **[iOS 26]** = shipped Sept 2025, safe for the target app (iOS 26 minimum).
- **[iOS 26.x]** = shipped in a 26 point release.
- **[iOS 27]** = announced at WWDC26 on June 8, 2026, shipped in the autumn. **These APIs need `if #available(iOS 27, *)` in an iOS 26-minimum app.**
- **[iOS 27 / iPhone Duo, Sept 2026]** = APIs Apple added in September 2026 alongside the folding "iPhone Duo".
- **[press]** = secondary reporting, not confirmed on an Apple page.

Key 2026 timeline from Apple's design changelog ([What's new](https://developer.apple.com/design/whats-new/)):
- Dec 16, 2025: HIG Color, Buttons, Toolbars and Tab bars got "Updated guidance for Liquid Glass". Typography got emphasized Dynamic Type weights.
- Mar 24, 2026: Sheets got "Updated guidance for button placement". Scroll views got Look to Scroll (visionOS).
- Jun 8, 2026 (WWDC26): Design principles reintroduced. Siri "Revised for Siri AI". New Snippets page. App Shortcuts got app schemas. Menus got updated guidance for menu item icons. Sidebars got updated icon colors and the adaptable style clarified. Scroll views got updated guidance for scroll edge effects. App icons got "Refined guidance for Liquid Glass". Search fields and Searching got updated terminology and refined guidance for search as a tab. Tab bars got updated terminology and art. Generative AI added refine/feedback guidance. Released at the same time: Icon Composer 2 beta, SF Symbols 8 beta, and iOS/iPadOS 27 Sketch kits.
- Sept 9, 2026: new page "Designing for iPhone Duo", plus a matching video. Layout updated, Branding refined.
- Sept 17, 2026: iOS and iPadOS 27 UI Kit for Figma.
- Oct 13, 2026: Live Activities added limited-width layouts. Widgets added "Apple HomeView".
- Oct 28, 2026: App icons added "app icon format options". Pointing devices updated for iPadOS. Gestures and Designing for macOS added touch input on Mac.
- Nov 6, 2026: Live Activities UI kits updated for iOS 27.

---

## 1. Liquid Glass in 2026: what changed from iOS 26.0 through 26.x and iOS 27, and the rules for using it

### Takeaway
The core Liquid Glass rules have been stable since iOS 26:
- Glass is only for the functional layer that floats over content (bars, sidebars, controls). Never use it in the content layer.
- Use it sparingly, and prefer system components.
- Use the regular variant by default. The clear variant only goes over rich media, with a 35% dim if the background is bright.
- Group custom glass in a `GlassEffectContainer`.
- Use tint only for meaning.

The 2025–2026 changes are mostly about legibility and user control:
- iOS 26.1 added a system **Clear / Tinted** choice.
- iOS 27 replaced it with an **ultra-clear to fully tinted slider**, and also changed rendering: better diffusion, darker edges, brighter highlights, and a uniform toolbar backdrop when content scrolls under bars.
- Apps pick these up automatically. There is no new per-app API.
- iOS 27 removes the ability to opt out of Liquid Glass: `UIDesignRequiresCompatibility` is ignored when building with the iOS 27 SDK.

### Cited Findings

**Version history (user-facing settings and rendering)**
- [iOS 26.1] iOS 26.1 beta 4 (October 2025) added Settings > Display & Brightness > Liquid Glass with two options, Clear (the default) and Tinted. Tinted "increases opacity and adds more contrast". It applies system-wide, including in apps and Lock Screen notifications, and does not change Light/Dark mode. — [MacRumors](https://www.macrumors.com/2025/10/20/ios-26-1-liquid-glass-toggle/); [9to5Mac](https://9to5mac.com/2025/10/20/ios-26-1-beta-4-adds-new-setting-to-tone-down-liquid-glass-transparency/); [TechCrunch](https://techcrunch.com/2025/10/20/apple-will-let-users-roll-back-the-liquid-glass-look-with-new-tinted-option)
- [iOS 27] Apple added a Liquid Glass transparency slider ranging "from ultra clear to fully tinted". MacRumors reports these iOS 27 rendering changes:
  - Liquid Glass "diffus[es] complex content more effectively… improving readability throughout the system".
  - Elements get "a darkened edge for more depth and separation" and "brighter specular highlights".
  - Liquid Glass adapts to Reduce Transparency and Increase Contrast.
  - "Apps already built with Liquid Glass get many of these improvements automatically on iOS 27, without recompiling."
  - "When content scrolls under floating bars, a uniform toolbar appears across the top to keep text readable." This is automatic for standard toolbars and adjustable via the existing scroll edge effect APIs.
  
  — [MacRumors, June 10, 2026](https://macrumors.com/2026/06/10/how-liquid-glass-is-changing-in-ios-27)
- [iOS 27] Apple's WWDC26 "What's new in SwiftUI" says apps built with the new SDK pick up the updated Liquid Glass design with no code changes, and that Liquid Glass "responds automatically to a new system slider that adjusts its tint". No developer API for the slider is named. — [WWDC26 session 269](https://developer.apple.com/videos/play/wwdc2026/269/)
- [press] The slider is at Settings > Appearance > Liquid Glass, centered by default, and covers iOS 27, iPadOS 27 and macOS 27. These details come from search snippets, not from an Apple page. — [Gear Patrol](https://www.gearpatrol.com/tech/iphone-ios-27-liquid-glass-slider/); [9to5Mac](https://9to5mac.com/2026/06/15/ios-27-adds-new-liquid-glass-slider-on-iphone-heres-what-it-lets-you-do/); [TweakTown](https://www.tweaktown.com/news/112090/apple-is-adding-a-liquid-glass-slider-in-ios-27-after-a-year-of-user-complaints-about-readability/index.html)
- [press, lower reliability] Design for Native claims three further changes, none confirmed by Apple: iOS 27 moves toward "more defined borders instead of… drop shadows", dark-mode glass is "much lighter", and the gyroscope-driven highlight was gone in beta 1. Tom's Guide says transparent elements became "a lot more transparent" in the beta. Other blogs claim Apple *reduced* default transparency. These reports contradict each other, so treat them as unverified. — [Design for Native](https://designfornative.com/what-designers-need-to-know-about-ios-27/); [Tom's Guide](https://www.tomsguide.com/phones/iphones/ios-27-has-a-bunch-of-changes-including-a-refined-liquid-glass-design-but-how-much-has-changed-from-ios-26)
- [iOS 27 SDK] Opting out of Liquid Glass ends:
  - Xcode's documentation for `UIDesignRequiresCompatibility` says: "The system ignores this key when you build for iOS 27 or later, iPadOS 27 or later…"
  - Apple DTS clarified that "build for" means linking against the iOS 27 SDK, not the deployment target. Apps linked against the iOS 26 SDK still have the key honored on iOS 27.
  - As of June 2026, Apple had not announced the date when the App Store starts requiring the iOS 27 SDK.
  
  — [Apple Developer Forums, DTS answer](https://developer.apple.com/forums/thread/832543)
- [iOS 27 SDK] Apps built with the iOS 27 SDK must use the UIKit scene-based life cycle or they fail to launch. SwiftUI `App` apps are already scene-based. — [UIKit updates](https://developer.apple.com/documentation/updates/uikit)
- Critique: in October 2025 the Nielsen Norman Group (Raluca Budiu) argued that Liquid Glass "Is Cracked, and Usability Suffers in iOS 26". The article says translucent controls obscure content, tap targets are crowded, and the result is "light, airy, and often invisible". The piece itself was read only through NN/g's topic page and secondary summaries. — [NN/g Liquid Glass topic](https://nngroup.com/articles/liquid-glass); [summary by anderegg.ca](https://anderegg.ca/2025/10/12/nielsen-norman-group-on-ios-26-usability)

**Rules: glass on controls vs content (HIG Materials, current page)**
- "Liquid Glass forms a distinct functional layer for controls and navigation elements — like tab bars and sidebars — that floats above the content layer." — [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- "**Don't use Liquid Glass in the content layer.**" Use standard materials for content-layer elements such as app backgrounds. "An exception to this is for controls in the content layer with a transient interactive element like sliders and toggles; in these cases, the element takes on a Liquid Glass appearance… when a person activates it." — [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- "**Use Liquid Glass effects sparingly.**… Limit these effects to the most important functional elements in your app." — [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- Variants:
  - Regular is the default. It blurs and adjusts luminosity, and is used for alerts, sidebars, popovers and anything with significant text.
  - "**Only use clear Liquid Glass for components that appear over visually rich backgrounds**" (photos, video). If the content underneath is bright, "consider adding a dark dimming layer of 35% opacity". No dimming is needed over dark content or AVKit controls.
  - Both variants "can differ in response to certain system settings, like if people choose a preferred look for Liquid Glass in their device's settings, or turn on accessibility settings that reduce transparency or increase contrast."
  
  — [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- iOS/iPadOS still offer four standard materials for the content layer: ultraThin, thin, regular (the default) and thick. Use vibrant label and fill colors on them, and avoid quaternary labels on thin and ultraThin. — [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)

**Rules: color and tint on glass (HIG Color, updated Dec 16, 2025)**
- "By default, Liquid Glass has no inherent color." Small elements such as toolbars and tab bars switch between light and dark appearances based on the content underneath, with monochrome symbols. Larger elements such as sidebars are more opaque. — [HIG Color](https://developer.apple.com/design/human-interface-guidelines/color)
- "**Apply color sparingly**… reserve it for elements that truly benefit from emphasis, such as status indicators or primary actions. To emphasize primary actions, apply color to the background rather than to symbols or text." — [HIG Color](https://developer.apple.com/design/human-interface-guidelines/color)
- "Avoid using similar colors in control labels if your app has a colorful background… prefer a monochromatic appearance for toolbars and tab bars." Make sure the resting state (the top of scrollable content) stays legible. — [HIG Color](https://developer.apple.com/design/human-interface-guidelines/color); the same rule appears in [Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars), [Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars) and [Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)
- WWDC25 guidance on tint: "use this to convey meaning, like a call to action or next step, but not just for visual effect." Icons use monochrome rendering in more places, including toolbars. — [WWDC25 session 323](https://developer.apple.com/videos/play/wwdc2025/323/)

**Adoption guidance (Apple "Adopting Liquid Glass" overview)**
- Remove custom backgrounds from `NavigationStack`, `NavigationSplitView`, toolbars, tab bars and split views, because they "might overlay or interfere with Liquid Glass or other effects… such as the scroll edge effect." — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Controls: the knobs of sliders and toggles "transform into Liquid Glass during interaction", buttons morph into menus and popovers, controls get rounder, and there is a new extra-large size. Don't hard-code control metrics. Avoid "layering Liquid Glass elements on top of each other". — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Custom bars with content scrolling underneath should register for the scroll edge effect with `safeAreaBar(edge:alignment:spacing:content:)` in SwiftUI or `UIScrollEdgeElementContainerInteraction` in UIKit. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Concentric corners: use `ConcentricRectangle`, `rect(corners:isUniform:)` or `.rect(corner: .containerConcentric)` so custom shapes nest concentrically inside their containers and the device corners. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass); [WWDC25 session 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- Lists, tables and forms have larger rows and padding. Section headers now use title-style capitalization instead of all caps. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Test with the user's Liquid Glass look setting and with Reduce Transparency and Reduce Motion on. These settings "can remove or modify certain effects"; standard components adapt automatically. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)

**SwiftUI APIs [iOS 26 unless noted]**
- `glassEffect(_:in:)`:
  - The default is the regular variant in a `Capsule`.
  - Variants are written `.regular.tint(_)` and `.regular.interactive()`. Add `interactive()` for custom controls so they "react to touch and pointer interactions".
  - Apply `glassEffect` *after* the other appearance modifiers.
  
  — [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- `GlassEffectContainer(spacing:)` blends nearby glass shapes and improves performance. "Glass can not sample other glass", so nearby glass elements in different containers behave inconsistently. Related APIs:
  - `glassEffectUnion(id:namespace:)` merges shapes at rest.
  - `glassEffectID(_:in:)` with `@Namespace` morphs shapes during transitions.
  - `glassEffectTransition(_:)` and the `.materialize` transition handle elements that are farther apart.
  - Creating too many containers or too many glass effects outside containers degrades performance.
  
  — [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- Button styles: `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)` and `.glass(_:)`. UIKit equivalents are `UIButton.Configuration.glass()`, `.prominentGlass()`, `.clearGlass()` and `.prominentClearGlass()`. Bordered buttons are capsule-shaped by default; change this with `.buttonBorderShape`. Use `.controlSize(...)` for density. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- `scrollEdgeEffectStyle(_:for:)` (for example `.hard` on dense UIs) and `backgroundExtensionEffect()` for hero art under sidebars and inspectors. — [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- [iOS 27] The June 2026 SwiftUI updates add no new glass modifiers. The session mentions "interactive" glass on macOS only. — [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui); [WWDC26 269](https://developer.apple.com/videos/play/wwdc2026/269/)

### Inferences
- The app cannot assume how translucent glass will look. Users can now choose anything from ultra clear to fully tinted, and Reduce Transparency or Increase Contrast may apply on top. Any custom glass (transport pill, pad overlay) therefore has to stay legible at both ends of the slider. QA should test at minimum the 26.x Clear and Tinted settings, the 27 slider extremes, and Reduce Transparency.
- Because content must not be glass, the following should use solid colors or standard materials, not `glassEffect`:
  - the chord grid cells, piano-roll notes, mixer channel strips and pads.
  
  Glass belongs to the floating layers only:
  - the transport bar, toolbars, tab bar, mini-player accessory, and floating tool palettes.
  
  Content-layer sliders and knobs may switch to glass only while being dragged, the way system sliders and toggles do.
- iOS 27 rendering improvements reach iOS 26-SDK builds automatically. Nothing needs to change in code to benefit, but screenshots taken on iOS 26 will not match iOS 27.

### Gaps
- No Apple API was found that reports the user's Liquid Glass slider position or Clear/Tinted choice to apps. Apps appear to be expected to adapt passively.
- Apple's exact visual behavior under Reduce Transparency (for example, whether glass becomes fully opaque) is not specified in the HIG text. The HIG only says glass "can differ".
- The Apple Newsroom iOS 27 press release itself was not retrieved. The slider wording comes from MacRumors and TweakTown quoting Apple.

---

## 2. Navigation: tab bars, toolbars, sidebars, sheets, popovers, menus, inspectors

### Takeaway
- **Tab bars** are for top-level navigation only, never for actions. On iPhone they float on glass, can minimize on scroll, and can carry a bottom accessory such as Music's MiniPlayer.
- **Toolbars** hold actions:
  - at most about three groups;
  - one `.prominent` primary action on the trailing side;
  - symbols without borders, and no mixing of text and icon items in one group.
- **Sheets**: Cancel goes leading and Done trailing. Use detents and a grabber, show one sheet at a time, and morph sheets from their source buttons.
- **iPad**: the tab bar sits at the top and can adapt into a sidebar. Use `NavigationSplitView` with `.inspector` for pro layouts.
- **iOS 27 additions**: toolbar visibility priorities, `ToolbarOverflowMenu`, the pinned-trailing placement, toolbar minimization, the `.prominent` tab role, and vertical bars on iPhone Duo.

### Cited Findings

**Tab bars (HIG, updated Jun 8, 2026)**
- "Use a tab bar to support navigation, not to provide actions… If you need to provide controls that act on elements in the current view, use a toolbar instead." — [HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- Keep the tab bar visible across sections. The exception is a modal covering it. Avoid overflow (the More tab). Don't disable or hide tabs; explain empty states instead. Use single-word labels and prefer filled SF Symbols. Reserve badges for critical information. — [HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- iOS: the tab bar floats at the bottom on Liquid Glass. "For tab bars with an attached accessory, like the MiniPlayer in Music, you can choose to minimize the tab bar and move the accessory inline with it when a person scrolls down." People exit the minimized state by tapping a tab or scrolling to the top. A dedicated search tab can sit at the trailing end. — [HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- iPadOS: the tab bar sits near the top, either fixed (`tabBarOnly`) or with a button that converts it to a sidebar (`sidebarAdaptable`). To show a sidebar that can't convert, use `NavigationSplitView`. Let people customize tabs (`TabViewCustomization`), with a default of five or fewer. — [HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- [iOS 26] SwiftUI APIs:
  - `.tabBarMinimizeBehavior(.onScrollDown)`; the bar re-expands when scrolling the other way.
  - `.tabViewBottomAccessory { … }`, reading `@Environment(\.tabViewBottomAccessoryPlacement)` and showing a compact layout when the placement is `.inline`.
  - `Tab(role: .search)` plus `.searchable` on the `TabView`; "a search field takes the place of the tab bar".
  
  — [WWDC25 session 323](https://developer.apple.com/videos/play/wwdc2025/323/); [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui)
- [iOS 27] `Tab(role: .prominent)` places a tab "in a separate, trailing position of the tab bar". — [SwiftUI updates, June 2026](https://developer.apple.com/documentation/updates/swiftui); [WWDC26 269](https://developer.apple.com/videos/play/wwdc2026/269/)

**Toolbars (HIG, updated Dec 16, 2025)**
- Placement: items go in three areas.
  - Leading: back, sidebar toggle, title, document menu. These are not customizable.
  - Center: common controls, which collapse into the system overflow menu on iPad and Mac.
  - Trailing: always-visible items, inspector buttons, search, the More menu, and the primary action such as Done.
  - "In general, aim for a maximum of three" groups.
  
  — [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
- "Use the `.prominent` style for key actions such as Done or Submit… Only specify one primary action, and put it on the trailing side." — [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
- "Prefer system-provided symbols without borders" (no outlined-circle symbols). Keep text-labeled actions separate from symbol actions by inserting fixed space. Use standard Back and Close symbols, never the text "Back" or "Close". Keep titles under 15 characters. Don't use the app name as the title. — [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
- "Reduce the use of toolbar backgrounds and tinted controls." Let content inform color, and use `ScrollEdgeEffectStyle` to separate the bar from content. Custom toolbar components need corner radii concentric with the bar. Don't add an overflow menu manually on iPad or Mac; the system adds one. — [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
- On iPadOS a toolbar and a tab bar can share the same horizontal space at the top. Consider letting people customize the toolbar in pro apps that people use for long sessions. — [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
- [iOS 26] SwiftUI APIs:
  - Items group automatically.
  - `ToolbarSpacer(.fixed)` and `ToolbarSpacer(.flexible, placement: .bottomBar)`.
  - `DefaultToolbarItem(kind: .search, placement: .bottomBar)`.
  - `.sharedBackgroundVisibility(.hidden)` to drop an item's shared glass.
  - `.badge(_)` on toolbar items.
  - `Menu` inside a `ToolbarItemGroup`.
  - Hide whole toolbar items with `.hidden()`, not just their content, to avoid empty glass pills.
  
  — [WWDC25 session 323](https://developer.apple.com/videos/play/wwdc2025/323/); [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [iOS 27] SwiftUI APIs:
  - `ToolbarItemGroup{…}.visibilityPriority(.high)`
  - `ToolbarOverflowMenu { … }` for secondary actions that always overflow
  - `ToolbarItem(placement: .topBarPinnedTrailing)`
  - `.toolbarMinimizeBehavior(.onScrollDown, for: .navigationBar)`. The SwiftUI updates page spells this `toolbarMinimizationBehavior(_:for:)`; the names conflict, so check in Xcode.
  
  — [WWDC26 269](https://developer.apple.com/videos/play/wwdc2026/269/); [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui)
- [iOS 27] `ContentBuilder` replaces `ToolbarContentBuilder`, `CommandsBuilder` and other type-specific builders. It works with any deployment target when built with Xcode 27. — [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui)

**Sheets (HIG, button placement updated Mar 24, 2026)**
- iOS/iPadOS: Cancel or Close goes on the leading edge of the top toolbar and Done on the trailing edge.
  - "If you provide a Done button, always pair it with a Cancel button" (or Back).
  - "Avoid showing all three buttons — Cancel, Done, and Back — together."
  - Placement varies across the steps of multi-step flows.
  
  — [HIG Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)
- Display only one sheet at a time. Use a nonmodal sheet for supplementary tools that affect the parent view; Notes formatting is the example. For complex or prolonged flows, prefer full-screen modal presentation. — [HIG Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)
- Detents and dismissal:
  - The system detents are large and medium (about half height); custom detents are allowed. On iPhone, consider medium for progressive disclosure.
  - Include a grabber, which also works with VoiceOver.
  - Support swipe to dismiss, and confirm with an action sheet if there are unsaved changes.
  - On iPad, prefer page or form sheets.
  
  — [HIG Sheets](https://developer.apple.com/design/human-interface-guidelines/sheets)
- [iOS 26] Sheet appearance:
  - Sheets have larger corner radii.
  - "half sheets are inset from the edge of the display", and on expanding to full height they transition "to a more opaque appearance".
  - Remove custom `presentationBackground` and visual-effect backgrounds so the system material shows.
  - Action sheets now originate from the source element; set the source with `confirmationDialog` attached to the button.
  
  — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- [iOS 26] To morph a sheet out of a toolbar button, use `.matchedTransitionSource(id:in:)` on the button and `.navigationTransition(.zoom(sourceID:in:))` on the sheet content. Use `.presentationDetents([.height(180), .medium, .large])`. — [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- [iOS 27] New presentation APIs:
  - the `crossFade` sheet transition
  - `alert(_:item:actions:)`, `alert(error:actions:)` and `confirmationDialog(_:item:…)`
  - `swipeActions` on any view, with `swipeActionsContainer()`
  - `reorderable()` and `reorderContainer(for:…)` for drag reordering in stacks, grids and custom layouts
  
  — [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui); [WWDC26 269](https://developer.apple.com/videos/play/wwdc2026/269/)

**Sidebars, split views, inspectors**
- "Consider adapting your tab bar into a sidebar automatically" (`sidebarAdaptable`). Build sidebar and inspector layouts with `NavigationSplitView` and `inspector(isPresented:content:)`. Use `backgroundExtensionEffect()` to extend content under sidebars and inspectors. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- [Jun 2026] Sidebar icons use the app's accent color by default, and any fixed colors should "serve a clear purpose". `sidebarAdaptable` lets you choose whether the app opens with a sidebar or a tab bar, and adapts to rotation and resizing. — [HIG Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars)
- iPad navigation advice from WWDC25: "If you're still not sure which navigation is best for your app, start with a tab bar." Also: "Resizing an app should not permanently alter its layout." — [WWDC25 session 208](https://developer.apple.com/videos/play/wwdc2025/208/)

**Menus and search**
- Menus adopt Liquid Glass, and common actions get icons automatically when standard selectors are used. Make the top contextual-menu actions match the item's swipe actions. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [iOS 27] iPad and Mac menu bars show "only a minimal set of icons by default". Opt in per item with `Label(…).labelStyle(.titleAndIcon)`. The HIG Menus page updated its menu-item icon guidance on June 8, 2026. — [WWDC26 269](https://developer.apple.com/videos/play/wwdc2026/269/); [What's new](https://developer.apple.com/design/whats-new/)
- [iOS 26] Search APIs:
  - `.searchToolbarBehavior(.minimize)` when search isn't central to the app.
  - `.searchable` on the whole `NavigationSplitView` puts search top-trailing.
  - On iOS the search field slides up with the keyboard.
  
  — [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/); [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)

**iPhone Duo (folding iPhone, Sept 2026): vertical bars**
- On the outer display, and on the inner display in landscape, "toolbars, tab bars, and navigation controls… move to the side". The top of the vertical axis is reserved for Back/Close, then prominent actions such as Done. Toolbar items overflow from bottom to top. Provide both a title and a symbol for every toolbar item, because the system uses titles in overflow menus. Keep text-only buttons to a minimum. Don't override the default bar placement. — [HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
- Choosing which bar survives when space runs short:
  - In task-oriented experiences, "minimize the tab bar to preserve the toolbar actions" (`ToolbarVerticalCompressionBehavior` `.prefersToolbarItems`).
  - In navigation-focused experiences, overflow toolbar items instead.
  - Move any custom overflow menu into the system one; "Reserve the ellipsis symbol for overflow."
  
  — [HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
- [iOS 27 / iPhone Duo] SwiftUI APIs:
  - `toolbarVerticalEdge` (environment value)
  - `toolbarVerticalBehavior(_:)`, to opt out
  - `axisBehavior(_:)` with `.horizontalOnly` or `.verticalPreferred`
  - `toolbarVerticalCompressionBehavior(_:)`
  - `ArrangementView`, with split and overlay styles
  - `ReservedRegion` and `reservedRegions(kind:…)`
  - `onHingeChange` and `DeviceHinge`
  - `CameraCaptureAccessory`
  
  — [SwiftUI updates, Sept 2026](https://developer.apple.com/documentation/updates/swiftui)

### Inferences
- For the music app's main screen, a Music-style pattern fits Apple's guidance:
  - The tab bar holds sections (Song, Mixer, Pads, Co-author).
  - Transport (play/stop/record/tempo) lives in `tabViewBottomAccessory`, which collapses inline when the bar minimizes. Alternatively it can live in a bottom toolbar on editor screens.
  - Transport must not be implemented as tabs, because tabs are for navigation, not actions.
  - On the editing screens (grid, piano roll), consider having the tab bar minimize on scroll, or minimize in favor of the toolbar (task-oriented).
- The mixer, chord picker and instrument browser fit a nonmodal sheet with medium and large detents over the grid, or an `.inspector` on iPad. Morph them from their toolbar buttons with the zoom transition. Done must be paired with Cancel.
- iOS 27-only conveniences (`visibilityPriority`, `ToolbarOverflowMenu`, `topBarPinnedTrailing`, `Tab(role: .prominent)`, the vertical-bar APIs) need availability guards. A Claude co-author tab could use `.prominent` on iOS 27 and fall back to a normal trailing tab on iOS 26.

### Gaps
- The exact iOS 27 visual changes to tab bars (beyond terminology and art updates on Jun 8, 2026) were not documented in the sources read.
- The HIG Popovers and Inspectors pages were not read in detail. The inspector guidance above comes from the Adopting Liquid Glass page and the WWDC25 sessions.

---

## 3. iPadOS 26/27 windowing, menu bar, keyboard, pointer, Apple Pencil, and what pro creative apps should support

### Takeaway
- **iPadOS 26** brought freely resizable windows with macOS-style window controls on the leading edge of the toolbar, a per-app menu bar revealed from the top edge, a new 1:1 pointer with a glass hover highlight, and an expectation of multiple windows (one per document).
- **iPadOS 27** brings faster windowing, Mac-like dimming of inactive windows (`appearsActive`), minimal menu-bar icons by default, and resizable iPhone apps. The press reports a setting to keep the menu bar always visible.
- **Pro apps** are expected to support:
  - arbitrary window sizes using size classes, not idiom;
  - full menu-bar commands with standard and custom keyboard shortcuts;
  - Full Keyboard Access;
  - pointer hover;
  - Pencil hover, squeeze and double-tap.

### Cited Findings

**Windows (HIG, updated June 9, 2025 for iPadOS 26)**
- People choose Full screen or Windowed in Multitasking & Gestures. Windowed apps can be freely resized and repositioned, and the system remembers window size and placement. — [HIG Windows](https://developer.apple.com/design/human-interface-guidelines/windows)
- "Make sure window controls don't overlap toolbar items." Move leading-edge buttons inward when window controls appear. "Avoid creating custom window UI." Call windows "windows" in UI text, never "scenes". Consider a pinch gesture to open content in a new window. Apps that let people view a file must support multiple windows. — [HIG Windows](https://developer.apple.com/design/human-interface-guidelines/windows)
- "Support arbitrary window sizes… windows resize fluidly down to a minimum size." Use split views for fluid column reflow, and use safe areas so the system can place window controls. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Advice from WWDC25:
  - "Wrap your toolbar around window controls so they appear in line." Un-updated apps get a less suitable extra safe area above the toolbar.
  - "Create a window for each document."
  - "Name each window with a unique string, like the title of the document." Names feed the app menu's list of open windows.
  
  — [WWDC25 session 208](https://developer.apple.com/videos/play/wwdc2025/208/)
- Multitasking:
  - "Apps don't control multitasking configurations or receive any indication of the ones that people choose."
  - Be ready to save and restore context at any time.
  - Finish user-initiated tasks in the background.
  - For primary audio interruptions, pause indefinitely; for short interruptions, duck or pause and then resume.
  
  — [HIG Multitasking](https://developer.apple.com/design/human-interface-guidelines/multitasking)
- [iOS 26] `windowResizeAnchor(_:)` sets the anchor point when a window must resize. — [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui)
- [iPadOS 27] iPad windows automatically dim icons and text when inactive, as on macOS. Customize this with `@Environment(\.appearsActive)`. iPhone apps become resizable in iOS 27, so use size classes instead of idiom, and Xcode 27 previews have resize handles. — [WWDC26 session 269](https://developer.apple.com/videos/play/wwdc2026/269/)
- [press] iPadOS 27 makes window opening, resizing and moving more responsive. The press also reports a new "Automatically Show and Hide Menu Bar" setting under Multitasking & Gestures, which lets the menu bar stay visible and shows the active app's name. That second claim comes from a lower-reliability outlet and is not reflected in the HIG menu bar page, which was last changed June 2025. — [AppleInsider](https://appleinsider.com/articles/26/06/08/liquid-glass-customization-better-apple-intelligence-arrive-with-ipados-27); [JerryCards](https://www.jerrycards.com/news/ipados-27-always-on-menu-bar-mac-like-ipad-2026)

**Menu bar on iPad (HIG, added June 9, 2025)**
- The iPadOS menu bar is "Hidden until revealed" by moving the pointer to the top edge or swiping down. It is centered and has no menu bar extras. Window controls sit in the menu bar when the app is full screen. — [HIG The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- Because the menu bar is often hidden, "ensure that people can access all of your app's functions through its UI". Don't use the menu bar as a catch-all. — [HIG The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- Menu contents:
  - "Always show the same set of menu items"; disable items rather than hiding them.
  - Support the standard shortcuts (Copy, Paste, Save…), and define custom ones only when necessary.
  - Prefer one-word menu titles.
  - Put each tab in the View menu, with key bindings.
  - Group items into submenus, because iPad rows are taller.
  - Reserve *AppName > Settings* for the iPadOS Settings page, and put in-app preferences beneath it.
  
  — [HIG The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- Advice from WWDC25 for custom menus:
  - Order by frequency, not alphabetically.
  - Use sections and submenus.
  - Add symbols and shortcuts.
  - Put a sidebar toggle in the View menu.
  - "Hiding menu items is not recommended because people will find this disorienting."
  
  — [WWDC25 session 208](https://developer.apple.com/videos/play/wwdc2025/208/)

**Keyboard**
- "Support Full Keyboard Access when possible." On iPadOS, don't build your own keyboard navigation for buttons, segmented controls or switches; let Full Keyboard Access handle them. "Respect standard keyboard shortcuts." Prefer a new custom shortcut over repurposing a standard one. — [HIG Keyboards](https://developer.apple.com/design/human-interface-guidelines/keyboards)

**Pointer**
- [iPadOS 26] The pointer has a new shape and tracks "directly 1 to 1". Hover now uses a Liquid Glass highlight, and the pointer no longer magnetizes or rubber-bands to targets. — [WWDC25 session 208](https://developer.apple.com/videos/play/wwdc2025/208/)
- [Oct 28, 2026 update] "Let people use the pointer to reveal and hide controls that automatically minimize or fade out." Safari's minimized toolbar is the example. iPadOS defines three content effects: highlight, lift and hover. Reserve scaling for elements that can grow without crowding their neighbors. Don't redefine system-wide trackpad gestures. — [HIG Pointing devices](https://developer.apple.com/design/human-interface-guidelines/pointing-devices)
- [iOS 27] Gestures can filter by input source (direct touch, indirect touch, pencil, pointer) through `GestureInputKinds` on `DragGesture`, `TapGesture`, `MagnifyGesture`, `SpatialTapGesture` and others. — [SwiftUI updates, June 2026](https://developer.apple.com/documentation/updates/swiftui)
- [iOS 27] `UIDragInteraction.allowsPointerDragBeforeLiftDelay` controls drag timing in gesture-rich views. — [UIKit updates](https://developer.apple.com/documentation/updates/uikit)

**Apple Pencil**
- Respond to tilt, pressure, azimuth and barrel roll.
  - Hover: use it to *preview* what a touch will do (for example, the tool's size and color). "Avoid using hover to initiate an action." Show hover previews for the Pencil, not the pointer.
  - Double tap: respect the user's double-tap setting, and don't use it for actions that modify content.
  - Squeeze can reveal a contextual tool menu near the tip.
  
  — [HIG Apple Pencil and Scribble](https://developer.apple.com/design/human-interface-guidelines/apple-pencil-and-scribble)
- Squeezing Apple Pencil can start App Shortcuts. — [HIG App Shortcuts](https://developer.apple.com/design/human-interface-guidelines/app-shortcuts)

**Toolbar customization for pro apps**
- "In iPadOS and macOS apps, consider letting people customize the toolbar… especially useful in apps that provide a lot of items… and in apps that people tend to use for long periods of time." — [HIG Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)

**iPhone Duo layout (Sept 2026)**
- "Build your app to resize": use size classes, layout margins and safe areas, and no fixed widths. The outer display uses a compact-width layout and the inner display a regular-width layout. "Don't reinvent your app when it resizes." — [HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)
- Folding:
  - Avoid the fold region with the `ReservedRegion` API.
  - "In a grid-style layout, prefer an even number of columns so content divides cleanly."
  - "Avoid extreme layout changes as people fold the device."
  
  — [HIG Designing for iPhone Duo](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)

### Inferences
- For an iPad pro creative app, the HIG and WWDC guidance together point to:
  - `NavigationSplitView` with an inspector (mixer or instrument settings);
  - a toolbar that wraps around the window controls;
  - a complete `CommandMenu` set covering Transport (Play/Stop = Space, Record), Edit (Undo/Redo, Copy/Paste notes, Quantize), View (tabs, show/hide mixer) and Track/Song menus, all with shortcuts and with items disabled rather than hidden;
  - multiple windows (one song per window, named after the song);
  - pointer hover effects on pads and notes;
  - Pencil-driven note drawing in the piano roll, with fingers scrolling. iOS 27 `GestureInputKinds` makes the Pencil/finger split straightforward, behind an availability check.
- A chord grid with an even column count (4 or 8 bars) already matches the iPhone Duo fold advice.

### Gaps
- No HIG page sets a minimum supported window size. Apple only says windows resize "down to a minimum size".
- The iPadOS 27 always-visible menu bar setting was not confirmed on an Apple page.
- No Apple guidance aimed specifically at "pro creative apps" (DAWs) was found. The expectations above are synthesized from general iPad guidance.

---

## 4. Controls and input: sliders and knobs, hit targets, haptics, gestures, Dynamic Type, Dark Mode, color and contrast, SF Symbols, app icons

### Takeaway
- **Hit targets**: 44×44 pt by default, 28×28 pt absolute minimum.
- **Sliders**: horizontal, with the minimum on the leading side (or the bottom for vertical sliders). iOS 26 adds tick marks and `neutralValue`. In-app system-volume control must use `MPVolumeView`.
- **Knobs**: there is no HIG knob component. Accessibility for custom adjustable controls follows the WWDC26 "custom controls" pattern: label, value, `.adjustable`, passthrough, custom actions, direct touch.
- **Haptics**: system patterns used for their documented meanings, short, optional, and kept away from the microphone.
- **Text**: Dynamic Type to at least 200%; 17 pt default, 11 pt minimum on iOS.
- **Contrast**: 4.5:1 for text up to 17 pt, 3:1 for 18 pt and up or bold.
- **Icons and symbols**: SF Symbols 7 adds Draw animations and gradients; SF Symbols 8 (iOS 27) adds symbols. App icons are layered Icon Composer files with default, dark, clear and tinted appearances; Icon Composer 2 (iOS 27) adds multi-layer refraction annotations.

### Cited Findings

**Hit targets and buttons**
- "A button needs a hit region of at least 44x44 pt — in visionOS, 60x60 pt." "Always include a press state for a custom button." Keep prominent buttons to one or two per view. "Use style — not size — to visually distinguish the preferred choice." Don't give a destructive action the primary role. — [HIG Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)
- Accessibility table: iOS/iPadOS default control size is 44×44 pt and the minimum is 28×28 pt. — [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- iOS buttons can show an inline activity indicator with an alternate label (for example "Checking out…"). — [HIG Buttons](https://developer.apple.com/design/human-interface-guidelines/buttons)

**Sliders and knobs**
- "Use familiar slider directions": minimum on the leading side and maximum on the trailing side, or minimum at the bottom and maximum at the top for vertical sliders. Consider adding a text field and stepper for exact values. On iOS, "Prefer horizontal sliders." — [HIG Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders)
- iOS/iPadOS: "**Don't use a slider to adjust audio volume.** If you need to provide volume control in your app, use a volume view (`MPVolumeView`)." — [HIG Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders); [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- "Your app can adjust relative, independent volume levels to achieve a great mix of audio, but the system volume always governs the final output." — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- [iOS 26] `Slider` supports tick marks, which appear automatically with `step:`. Ticks can also be placed manually with a `ticks` closure. `neutralValue:` sets a non-leading origin, for example a playback speed that adjusts both ways from 1×. — [SwiftUI updates](https://developer.apple.com/documentation/updates/swiftui); [WWDC25 323](https://developer.apple.com/videos/play/wwdc2025/323/)
- [iOS 26] Slider and toggle knobs become Liquid Glass during interaction. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- WWDC26 guidance for accessible custom controls (the APIs predate iOS 27):
  - Expose **purpose, value, actions and feedback**.
  - For a custom slider, use `.accessibilityElement()`, `.accessibilityLabel`, `.accessibilityValue("6 ounces")`, `.accessibilityAddTraits(.adjustable)` and `.accessibilityAdjustableAction { direction in … }`.
  - Set `.accessibilityActivationPoint(...)` for the VoiceOver passthrough gesture (double-tap and hold).
  - Throttle `AccessibilityNotification.Announcement` to value changes at least 0.3 s apart.
  - For two-axis controls such as an EQ or XY pad, use named custom actions ("Move Up/Right…").
  - For gesture-heavy surfaces, use `.accessibilityDirectTouch([.requiresActivation])` and `.silentOnTouch` for controls that make their own sound. Always provide custom-action alternatives.
  
  — [WWDC26 session 220](https://developer.apple.com/videos/play/wwdc2026/220/)

**Haptics**
- Use system haptic patterns "according to their documented meanings". Use them consistently, so each haptic has a cause and effect. Match haptic intensity to the animation. Avoid overuse and prefer short haptics for discrete events. "Make haptics optional." "Ensure that haptic vibrations don't disrupt experiences involving device features like the camera, gyroscope, or microphone." — [HIG Playing haptics](https://developer.apple.com/design/human-interface-guidelines/playing-haptics)
- SwiftUI's API is `sensoryFeedback(_:trigger:)` (iOS 17+). This is an API reference; the page was not re-fetched in this pass. — [Apple docs](https://developer.apple.com/documentation/swiftui/view/sensoryfeedback(_:trigger:))

**Gestures**
- "Add custom gestures only when necessary." Make them easy to learn. Use shortcut gestures to supplement standard ones, not replace them. "Avoid conflicting with gestures that access system UI." Make custom gestures work with both touch and trackpad. — [HIG Gestures](https://developer.apple.com/design/human-interface-guidelines/gestures)

**Dynamic Type and typography**
- "Ideally, give people the option to enlarge text by at least 200 percent." — [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- iOS/iPadOS default text size is 17 pt and the minimum is 11 pt. When text size grows, prioritize important content; tab titles, for example, needn't scale. Emphasized weights were added to the Dynamic Type specifications on Dec 16, 2025. — [HIG Typography](https://developer.apple.com/design/human-interface-guidelines/typography)

**Color, contrast, Dark Mode**
- Minimum contrast: 4.5:1 for text up to 17 pt, 3:1 for 18 pt and up, 3:1 for bold. If the default colors miss this, provide a higher-contrast scheme when Increase Contrast is on. Check both light and dark appearances. Prefer system colors, which adapt to Increase Contrast and Dark Mode. — [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- "Make sure all your app's colors work well in light, dark, and increased contrast contexts." Custom control colors need light and dark variants, each with an increased-contrast option. — [HIG Color](https://developer.apple.com/design/human-interface-guidelines/color); [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- "Prefer using color in bold text and large areas." — [HIG Color](https://developer.apple.com/design/human-interface-guidelines/color)

**SF Symbols**
- [SF Symbols 7, iOS 26] Draw animations and gradient rendering: a smooth linear gradient from a single color, in all rendering modes. — [HIG SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols)
- Variable color represents changing values. Apple's own example maps `speaker.wave.3` layers to decibel ranges. "Use variable color to communicate change — don't use it to communicate depth." — [HIG SF Symbols](https://developer.apple.com/design/human-interface-guidelines/sf-symbols)
- [SF Symbols 8, iOS 27] Released in beta on June 8, 2026. It has "over 7,000 symbols", nine weights and three scales. No detailed list of features new in 8 was found. — [WWDC26 Design guide](https://developer.apple.com/wwdc26/guides/design/); [9to5Mac](https://9to5mac.com/2026/06/12/icon-composer-2-and-sf-symbols-8-now-available-as-betas/)

**App icons**
- iOS, iPadOS, macOS and watchOS icons are a background layer plus one or more foreground layers. They take on "Liquid Glass attributes like specular highlights, refraction, and translucency". — [HIG App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)
- Layer design:
  - Prefer clearly defined edges, with no feathering.
  - Vary opacity across foreground layers.
  - Use solid or gradient backgrounds built in Icon Composer.
  - Prefer vector (SVG/PDF) layers, or PNG for raster art.
  - The system masks the shape; keep elements centered.
  
  — [HIG App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons); [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Formats: a nonlayered bitmap or a layered Icon Composer file. "The Icon Composer format lets you control how Liquid Glass applies to individual elements of your icon, and how color applies across appearance variants." The appearance variants are default (light), dark, clear and tinted. — [HIG App icons](https://developer.apple.com/design/human-interface-guidelines/app-icons); [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- [iOS 27, Icon Composer 2] Icon Composer 2 has a "new multi-layer icon format" for adjusting Liquid Glass properties, previewing dynamic lighting, and annotating "across appearance modes". It can export a flattened marketing icon. MacRumors adds that iOS 27 icons render sharper, refraction can be applied selectively, and the tool previews how an icon looks on earlier OS releases. — [WWDC26 Design guide](https://developer.apple.com/wwdc26/guides/design/); [MacRumors](https://macrumors.com/2026/06/10/how-liquid-glass-is-changing-in-ios-27)

### Inferences
- Mixer faders and pan knobs are relative mix levels, which the HIG explicitly allows. Only a "system/output volume" control would have to be an `MPVolumeView`.
- Faders may be vertical: the HIG only says "prefer horizontal" and minimum at the bottom for vertical sliders. Vertical faders are the musical convention, but each one needs a 44 pt touch width.
- Knobs should implement the WWDC26 adjustable-action pattern.
- iOS 26 `Slider` ticks plus `neutralValue` suit pan (centered origin) and tempo or swing controls where a standard slider is acceptable.
- Pads and keyboards that play sound should use `.accessibilityDirectTouch(.silentOnTouch)` so VoiceOver speech doesn't talk over notes.
- Haptics on pad hits must be optional and should be suppressed while the microphone is recording, per the HIG.

### Gaps
- The HIG has no "knob" or "rotary control" component and no audio-specific control sizes. Knob gesture mapping (vertical drag vs circular) is not covered by Apple.
- The HIG pages for system-gesture edge conflicts on iOS (Home indicator, Control Center) and the `defersSystemGestures` API were not re-verified in this pass.
- The SF Symbols 8 feature list (beyond the symbol count) was not found.
- The Oct 28, 2026 "app icon format options" change was not detailed beyond the two-format description above.

---

## 5. System integration expected in 2026: App Intents, Siri, Spotlight, Controls, Live Activities, widgets, Generative AI and Foundation Models, Visual Intelligence, snippets

### Takeaway
- **Siri and App Intents**: Apple now expects apps to expose actions and content through App Intents. Where a domain fits (music, video, email…), use app schemas so "Siri AI" (iOS 27, Apple Intelligence devices) can act on them. App Shortcuts are for everything else.
- **Snippets**: new HIG page in June 2026. Snippets are at most 400 pt tall, either confirmation or result.
- **Generative AI HIG**, updated June 2026:
  - disclose AI use, keep people in control, and offer Edit, Undo, Retry and Adjust next to outputs;
  - give specific progress messages during generation;
  - confirm before irreversible actions;
  - choose a model type with privacy in mind.
- **Foundation Models in iOS 27** adds a `LanguageModel` protocol so third-party server LLMs (Apple said Anthropic and Google packages are coming) plug into the same API. This is iOS 27-only.

### Cited Findings

**Siri and App Intents**
- "In order for an app to work with Siri, the app has to make its features and content available to Apple Intelligence using the App Intents framework." App schemas are "preset templates for functionality that the system already understands", covering domains such as "email, music, or photos". Annotate on-screen views with app entities so Siri understands on-screen references, donate entities to the Spotlight index, and donate actions as intents. — [HIG Siri](https://developer.apple.com/design/human-interface-guidelines/siri)
- Siri best practices:
  - Use familiar terms ("track, a song, or a podcast").
  - Offer relevant, personal content rather than the whole catalog.
  - "Don't advertise."
  - Only provide custom responses if the built-in ones fall short.
  - Optional schema properties can drive extras, for example "a playback control snippet that Siri can display as an audio file plays".
  
  — [HIG Siri](https://developer.apple.com/design/human-interface-guidelines/siri)
- "On supported devices, Siri AI introduces a version of Siri powered by Apple Intelligence." — [HIG Siri](https://developer.apple.com/design/human-interface-guidelines/siri)
- App Shortcuts:
  - They can be started from Siri, Spotlight, the Shortcuts app, the Action button, or a Pencil squeeze.
  - Prefer app schemas for common domains, and use App Shortcuts "for exposing unique features… not covered by app schemas".
  - Each one shows an SF Symbol or a preview image.
  - Order them by importance; the system then reorders by usage.
  
  — [HIG App Shortcuts](https://developer.apple.com/design/human-interface-guidelines/app-shortcuts)
- [iOS 27] App Intents additions (June 2026):
  - app schema conformance for Apple Intelligence
  - `SyncableEntity`
  - `OwnershipProvidingEntity`, which confirms before destructive actions on shared entities
  - `RelevantEntities` for media suggestions
  - `RunSystemShortcutIntent` from interactive widgets
  - `LongRunningIntent`, `CancellableIntent` and `UndoableIntent`
  - `supportedModes` / `IntentModes` for foreground and background
  - `allowedExecutionTargets`
  - `EntityCollection` and `IndexedEntityQuery`
  
  — [App Intents updates](https://developer.apple.com/documentation/updates/appintents)
- [iOS 27.x, Dec 2026] Further additions:
  - `SnippetRepresentableEntity` and `CardSnippet` (custom Siri cards with app branding).
  - A Video app-schema domain.
  - The "Siri AI Developer Preview": `@AppIntent(.tool)` makes a custom intent a tool Siri can call; `@AppEntity(.generable)`; `IntentAuthenticationPolicy`; and "app skills" that orchestrate several tool intents.
  
  — [App Intents updates](https://developer.apple.com/documentation/updates/appintents)
- [iOS 26] Interactive snippets via `SnippetIntent`. Spotlight indexing via `IndexedEntity` with `@Property(indexingKey:)`. Visual intelligence integration by supplying entities through `IntentValueQuery`. — [App Intents updates](https://developer.apple.com/documentation/updates/appintents)

**Snippets (new HIG page, June 8, 2026)**
- There are two types: confirmation (with a Cancel button and a primary button whose label you choose; the default is "Continue") and result (with Done). "Create custom views that are no taller than the 400-point maximum height." Ensure contrast in light and dark. Choose a descriptive primary label such as "Order", not "OK". Don't rely on dialogue text to convey the purpose. Deep-link for more detail. — [HIG Snippets](https://developer.apple.com/design/human-interface-guidelines/snippets)

**Controls, Live Activities, widgets**
- Controls (Control Center, Lock Screen, Action button) are buttons or toggles made of a symbol, a title and an optional value. The Lock Screen shows only the symbol. Offer controls for actions that are valuable without opening the app, for example starting a Live Activity. Update a control's state on interaction and completion, or through push. Provide on and off symbols for toggles. — [HIG Controls](https://developer.apple.com/design/human-interface-guidelines/controls)
- Live Activities appear on the Lock Screen, Home Screen, Dynamic Island and StandBy, in compact, minimal and expanded presentations. Up to three appear in the Dynamic Island in minimal form. [Oct 13, 2026] Guidance for limited-width layouts was added. [Nov 6, 2026] UI kits were updated for iOS 27. — [HIG Live Activities](https://developer.apple.com/design/human-interface-guidelines/live-activities); [What's new](https://developer.apple.com/design/whats-new/)
- [Oct 13, 2026] Widgets guidance added "Apple HomeView". [Dec 16, 2025] Widgets guidance was updated for all platforms, adding visionOS and CarPlay. — [What's new](https://developer.apple.com/design/whats-new/)

**Generative AI (HIG page, updated June 8, 2026)**
- Best practices:
  - "Keep people in control… Give them the ability to dismiss new content they don't want, and revert or retry content transformations… Clearly identify when and where you use AI."
  - Ensure a good experience "even when generative features aren't available or people opt not to use them."
  
  — [HIG Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai)
- Transparency:
  - "Never trick someone into thinking they're interacting with or viewing content authored by a human if they're actually interacting with AI."
  - Set expectations about capabilities and limitations.
  - For open-ended prompts, "consider offering curated suggestions".
  
  — [HIG Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai)
- Privacy:
  - "Choose a model type that fits your feature's needs and protects people's privacy". On-device is fast and works offline; server-based models offer more power and context. "For any server-based processing… process as much information locally as possible, and minimize what's shared. Be transparent by making sure people know their information may be sent to a server."
  - Ask permission before using personal data, and state whether data is used for training.
  
  — [HIG Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai)
- Inputs:
  - Offer diverse example inputs.
  - Raise awareness of hallucinations.
  - "Consider consequences and get permission before performing irreversible or potentially problematic tasks… Avoid automating destructive actions… ask for confirmation before performing a significant action on someone's behalf."
  
  — [HIG Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai)
- Outputs (the June 2026 additions are in quotes):
  - "Make it easy for people to refine or revert generated results, and acknowledge when their corrections take effect… surfacing controls like Edit, Undo, Retry, or Adjust near generated content."
  - When results are blocked, coach people toward better requests.
  - Avoid replicating copyrighted content.
  - Design for latency, for example by generating in the background.
  - "Consider giving specific, reassuring feedback during generation… instead of 'Processing…', say 'Finding substitutions for ingredients'… If something goes wrong, describe what happened in plain language and offer a clear next step."
  - Consider offering alternate versions to choose from.
  - Make feedback voluntary and non-interruptive.
  - Separate the model from the UX so it can be swapped.
  
  — [HIG Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai)
- [iOS 27] Foundation Models framework changes:
  - "Adopt the LanguageModel protocol to use any large language model — server or on-device — with the Foundation Models framework."
  - `PrivateCloudComputeLanguageModel`.
  - `LanguageModelSession.DynamicProfile` for multimodal agentic experiences.
  - `GenerationOptions.ToolCallingMode`.
  - New error types, including `LanguageModelError` cases such as `refusal`, `rateLimited` and `contextSizeExceeded`.
  - The on-device model changes with OS updates (also in 26.4), so test prompts again.
  
  — [Foundation Models updates](https://developer.apple.com/documentation/updates/foundationmodels); [WWDC26 session 339](https://developer.apple.com/videos/play/wwdc2026/339/)
- [iOS 27] WWDC26 session 339 on third-party providers:
  - Providers ship a Swift package with `LanguageModel` and `LanguageModelExecutor` types.
  - Apple said "Anthropic and Google 'will soon' ship their own Swift packages".
  - Don't accept raw API key strings; use a token provider or sign-in flow, the Keychain, and App Attest for cloud models.
  - "Users deserve to know which [on-device or cloud model] they're using."
  - The sample package targets `.iOS(.v27)`.
  - The session gives no system UI or disclosure UI pattern.
  
  — [WWDC26 session 339](https://developer.apple.com/videos/play/wwdc2026/339/)
- [iOS 27] WWDC26 also ran sessions on agentic Foundation Models apps (242), PCC models (319) and a "Music Understanding framework" (253, title only seen). — [WWDC26 session list](https://developer.apple.com/videos/wwdc2026/)

### Inferences
- The Claude co-author screen maps directly onto the Generative AI HIG:
  - Label clearly that responses come from Claude, a server model, and that song data is sent off-device.
  - Ask permission before sending data.
  - Offer curated starter prompts.
  - Stream with specific status text ("Voicing the chorus chords…") rather than a generic spinner.
  - Put Apply/Undo/Retry/Adjust next to each suggestion.
  - Offer two or three alternative progressions.
  - Never apply destructive edits (deleting tracks, overwriting takes) without confirmation.
  - Provide a non-AI path to every core task.
- iOS 27's `LanguageModel` protocol could eventually let the app call Claude through Foundation Models (if Anthropic ships the package). It cannot be the primary path while the app supports iOS 26.
- App Intents worth exposing:
  - "play/stop song"
  - "new song with chords X"
  - "open song" (an indexed entity)
  - "record idea"
  - a Control Center control for quick capture, which could start a Live Activity for a recording timer
- The music app-schema domain may fit playback intents. Creative or editing actions would be App Shortcuts or Siri AI tools (`@AppIntent(.tool)`, iOS 27.x).

### Gaps
- Which app-schema domains exist in iOS 27 (and whether a "music creation" or audio-editing domain exists) was not enumerated in the sources read.
- No HIG page for "Visual Intelligence" was found (the URL returned 404). Only the API note (`IntentValueQuery`) is available.
- Whether Siri AI shipped broadly in iOS 27.0 or is limited (the Dec 2026 "Developer Preview" naming suggests parts are still in preview) is unclear.
- The Anthropic Foundation Models package release status as of December 2026 was not found.

---

## 6. Accessibility guidance updates 2025–2026: Accessibility Nutrition Labels, VoiceOver, Reduce Motion, Assistive Access

### Takeaway
Accessibility Nutrition Labels (2025) let developers declare per-device support on the App Store. They are voluntary for now but will "over time" be required. A feature may only be claimed if all common tasks can be done with it. The HIG adds Assistive Access and Switch Control guidance and keeps the hard numbers: 44/28 pt controls, 200% text, 4.5:1 contrast, and reduced automatic and repetitive motion. WWDC26 focused on custom controls.

### Cited Findings
- Accessibility Nutrition Labels:
  - Apple will give "ample time and evaluation resources before this is mandatory, but over time, you'll be required to share accessibility support details to submit new apps and app updates."
  - A feature can be claimed only if "users must be able to complete all of the common tasks of your app using that feature."
  - Answers are per device.
  - App Review can ask developers to fix misleading labels.
  
  — [App Store Connect Help: Overview of Accessibility Nutrition Labels](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels)
- The HIG Accessibility page links Nutrition Labels with Accessibility Inspector auditing. The June 9, 2025 change log entry reads: "Added guidance and links for Assistive Access, Switch Control, and Accessibility Nutrition Labels." — [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- Reduce Motion: "When this setting is active, ensure your app or game responds by reducing automatic and repetitive animations, including zooming, scaling, and peripheral motion." Be cautious with fast-moving and blinking animations. — [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility)
- Assistive Access is a streamlined mode for people with cognitive disabilities. [iOS 26] SwiftUI supports it in scenes with `AssistiveAccess`. [iOS 18] `isAssistiveAccessEnabled` lets apps remove inappropriate workflows. — [HIG Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility); [Accessibility updates](https://developer.apple.com/documentation/updates/accessibility)
- Provide an accessibility label for every icon-only toolbar item, so VoiceOver and Voice Control users get text. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)
- Music Haptics (iOS 18): the `MusicHapticsSupported` Info.plist key lets Apple-generated haptic tracks play with music for deaf and hard-of-hearing users. — [Accessibility updates](https://developer.apple.com/documentation/updates/accessibility)
- `accessibilityDirectTouch(_:options:)` with `.silentOnTouch` keeps VoiceOver silent on direct-touch areas that make their own sound. — [Accessibility updates](https://developer.apple.com/documentation/updates/accessibility); [WWDC26 session 220](https://developer.apple.com/videos/play/wwdc2026/220/)
- [WWDC26] Accessibility sessions: "Refine accessibility for custom controls" (220), "Enhance the accessibility of your reading app" (219), Dynamic Type on tvOS (221). The Accessibility updates page lists no June 2026 API entries. — [WWDC26 session list](https://developer.apple.com/videos/wwdc2026/); [Accessibility updates](https://developer.apple.com/documentation/updates/accessibility)
- The Liquid Glass look setting, Reduce Transparency and Increase Contrast all change glass. Test custom elements with each. — [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass); [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials)

### Inferences
- From background knowledge of WWDC25 session 224 ([video](https://developer.apple.com/videos/play/wwdc2025/224)), not re-verified in this pass: the Nutrition Label features are VoiceOver, Voice Control, Larger Text, Dark Interface, Differentiate Without Color Alone, Sufficient Contrast, Reduced Motion, Captions and Audio Descriptions.
- For a music app, the hard features to claim honestly are VoiceOver and Voice Control. Every common task (build chords, play, mix, record) would need to work without sight. That is why the WWDC26 custom-control patterns (adjustable knobs, custom actions on pads and grids) matter.

### Gaps
- No date was found for when Nutrition Labels become mandatory.
- No accessibility API changes specific to iOS 27 were listed on Apple's Accessibility updates page.

---

## 7. HIG guidance specific to audio and music apps: audio sessions, Now Playing, background audio, AirPods controls, recording UI

### Takeaway
The HIG "Playing audio" page (unchanged since 2023) sets the rules:
- Pick the right `AVAudioSession` category: Playback, Record, or Play and record for a DAW-like app.
- Never change system volume, and use `MPVolumeView` for output volume and routing.
- Allow rerouting, and pause when headphones are unplugged.
- Respond to remote and headphone controls only in an audio context, and never repurpose them.
- Handle interruptions deliberately.

In 2025–2026 Apple added:
- [iOS 26] AirPods high-quality Bluetooth recording and an input-device picker.
- [WWDC26] A new Swift "Now Playing" framework (`MediaSession`) for Lock Screen, Control Center and Dynamic Island. Its minimum OS version was not confirmed.

### Cited Findings
- Device behavior people expect:
  - Silent mode silences non-essential sounds but allows explicitly started media playback.
  - Volume settings apply to all sound.
  - When headphones connect, audio reroutes without interruption; "when disconnecting headphones, they expect playback to pause immediately."
  
  — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- Best practices:
  - "Adjust levels automatically when necessary — don't adjust the overall volume."
  - "Permit rerouting of audio when possible."
  - "Use the system-provided volume view" (`MPVolumeView`).
  - Choose a fitting audio category.
  - "Don't make people stop listening to music from another app if you don't need to."
  
  — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- Category table:
  - **Playback** does not respond to the silence switch, may mix, and can play in the background.
  - **Record** does not respond to the silence switch, does not mix, and can record in the background.
  - **Play and record**: "Sound is recorded and played, potentially simultaneously… Doesn't respond to the silence switch. May or may not mix with other sounds. Can record and play in the background."
  - Ambient and Solo ambient respond to the silence switch and don't play in the background.
  
  — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- Remote controls:
  - "Respond to audio controls only when it makes sense", meaning while actively playing, in a clear audio context, or connected to Bluetooth or AirPlay. Otherwise don't halt another app's audio.
  - "Avoid repurposing audio controls."
  - Build custom player controls only for commands the system doesn't support.
  - Use `notifyOthersOnDeactivation` after temporary audio.
  
  — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- Interruptions: decide how to respond. Recording apps can ask the system not to interrupt for an incoming call unless the person accepts it. After an interruption ends, resume only if it was resumable and appropriate. — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio); [HIG Multitasking](https://developer.apple.com/design/human-interface-guidelines/multitasking)
- "Avoid communicating important information using only sound." This line is stated in the visionOS section but framed as applying "in every platform". — [HIG Playing audio](https://developer.apple.com/design/human-interface-guidelines/playing-audio)
- [WWDC26, availability unconfirmed] The Now Playing framework (`import NowPlaying`):
  - A model conforms to `MediaSessionRepresentable` (providing `content`, for example `GenericContent` or `Music`; `playbackSnapshot`; and `commands` such as `.play`, `.pause`, `.next` and `.previous`) and is published with `MediaSession(model)`.
  - It surfaces on the Lock Screen, Control Center, Dynamic Island, StandBy and CarPlay.
  - Remote sessions and Media Sharing Extensions are also covered.
  - The session does not say whether it replaces `MPNowPlayingInfoCenter` or `MPRemoteCommandCenter`, or what minimum OS it needs. It is probably iOS 27, but that is unconfirmed.
  
  — [WWDC26 session 312](https://developer.apple.com/videos/play/wwdc2026/312/)
- [iOS 26] The `AVAudioSession` category option `.bluetoothHighQualityRecording` gives high-quality, high-sample-rate AirPods recording. If HFP is also enabled, it falls back to HFP. `AVInputPickerInteraction` (AVKit, iOS 26.0) gives an in-app input-device picker. A developer-forum thread reports that the picker selection reverts on iOS 26, so test on device. — [WWDC25 session 251](https://developer.apple.com/videos/play/wwdc2025/251/); [AVInputPickerInteraction docs](https://developer.apple.com/documentation/avkit/avinputpickerinteraction); [bluetoothHighQualityRecording docs](https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/bluetoothhighqualityrecording); [forum thread](https://developer.apple.com/forums/thread/802404)
- The tab bar accessory pattern, as with Music's MiniPlayer, is the HIG's sanctioned place for persistent playback UI on iPhone. — [HIG Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- [Oct 2026] Live Activities limited-width layouts and updated UI kits are relevant for a recording or playback Live Activity. — [What's new](https://developer.apple.com/design/whats-new/)

### Inferences
- A music-creation app should use:
  - `.playAndRecord` while recording;
  - `.playback` for background playback, with the background-audio mode;
  - `.mixWithOthers` only when jamming along with another app is intended.
- The transport should pause on a headphone unplug.
- Don't respond to AirPods or Control Center play/pause unless a song is loaded and the app is in an audio context.
- Publish Now Playing for the current song: today through `MPNowPlayingInfoCenter` on iOS 26, and through the new `MediaSession` API behind an iOS 27 check if it proves to be iOS 27-only.
- Offer `AVInputPickerInteraction` and `.bluetoothHighQualityRecording` for voice-idea capture on AirPods.
- A recording-in-progress state should be visible beyond sound alone, through a visual record indicator and possibly a Live Activity with a timer, consistent with "don't communicate important information using only sound".

### Gaps
- The HIG has no page specifically on audio recording UI or DAW or music-creation apps. "Playing audio" is the closest page, and it has not been updated since June 2023.
- The minimum OS version of the Now Playing framework and its relationship to the MediaPlayer APIs were not stated in the session.
- No HIG guidance was found on AirPods stem-press gestures (for example, using a press as a record toggle) beyond "avoid repurposing audio controls".
- The "Music Understanding framework" (WWDC26 session 253) was seen only as a title. Its capabilities and relevance were not researched.
