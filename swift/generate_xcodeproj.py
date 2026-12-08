#!/usr/bin/env python3
"""Generate the iPhone target using only Python's standard library."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PROJECT = ROOT / "ShiftTally.xcodeproj"
OBJECTS = {}


def identifier(name):
    return sha256(name.encode()).hexdigest()[:24].upper()


def object_id(name, isa, /, **fields):
    key = identifier(name)
    if key in OBJECTS:
        raise ValueError(f"Duplicate object {name}")
    OBJECTS[key] = {"isa": isa, **fields}
    return key


def openstep(value, depth=0):
    indent = "\t" * depth
    nested = indent + "\t"
    if isinstance(value, dict):
        entries = [f"{nested}{key} = {openstep(field, depth + 1)};" for key, field in value.items()]
        return "{\n" + "\n".join(entries) + "\n" + indent + "}"
    if isinstance(value, list):
        if not value:
            return "()"
        return "(\n" + "".join(f"{nested}{openstep(item, depth + 1)},\n" for item in value) + indent + ")"
    if isinstance(value, int):
        return str(value)
    return json.dumps(value, ensure_ascii=False)


def configurations(prefix, settings):
    debug = {
        **settings,
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    }
    release = {
        **settings,
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "SWIFT_COMPILATION_MODE": "wholemodule",
    }
    entries = [
        object_id(prefix + name, "XCBuildConfiguration", buildSettings=fields, name=name)
        for name, fields in (("Debug", debug), ("Release", release))
    ]
    return object_id(prefix, "XCConfigurationList", buildConfigurations=entries,
                     defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def generate():
    app_dir = ROOT / "App"
    swift_sources = sorted(app_dir.glob("*.swift"))
    required = {"ShiftTallyApp.swift", "WorkplaceReminders.swift"}
    missing = required - {source.name for source in swift_sources}
    if missing:
        raise ValueError(f"Missing required app source: {', '.join(sorted(missing))}")
    if not (app_dir / "Info.plist").is_file():
        raise ValueError("Missing App/Info.plist")

    product = object_id("product", "PBXFileReference", explicitFileType="wrapper.application",
                        includeInIndex=0, path="Shift Tally.app", sourceTree="BUILT_PRODUCTS_DIR")
    products = object_id("products", "PBXGroup", children=[product], name="Products",
                         sourceTree="<group>")
    references = []
    source_build_files = []
    for source in swift_sources:
        reference = object_id(f"reference:{source.name}", "PBXFileReference",
                              lastKnownFileType="sourcecode.swift", path=source.name, sourceTree="<group>")
        references.append(reference)
        source_build_files.append(object_id(f"build:{source.name}", "PBXBuildFile", fileRef=reference))
    references.append(object_id("info", "PBXFileReference", lastKnownFileType="text.plist.xml",
                                path="Info.plist", sourceTree="<group>"))
    app_group = object_id("app-group", "PBXGroup", children=references, path="App", sourceTree="<group>")
    main_group = object_id("main-group", "PBXGroup", children=[app_group, products], sourceTree="<group>")

    package = object_id("local-package", "XCLocalSwiftPackageReference", relativePath=".")
    core = object_id("core-product", "XCSwiftPackageProductDependency", package=package,
                     productName="ShiftTallyCore")
    core_link = object_id("core-link", "PBXBuildFile", productRef=core)
    phases = [
        object_id("sources-phase", "PBXSourcesBuildPhase", buildActionMask=2147483647,
                  files=source_build_files, runOnlyForDeploymentPostprocessing=0),
        object_id("frameworks-phase", "PBXFrameworksBuildPhase", buildActionMask=2147483647,
                  files=[core_link], runOnlyForDeploymentPostprocessing=0),
        object_id("resources-phase", "PBXResourcesBuildPhase", buildActionMask=2147483647,
                  files=[], runOnlyForDeploymentPostprocessing=0),
    ]
    app_configs = configurations("app-config", {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "App/Info.plist",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
        "MARKETING_VERSION": "1.0",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.axiomworkflow.shifttally",
        "PRODUCT_NAME": "Shift Tally",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SUPPORTS_MACCATALYST": "NO",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": "1",
    })
    target = object_id("target", "PBXNativeTarget", buildConfigurationList=app_configs, buildPhases=phases,
                       buildRules=[], dependencies=[], name="ShiftTally", packageProductDependencies=[core],
                       productName="Shift Tally", productReference=product,
                       productType="com.apple.product-type.application")
    project_configs = configurations("project-config", {
        "CLANG_ENABLE_MODULES": "YES", "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
    })
    root = object_id("project", "PBXProject", attributes={"LastUpgradeCheck": "1500"},
                     buildConfigurationList=project_configs, compatibilityVersion="Xcode 14.0",
                     developmentRegion="en", hasScannedForEncodings=0, knownRegions=["en", "Base"],
                     mainGroup=main_group, packageReferences=[package], productRefGroup=products,
                     projectDirPath="", projectRoot="", targets=[target])
    data = {
        "archiveVersion": 1, "classes": {}, "objectVersion": 56,
        "objects": dict(sorted(OBJECTS.items())), "rootObject": root,
    }
    return {
        PROJECT / "project.pbxproj": "// !$*UTF8*$!\n" + openstep(data) + "\n",
        PROJECT / "xcshareddata/xcschemes/ShiftTally.xcscheme": scheme(target),
    }


def scheme(target):
    reference = (
        f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" '
        'BuildableName="Shift Tally.app" BlueprintName="ShiftTally" '
        'ReferencedContainer="container:ShiftTally.xcodeproj"/>'
    )
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1500" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES"
        buildForArchiving="YES" buildForAnalyzing="YES">
        {reference}
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <LaunchAction buildConfiguration="Debug"
    selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB"
    selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB">
    <BuildableProductRunnable runnableDebuggingMode="0">
      {reference}
    </BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release">
    <BuildableProductRunnable runnableDebuggingMode="0">
      {reference}
    </BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
"""


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Compare output without writing files")
    args = parser.parse_args()
    for path, result in generate().items():
        if args.check:
            if not path.exists() or path.read_text(encoding="utf-8") != result:
                raise SystemExit(f"Regenerate {path.relative_to(ROOT)}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(result, encoding="utf-8")
        print(path.relative_to(ROOT))
