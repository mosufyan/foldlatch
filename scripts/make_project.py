"""Writes Foldlatch.xcodeproj. Folders are synchronized, so new source files need no project edits."""
import pathlib, itertools
root = pathlib.Path(__file__).resolve().parent.parent
n = itertools.count(1); ids = {}
def i(k): return ids.setdefault(k, "4855534846%014X" % next(n)) 
objs = []
def o(k, body): objs.append(f"\t\t{i(k)} = {{{body}}};")
def lst(*ks): return "(" + ",".join(i(k) for k in ks) + ",)"
def st(d): return "{" + "".join(f'"{k}" = "{v}";' for k, v in d.items()) + "}"
T = [("Foldlatch", "com.apple.product-type.application", "app", "wrapper.application", ["Foldlatch", "Shared", "Core"]),
     ("FoldlatchAutoFill", "com.apple.product-type.app-extension", "appex", "wrapper.app-extension", ["FoldlatchAutoFill", "Core"]),
     ("FoldlatchWidgets", "com.apple.product-type.app-extension", "appex", "wrapper.app-extension", ["FoldlatchWidgets", "Shared"]),
     ("FoldlatchTests", "com.apple.product-type.bundle.unit-test", "xctest", "wrapper.cfbundle", ["FoldlatchTests"]),
     ("FoldlatchUITests", "com.apple.product-type.bundle.ui-testing", "xctest", "wrapper.cfbundle", ["FoldlatchUITests"])]
for f in ["Foldlatch", "Shared", "Core", "FoldlatchAutoFill", "FoldlatchWidgets", "FoldlatchTests", "FoldlatchUITests"]:
    o("g" + f, f'isa = PBXFileSystemSynchronizedRootGroup; path = {f}; sourceTree = "<group>";')
o("cfg", 'isa = PBXFileReference; lastKnownFileType = folder; path = Config; sourceTree = "<group>";')
o("prods", 'isa = PBXGroup; children = ' + lst(*["p" + t[0] for t in T]) + '; name = Products; sourceTree = "<group>";')
o("main", 'isa = PBXGroup; children = ' + lst("gFoldlatch", "gShared", "gCore", "gFoldlatchAutoFill", "gFoldlatchWidgets", "gFoldlatchTests", "gFoldlatchUITests", "cfg", "prods") + '; sourceTree = "<group>";')
base = {"MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1", "SWIFT_VERSION": "5.0", "IPHONEOS_DEPLOYMENT_TARGET": "26.0", "SDKROOT": "iphoneos",
        "TARGETED_DEVICE_FAMILY": "1,2", "CODE_SIGN_STYLE": "Automatic", "GENERATE_INFOPLIST_FILE": "YES", "CLANG_ENABLE_MODULES": "YES", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "SWIFT_EMIT_LOC_STRINGS": "YES", "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks", "PRODUCT_NAME": "$(TARGET_NAME)"}
K = "INFOPLIST_KEY_"
S = {"Foldlatch": {"PRODUCT_BUNDLE_IDENTIFIER": "com.foldlatch.app", "INFOPLIST_FILE": "Config/App-Info.plist", "CODE_SIGN_ENTITLEMENTS": "Config/Foldlatch.entitlements", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
      "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES": "IconSums IconNotes IconTimer", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor", K + "UILaunchScreen_Generation": "YES",
      K + "LSApplicationCategoryType": "public.app-category.photography", K + "ITSAppUsesNonExemptEncryption": "NO",
      K + "UISupportedInterfaceOrientations_iPad": "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
      K + "UISupportedInterfaceOrientations_iPhone": "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
      K + "NSFaceIDUsageDescription": "Foldlatch uses Face ID to open your vault.",
      K + "NSCameraUsageDescription": "Foldlatch uses the camera to take photos and videos straight into your vault, to scan documents, cards and QR codes, and, if you turn it on, to photograph failed unlock attempts.",
      K + "NSMicrophoneUsageDescription": "Foldlatch records sound when you film a video into your vault, make a voice note, send a voice message in a chat or record your voice for a clip.",
      K + "NSPhotoLibraryUsageDescription": "Foldlatch needs access to remove originals from Photos after you import them.",
      K + "NSPhotoLibraryAddUsageDescription": "Foldlatch saves the items you export to Photos."},
     "FoldlatchWidgets": {"PRODUCT_BUNDLE_IDENTIFIER": "com.foldlatch.app.widgets", "INFOPLIST_FILE": "Config/Widgets-Info.plist", K + "CFBundleDisplayName": "Foldlatch", "SKIP_INSTALL": "YES", "APPLICATION_EXTENSION_API_ONLY": "YES"},
     "FoldlatchAutoFill": {"PRODUCT_BUNDLE_IDENTIFIER": "com.foldlatch.app.autofill", "INFOPLIST_FILE": "Config/AutoFill-Info.plist", "CODE_SIGN_ENTITLEMENTS": "Config/Foldlatch.entitlements", K + "CFBundleDisplayName": "Foldlatch", K + "NSFaceIDUsageDescription": "Foldlatch uses Face ID before filling in a password.", "SKIP_INSTALL": "YES", "APPLICATION_EXTENSION_API_ONLY": "YES"},
     "FoldlatchTests": {"PRODUCT_BUNDLE_IDENTIFIER": "com.foldlatch.app.tests", "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/Foldlatch.app/Foldlatch", "BUNDLE_LOADER": "$(TEST_HOST)"},
     "FoldlatchUITests": {"PRODUCT_BUNDLE_IDENTIFIER": "com.foldlatch.app.uitests", "TEST_TARGET_NAME": "Foldlatch"}}
def configs(k, common):
    for c in ("Debug", "Release"):
        d = dict(common)
        if k == "proj": d.update({"SWIFT_OPTIMIZATION_LEVEL": "-Onone", "ONLY_ACTIVE_ARCH": "YES", "ENABLE_TESTABILITY": "YES", "DEBUG_INFORMATION_FORMAT": "dwarf", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG"} if c == "Debug" else {"SWIFT_COMPILATION_MODE": "wholemodule", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "VALIDATE_PRODUCT": "YES"})
        o(k + c, f"isa = XCBuildConfiguration; buildSettings = {st(d)}; name = {c};")
    o(k + "L", "isa = XCConfigurationList; buildConfigurations = " + lst(k + "Debug", k + "Release") + "; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
configs("proj", base)
o("embedF", f'isa = PBXBuildFile; fileRef = {i("pFoldlatchWidgets")}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy,);}};')
o("embedF2", f'isa = PBXBuildFile; fileRef = {i("pFoldlatchAutoFill")}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy,);}};')
o("embed", f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = {lst("embedF", "embedF2")}; name = "Embed Extensions"; runOnlyForDeploymentPostprocessing = 0;')
for a, b in (("Foldlatch", "FoldlatchWidgets"), ("Foldlatch2", "FoldlatchAutoFill"), ("FoldlatchTests", "Foldlatch"), ("FoldlatchUITests", "Foldlatch")):
    o("x" + a, f'isa = PBXContainerItemProxy; containerPortal = {i("project")}; proxyType = 1; remoteGlobalIDString = {i("t" + b)}; remoteInfo = {b};')
    o("d" + a, f'isa = PBXTargetDependency; target = {i("t" + b)}; targetProxy = {i("x" + a)};')
for name, kind, ext, ft, groups in T:
    o("p" + name, f'isa = PBXFileReference; explicitFileType = "{ft}"; includeInIndex = 0; path = {name}.{ext}; sourceTree = BUILT_PRODUCTS_DIR;')
    for ph, isa in (("s", "PBXSourcesBuildPhase"), ("f", "PBXFrameworksBuildPhase"), ("r", "PBXResourcesBuildPhase")):
        o(ph + "ph" + name, f"isa = {isa}; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;")
    configs(name, S[name])
    phases = [p + "ph" + name for p in "sfr"] + (["embed"] if name == "Foldlatch" else [])
    deps = lst("dFoldlatch", "dFoldlatch2") if name == "Foldlatch" else lst("d" + name) if name.endswith("Tests") else "()"
    o("t" + name, f'isa = PBXNativeTarget; buildConfigurationList = {i(name + "L")}; buildPhases = {lst(*phases)}; buildRules = (); dependencies = {deps}; fileSystemSynchronizedGroups = {lst(*["g" + g for g in groups])}; name = {name}; productName = {name}; productReference = {i("p" + name)}; productType = "{kind}";')
o("project", f'isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 2700; TargetAttributes = {{{i("tFoldlatchTests")} = {{TestTargetID = {i("tFoldlatch")};}}; {i("tFoldlatchUITests")} = {{TestTargetID = {i("tFoldlatch")};}};}};}}; buildConfigurationList = {i("projL")}; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base); mainGroup = {i("main")}; preferredProjectObjectVersion = 77; productRefGroup = {i("prods")}; projectDirPath = ""; projectRoot = ""; targets = {lst(*["t" + t[0] for t in T])};')
(root / "Foldlatch.xcodeproj/project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 77;\n\tobjects = {\n" + "\n".join(objs) + f'\n\t}};\n\trootObject = {i("project")};\n}}\n')
def ref(t, e): return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{i("t" + t)}" BuildableName="{t}.{e}" BlueprintName="{t}" ReferencedContainer="container:Foldlatch.xcodeproj"/>'
(root / "Foldlatch.xcodeproj/xcshareddata/xcschemes/Foldlatch.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.7"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref("Foldlatch","app")}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{ref("FoldlatchTests","xctest")}</TestableReference><TestableReference skipped="NO">{ref("FoldlatchUITests","xctest")}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug"><BuildableProductRunnable runnableDebuggingMode="0">{ref("Foldlatch","app")}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release"/><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release"/></Scheme>''')
