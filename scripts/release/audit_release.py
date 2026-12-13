#!/usr/bin/env python3
"""Fail closed on version, store text and bundled privacy-manifest drift."""
import argparse,pathlib,plistlib,re
ROOT=pathlib.Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser();p.add_argument('--app',type=pathlib.Path);a=p.parse_args()
source=plistlib.loads((ROOT/'App/Info.plist').read_bytes())
manifest=plistlib.loads((ROOT/'Resources/PrivacyInfo.xcprivacy').read_bytes())
assert manifest['NSPrivacyTracking'] is False and not manifest['NSPrivacyTrackingDomains']
# 57: optional AI features send notes, lyrics or a chord-sheet photo to Claude only after per-kind consent;
# never linked to the person, never used for tracking, only to answer the request.
collected={x['NSPrivacyCollectedDataType']:x for x in manifest['NSPrivacyCollectedDataTypes']}
# 66 · G: style memory (opt-in, the "Style memory" consent kind) is a summary of how you make songs, sent so Claude's
# answers fit your style: Product Interaction for Product Personalization (docs/store/APP_STORE_COMPLIANCE_2026_RU.md).
purposes={'NSPrivacyCollectedDataTypeOtherUserContent':['NSPrivacyCollectedDataTypePurposeAppFunctionality'],
          'NSPrivacyCollectedDataTypePhotosorVideos':['NSPrivacyCollectedDataTypePurposeAppFunctionality'],
          'NSPrivacyCollectedDataTypeProductInteraction':['NSPrivacyCollectedDataTypePurposeProductPersonalization']}
assert set(collected)==set(purposes),collected
assert all(x['NSPrivacyCollectedDataTypeLinked'] is False and x['NSPrivacyCollectedDataTypeTracking'] is False and x['NSPrivacyCollectedDataTypePurposes']==purposes[name] for name,x in collected.items())
reasons={x['NSPrivacyAccessedAPIType']:x['NSPrivacyAccessedAPITypeReasons'] for x in manifest['NSPrivacyAccessedAPITypes']}
# 59: sound packs check free space before a download (E174.1) and show it on the packs screen (85F4.1).
# 66 · G: our C++ (AudioDSP, StemsDSP) calls fstat on packs, takes and stems in the app's container (C617.1).
assert reasons=={'NSPrivacyAccessedAPICategoryUserDefaults':['CA92.1'],'NSPrivacyAccessedAPICategorySystemBootTime':['35F9.1'],'NSPrivacyAccessedAPICategoryDiskSpace':['E174.1','85F4.1'],'NSPrivacyAccessedAPICategoryFileTimestamp':['C617.1']},reasons
assert source['ITSAppUsesNonExemptEncryption'] is False
# 66: a window per song on iPad (December 2026 guidelines report; HIG Windows). Still one kernel and one session
# (61, D8): one window at a time holds the studio and the others show their song (App/Tablet/TabletWindows.swift).
# No UISceneConfigurations: SwiftUI's WindowGroups make the scenes.
assert source['UIApplicationSceneManifest']['UIApplicationSupportsMultipleScenes'] is True
assert source['UIApplicationSceneManifest']['UISceneConfigurations']=={}
assert 'TabletSceneRoot(session:session' in (ROOT/'App/LaGrillaApp.swift').read_text(),'every window shows the studio only where it holds it'
# 59: 'processing' lets a downloaded sound pack finish installing (decoding) in a BGProcessingTask.
assert source['UIBackgroundModes']==['audio','processing']
# 61: stems separate in a BGContinuedProcessingTask (iOS 26), one identifier per job under this wildcard.
assert source['BGTaskSchedulerPermittedIdentifiers']==['com.alexgazin.LaGrilla.pack-install','com.alexgazin.LaGrilla.stems.*']
# 61 · The room nearby: Bonjour through NWBrowser/NWListener (no multicast entitlement), the local network asked only
# after the room's own explainer, and its own encryption with CryptoKit (ITSAppUsesNonExemptEncryption stays false,
# manager decision D7). Audio and video files open as "Alternate", so La Grilla appears in Share and Open in.
assert source['NSBonjourServices']==['_lagrilla-room._tcp'] and 'internet' in source['NSLocalNetworkUsageDescription']
for strings in sorted((ROOT/'Resources').glob('*.lproj/InfoPlist.strings')):
 assert 'NSLocalNetworkUsageDescription' in strings.read_text(),f'{strings.relative_to(ROOT)} needs the local network text'
documents={tuple(x['LSItemContentTypes']):x.get('LSHandlerRank') for x in source['CFBundleDocumentTypes']}
assert documents.get(('public.audio',))=='Alternate' and documents.get(('public.movie',))=='Alternate',documents
assert 'UIRequiresFullScreen' not in source,'iPadOS 26 resizes windows freely; UIRequiresFullScreen is deprecated'
assert len(source['UISupportedInterfaceOrientations~ipad'])==4
# 59: packs come from our own HTTPS server (no ATS exception). The URL lives in project.yml, the
# generator writes it into the project, Info.plist reads the build setting and the domain's fallback
# matches. Apple-hosted packs stay off (GRILLA_ASSET_PACKS = NO): no Background Assets keys, no App
# Group, no downloader extension in the committed project, CI or the IPA.
assert source['GrillaPackBaseURL']=='$(GRILLA_PACK_BASE_URL)' and 'NSAppTransportSecurity' not in source
assert not [key for key in source if key.startswith('BA')],'Background Assets keys belong in App/AssetPacks.plist (GRILLA_ASSET_PACKS only)'
fragment=plistlib.loads((ROOT/'App/AssetPacks.plist').read_bytes())
assert set(fragment)=={'BAAppGroupID','BAHasManagedAssetPacks','BAUsesAppleHosting'},'Apple hosting allows exactly these three BA keys'
# 59: no Apple AI. Claude is the only AI; voice dictation (Apple Speech) is gone, so the app neither
# asks for speech recognition nor imports Speech or FoundationModels. Our own DSP keeps the microphone.
SPEECH_KEY='NSSpeechRecognitionUsageDescription'
assert SPEECH_KEY not in source,'Remove '+SPEECH_KEY+' from App/Info.plist: the app has no speech recognition'
assert 'NSMicrophoneUsageDescription' in source,'Voice to MIDI, the tuner and recording still need the microphone'
assert 'voice commands' in source['NSMicrophoneUsageDescription'],'60: the microphone text names voice commands'
for strings in sorted((ROOT/'Resources').glob('*.lproj/InfoPlist.strings')):
 assert SPEECH_KEY not in strings.read_text(),f'Remove {SPEECH_KEY} from {strings.relative_to(ROOT)}'
assert 'Speech' not in (ROOT/'Resources/PrivacyInfo.xcprivacy').read_text(),'The privacy manifest must not mention Speech'
apple_ai=re.compile(r'^\s*(?:@preconcurrency\s+|@_exported\s+)?import\s+(?:struct\s+|class\s+|enum\s+|protocol\s+|func\s+)?(?:Speech|FoundationModels|CoreML)\b|\bSFSpeech|\bSFTranscription|\bSpeechAnalyzer\b|\bSpeechTranscriber\b|\bLanguageModelSession\b|\bMLModel\b',re.M)
offenders=[str(f.relative_to(ROOT)) for folder in ('App','Features','AudioRuntime','Packages') for f in sorted((ROOT/folder).rglob('*.swift')) if '.build' not in f.parts and apple_ai.search(f.read_text(errors='replace'))]
assert not offenders,'Apple AI (Speech/FoundationModels) in app sources: '+', '.join(offenders)
# 61 · Permissions only when they are needed (design §6.3, group M): the microphone on the first Record, the local
# network after the room's own explainer, notifications on the first "Minimize" of a separation. Nothing is asked at
# launch, on the first screen or in What's New, so the files that run then never call a permission API.
asks=re.compile(r'requestRecordPermission|\.requestAuthorization\(|AVCaptureDevice\.requestAccess|PHPhotoLibrary\.request|CLLocationManager\(|NWBrowser\(|NWListener\(|NetServiceBrowser\(|CBCentralManager\(|registerForRemoteNotifications')
# 66 · K: the first run (playing loop, its card, TipKit) is the first screen now.
launch_files=['App/LaGrillaApp.swift','App/AppStartView.swift','Features/GettingStartedView.swift','Features/WhatsNewView.swift','App/FirstRun.swift','Features/FirstRunViews.swift','App/StudioTips.swift']
askers=[name for name in launch_files if (ROOT/name).exists() and asks.search((ROOT/name).read_text(errors='replace'))]
assert not askers,'A permission is asked at launch, on the first screen or in What\'s New: '+', '.join(askers)
# 60 · Voice 2.0: our own recognizer (SpeechDSP: whisper.cpp and ggml on the CPU, MIT). CoreML stays banned:
# whisper.cpp's CoreML encoder is never compiled (WHISPER_USE_COREML / CMake WHISPER_COREML never defined, its
# coreml folder not vendored), and no model ships in the repository or the IPA (packs download on first use).
speech_root=ROOT/'Packages/MusicDomain/Sources/SpeechDSP'
package_text=(ROOT/'Packages/MusicDomain/Package.swift').read_text()
assert not re.search(r'define\(\s*"(?:WHISPER_USE_COREML|WHISPER_COREML|GGML_USE_METAL|GGML_METAL\w*)"',package_text),'SpeechDSP must not define CoreML or Metal'
coreml_define=re.compile(r'#\s*define\s+(?:WHISPER_USE_COREML|WHISPER_COREML|GGML_USE_METAL)\b')
assert not [str(f.relative_to(ROOT)) for f in speech_root.rglob('*') if f.is_file() and f.suffix in ('.c','.cpp','.h','.hpp') and coreml_define.search(f.read_text(errors='replace'))],'SpeechDSP defines CoreML or Metal'
assert not (speech_root/'ThirdParty/whisper.cpp/src/coreml').exists(),'whisper.cpp CoreML encoder must not be vendored'
model_file=re.compile(r'(?:^ggml-.*\.bin|\.gguf|\.mlmodelc?|\.mlpackage)$')
models=[str(f.relative_to(ROOT)) for folder in ('Resources','Packages','App','Features','AudioRuntime') for f in (ROOT/folder).rglob('*') if '.build' not in f.parts and model_file.search(f.name)]
assert not models,'No speech or CoreML model in the repository (model packs download on first use): '+', '.join(models)
project=(ROOT/'project.yml').read_text();version=re.search(r"MARKETING_VERSION: '([^']+)'",project)[1];build=re.search(r"CURRENT_PROJECT_VERSION: '(\d+)'",project)[1]
generator=(ROOT/'scripts/generate_project.py').read_text();pbx=(ROOT/'LaGrilla.xcodeproj/project.pbxproj').read_text()
assert f"MARKETING_VERSION='{version}'" in generator and f"CURRENT_PROJECT_VERSION='{build}'" in generator
assert f'"MARKETING_VERSION" = "{version}"' in pbx and f'"CURRENT_PROJECT_VERSION" = "{build}"' in pbx
pack_url=re.search(r"GRILLA_PACK_BASE_URL: '(https://[^']+/)'",project)[1]
assert re.findall(r"GRILLA_ASSET_PACKS: '([^']+)'",project)==['NO'],'GRILLA_ASSET_PACKS must stay NO in project.yml'
assert set(re.findall(r'"GRILLA_ASSET_PACKS" = "([^"]+)"',pbx))=={'NO'} and set(re.findall(r'"GRILLA_PACK_BASE_URL" = "([^"]+)"',pbx))=={pack_url},'Regenerate LaGrilla.xcodeproj with GRILLA_ASSET_PACKS off'
assert 'SoundPackDownloader' not in pbx and 'CODE_SIGN_ENTITLEMENTS' not in pbx and 'Info-AssetPacks' not in pbx,'The committed project never embeds the downloader extension or signs with the App Group'
assert f'defaultBaseURL = "{pack_url}"' in (ROOT/'Packages/MusicDomain/Sources/MusicDomain/SoundPacks.swift').read_text(),'PackSourceChoice.defaultBaseURL drift'
# 58: iOS 26 is the minimum. The spec, the generator, the generated project and the package agree.
minimum='26.0'
assert re.findall(r"iOS: '([^']+)'",project)==[minimum] and re.findall(r"IPHONEOS_DEPLOYMENT_TARGET: '([^']+)'",project)==[minimum],'project.yml deployment target drift'
assert re.findall(r"'IPHONEOS_DEPLOYMENT_TARGET':'([^']+)'",generator)==[minimum],'generate_project.py deployment target drift'
# 61: iPhone and iPad (TARGETED_DEVICE_FAMILY 1,2) in the spec, the generator and the generated project.
assert re.findall(r"TARGETED_DEVICE_FAMILY: '([^']+)'",project)==['1,2'] and "'TARGETED_DEVICE_FAMILY':'1,2'" in generator,'device family drift'
assert set(re.findall(r'"TARGETED_DEVICE_FAMILY" = "([^"]+)"',pbx))=={'1,2'},'Regenerate LaGrilla.xcodeproj: device family drift'
assert set(re.findall(r'"IPHONEOS_DEPLOYMENT_TARGET" = "([^"]+)"',pbx))=={minimum},'Regenerate LaGrilla.xcodeproj: deployment target drift'
assert re.search(r'\.iOS\((?:"26\.0"|\.v26)\)',(ROOT/'Packages/MusicDomain/Package.swift').read_text()),'MusicDomain package platform drift'
limits={'name':30,'subtitle':30,'keywords':100,'promotional_text':170,'description':4000,'release_notes':4000}
for locale in ['en-US','ru']:
 for field,limit in limits.items():
  value=(ROOT/f'docs/store/{locale}/{field}.txt').read_text().strip();assert value and len(value)<=limit,(locale,field,len(value),limit)
 for field in ['privacy_url','support_url','marketing_url']:
  assert (ROOT/f'docs/store/{locale}/{field}.txt').read_text().startswith('https://')
if a.app:
 info=plistlib.loads((a.app/'Info.plist').read_bytes());assert info['CFBundleShortVersionString']==version and info['CFBundleVersion']==build
 assert SPEECH_KEY not in info,'The archived Info.plist asks for speech recognition'
 for strings in sorted(a.app.glob('*.lproj/InfoPlist.strings')):
  assert SPEECH_KEY.encode() not in strings.read_bytes(),f'{strings.name} in the archive mentions {SPEECH_KEY}'
 sdk=re.fullmatch(r'iphoneos(\d+)(?:\.\d+)*',info.get('DTSDKName',''))
 assert sdk and int(sdk[1])>=26 and int(info.get('DTXcode','0'))>=2600,'App Store requires an archive built with Xcode 26 / iOS 26 SDK or newer'
 assert info['CFBundleIdentifier']=='com.alexgazin.LaGrilla'
 assert info.get('MinimumOSVersion')==minimum,'Archived MinimumOSVersion must be '+minimum
 assert plistlib.loads((a.app/'PrivacyInfo.xcprivacy').read_bytes())==manifest
 assert (a.app/info['CFBundleExecutable']).is_file() and (a.app/'Assets.car').is_file()
 assert (a.app/'en.lproj/Localizable.strings').is_file() and (a.app/'ru.lproj/Localizable.strings').is_file()
 assert not [key for key in info if key.startswith('BA')] and info.get('GrillaPackBaseURL')==pack_url,'Archived Info.plist: no Background Assets keys, the pack server URL expanded'
 assert not (a.app/'Extensions').exists() and not (a.app/'PlugIns').exists(),'No extension is embedded while GRILLA_ASSET_PACKS is off'
 bundled=[str(f.relative_to(a.app)) for f in a.app.rglob('*') if model_file.search(f.name)]
 assert not bundled,'The IPA never bundles a speech or CoreML model: '+', '.join(bundled)
print(f'Release audit passed: {version} ({build}), iOS {minimum} minimum, EN/RU store limits, encryption declaration, four required-reason API categories, the optional AI data types, sound packs from {pack_url} with Apple-hosted packs off, no permission asked at launch, and no Apple AI (Speech, FoundationModels, CoreML; speech is our SpeechDSP with downloaded models)'+(', archived binary/resources verified' if a.app else ''))
