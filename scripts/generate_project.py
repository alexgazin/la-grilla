#!/usr/bin/env python3
"""Generate the committed Xcode project from repository sources, without a Mac dependency.

59: GRILLA_ASSET_PACKS (project.yml, overridable by the environment) is NO by default and in every CI
and IPA build. With YES the project also builds and embeds the SoundPackDownloader extension, signs
both targets with the App Group, and merges App/AssetPacks.plist (the Background Assets keys) into a
derived App/Info-AssetPacks.plist. Never commit a project generated with YES until the owner has a
paid developer account and a registered App Group; CI regenerates with NO and diffs.
"""
import hashlib,json,os,pathlib,plistlib,re,xml.etree.ElementTree as ET
ROOT=pathlib.Path(__file__).resolve().parents[1]
SPEC=(ROOT/'project.yml').read_text()
ASSET_PACKS=os.environ.get('GRILLA_ASSET_PACKS',re.search(r"GRILLA_ASSET_PACKS: '(YES|NO)'",SPEC)[1]).upper() in ('YES','1','TRUE')
PACK_BASE_URL=re.search(r"GRILLA_PACK_BASE_URL: '(https://[^']+/)'",SPEC)[1]
objects={}
def ident(key):return hashlib.sha256(key.encode()).hexdigest()[:24].upper()
def obj(key,isa,**values):
 i=ident(key);objects[i]={'isa':isa,**values};return i
def config(name,values):return obj('config:'+name,'XCBuildConfiguration',buildSettings=values,name=name.rsplit(':',1)[-1])
def configurations(key,base):
 refs=[]
 for name in ['Debug','Release']:
  values=dict(base)
  values.update({'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if name=='Debug' else '-O','GCC_OPTIMIZATION_LEVEL':'0' if name=='Debug' else 's'})
  if name=='Debug':values['SWIFT_ACTIVE_COMPILATION_CONDITIONS']=' '.join(['DEBUG']+([base['SWIFT_ACTIVE_COMPILATION_CONDITIONS']] if 'SWIFT_ACTIVE_COMPILATION_CONDITIONS' in base else []));values['ENABLE_TESTABILITY']='YES'
  refs.append(config(key+':'+name,values))
 return obj('configlist:'+key,'XCConfigurationList',buildConfigurations=refs,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
def ref(path,type):return obj('file:'+path,'PBXFileReference',lastKnownFileType=type,path=path,sourceTree='SOURCE_ROOT')
def build(key,reference,product=False):return obj('build:'+key,'PBXBuildFile',**({'productRef':reference} if product else {'fileRef':reference}))
base={'SWIFT_VERSION':'6.0','CLANG_CXX_LANGUAGE_STANDARD':'c++17','IPHONEOS_DEPLOYMENT_TARGET':'26.0','SDKROOT':'iphoneos','TARGETED_DEVICE_FAMILY':'1,2','CODE_SIGN_STYLE':'Automatic','DEVELOPMENT_TEAM':'','CLANG_ENABLE_MODULES':'YES','CLANG_ENABLE_OBJC_ARC':'YES','ENABLE_USER_SCRIPT_SANDBOXING':'YES','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','SUPPORTS_MACCATALYST':'NO'}
sources=[];groups=[]
# 61: App/Tablet holds the iPad shell (group I).
for folder in ['App','App/Tablet','Features','AudioRuntime','UITests','Demos']:
 files=[]
 for p in sorted((ROOT/folder).glob('*.swift')):
  if folder=='Demos' and p.name!='NativeDemoTests.swift':continue
  path=str(p.relative_to(ROOT));f=ref(path,'sourcecode.swift');files.append(f)
  if folder not in ['UITests','Demos']:sources.append(build(path,f))
 groups.append(obj('group:'+folder,'PBXGroup',children=files,name=folder,sourceTree='<group>'))
assets=ref('Resources/Assets.xcassets','folder.assetcatalog')
localized=[ref('Resources/'+lang+'.lproj/Localizable.strings','text.plist.strings') for lang in ['en','ru']]
# Variant group children use names corresponding to localization regions.
for f,lang in zip(localized,['en','ru']):objects[f]['name']=lang
strings=obj('strings','PBXVariantGroup',children=localized,name='Localizable.strings',sourceTree='<group>')
info_localized=[ref('Resources/'+lang+'.lproj/InfoPlist.strings','text.plist.strings') for lang in ['en','ru']]
for f,lang in zip(info_localized,['en','ru']):objects[f]['name']=lang
info_strings=obj('info_strings','PBXVariantGroup',children=info_localized,name='InfoPlist.strings',sourceTree='<group>')
plural_localized=[ref('Resources/'+lang+'.lproj/Localizable.stringsdict','text.plist.xml') for lang in ['en','ru']]
for f,lang in zip(plural_localized,['en','ru']):objects[f]['name']=lang
plurals=obj('plurals','PBXVariantGroup',children=plural_localized,name='Localizable.stringsdict',sourceTree='<group>')
resource_refs=[assets,strings,info_strings,plurals]
# 59: generated instrument and pad names live in their own table (group B), so they never conflict
# with Localizable.strings.
if all((ROOT/f'Resources/{lang}.lproj/Instruments.strings').exists() for lang in ['en','ru']):
 instrument_localized=[ref('Resources/'+lang+'.lproj/Instruments.strings','text.plist.strings') for lang in ['en','ru']]
 for f,lang in zip(instrument_localized,['en','ru']):objects[f]['name']=lang
 resource_refs.append(obj('instrument_strings','PBXVariantGroup',children=instrument_localized,name='Instruments.strings',sourceTree='<group>'))
# 60: each build-60 feature has its own table (owned by one group), so Localizable.strings stays frozen.
# 61: Stems (T), Room (J), Plugins (U), Tablet (I) and Master (M). 66: Safety (G, report and block), Access (J, accessibility of the editors), AI (F, consent and disclosure) and Transport (I, loop, playhead, mixer, haptics). 69: BackingTrack (backing mode). 70: Studio (the studio version). 71: Tape (the tape loop). 73: dynamics, distortion and packs (musician feedback).
for table in ['Vocal','VocalTools','Voice','Latency','WholeSong','Players','Loops','Stems','Room','Plugins','Tablet','Master','Safety','Access','AI','Transport','BackingTrack','Studio','Tape']:
 if all((ROOT/f'Resources/{lang}.lproj/{table}.strings').exists() for lang in ['en','ru']):
  table_localized=[ref('Resources/'+lang+f'.lproj/{table}.strings','text.plist.strings') for lang in ['en','ru']]
  for f,lang in zip(table_localized,['en','ru']):objects[f]['name']=lang
  resource_refs.append(obj(f'{table.lower()}_strings','PBXVariantGroup',children=table_localized,name=f'{table}.strings',sourceTree='<group>'))
 # Each group adds its table's plural forms (<Table>.stringsdict) next to it.
 if all((ROOT/f'Resources/{lang}.lproj/{table}.stringsdict').exists() for lang in ['en','ru']):
  plural_table=[ref('Resources/'+lang+f'.lproj/{table}.stringsdict','text.plist.xml') for lang in ['en','ru']]
  for f,lang in zip(plural_table,['en','ru']):objects[f]['name']=lang
  resource_refs.append(obj(f'{table.lower()}_plurals','PBXVariantGroup',children=plural_table,name=f'{table}.stringsdict',sourceTree='<group>'))
# 66 · K: onboarding copy (Onboarding) and the App Shortcuts phrases in Russian (AppShortcuts, read by Siri and
# Shortcuts); their own block so the feature-table list above stays as other groups left it.
for table in ['Onboarding','AppShortcuts']:
 if all((ROOT/f'Resources/{lang}.lproj/{table}.strings').exists() for lang in ['en','ru']):
  table_localized=[ref('Resources/'+lang+f'.lproj/{table}.strings','text.plist.strings') for lang in ['en','ru']]
  for f,lang in zip(table_localized,['en','ru']):objects[f]['name']=lang
  resource_refs.append(obj(f'{table.lower()}_strings','PBXVariantGroup',children=table_localized,name=f'{table}.strings',sourceTree='<group>'))
factory=ROOT/'Resources/FactoryInstruments'
if factory.is_dir():resource_refs.append(ref(str(factory.relative_to(ROOT)),'folder'))
# 59: the core instrument library (group B), a folder reference like FactoryInstruments.
library=ROOT/'Resources/Instruments'
if library.is_dir():resource_refs.append(ref(str(library.relative_to(ROOT)),'folder'))
# 59: third-party notices shown in Settings › About (the Basic Pitch NOTICE), a folder reference.
notices=ROOT/'Resources/Acknowledgements'
if notices.is_dir():resource_refs.append(ref(str(notices.relative_to(ROOT)),'folder'))
# 60: the note loops (group R's LoopForge output, CC0), a folder reference read as Loops/loops.json.
loops=ROOT/'Resources/Loops'
if loops.is_dir():resource_refs.append(ref(str(loops.relative_to(ROOT)),'folder'))
# 68: real drummers' phrases (Groove MIDI Dataset, CC BY 4.0), a folder reference read as Phrases/drums.json.
# 68: real guitar comping cells (GuitarSet, CC BY 4.0), a folder reference read as Phrases/guitar.json.
phrases=ROOT/'Resources/Phrases'
if phrases.is_dir():resource_refs.append(ref(str(phrases.relative_to(ROOT)),'folder'))
# 60 · Voice 2.0 (group G): the guide singer's English lexicon (a CMUdict subset) and its licence, read as Voice/….
voice=ROOT/'Resources/Voice'
if voice.is_dir():resource_refs.append(ref(str(voice.relative_to(ROOT)),'folder'))
launch=ROOT/'Resources/LaunchScreen.storyboard'
if launch.exists():resource_refs.append(ref(str(launch.relative_to(ROOT)),'file.storyboard'))
privacy=ROOT/'Resources/PrivacyInfo.xcprivacy'
if privacy.exists():resource_refs.append(ref(str(privacy.relative_to(ROOT)),'text.xml'))
groups.append(obj('group:Resources','PBXGroup',children=resource_refs,name='Resources',sourceTree='<group>'))
package=obj('package:MusicDomain','XCLocalSwiftPackageReference',relativePath='Packages/MusicDomain')
products=[obj('product:'+name,'XCSwiftPackageProductDependency',productName=name) for name in ['MusicDomain','AudioDSP','SpeechDSP']]
app_product=obj('app-product','PBXFileReference',explicitFileType='wrapper.application',path='LaGrilla.app',sourceTree='BUILT_PRODUCTS_DIR',includeInIndex=0)
test_product=obj('test-product','PBXFileReference',explicitFileType='wrapper.cfbundle',path='LaGrillaUITests.xctest',sourceTree='BUILT_PRODUCTS_DIR',includeInIndex=0)
demo_product=obj('demo-product','PBXFileReference',explicitFileType='wrapper.cfbundle',path='LaGrillaDemoTests.xctest',sourceTree='BUILT_PRODUCTS_DIR',includeInIndex=0)
product_refs=[app_product,test_product,demo_product]
# 59: the Background Assets downloader extension, only with GRILLA_ASSET_PACKS.
if ASSET_PACKS:
 extension_files=[ref(str(path.relative_to(ROOT)),'sourcecode.swift') for path in sorted((ROOT/'Extensions/SoundPackDownloader').glob('*.swift'))]
 groups.append(obj('group:Extensions/SoundPackDownloader','PBXGroup',children=extension_files,name='SoundPackDownloader',sourceTree='<group>'))
 extension_product=obj('extension-product','PBXFileReference',explicitFileType='wrapper.extensionkit-extension',path='SoundPackDownloader.appex',sourceTree='BUILT_PRODUCTS_DIR',includeInIndex=0)
 product_refs.append(extension_product)
productgroup=obj('products','PBXGroup',children=product_refs,name='Products',sourceTree='<group>')
rootgroup=obj('rootgroup','PBXGroup',children=groups+[productgroup],sourceTree='<group>')
app_id=ident('target:LaGrilla');test_id=ident('target:LaGrillaUITests');demo_id=ident('target:LaGrillaDemoTests')
def phase(key,isa,files):return obj('phase:'+key,isa,buildActionMask=2147483647,files=files,runOnlyForDeploymentPostprocessing=0)
appsettings=dict(base,PRODUCT_BUNDLE_IDENTIFIER='com.alexgazin.LaGrilla',PRODUCT_NAME='$(TARGET_NAME)',GENERATE_INFOPLIST_FILE='NO',INFOPLIST_FILE='App/Info.plist',MARKETING_VERSION='1.0.0',CURRENT_PROJECT_VERSION='74',ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',INFOPLIST_KEY_CFBundleDisplayName='La Grilla',INFOPLIST_KEY_LSApplicationCategoryType='public.app-category.music',INFOPLIST_KEY_UIApplicationSceneManifest_Generation='YES',INFOPLIST_KEY_UISupportedInterfaceOrientations='UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight')
if launch.exists():appsettings['INFOPLIST_KEY_UILaunchStoryboardName']='LaunchScreen'
# 59: the pack server fills Info.plist GrillaPackBaseURL; the asset-pack switch is visible to code.
appsettings.update(GRILLA_ASSET_PACKS='YES' if ASSET_PACKS else 'NO',GRILLA_PACK_BASE_URL=PACK_BASE_URL)
if ASSET_PACKS:appsettings.update(INFOPLIST_FILE='App/Info-AssetPacks.plist',CODE_SIGN_ENTITLEMENTS='App/LaGrilla-AssetPacks.entitlements',SWIFT_ACTIVE_COMPILATION_CONDITIONS='GRILLA_ASSET_PACKS')
app_configs=configurations('app',appsettings)
app_phases=[phase('app-source','PBXSourcesBuildPhase',sources),phase('app-frameworks','PBXFrameworksBuildPhase',[build('dependency:'+p,p,True) for p in products]),phase('app-resources','PBXResourcesBuildPhase',[build('resource:'+r,r) for r in resource_refs])]
app_dependencies=[]
derived_info=ROOT/'App/Info-AssetPacks.plist'
if ASSET_PACKS:
 info=plistlib.loads((ROOT/'App/Info.plist').read_bytes());info.update(plistlib.loads((ROOT/'App/AssetPacks.plist').read_bytes()))
 derived_info.write_bytes(plistlib.dumps(info))
 extension_id=ident('target:SoundPackDownloader')
 extension_settings=dict(base,PRODUCT_BUNDLE_IDENTIFIER='com.alexgazin.LaGrilla.SoundPackDownloader',PRODUCT_NAME='$(TARGET_NAME)',GENERATE_INFOPLIST_FILE='YES',INFOPLIST_FILE='Extensions/SoundPackDownloader/Info.plist',INFOPLIST_KEY_CFBundleDisplayName='La Grilla Sound Packs',CODE_SIGN_ENTITLEMENTS='Extensions/SoundPackDownloader/SoundPackDownloader.entitlements',SKIP_INSTALL='YES',MARKETING_VERSION=appsettings['MARKETING_VERSION'],CURRENT_PROJECT_VERSION=appsettings['CURRENT_PROJECT_VERSION'])
 extension=obj('target:SoundPackDownloader','PBXNativeTarget',buildConfigurationList=configurations('extension',extension_settings),buildPhases=[phase('extension-sources','PBXSourcesBuildPhase',[build('extension:'+objects[f]['path'],f) for f in extension_files]),phase('extension-frameworks','PBXFrameworksBuildPhase',[]),phase('extension-resources','PBXResourcesBuildPhase',[])],buildRules=[],dependencies=[],name='SoundPackDownloader',productName='SoundPackDownloader',productReference=extension_product,productType='com.apple.product-type.extensionkit-extension')
 extension_proxy=obj('extension-proxy','PBXContainerItemProxy',containerPortal=ident('project'),proxyType=1,remoteGlobalIDString=extension_id,remoteInfo='SoundPackDownloader')
 app_dependencies.append(obj('extension-dependency','PBXTargetDependency',target=extension_id,targetProxy=extension_proxy))
 embed=obj('build:embed:SoundPackDownloader.appex','PBXBuildFile',fileRef=extension_product,settings={'ATTRIBUTES':['RemoveHeadersOnCopy']})
 app_phases.append(obj('phase:app-embed-extensions','PBXCopyFilesBuildPhase',buildActionMask=2147483647,dstPath='$(EXTENSIONS_FOLDER_PATH)',dstSubfolderSpec=16,files=[embed],name='Embed ExtensionKit Extensions',runOnlyForDeploymentPostprocessing=0))
elif derived_info.exists():derived_info.unlink()
app=obj('target:LaGrilla','PBXNativeTarget',buildConfigurationList=app_configs,buildPhases=app_phases,buildRules=[],dependencies=app_dependencies,name='LaGrilla',packageProductDependencies=products,productName='LaGrilla',productReference=app_product,productType='com.apple.product-type.application')
proxy=obj('proxy','PBXContainerItemProxy',containerPortal=ident('project'),proxyType=1,remoteGlobalIDString=app_id,remoteInfo='LaGrilla')
dep=obj('testdependency','PBXTargetDependency',target=app_id,targetProxy=proxy)
testsettings=dict(base,PRODUCT_BUNDLE_IDENTIFIER='com.alexgazin.LaGrillaUITests',PRODUCT_NAME='$(TARGET_NAME)',GENERATE_INFOPLIST_FILE='YES',TEST_TARGET_NAME='LaGrilla')
tests=[build('test:'+str(p.relative_to(ROOT)),ident('file:'+str(p.relative_to(ROOT)))) for p in sorted((ROOT/'UITests').glob('*.swift'))]
test=obj('target:LaGrillaUITests','PBXNativeTarget',buildConfigurationList=configurations('tests',testsettings),buildPhases=[phase('test-sources','PBXSourcesBuildPhase',tests),phase('test-frameworks','PBXFrameworksBuildPhase',[]),phase('test-resources','PBXResourcesBuildPhase',[])],buildRules=[],dependencies=[dep],name='LaGrillaUITests',productName='LaGrillaUITests',productReference=test_product,productType='com.apple.product-type.bundle.ui-testing')
demoref=ident('file:Demos/NativeDemoTests.swift')
demo_settings=dict(base,PRODUCT_BUNDLE_IDENTIFIER='com.alexgazin.LaGrillaDemoTests',PRODUCT_NAME='$(TARGET_NAME)',GENERATE_INFOPLIST_FILE='YES',TEST_TARGET_NAME='LaGrilla')
demo=obj('target:LaGrillaDemoTests','PBXNativeTarget',buildConfigurationList=configurations('demo',demo_settings),buildPhases=[phase('demo-sources','PBXSourcesBuildPhase',[build('demo:NativeDemoTests.swift',demoref)]),phase('demo-frameworks','PBXFrameworksBuildPhase',[]),phase('demo-resources','PBXResourcesBuildPhase',[])],buildRules=[],dependencies=[dep],name='LaGrillaDemoTests',productName='LaGrillaDemoTests',productReference=demo_product,productType='com.apple.product-type.bundle.ui-testing')
target_attributes={app_id:{'CreatedOnToolsVersion':'26.3'},test_id:{'CreatedOnToolsVersion':'26.3','TestTargetID':app_id},demo_id:{'CreatedOnToolsVersion':'26.3','TestTargetID':app_id}}
all_targets=[app,test,demo]
if ASSET_PACKS:target_attributes[extension_id]={'CreatedOnToolsVersion':'26.3'};all_targets.append(extension)
project=obj('project','PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastSwiftUpdateCheck':'2630','LastUpgradeCheck':'2630','TargetAttributes':target_attributes},buildConfigurationList=configurations('project',base),compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings=0,knownRegions=['en','ru','Base'],mainGroup=rootgroup,packageReferences=[package],productRefGroup=productgroup,projectDirPath='',projectRoot='',targets=all_targets)
def emit(v,level=0):
 if isinstance(v,dict):return '{\n'+''.join('\t'*(level+1)+json.dumps(str(k))+ ' = '+emit(val,level+1)+';\n' for k,val in v.items())+'\t'*level+'}'
 if isinstance(v,list):return '(\n'+''.join('\t'*(level+1)+emit(x,level+1)+',\n' for x in v)+'\t'*level+')'
 return str(v) if isinstance(v,int) else json.dumps(v,ensure_ascii=False)
pbx=ROOT/'LaGrilla.xcodeproj';pbx.mkdir(exist_ok=True)
(pbx/'project.pbxproj').write_text('// !$*UTF8*$!\n'+emit({'archiveVersion':1,'classes':{},'objectVersion':56,'objects':objects,'rootObject':project})+'\n')
scheme=ET.Element('Scheme',LastUpgradeVersion='2630',version='1.3')
ba=ET.SubElement(scheme,'BuildAction',parallelizeBuildables='YES',buildImplicitDependencies='YES');entries=ET.SubElement(ba,'BuildActionEntries')
def buildable(parent,id,name):ET.SubElement(parent,'BuildableReference',BuildableIdentifier='primary',BlueprintIdentifier=id,BuildableName=name,BlueprintName={app_id:'LaGrilla',test_id:'LaGrillaUITests',demo_id:'LaGrillaDemoTests'}[id],ReferencedContainer='container:LaGrilla.xcodeproj')
e=ET.SubElement(entries,'BuildActionEntry',buildForTesting='YES',buildForRunning='YES',buildForProfiling='YES',buildForArchiving='YES',buildForAnalyzing='YES');buildable(e,app_id,'LaGrilla.app')
ta=ET.SubElement(scheme,'TestAction',buildConfiguration='Debug',selectedDebuggerIdentifier='Xcode.DebuggerFoundation.Debugger.LLDB',selectedLauncherIdentifier='Xcode.IDEFoundation.Launcher.LLDB',shouldUseLaunchSchemeArgsEnv='YES');ts=ET.SubElement(ta,'Testables');te=ET.SubElement(ts,'TestableReference',skipped='NO');buildable(te,test_id,'LaGrillaUITests.xctest')
la=ET.SubElement(scheme,'LaunchAction',buildConfiguration='Debug',selectedDebuggerIdentifier='Xcode.DebuggerFoundation.Debugger.LLDB',selectedLauncherIdentifier='Xcode.IDEFoundation.Launcher.LLDB',launchStyle='0',useCustomWorkingDirectory='NO',ignoresPersistentStateOnLaunch='NO',debugDocumentVersioning='YES',debugServiceExtension='internal',allowLocationSimulation='YES');buildable(ET.SubElement(la,'BuildableProductRunnable',runnableDebuggingMode='0'),app_id,'LaGrilla.app')
ET.SubElement(scheme,'ArchiveAction',buildConfiguration='Release',revealArchiveInOrganizer='YES')
ET.indent(scheme);folder=pbx/'xcshareddata/xcschemes';folder.mkdir(parents=True,exist_ok=True);ET.ElementTree(scheme).write(folder/'LaGrilla.xcscheme',encoding='utf-8',xml_declaration=True)
print('Generated LaGrilla.xcodeproj:',len(sources),'app source files','· GRILLA_ASSET_PACKS='+('YES (SoundPackDownloader embedded, App Group on)' if ASSET_PACKS else 'NO'))

# The authored demo has a separate target/scheme: it never expands release QA's
# functional UITest inventory or silently replaces an acceptance test.
demo_scheme=ET.fromstring(ET.tostring(scheme))
demo_test_action=demo_scheme.find('TestAction');demo_test_action.set('systemAttachmentLifetime','keepAlways')
demo_test_ref=demo_test_action.find('Testables/TestableReference/BuildableReference')
demo_test_ref.set('BlueprintIdentifier',demo_id);demo_test_ref.set('BlueprintName','LaGrillaDemoTests');demo_test_ref.set('BuildableName','LaGrillaDemoTests.xctest')
ET.indent(demo_scheme);ET.ElementTree(demo_scheme).write(folder/'LaGrillaDemo.xcscheme',encoding='utf-8',xml_declaration=True)
