#!/usr/bin/env python3
"""Generate the checked-in Xcode app/test project, without XcodeGen or dependencies."""
from pathlib import Path
import hashlib, json, plistlib, xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
def ident(name): return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def quote(s): return json.dumps(str(s))
def serialize(value):
    if isinstance(value, dict): return '{ ' + ' '.join(f'{quote(k)} = {serialize(v)};' for k,v in value.items()) + ' }'
    if isinstance(value, list): return '(' + ', '.join(serialize(v) for v in value) + ')'
    if isinstance(value, Ref): return value.value
    return quote(value)
class Ref:
    def __init__(self, key): self.value = ident(key)
def ref(key): return Ref(key)
objects={}
def add(key, isa, **values): objects[ident(key)]={'isa':isa, **values}; return ref(key)
appfiles = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT/'Sources').rglob('*.swift'))
bridge_sources = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT/'Sources/Bridges').glob('*.m'))
bridge_headers = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT/'Sources/Bridges').glob('*.h'))
appfiles += bridge_sources
testfiles = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT/'Tests/AetherMediaTests').rglob('*.swift'))
uitestfiles = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT/'Tests/AetherMediaUITests').rglob('*.swift'))
for path in appfiles+testfiles+uitestfiles:
    add('file:'+path,'PBXFileReference',lastKnownFileType='sourcecode.c.objc' if path.endswith('.m') else 'sourcecode.swift',name=Path(path).name,path=path,sourceTree='SOURCE_ROOT')
    add('build:'+path,'PBXBuildFile',fileRef=ref('file:'+path))
for path in bridge_headers:
    add('file:'+path,'PBXFileReference',lastKnownFileType='sourcecode.c.h',name=Path(path).name,path=path,sourceTree='SOURCE_ROOT')
add('assets','PBXFileReference',lastKnownFileType='folder.assetcatalog',path='Resources/Assets.xcassets',sourceTree='SOURCE_ROOT')
add('info','PBXFileReference',lastKnownFileType='text.plist.xml',path='Resources/Info.plist',sourceTree='SOURCE_ROOT')
add('assetbuild','PBXBuildFile',fileRef=ref('assets'))
add('vlcpackage','XCRemoteSwiftPackageReference',repositoryURL='https://github.com/videolan/vlckit.git',requirement={'kind':'revision','revision':'2e0868f5ed40fe59cd92f377645fdcc260c6e759'})
for name in ['app','test']:
    add(name+'vlc','XCSwiftPackageProductDependency',package=ref('vlcpackage'),productName='VLCKit')
    add(name+'vlcbuild','PBXBuildFile',productRef=ref(name+'vlc'))
extra_resources=['Resources/ThirdPartyNotices.txt']
# audio-only.mp4 is served by the loopback UI test server only.
fixture_files=sorted(p.relative_to(ROOT).as_posix() for p in (ROOT/'Tests/AetherMediaTests/Fixtures').glob('*') if p.is_file() and p.name != 'audio-only.mp4')
for path in extra_resources+fixture_files:
    add('file:'+path,'PBXFileReference',lastKnownFileType='text' if path.endswith('.txt') else 'file',path=path,sourceTree='SOURCE_ROOT')
    add('build:'+path,'PBXBuildFile',fileRef=ref('file:'+path))
add('appproduct','PBXFileReference',explicitFileType='wrapper.application',includeInIndex='0',path='AetherMedia.app',sourceTree='BUILT_PRODUCTS_DIR')
add('uitestproduct','PBXFileReference',explicitFileType='wrapper.cfbundle',includeInIndex='0',path='AetherMediaUITests.xctest',sourceTree='BUILT_PRODUCTS_DIR')
add('testproduct','PBXFileReference',explicitFileType='wrapper.cfbundle',includeInIndex='0',path='AetherMediaTests.xctest',sourceTree='BUILT_PRODUCTS_DIR')
add('appgroup','PBXGroup',children=[ref('file:'+p) for p in appfiles+bridge_headers],name='Sources',sourceTree='<group>')
add('testgroup','PBXGroup',children=[ref('file:'+p) for p in testfiles+uitestfiles],name='Tests',sourceTree='<group>')
add('resourcegroup','PBXGroup',children=[ref('assets'),ref('info')]+[ref('file:'+p) for p in extra_resources],name='Resources',sourceTree='<group>')
add('products','PBXGroup',children=[ref('appproduct'),ref('testproduct'),ref('uitestproduct')],name='Products',sourceTree='<group>')
add('rootgroup','PBXGroup',children=[ref('appgroup'),ref('testgroup'),ref('resourcegroup'),ref('products')],sourceTree='<group>')
for key, files in [('appsources',appfiles),('testsources',testfiles),('uitestsources',uitestfiles)]:
    add(key,'PBXSourcesBuildPhase',buildActionMask='2147483647',files=[ref('build:'+p) for p in files],runOnlyForDeploymentPostprocessing='0')
for key in ['appframeworks','testframeworks']:
    add(key,'PBXFrameworksBuildPhase',buildActionMask='2147483647',files=[ref(('app' if key=='appframeworks' else 'test')+'vlcbuild')],runOnlyForDeploymentPostprocessing='0')
add('appresources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=[ref('assetbuild')]+[ref('build:'+p) for p in extra_resources],runOnlyForDeploymentPostprocessing='0')
add('testresources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=[ref('build:'+p) for p in fixture_files],runOnlyForDeploymentPostprocessing='0')
add('uitestframeworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=[],runOnlyForDeploymentPostprocessing='0')
add('uitestresources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=[],runOnlyForDeploymentPostprocessing='0')
add('proxy','PBXContainerItemProxy',containerPortal=ref('project'),proxyType='1',remoteGlobalIDString=ref('app'),remoteInfo='AetherMedia')
add('dependency','PBXTargetDependency',target=ref('app'),targetProxy=ref('proxy'))
for configuration in ['Debug','Release']:
    settings={
        'CLANG_ENABLE_MODULES':'YES','CLANG_ENABLE_OBJC_ARC':'YES','ALWAYS_SEARCH_USER_PATHS':'NO',
        'SDKROOT':'iphoneos','IPHONEOS_DEPLOYMENT_TARGET':'17.0','SWIFT_VERSION':'5.0',
        'SWIFT_STRICT_CONCURRENCY':'targeted','ENABLE_USER_SCRIPT_SANDBOXING':'YES',
        'DEBUG_INFORMATION_FORMAT':'dwarf' if configuration=='Debug' else 'dwarf-with-dsym',
        'SWIFT_OPTIMIZATION_LEVEL':'-Onone' if configuration=='Debug' else '-O',
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG $(inherited)' if configuration=='Debug' else '$(inherited)',
        'ENABLE_TESTABILITY':'YES' if configuration=='Debug' else 'NO',
        'GCC_C_LANGUAGE_STANDARD':'gnu17','CLANG_CXX_LANGUAGE_STANDARD':'gnu++20',
    }
    add('project'+configuration,'XCBuildConfiguration',buildSettings=settings,name=configuration)
    common={'PRODUCT_NAME':'$(TARGET_NAME)','TARGETED_DEVICE_FAMILY':'1',
            'SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','SUPPORTS_MACCATALYST':'NO',
            'ENABLE_DEBUG_DYLIB':'NO','CODE_SIGN_STYLE':'Automatic','DEVELOPMENT_TEAM':'','CURRENT_PROJECT_VERSION':'18','MARKETING_VERSION':'0.4.7',
            'LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/Frameworks']}
    add('app'+configuration,'XCBuildConfiguration',buildSettings={**common,
        'PRODUCT_BUNDLE_IDENTIFIER':'com.kellen.aethermedia','GENERATE_INFOPLIST_FILE':'NO',
        'INFOPLIST_FILE':'Resources/Info.plist','SWIFT_OBJC_BRIDGING_HEADER':'Sources/Bridges/AetherMedia-Bridging-Header.h','ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon',
        'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME':'AccentColor'},name=configuration)
    add('test'+configuration,'XCBuildConfiguration',buildSettings={**common,
        'PRODUCT_BUNDLE_IDENTIFIER':'com.kellen.aethermedia.tests','GENERATE_INFOPLIST_FILE':'YES',
        'TEST_HOST':'$(BUILT_PRODUCTS_DIR)/AetherMedia.app/AetherMedia','BUNDLE_LOADER':'$(TEST_HOST)'},name=configuration)
    add('uitest'+configuration,'XCBuildConfiguration',buildSettings={**common,
        'PRODUCT_BUNDLE_IDENTIFIER':'com.kellen.aethermedia.uitests','GENERATE_INFOPLIST_FILE':'YES',
        'TEST_TARGET_NAME':'AetherMedia'},name=configuration)
for key in ['project','app','test','uitest']:
    add(key+'configs','XCConfigurationList',buildConfigurations=[ref(key+'Debug'),ref(key+'Release')],defaultConfigurationIsVisible='0',defaultConfigurationName='Release')
add('app','PBXNativeTarget',buildConfigurationList=ref('appconfigs'),buildPhases=[ref('appsources'),ref('appframeworks'),ref('appresources')],
    packageProductDependencies=[ref('appvlc')],buildRules=[],dependencies=[],name='AetherMedia',productName='AetherMedia',productReference=ref('appproduct'),productType='com.apple.product-type.application')
add('test','PBXNativeTarget',buildConfigurationList=ref('testconfigs'),buildPhases=[ref('testsources'),ref('testframeworks'),ref('testresources')],
    packageProductDependencies=[ref('testvlc')],buildRules=[],dependencies=[ref('dependency')],name='AetherMediaTests',productName='AetherMediaTests',productReference=ref('testproduct'),productType='com.apple.product-type.bundle.unit-test')
add('uitest','PBXNativeTarget',buildConfigurationList=ref('uitestconfigs'),
    buildPhases=[ref('uitestsources'),ref('uitestframeworks'),ref('uitestresources')],buildRules=[],
    dependencies=[ref('dependency')],name='AetherMediaUITests',productName='AetherMediaUITests',
    productReference=ref('uitestproduct'),productType='com.apple.product-type.bundle.ui-testing')
add('project','PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastUpgradeCheck':'1600',
    'TargetAttributes':{ident('app'):{'CreatedOnToolsVersion':'16.0','SystemCapabilities':{'com.apple.BackgroundModes':{'enabled':'1'}}},
                        ident('test'):{'CreatedOnToolsVersion':'16.0','TestTargetID':ref('app')},
                        ident('uitest'):{'CreatedOnToolsVersion':'16.0','TestTargetID':ref('app')}}},
    buildConfigurationList=ref('projectconfigs'),compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings='0',knownRegions=['en','Base'],
    packageReferences=[ref('vlcpackage')],mainGroup=ref('rootgroup'),productRefGroup=ref('products'),projectDirPath='',projectRoot='',targets=[ref('app'),ref('test'),ref('uitest')])
project=ROOT/'AetherMedia.xcodeproj'; project.mkdir(exist_ok=True)
lines=['// !$*UTF8*$!','{','archiveVersion = 1;','classes = {};','objectVersion = 56;','objects = {']
for key,value in objects.items(): lines.append(f'{key} = {serialize(value)};')
lines += ['};',f'rootObject = {ident("project")};','}']
(project/'project.pbxproj').write_text('\n'.join(lines)+'\n')

def buildable(parent,key,name):
    ET.SubElement(parent,'BuildableReference',{'BuildableIdentifier':'primary','BlueprintIdentifier':ident(key),'BuildableName':name,'BlueprintName':{'app':'AetherMedia','test':'AetherMediaTests','uitest':'AetherMediaUITests'}[key],'ReferencedContainer':'container:AetherMedia.xcodeproj'})
scheme=ET.Element('Scheme',{'LastUpgradeVersion':'1600','version':'1.3'})
build=ET.SubElement(scheme,'BuildAction',{'parallelizeBuildables':'YES','buildImplicitDependencies':'YES'})
entries=ET.SubElement(build,'BuildActionEntries')
entry=ET.SubElement(entries,'BuildActionEntry',dict(buildForTesting='YES',buildForRunning='YES',buildForProfiling='YES',buildForArchiving='YES',buildForAnalyzing='YES'));buildable(entry,'app','AetherMedia.app')
test=ET.SubElement(scheme,'TestAction',dict(buildConfiguration='Debug',selectedDebuggerIdentifier='Xcode.DebuggerFoundation.Debugger.LLDB',selectedLauncherIdentifier='Xcode.IDEFoundation.Launcher.LLDB',shouldUseLaunchSchemeArgsEnv='NO'))
testables=ET.SubElement(test,'Testables');target=ET.SubElement(testables,'TestableReference',{'skipped':'NO','parallelizable':'NO'});buildable(target,'test','AetherMediaTests.xctest')
env=ET.SubElement(test,'EnvironmentVariables');ET.SubElement(env,'EnvironmentVariable',dict(key='AETHERMEDIA_UNIT_TESTING',value='1',isEnabled='YES'))
launch=ET.SubElement(scheme,'LaunchAction',dict(buildConfiguration='Debug',selectedDebuggerIdentifier='Xcode.DebuggerFoundation.Debugger.LLDB',selectedLauncherIdentifier='Xcode.IDEFoundation.Launcher.LLDB',launchStyle='0',useCustomWorkingDirectory='NO',ignoresPersistentStateOnLaunch='NO',debugDocumentVersioning='YES',allowLocationSimulation='YES'))
run=ET.SubElement(launch,'BuildableProductRunnable',{'runnableDebuggingMode':'0'});buildable(run,'app','AetherMedia.app')
profile=ET.SubElement(scheme,'ProfileAction',dict(buildConfiguration='Release',shouldUseLaunchSchemeArgsEnv='YES',savedToolIdentifier='',useCustomWorkingDirectory='NO',debugDocumentVersioning='YES'));run=ET.SubElement(profile,'BuildableProductRunnable',{'runnableDebuggingMode':'0'});buildable(run,'app','AetherMedia.app')
ET.SubElement(scheme,'AnalyzeAction',{'buildConfiguration':'Debug'});ET.SubElement(scheme,'ArchiveAction',{'buildConfiguration':'Release','revealArchiveInOrganizer':'YES'})
ET.indent(scheme)
dest=project/'xcshareddata/xcschemes';dest.mkdir(parents=True,exist_ok=True)
ET.ElementTree(scheme).write(dest/'AetherMedia.xcscheme',encoding='utf-8',xml_declaration=True)
# Isolate UI tests from the standard hosted suite and the opt-in live account scheme.
test.remove(env)
testables.remove(target)
ui_target = ET.SubElement(testables,'TestableReference',{'skipped':'NO','parallelizable':'NO'})
buildable(ui_target,'uitest','AetherMediaUITests.xctest')
ET.indent(scheme)
ET.ElementTree(scheme).write(dest/'AetherMediaPlaybackFlow.xcscheme',encoding='utf-8',xml_declaration=True)
print(f'Generated app ({len(appfiles)} Swift files), hosted tests ({len(testfiles)} Swift files), and playback UI tests.')
