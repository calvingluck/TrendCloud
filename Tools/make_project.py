#!/usr/bin/env python3
"""Writes TrendCloud.xcodeproj/project.pbxproj (hand-made, folder-synchronized groups, objectVersion 77).
Targets: TrendCloud (iPhone, iPad, Mac), TrendCloudWidgetExtension (iPhone, iPad, Mac), TrendCloudWatch (watchOS,
embedded in the iPhone app). Run from the repo root: python3 Tools/make_project.py"""
import os

TEAM = "584LH6NX4R"
VERSION = "1"
n = [0]
def nid():
    n[0] += 1
    return "7C10%020X" % n[0]

ids = {k: nid() for k in """project maingroup products appRef widgetRef watchRef
grpApp grpWidget grpWatch grpConfig grpShared
tApp tWidget tWatch
srcApp srcWidget srcWatch fwApp fwWidget fwWatch resApp resWidget resWatch
embedExt embedWatch bfWidget bfWatch bfKitApp bfKitWidget bfKitWatch
proxyWidget proxyWatch depWidget depWatch
pkg prodApp prodWidget prodWatch
cfgProject cfgApp cfgWidget cfgWatch
pD pR aD aR wD wR xD xR""".split()}

common = """ALWAYS_SEARCH_USER_PATHS = NO;
ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
CLANG_ENABLE_MODULES = YES;
CLANG_ENABLE_OBJC_ARC = YES;
DEAD_CODE_STRIPPING = YES;
ENABLE_STRICT_OBJC_MSGSEND = YES;
ENABLE_USER_SCRIPT_SANDBOXING = YES;
GCC_NO_COMMON_BLOCKS = YES;
IPHONEOS_DEPLOYMENT_TARGET = 27.0;
MACOSX_DEPLOYMENT_TARGET = 27.0;
WATCHOS_DEPLOYMENT_TARGET = 27.0;
STRING_CATALOG_GENERATE_SYMBOLS = YES;
SWIFT_VERSION = 6.0;
SWIFT_APPROACHABLE_CONCURRENCY = YES;
SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor;"""
debug = """DEBUG_INFORMATION_FORMAT = dwarf;
ENABLE_TESTABILITY = YES;
GCC_OPTIMIZATION_LEVEL = 0;
ONLY_ACTIVE_ARCH = YES;
SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
SWIFT_OPTIMIZATION_LEVEL = "-Onone";"""
release = """DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
ENABLE_NS_ASSERTIONS = NO;
SWIFT_COMPILATION_MODE = wholemodule;
VALIDATE_PRODUCT = YES;"""

signing = f"""CODE_SIGN_STYLE = Automatic;
CURRENT_PROJECT_VERSION = {VERSION};
DEVELOPMENT_TEAM = {TEAM};
MARKETING_VERSION = 1.0;
GENERATE_INFOPLIST_FILE = YES;
REGISTER_APP_GROUPS = YES;
SWIFT_EMIT_LOC_STRINGS = YES;"""

app = signing + """
CODE_SIGN_ENTITLEMENTS = "Config/TrendCloud-iOS.entitlements";
"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]" = "Config/TrendCloud-macOS.entitlements";
INFOPLIST_FILE = "Config/TrendCloud-Info.plist";
ENABLE_HARDENED_RUNTIME = YES;
ENABLE_PREVIEWS = YES;
INFOPLIST_KEY_CFBundleDisplayName = "Trend Cloud";
INFOPLIST_KEY_LSApplicationCategoryType = "public.app-category.social-networking";
"INFOPLIST_KEY_UIApplicationSceneManifest_Generation[sdk=iphone*]" = YES;
"INFOPLIST_KEY_UILaunchScreen_Generation[sdk=iphone*]" = YES;
INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
LD_RUNPATH_SEARCH_PATHS = "@executable_path/Frameworks";
"LD_RUNPATH_SEARCH_PATHS[sdk=macosx*]" = "@executable_path/../Frameworks";
PRODUCT_BUNDLE_IDENTIFIER = cc.gluck.trendcloud;
PRODUCT_MODULE_NAME = TrendCloud;
PRODUCT_NAME = "Trend Cloud";
SDKROOT = auto;
SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";
SUPPORTS_MACCATALYST = NO;
TARGETED_DEVICE_FAMILY = "1,2";"""

widget = signing + """
CODE_SIGN_ENTITLEMENTS = "Config/TrendCloudWidget-iOS.entitlements";
"CODE_SIGN_ENTITLEMENTS[sdk=macosx*]" = "Config/TrendCloudWidget-macOS.entitlements";
ENABLE_HARDENED_RUNTIME = YES;
INFOPLIST_FILE = "Config/TrendCloudWidget-Info.plist";
INFOPLIST_KEY_CFBundleDisplayName = "Trend Cloud";
LD_RUNPATH_SEARCH_PATHS = (
	"@executable_path/Frameworks",
	"@executable_path/../../Frameworks",
);
"LD_RUNPATH_SEARCH_PATHS[sdk=macosx*]" = (
	"@executable_path/../Frameworks",
	"@executable_path/../../../../Frameworks",
);
PRODUCT_BUNDLE_IDENTIFIER = cc.gluck.trendcloud.widget;
PRODUCT_NAME = "$(TARGET_NAME)";
SDKROOT = auto;
SKIP_INSTALL = YES;
SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx";
SUPPORTS_MACCATALYST = NO;
TARGETED_DEVICE_FAMILY = "1,2";"""

watch = signing + """
CODE_SIGN_ENTITLEMENTS = "Config/TrendCloudWatch.entitlements";
ENABLE_PREVIEWS = YES;
INFOPLIST_KEY_CFBundleDisplayName = "Trend Cloud";
INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown";
INFOPLIST_KEY_WKCompanionAppBundleIdentifier = cc.gluck.trendcloud;
LD_RUNPATH_SEARCH_PATHS = "@executable_path/Frameworks";
PRODUCT_BUNDLE_IDENTIFIER = cc.gluck.trendcloud.watchkitapp;
PRODUCT_NAME = "Trend Cloud";
SDKROOT = watchos;
SKIP_INSTALL = YES;
SUPPORTED_PLATFORMS = "watchos watchsimulator";
TARGETED_DEVICE_FAMILY = 4;"""

def cfg(i, name, settings):
    body = "\n".join("\t\t\t\t" + l for l in settings.split("\n"))
    return f"\t\t{i} /* {name} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{body}\n\t\t\t}};\n\t\t\tname = {name};\n\t\t}};\n"

def cfglist(i, what, d, r):
    return f"""\t\t{i} /* Build configuration list for {what} */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{d} /* Debug */,
\t\t\t\t{r} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
"""

def phase(i, isa, name, files=""):
    return f"""\t\t{i} /* {name} */ = {{
\t\t\tisa = {isa};
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{files}\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
"""

def group(i, path):
    return f"\t\t{i} /* {path} */ = {{\n\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n\t\t\tpath = {path};\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n"

def target(i, name, cfgl, phases, deps, groups, prod, ref, ptype):
    ph = "".join(f"\t\t\t\t{p},\n" for p in phases)
    dp = "".join(f"\t\t\t\t{d} /* PBXTargetDependency */,\n" for d in deps)
    gr = "".join(f"\t\t\t\t{g},\n" for g in groups)
    return f"""\t\t{i} /* {name} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {cfgl};
\t\t\tbuildPhases = (
{ph}\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
{dp}\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
{gr}\t\t\t);
\t\t\tname = {name};
\t\t\tpackageProductDependencies = (
\t\t\t\t{prod} /* TrendsKit */,
\t\t\t);
\t\t\tproductName = {name};
\t\t\tproductReference = {ref};
\t\t\tproductType = "{ptype}";
\t\t}};
"""

I = ids
out = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 77;
\tobjects = {{

/* Begin PBXBuildFile section */
\t\t{I['bfWidget']} /* TrendCloudWidgetExtension.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {I['widgetRef']}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};
\t\t{I['bfWatch']} /* Trend Cloud.app in Embed Watch Content */ = {{isa = PBXBuildFile; fileRef = {I['watchRef']}; platformFilters = (ios, ); settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};
\t\t{I['bfKitApp']} /* TrendsKit in Frameworks */ = {{isa = PBXBuildFile; productRef = {I['prodApp']}; }};
\t\t{I['bfKitWidget']} /* TrendsKit in Frameworks */ = {{isa = PBXBuildFile; productRef = {I['prodWidget']}; }};
\t\t{I['bfKitWatch']} /* TrendsKit in Frameworks */ = {{isa = PBXBuildFile; productRef = {I['prodWatch']}; }};
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{I['proxyWidget']} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I['project']} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I['tWidget']};
\t\t\tremoteInfo = TrendCloudWidgetExtension;
\t\t}};
\t\t{I['proxyWatch']} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {I['project']} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {I['tWatch']};
\t\t\tremoteInfo = TrendCloudWatch;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
\t\t{I['embedExt']} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{I['bfWidget']} /* TrendCloudWidgetExtension.appex in Embed Foundation Extensions */,
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{I['embedWatch']} /* Embed Watch Content */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "$(CONTENTS_FOLDER_PATH)/Watch";
\t\t\tdstSubfolderSpec = 16;
\t\t\tfiles = (
\t\t\t\t{I['bfWatch']} /* Trend Cloud.app in Embed Watch Content */,
\t\t\t);
\t\t\tname = "Embed Watch Content";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
\t\t{I['appRef']} /* Trend Cloud.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "Trend Cloud.app"; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I['widgetRef']} /* TrendCloudWidgetExtension.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = TrendCloudWidgetExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{I['watchRef']} /* Trend Cloud.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "Trend Cloud.app"; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
{group(I['grpApp'], 'App')}{group(I['grpWidget'], 'Widget')}{group(I['grpWatch'], 'Watch')}{group(I['grpShared'], 'Shared')}{group(I['grpConfig'], 'Config')}/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXFrameworksBuildPhase section */
{phase(I['fwApp'], 'PBXFrameworksBuildPhase', 'Frameworks', f"\t\t\t\t{I['bfKitApp']} /* TrendsKit in Frameworks */,\n")}{phase(I['fwWidget'], 'PBXFrameworksBuildPhase', 'Frameworks', f"\t\t\t\t{I['bfKitWidget']} /* TrendsKit in Frameworks */,\n")}{phase(I['fwWatch'], 'PBXFrameworksBuildPhase', 'Frameworks', f"\t\t\t\t{I['bfKitWatch']} /* TrendsKit in Frameworks */,\n")}/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{I['maingroup']} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I['grpApp']} /* App */,
\t\t\t\t{I['grpWidget']} /* Widget */,
\t\t\t\t{I['grpWatch']} /* Watch */,
\t\t\t\t{I['grpShared']} /* Shared */,
\t\t\t\t{I['grpConfig']} /* Config */,
\t\t\t\t{I['products']} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{I['products']} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{I['appRef']} /* Trend Cloud.app */,
\t\t\t\t{I['widgetRef']} /* TrendCloudWidgetExtension.appex */,
\t\t\t\t{I['watchRef']} /* Trend Cloud.app */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
{target(I['tApp'], 'TrendCloud', I['cfgApp'], [I['srcApp'], I['fwApp'], I['resApp'], I['embedExt'], I['embedWatch']], [I['depWidget'], I['depWatch']], [I['grpApp'], I['grpShared']], I['prodApp'], I['appRef'], 'com.apple.product-type.application')}{target(I['tWidget'], 'TrendCloudWidgetExtension', I['cfgWidget'], [I['srcWidget'], I['fwWidget'], I['resWidget']], [], [I['grpWidget'], I['grpShared']], I['prodWidget'], I['widgetRef'], 'com.apple.product-type.app-extension')}{target(I['tWatch'], 'TrendCloudWatch', I['cfgWatch'], [I['srcWatch'], I['fwWatch'], I['resWatch']], [], [I['grpWatch'], I['grpShared']], I['prodWatch'], I['watchRef'], 'com.apple.product-type.application')}/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{I['project']} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 2720;
\t\t\t\tLastUpgradeCheck = 2720;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{I['tApp']} = {{ CreatedOnToolsVersion = 27.2; }};
\t\t\t\t\t{I['tWidget']} = {{ CreatedOnToolsVersion = 27.2; }};
\t\t\t\t\t{I['tWatch']} = {{ CreatedOnToolsVersion = 27.2; }};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {I['cfgProject']};
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {I['maingroup']};
\t\t\tminimizedProjectReferenceProxies = 1;
\t\t\tpackageReferences = (
\t\t\t\t{I['pkg']} /* XCLocalSwiftPackageReference "Packages/TrendsKit" */,
\t\t\t);
\t\t\tpreferredProjectObjectVersion = 77;
\t\t\tproductRefGroup = {I['products']} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{I['tApp']} /* TrendCloud */,
\t\t\t\t{I['tWidget']} /* TrendCloudWidgetExtension */,
\t\t\t\t{I['tWatch']} /* TrendCloudWatch */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
{phase(I['resApp'], 'PBXResourcesBuildPhase', 'Resources')}{phase(I['resWidget'], 'PBXResourcesBuildPhase', 'Resources')}{phase(I['resWatch'], 'PBXResourcesBuildPhase', 'Resources')}/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
{phase(I['srcApp'], 'PBXSourcesBuildPhase', 'Sources')}{phase(I['srcWidget'], 'PBXSourcesBuildPhase', 'Sources')}{phase(I['srcWatch'], 'PBXSourcesBuildPhase', 'Sources')}/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{I['depWidget']} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {I['tWidget']} /* TrendCloudWidgetExtension */;
\t\t\ttargetProxy = {I['proxyWidget']} /* PBXContainerItemProxy */;
\t\t}};
\t\t{I['depWatch']} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\tplatformFilters = (
\t\t\t\tios,
\t\t\t);
\t\t\ttarget = {I['tWatch']} /* TrendCloudWatch */;
\t\t\ttargetProxy = {I['proxyWatch']} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{cfg(I['pD'], 'Debug', common + chr(10) + debug)}{cfg(I['pR'], 'Release', common + chr(10) + release)}{cfg(I['aD'], 'Debug', app)}{cfg(I['aR'], 'Release', app)}{cfg(I['wD'], 'Debug', widget)}{cfg(I['wR'], 'Release', widget)}{cfg(I['xD'], 'Debug', watch)}{cfg(I['xR'], 'Release', watch)}/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{cfglist(I['cfgProject'], 'PBXProject "TrendCloud"', I['pD'], I['pR'])}{cfglist(I['cfgApp'], 'PBXNativeTarget "TrendCloud"', I['aD'], I['aR'])}{cfglist(I['cfgWidget'], 'PBXNativeTarget "TrendCloudWidgetExtension"', I['wD'], I['wR'])}{cfglist(I['cfgWatch'], 'PBXNativeTarget "TrendCloudWatch"', I['xD'], I['xR'])}/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
\t\t{I['pkg']} /* XCLocalSwiftPackageReference "Packages/TrendsKit" */ = {{
\t\t\tisa = XCLocalSwiftPackageReference;
\t\t\trelativePath = Packages/TrendsKit;
\t\t}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
""" + "".join(f"""\t\t{I[p]} /* TrendsKit */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tproductName = TrendsKit;
\t\t}};
""" for p in ['prodApp', 'prodWidget', 'prodWatch']) + f"""/* End XCSwiftPackageProductDependency section */
\t}};
\trootObject = {I['project']} /* Project object */;
}}
"""
os.makedirs("TrendCloud.xcodeproj", exist_ok=True)
open("TrendCloud.xcodeproj/project.pbxproj", "w").write(out)
print("wrote TrendCloud.xcodeproj")
