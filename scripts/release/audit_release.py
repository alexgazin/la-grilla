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
assert set(collected)=={'NSPrivacyCollectedDataTypeOtherUserContent','NSPrivacyCollectedDataTypePhotosorVideos'},collected
assert all(x['NSPrivacyCollectedDataTypeLinked'] is False and x['NSPrivacyCollectedDataTypeTracking'] is False and x['NSPrivacyCollectedDataTypePurposes']==['NSPrivacyCollectedDataTypePurposeAppFunctionality'] for x in collected.values())
reasons={x['NSPrivacyAccessedAPIType']:x['NSPrivacyAccessedAPITypeReasons'] for x in manifest['NSPrivacyAccessedAPITypes']}
assert reasons=={'NSPrivacyAccessedAPICategoryUserDefaults':['CA92.1'],'NSPrivacyAccessedAPICategorySystemBootTime':['35F9.1']}
assert source['ITSAppUsesNonExemptEncryption'] is False
assert source['UIApplicationSceneManifest']['UIApplicationSupportsMultipleScenes'] is False
assert source['UIBackgroundModes']==['audio']
project=(ROOT/'project.yml').read_text();version=re.search(r"MARKETING_VERSION: '([^']+)'",project)[1];build=re.search(r"CURRENT_PROJECT_VERSION: '(\d+)'",project)[1]
generator=(ROOT/'scripts/generate_project.py').read_text();pbx=(ROOT/'LaGrilla.xcodeproj/project.pbxproj').read_text()
assert f"MARKETING_VERSION='{version}'" in generator and f"CURRENT_PROJECT_VERSION='{build}'" in generator
assert f'"MARKETING_VERSION" = "{version}"' in pbx and f'"CURRENT_PROJECT_VERSION" = "{build}"' in pbx
# 58: iOS 26 is the minimum. The spec, the generator, the generated project and the package agree.
minimum='26.0'
assert re.findall(r"iOS: '([^']+)'",project)==[minimum] and re.findall(r"IPHONEOS_DEPLOYMENT_TARGET: '([^']+)'",project)==[minimum],'project.yml deployment target drift'
assert re.findall(r"'IPHONEOS_DEPLOYMENT_TARGET':'([^']+)'",generator)==[minimum],'generate_project.py deployment target drift'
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
 sdk=re.fullmatch(r'iphoneos(\d+)(?:\.\d+)*',info.get('DTSDKName',''))
 assert sdk and int(sdk[1])>=26 and int(info.get('DTXcode','0'))>=2600,'App Store requires an archive built with Xcode 26 / iOS 26 SDK or newer'
 assert info['CFBundleIdentifier']=='com.alexgazin.LaGrilla'
 assert info.get('MinimumOSVersion')==minimum,'Archived MinimumOSVersion must be '+minimum
 assert plistlib.loads((a.app/'PrivacyInfo.xcprivacy').read_bytes())==manifest
 assert (a.app/info['CFBundleExecutable']).is_file() and (a.app/'Assets.car').is_file()
 assert (a.app/'en.lproj/Localizable.strings').is_file() and (a.app/'ru.lproj/Localizable.strings').is_file()
print(f'Release audit passed: {version} ({build}), iOS {minimum} minimum, EN/RU store limits, encryption declaration, two required-reason API categories and the optional AI data types'+(', archived binary/resources verified' if a.app else ''))
