#!/usr/bin/env python3
"""Regenerate the dependency-free Xcode project. Does not require XcodeGen/CocoaPods."""
from pathlib import Path
import hashlib
import json
import plistlib

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / 'Frontier.xcodeproj'
OBJECTS = {}
def ident(label): return hashlib.sha256(label.encode()).hexdigest()[:24].upper()
def obj(label, isa, **values):
    key = ident(label)
    OBJECTS[key] = {'isa': isa, **values}
    return key

def configs(label, base, debug=None, release=None):
    values = []
    for name, extra in [('Debug', debug or {}), ('Release', release or {})]:
        values.append(obj(label + name, 'XCBuildConfiguration', buildSettings={**base, **extra}, name=name))
    return obj(label + 'Configurations', 'XCConfigurationList', buildConfigurations=values, defaultConfigurationIsVisible='0', defaultConfigurationName='Release')

app_id = ident('AppTarget')
project_id = ident('Project')
files = {}
for name, file_type in [('App/FrontierApp.swift', 'sourcecode.swift'), ('App/Info.plist', 'text.plist.xml'), ('App/PrivacyInfo.xcprivacy', 'text.xml'), ('App/Assets.xcassets', 'folder.assetcatalog'), ('Tests/FrontierUITests/FrontierUITests.swift', 'sourcecode.swift')]:
    files[name] = obj(name, 'PBXFileReference', lastKnownFileType=file_type, path=name, sourceTree='<group>')
runtime_sources = ['Tests/FrontierRuntimeTests/FrontierRuntimeTests.swift', 'Tests/FrontierRuntimeTests/WebReaderTests.swift', 'Tests/FrontierRuntimeTests/ScreenAwakeTests.swift', 'Tests/FrontierRuntimeTests/ResearchImprovementsTests.swift'] + ['Tests/FrontierCodexChecks/' + name for name in ['Checks.swift', 'Integration.swift', 'FailureChecks.swift', 'WebIntegration.swift']]
for name in runtime_sources:
    files[name] = obj(name, 'PBXFileReference', lastKnownFileType='sourcecode.swift', path=name, sourceTree='<group>')
runtime_product = obj('RuntimeTestProduct', 'PBXFileReference', explicitFileType='wrapper.cfbundle', includeInIndex='0', path='FrontierRuntimeTests.xctest', sourceTree='BUILT_PRODUCTS_DIR')
app_product = obj('AppProduct', 'PBXFileReference', explicitFileType='wrapper.application', includeInIndex='0', path='Frontier.app', sourceTree='BUILT_PRODUCTS_DIR')
test_product = obj('TestProduct', 'PBXFileReference', explicitFileType='wrapper.cfbundle', includeInIndex='0', path='FrontierUITests.xctest', sourceTree='BUILT_PRODUCTS_DIR')
products = obj('Products', 'PBXGroup', children=[app_product, test_product, runtime_product], name='Products', sourceTree='<group>')
package = obj('LocalPackage', 'XCLocalSwiftPackageReference', relativePath='.')
ui_product = obj('FrontierUIProduct', 'XCSwiftPackageProductDependency', package=package, productName='FrontierUI')
ui_build = obj('FrontierUIBuild', 'PBXBuildFile', productRef=ui_product)

def phase(label, isa, refs):
    builds = [obj(label + ref, 'PBXBuildFile', fileRef=ref) for ref in refs]
    return obj(label, isa, buildActionMask='2147483647', files=builds, runOnlyForDeploymentPostprocessing='0')
app_source = phase('AppSources', 'PBXSourcesBuildPhase', [files['App/FrontierApp.swift']])
app_resources = phase('AppResources', 'PBXResourcesBuildPhase', [files['App/Assets.xcassets'], files['App/PrivacyInfo.xcprivacy']])
app_frameworks = obj('AppFrameworks', 'PBXFrameworksBuildPhase', buildActionMask='2147483647', files=[ui_build], runOnlyForDeploymentPostprocessing='0')
test_sources = phase('TestSources', 'PBXSourcesBuildPhase', [files['Tests/FrontierUITests/FrontierUITests.swift']])
test_resources = phase('TestResources', 'PBXResourcesBuildPhase', [])
test_frameworks = phase('TestFrameworks', 'PBXFrameworksBuildPhase', [])
base = {'SDKROOT': 'iphoneos', 'IPHONEOS_DEPLOYMENT_TARGET': '17.0', 'SWIFT_VERSION': '6.0', 'ARCHS': 'arm64', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]': 'x86_64', 'CLANG_ENABLE_MODULES': 'YES', 'CLANG_ENABLE_OBJC_ARC': 'YES', 'ENABLE_USER_SCRIPT_SANDBOXING': 'YES'}
project_configs = configs('Project', base, {'SWIFT_OPTIMIZATION_LEVEL': '-Onone', 'DEBUG_INFORMATION_FORMAT': 'dwarf', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS': 'DEBUG $(inherited)', 'ONLY_ACTIVE_ARCH': 'YES'}, {'SWIFT_OPTIMIZATION_LEVEL': '-O', 'SWIFT_COMPILATION_MODE': 'wholemodule', 'DEBUG_INFORMATION_FORMAT': 'dwarf-with-dsym', 'VALIDATE_PRODUCT': 'YES'})
app_configs = configs('App', {'PRODUCT_NAME': 'Frontier', 'PRODUCT_BUNDLE_IDENTIFIER': 'ai.frontier.native', 'INFOPLIST_FILE': 'App/Info.plist', 'GENERATE_INFOPLIST_FILE': 'NO', 'ASSETCATALOG_COMPILER_APPICON_NAME': 'AppIcon', 'CODE_SIGN_STYLE': 'Automatic', 'TARGETED_DEVICE_FAMILY': '1,2', 'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator', 'SUPPORTS_MACCATALYST': 'NO', 'SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD': 'NO', 'LD_RUNPATH_SEARCH_PATHS': '$(inherited) @executable_path/Frameworks', 'CURRENT_PROJECT_VERSION': '15', 'MARKETING_VERSION': '0.3.1'})
test_configs = configs('Tests', {'PRODUCT_NAME': '$(TARGET_NAME)', 'PRODUCT_BUNDLE_IDENTIFIER': 'ai.frontier.native.uitests', 'GENERATE_INFOPLIST_FILE': 'YES', 'CODE_SIGN_STYLE': 'Automatic', 'TARGETED_DEVICE_FAMILY': '1,2', 'TEST_TARGET_NAME': 'Frontier', 'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator'})
obj('AppTarget', 'PBXNativeTarget', buildConfigurationList=app_configs, buildPhases=[app_source, app_frameworks, app_resources], buildRules=[], dependencies=[], name='Frontier', packageProductDependencies=[ui_product], productName='Frontier', productReference=app_product, productType='com.apple.product-type.application')
proxy = obj('TestProxy', 'PBXContainerItemProxy', containerPortal=project_id, proxyType='1', remoteGlobalIDString=app_id, remoteInfo='Frontier')
dependency = obj('TestDependency', 'PBXTargetDependency', target=app_id, targetProxy=proxy)
test_id = obj('TestTarget', 'PBXNativeTarget', buildConfigurationList=test_configs, buildPhases=[test_sources, test_frameworks, test_resources], buildRules=[], dependencies=[dependency], name='FrontierUITests', productName='FrontierUITests', productReference=test_product, productType='com.apple.product-type.bundle.ui-testing')
runtime_packages = [obj('Runtime' + name, 'XCSwiftPackageProductDependency', package=package, productName=name) for name in ['FrontierUI']]
runtime_frameworks = obj('RuntimeFrameworks', 'PBXFrameworksBuildPhase', buildActionMask='2147483647', files=[obj('RuntimeBuild' + product, 'PBXBuildFile', productRef=product) for product in runtime_packages], runOnlyForDeploymentPostprocessing='0')
runtime_configs = configs('RuntimeTests', {'PRODUCT_NAME': '$(TARGET_NAME)', 'PRODUCT_BUNDLE_IDENTIFIER': 'ai.frontier.native.runtimetests', 'GENERATE_INFOPLIST_FILE': 'YES', 'CODE_SIGN_STYLE': 'Automatic', 'TARGETED_DEVICE_FAMILY': '1,2', 'TEST_HOST': '$(BUILT_PRODUCTS_DIR)/Frontier.app/Frontier', 'BUNDLE_LOADER': '$(TEST_HOST)', 'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator', 'OTHER_SWIFT_FLAGS': f'$(inherited) -package-name {ROOT.name.lower()}'})
runtime_id = obj('RuntimeTestTarget', 'PBXNativeTarget', buildConfigurationList=runtime_configs, buildPhases=[phase('RuntimeSources', 'PBXSourcesBuildPhase', [files[name] for name in runtime_sources]), runtime_frameworks], buildRules=[], dependencies=[dependency], name='FrontierRuntimeTests', packageProductDependencies=runtime_packages, productName='FrontierRuntimeTests', productReference=runtime_product, productType='com.apple.product-type.bundle.unit-test')
main_group = obj('MainGroup', 'PBXGroup', children=list(files.values()) + [products], sourceTree='<group>')
obj('Project', 'PBXProject', attributes={'BuildIndependentTargetsInParallel': 'YES', 'LastUpgradeCheck': '1600', 'TargetAttributes': {app_id: {'CreatedOnToolsVersion': '16.0'}, test_id: {'CreatedOnToolsVersion': '16.0', 'TestTargetID': app_id}}}, buildConfigurationList=project_configs, compatibilityVersion='Xcode 14.0', developmentRegion='zh-Hans', hasScannedForEncodings='0', knownRegions=['zh-Hans', 'en', 'Base'], mainGroup=main_group, packageReferences=[package], productRefGroup=products, projectDirPath='', projectRoot='', targets=[app_id, test_id, runtime_id])

def render(value, indent=0):
    pad = '\t' * indent
    if isinstance(value, dict):
        return '{\n' + ''.join('\t' * (indent + 1) + json.dumps(k) + ' = ' + render(v, indent + 1) + ';\n' for k, v in value.items()) + pad + '}'
    if isinstance(value, list):
        return '(\n' + ''.join('\t' * (indent + 1) + render(v, indent + 1) + ',\n' for v in value) + pad + ')'
    return json.dumps(str(value), ensure_ascii=False)
PROJECT.mkdir(exist_ok=True)
(PROJECT / 'project.pbxproj').write_text('// !$*UTF8*$!\n' + render({'archiveVersion': '1', 'classes': {}, 'objectVersion': '56', 'objects': OBJECTS, 'rootObject': project_id}) + '\n')
schemes = PROJECT / 'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
ref = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_id}" BuildableName="Frontier.app" BlueprintName="Frontier" ReferencedContainer="container:Frontier.xcodeproj"/>'
test_ref = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_id}" BuildableName="FrontierUITests.xctest" BlueprintName="FrontierUITests" ReferencedContainer="container:Frontier.xcodeproj"/>'
runtime_ref = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{runtime_id}" BuildableName="FrontierRuntimeTests.xctest" BlueprintName="FrontierRuntimeTests" ReferencedContainer="container:Frontier.xcodeproj"/>'
(schemes / 'Frontier.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{runtime_ref}</TestableReference><TestableReference skipped="NO">{test_ref}</TestableReference></Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
info = {'CFBundleDevelopmentRegion': 'zh-Hans', 'CFBundleDisplayName': 'Frontier', 'CFBundleExecutable': '$(EXECUTABLE_NAME)', 'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)', 'CFBundleInfoDictionaryVersion': '6.0', 'CFBundleName': '$(PRODUCT_NAME)', 'CFBundlePackageType': 'APPL', 'CFBundleShortVersionString': '$(MARKETING_VERSION)', 'CFBundleVersion': '$(CURRENT_PROJECT_VERSION)', 'LSRequiresIPhoneOS': True, 'NSAppTransportSecurity': {'NSAllowsLocalNetworking': True, 'NSExceptionDomains': {'127.0.0.1': {'NSExceptionAllowsInsecureHTTPLoads': True, 'NSIncludesSubdomains': False}}}, 'UIApplicationSceneManifest': {'UIApplicationSupportsMultipleScenes': False}, 'UILaunchScreen': {}, 'UISupportedInterfaceOrientations': ['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'], 'UISupportedInterfaceOrientations~ipad': ['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown', 'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'], 'UIRequiredDeviceCapabilities': ['arm64'], 'UIBackgroundModes': ['processing'], 'BGTaskSchedulerPermittedIdentifiers': ['ai.frontier.native.research.active']}
(ROOT / 'App/Info.plist').write_bytes(plistlib.dumps(info, sort_keys=False))
privacy = {'NSPrivacyTracking': False, 'NSPrivacyTrackingDomains': [], 'NSPrivacyCollectedDataTypes': [], 'NSPrivacyAccessedAPITypes': [{'NSPrivacyAccessedAPIType': 'NSPrivacyAccessedAPICategoryFileTimestamp', 'NSPrivacyAccessedAPITypeReasons': ['C617.1']}]}
(ROOT / 'App/PrivacyInfo.xcprivacy').write_bytes(plistlib.dumps(privacy))
print('Generated Frontier.xcodeproj (iPhone + iPad, iOS 17+, native SwiftUI + embedded Codex runtime)')
