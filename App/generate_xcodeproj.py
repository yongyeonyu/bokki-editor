#!/usr/bin/env python3
"""Generates App/BOKKI.xcodeproj (folder-synchronized Sources/, local package ".." providing BOKKICore)."""
import os

NAME = "BOKKI"; BUNDLE_ID = "com.bokki.editor"
PHOTO_USAGE = "BOKKI Editor reads videos from your library so you can cut them, and saves your edited video back as a new item. Your originals are never changed."
PHOTO_ADD_USAGE = "BOKKI Editor saves the videos you export to your photo library as new items."
I = dict(build_core="A00000000000000000000001", ref_app="A00000000000000000000002", group_sources="A00000000000000000000003",
         phase_frameworks="A00000000000000000000004", group_main="A00000000000000000000005", group_products="A00000000000000000000006",
         target="A00000000000000000000007", project="A00000000000000000000008", phase_resources="A00000000000000000000009",
         phase_sources="A0000000000000000000000A", cfg_proj_debug="A0000000000000000000000B", cfg_proj_release="A0000000000000000000000C",
         cfg_tgt_debug="A0000000000000000000000D", cfg_tgt_release="A0000000000000000000000E", list_proj="A0000000000000000000000F",
         list_tgt="A00000000000000000000010", pkg_ref="A00000000000000000000011", pkg_dep="A00000000000000000000012")

common = {"IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SDKROOT": "iphoneos", "ALWAYS_SEARCH_USER_PATHS": "NO", "SWIFT_VERSION": "5.0",
          "CLANG_ENABLE_MODULES": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES", "GCC_C_LANGUAGE_STANDARD": "gnu17"}
proj_debug = dict(common, ONLY_ACTIVE_ARCH="YES", SWIFT_OPTIMIZATION_LEVEL='"-Onone"', SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG", GCC_OPTIMIZATION_LEVEL="0", DEBUG_INFORMATION_FORMAT="dwarf")
proj_release = dict(common, SWIFT_COMPILATION_MODE="wholemodule", VALIDATE_PRODUCT="YES", DEBUG_INFORMATION_FORMAT='"dwarf-with-dsym"')
target = {"PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID, "PRODUCT_NAME": '"$(TARGET_NAME)"', "GENERATE_INFOPLIST_FILE": "YES",
          "INFOPLIST_KEY_CFBundleDisplayName": '"BOKKI Editor"', "INFOPLIST_KEY_NSPhotoLibraryUsageDescription": '"%s"' % PHOTO_USAGE,
          "INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription": '"%s"' % PHOTO_ADD_USAGE, "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": "NO",
          "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.photography"',
          "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES", "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
          "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait", "INFOPLIST_KEY_UIUserInterfaceStyle": "Automatic",
          "MARKETING_VERSION": "0.1", "CURRENT_PROJECT_VERSION": "1", "TARGETED_DEVICE_FAMILY": "1", "CODE_SIGN_STYLE": "Automatic",
          "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"', "SWIFT_EMIT_LOC_STRINGS": "YES", "ENABLE_PREVIEWS": "YES"}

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
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{I["ref_app"]} /* {NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }};
/* End PBXFileReference section */

/* Begin PBXFileSystemSynchronizedRootGroup section */
		{I["group_sources"]} /* Sources */ = {{isa = PBXFileSystemSynchronizedRootGroup; path = Sources; sourceTree = "<group>"; }};
/* End PBXFileSystemSynchronizedRootGroup section */

/* Begin PBXFrameworksBuildPhase section */
		{I["phase_frameworks"]} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{I["build_core"]} /* BOKKICore in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{I["group_main"]} = {{
			isa = PBXGroup;
			children = (
				{I["group_sources"]} /* Sources */,
				{I["group_products"]} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{I["group_products"]} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{I["ref_app"]} /* {NAME}.app */,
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
			);
			productName = {NAME};
			productReference = {I["ref_app"]} /* {NAME}.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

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
			);
			productRefGroup = {I["group_products"]} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{I["target"]} /* {NAME} */,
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
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{I["phase_sources"]} /* Sources */ = {{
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
			buildSettings = {{
{settings(target, "				")}			}};
			name = Debug;
		}};
		{I["cfg_tgt_release"]} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings(target, "				")}			}};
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
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		{I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = "..";
		}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{I["pkg_dep"]} /* BOKKICore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {I["pkg_ref"]} /* XCLocalSwiftPackageReference ".." */;
			productName = BOKKICore;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {I["project"]} /* Project object */;
}}
'''
os.makedirs(f"{NAME}.xcodeproj", exist_ok=True)
open(f"{NAME}.xcodeproj/project.pbxproj", "w").write(out)
print("wrote", f"{NAME}.xcodeproj/project.pbxproj")
