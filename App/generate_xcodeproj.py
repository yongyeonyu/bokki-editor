#!/usr/bin/env python3
"""Generates App/BOKKI.xcodeproj (folder-synchronized Sources/, local package ".." providing BOKKICore)."""
import os

# Everything below is written to relative paths, so anchor them to this file rather than to wherever
# the script was started from. Running it from the repo root used to write a second BOKKI.xcodeproj
# there and leave App/BOKKI.xcodeproj untouched — the archive then carried the old build number.
os.chdir(os.path.dirname(os.path.abspath(__file__)))

NAME = "BOKKI"; BUNDLE_ID = "com.bokki.editor"
PHOTO_USAGE = "BOKKI Editor reads videos from your library so you can cut them, and saves your edited video back as a new item. Your originals are never changed."
PHOTO_ADD_USAGE = "BOKKI Editor saves the videos you export to your photo library as new items."
I = dict(build_agent="A00000000000000000000F03", pkg_dep_agent="A00000000000000000000F04", build_core="A00000000000000000000001", ref_app="A00000000000000000000002", group_sources="A00000000000000000000003",
         phase_frameworks="A00000000000000000000004", group_main="A00000000000000000000005", group_products="A00000000000000000000006",
         target="A00000000000000000000007", project="A00000000000000000000008", phase_resources="A00000000000000000000009",
         phase_sources="A0000000000000000000000A", cfg_proj_debug="A0000000000000000000000B", cfg_proj_release="A0000000000000000000000C",
         cfg_tgt_debug="A0000000000000000000000D", cfg_tgt_release="A0000000000000000000000E", list_proj="A0000000000000000000000F",
         list_tgt="A00000000000000000000010", pkg_ref="A00000000000000000000011", pkg_dep="A00000000000000000000012", build_verify="A00000000000000000000F01", pkg_dep_verify="A00000000000000000000F02",
         ref_uitests="A00000000000000000000013", group_uitests="A00000000000000000000014", phase_ui_sources="A00000000000000000000015",
         phase_ui_frameworks="A00000000000000000000016", phase_ui_resources="A00000000000000000000017", target_ui="A00000000000000000000018",
         cfg_ui_debug="A00000000000000000000019", cfg_ui_release="A0000000000000000000001A", list_ui="A0000000000000000000001B",
         proxy_ui="A0000000000000000000001C", dep_ui="A0000000000000000000001D",
         ref_bridge="A00000000000000000000020", build_bridge="A00000000000000000000021", group_vendor="A00000000000000000000022",
         pkg_posthog="A00000000000000000000030", dep_posthog="A00000000000000000000031", build_posthog="A00000000000000000000032",
         ref_posthog_cfg="A00000000000000000000033", group_config="A00000000000000000000034")

# PostHog (anonymous usage events, owner 2026-12-08/09; App/README.md "분석"): the SDK is linked into the app target only,
# never the UI tests or the package's CLI tools. The project token is not in the repo: Config/PostHog.xcconfig is the
# app target's base configuration and includes the git-ignored Config/PostHog.local.xcconfig, where the owner puts it.
# With no token the app never starts the SDK.
POSTHOG_URL = "https://github.com/PostHog/posthog-ios.git"; POSTHOG_MIN = "3.97.2"

# iOS 18 rather than 17: BOKKICore now depends on the shared .finalier format kit, whose manifest floors at iOS 18.
# Nothing in the app needed 18 by itself, and 1.0 has not shipped, so no existing install is left behind.
common = {"IPHONEOS_DEPLOYMENT_TARGET": "18.0", "SDKROOT": "iphoneos", "ALWAYS_SEARCH_USER_PATHS": "NO", "SWIFT_VERSION": "5.0",
          "CLANG_ENABLE_MODULES": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES", "GCC_C_LANGUAGE_STANDARD": "gnu17"}
proj_debug = dict(common, ONLY_ACTIVE_ARCH="YES", SWIFT_OPTIMIZATION_LEVEL='"-Onone"', SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG", GCC_OPTIMIZATION_LEVEL="0", DEBUG_INFORMATION_FORMAT="dwarf")
proj_release = dict(common, SWIFT_COMPILATION_MODE="wholemodule", VALIDATE_PRODUCT="YES", DEBUG_INFORMATION_FORMAT='"dwarf-with-dsym"')
target = {"PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID, "PRODUCT_NAME": '"$(TARGET_NAME)"', "GENERATE_INFOPLIST_FILE": "YES",
          "INFOPLIST_KEY_CFBundleDisplayName": '"BOKKI Editor"', "INFOPLIST_KEY_NSPhotoLibraryUsageDescription": '"%s"' % PHOTO_USAGE,
          "INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription": '"%s"' % PHOTO_ADD_USAGE, "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": "NO",
          "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor", "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.photography"',
          "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES", "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
          "INFOPLIST_KEY_UISupportedInterfaceOrientations": '"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"', "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": '"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"', "INFOPLIST_KEY_UIUserInterfaceStyle": "Automatic",
          "MARKETING_VERSION": "1.0.1", "CURRENT_PROJECT_VERSION": "103", "TARGETED_DEVICE_FAMILY": '"1,2"', "CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": "4FWG8XXYM7",
          "CODE_SIGN_ENTITLEMENTS": "BOKKI.entitlements", "INFOPLIST_FILE": "Info-extra.plist",
          "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"', "SWIFT_EMIT_LOC_STRINGS": "YES", "ENABLE_PREVIEWS": "YES"}

# keys that exist only in Debug builds (test tools that record a slow-motion clip); never shipped
debug_only = {"INFOPLIST_KEY_NSCameraUsageDescription": '"Debug builds only: records a test slow-motion video."', "INFOPLIST_KEY_NSMicrophoneUsageDescription": '"Debug builds only: records a test slow-motion video."'}
ui_target = {"PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".uitests", "PRODUCT_NAME": '"$(TARGET_NAME)"', "GENERATE_INFOPLIST_FILE": "YES",
             "TEST_TARGET_NAME": NAME, "TARGETED_DEVICE_FAMILY": '"1,2"', "CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": "4FWG8XXYM7", "SWIFT_EMIT_LOC_STRINGS": "NO",
             "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @loader_path/Frameworks"'}

# Keep the 1.0.1 store submission iPhone-only. Debug and later builds retain iPad.
release_target = target.copy()
if target["CURRENT_PROJECT_VERSION"] == "103":
    release_target["TARGETED_DEVICE_FAMILY"] = "1"

def settings(d, indent):
    return "".join(f"{indent}{k} = {v};\n" for k, v in sorted(d.items()))

out = f'''// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 77;
	objects = {{

/* Begin PBXBuildFile section */
		{I["build_core"]} /* BOKKICore in Frameworks */ = {{isa = PBXBuildFile; productRef = {I["pkg_dep"]} /* BOKKICore */; }};
		{I["build_agent"]} /* EditorAgent in Frameworks */ = {{isa = PBXBuildFile; productRef = {I["pkg_dep_agent"]} /* EditorAgent */; }};
		{I["build_verify"]} /* BOKKIVerifyKit in Frameworks */ = {{isa = PBXBuildFile; productRef = {I["pkg_dep_verify"]} /* BOKKIVerifyKit */; }};
		{I["build_bridge"]} /* TaptionFFmpegDecodeBridge.xcframework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {I["ref_bridge"]} /* TaptionFFmpegDecodeBridge.xcframework */; }};
		{I["build_posthog"]} /* PostHog in Frameworks */ = {{isa = PBXBuildFile; productRef = {I["dep_posthog"]} /* PostHog */; }};
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{I["ref_bridge"]} /* TaptionFFmpegDecodeBridge.xcframework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.xcframework; name = TaptionFFmpegDecodeBridge.xcframework; path = "../Vendor/FFmpegLGPLDecodeBridge/TaptionFFmpegDecodeBridge.xcframework"; sourceTree = "<group>"; }};
		{I["ref_posthog_cfg"]} /* PostHog.xcconfig */ = {{isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = PostHog.xcconfig; sourceTree = "<group>"; }};
		{I["ref_app"]} /* {NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }};
		{I["ref_uitests"]} /* BOKKIUITests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = BOKKIUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
		{I["group_sources"]} /* Sources */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = Sources; sourceTree = "<group>"; }};
		{I["group_uitests"]} /* UITests */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = UITests; sourceTree = "<group>"; }};
/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXFrameworksBuildPhase section */
		{I["phase_frameworks"]} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{I["build_core"]} /* BOKKICore in Frameworks */,
				{I["build_agent"]} /* EditorAgent in Frameworks */,
				{I["build_verify"]} /* BOKKIVerifyKit in Frameworks */,
				{I["build_bridge"]} /* TaptionFFmpegDecodeBridge.xcframework in Frameworks */,
				{I["build_posthog"]} /* PostHog in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{I["phase_ui_frameworks"]} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{I["group_main"]} = {{
			isa = PBXGroup;
			children = (
				{I["group_sources"]} /* Sources */,
				{I["group_uitests"]} /* UITests */,
				{I["group_vendor"]} /* Vendor */,
				{I["group_config"]} /* Config */,
				{I["group_products"]} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{I["group_config"]} /* Config */ = {{
			isa = PBXGroup;
			children = (
				{I["ref_posthog_cfg"]} /* PostHog.xcconfig */,
			);
			path = Config;
			sourceTree = "<group>";
		}};
		{I["group_vendor"]} /* Vendor */ = {{
			isa = PBXGroup;
			children = (
				{I["ref_bridge"]} /* TaptionFFmpegDecodeBridge.xcframework */,
			);
			name = Vendor;
			sourceTree = "<group>";
		}};
		{I["group_products"]} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{I["ref_app"]} /* {NAME}.app */,
				{I["ref_uitests"]} /* BOKKIUITests.xctest */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{I["target"]} /* {NAME} */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {I["list_tgt"]};
			buildPhases = (
				{I["phase_sources"]} /* Sources */,
				{I["phase_frameworks"]} /* Frameworks */,
				{I["phase_resources"]} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			fileSystemSynchronizedGroups = (
				{I["group_sources"]} /* Sources */,
			);
			name = {NAME};
			packageProductDependencies = (
				{I["pkg_dep"]} /* BOKKICore */,
				{I["pkg_dep_agent"]} /* EditorAgent */,
				{I["pkg_dep_verify"]} /* BOKKIVerifyKit */,
				{I["dep_posthog"]} /* PostHog */,
			);
			productName = {NAME};
			productReference = {I["ref_app"]} /* {NAME}.app */;
			productType = "com.apple.product-type.application";
		}};
		{I["target_ui"]} /* BOKKIUITests */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {I["list_ui"]};
			buildPhases = (
				{I["phase_ui_sources"]} /* Sources */,
				{I["phase_ui_frameworks"]} /* Frameworks */,
				{I["phase_ui_resources"]} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
				{I["dep_ui"]} /* PBXTargetDependency */,
			);
			fileSystemSynchronizedGroups = (
				{I["group_uitests"]} /* UITests */,
			);
			name = BOKKIUITests;
			productName = BOKKIUITests;
			productReference = {I["ref_uitests"]} /* BOKKIUITests.xctest */;
			productType = "com.apple.product-type.bundle.ui-testing";
		}};
/* End PBXNativeTarget section */

/* Begin PBXContainerItemProxy section */
		{I["proxy_ui"]} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {I["project"]} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {I["target"]};
			remoteInfo = {NAME};
		}};
/* End PBXContainerItemProxy section */

/* Begin PBXTargetDependency section */
		{I["dep_ui"]} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {I["target"]} /* {NAME} */;
			targetProxy = {I["proxy_ui"]} /* PBXContainerItemProxy */;
		}};
/* End PBXTargetDependency section */

/* Begin PBXProject section */
		{I["project"]} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 2700;
				LastUpgradeCheck = 2700;
			}};
			buildConfigurationList = {I["list_proj"]};
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				ko,
				Base,
			);
			mainGroup = {I["group_main"]};
			minimizedProjectReferenceProxies = 1;
			packageReferences = (
				{I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */,
				{I["pkg_posthog"]} /* XCRemoteSwiftPackageReference "posthog-ios" */,
			);
			productRefGroup = {I["group_products"]} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{I["target"]} /* {NAME} */,
				{I["target_ui"]} /* BOKKIUITests */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{I["phase_resources"]} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{I["phase_ui_resources"]} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{I["phase_sources"]} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
		{I["phase_ui_sources"]} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{I["cfg_proj_debug"]} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings(proj_debug, "				")}			}};
			name = Debug;
		}};
		{I["cfg_proj_release"]} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings(proj_release, "				")}			}};
			name = Release;
		}};
		{I["cfg_tgt_debug"]} /* Debug */ = {{
			isa = XCBuildConfiguration;
			baseConfigurationReference = {I["ref_posthog_cfg"]} /* PostHog.xcconfig */;
			buildSettings = {{
{settings({**target, **debug_only}, "				")}			}};
			name = Debug;
		}};
		{I["cfg_tgt_release"]} /* Release */ = {{
			isa = XCBuildConfiguration;
			baseConfigurationReference = {I["ref_posthog_cfg"]} /* PostHog.xcconfig */;
			buildSettings = {{
{settings(release_target, "				")}			}};
			name = Release;
		}};
		{I["cfg_ui_debug"]} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings(ui_target, "				")}			}};
			name = Debug;
		}};
		{I["cfg_ui_release"]} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings(ui_target, "				")}			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{I["list_proj"]} /* Build configuration list for PBXProject "{NAME}" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{I["cfg_proj_debug"]} /* Debug */,
				{I["cfg_proj_release"]} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{I["list_tgt"]} /* Build configuration list for PBXNativeTarget "{NAME}" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{I["cfg_tgt_debug"]} /* Debug */,
				{I["cfg_tgt_release"]} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{I["list_ui"]} /* Build configuration list for PBXNativeTarget "BOKKIUITests" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{I["cfg_ui_debug"]} /* Debug */,
				{I["cfg_ui_release"]} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		{I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = "..";
		}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCRemoteSwiftPackageReference section */
		{I["pkg_posthog"]} /* XCRemoteSwiftPackageReference "posthog-ios" */ = {{
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = "{POSTHOG_URL}";
			requirement = {{
				kind = upToNextMajorVersion;
				minimumVersion = {POSTHOG_MIN};
			}};
		}};
/* End XCRemoteSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{I["pkg_dep"]} /* BOKKICore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */;
			productName = BOKKICore;
		}};
		{I["pkg_dep_agent"]} /* EditorAgent */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */;
			productName = EditorAgent;
		}};
		{I["pkg_dep_verify"]} /* BOKKIVerifyKit */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */;
			productName = BOKKIVerifyKit;
		}};
		{I["dep_posthog"]} /* PostHog */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {I["pkg_posthog"]} /* XCRemoteSwiftPackageReference "posthog-ios" */;
			productName = PostHog;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {I["project"]} /* Project object */;
}}
'''
os.makedirs(f"{NAME}.xcodeproj", exist_ok=True)
open(f"{NAME}.xcodeproj/project.pbxproj", "w").write(out)
print("wrote", f"{NAME}.xcodeproj/project.pbxproj")


# Shared scheme: build the app, run the UI tests from the Test action.
scheme_dir = f"{NAME}.xcodeproj/xcshareddata/xcschemes"
os.makedirs(scheme_dir, exist_ok=True)
def ref(ident, product, name):
    return f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{ident}" BuildableName = "{product}" BlueprintName = "{name}" ReferencedContainer = "container:{NAME}.xcodeproj"></BuildableReference>'
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2700" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref(I["target"], NAME + ".app", NAME)}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference skipped = "NO" parallelizable = "NO">
            {ref(I["target_ui"], "BOKKIUITests.xctest", "BOKKIUITests")}
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref(I["target"], NAME + ".app", NAME)}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES"></ProfileAction>
   <AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
'''
open(f"{scheme_dir}/{NAME}.xcscheme", "w").write(scheme)
print("wrote shared scheme")
