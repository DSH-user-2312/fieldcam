#!/usr/bin/env python3
"""Generate FieldCam.xcodeproj (classic PBX project) without Xcode.

Usage (from repository root):
    python Tools/generate_xcodeproj.py

Two app targets share the SwiftUI sources under FieldCam/: the production FieldCam target compiles
the real-device backend and the FieldCamVirtualDevice target compiles the separate virtual-device
backend. Both compile the platform-independent FieldCamCore sources (no package resolution required).
FieldCamCore/Package.swift remains the source of truth for running its tests with `swift test`.
"""
from __future__ import annotations

import hashlib
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT_NAME = "FieldCam"
BUNDLE_ID = "com.fieldcam.app"
VIRTUAL_APP_NAME = "FieldCamVirtualDevice"
VIRTUAL_BUNDLE_ID = f"{BUNDLE_ID}.virtual"
UI_TEST_NAME = "FieldCamUITests"
UI_TEST_BUNDLE_ID = f"{BUNDLE_ID}.uitests"
DEPLOYMENT_TARGET = "17.0"
SWIFT_VERSION = "5.0"


def oid(*parts: str) -> str:
    return hashlib.md5("|".join(parts).encode("utf-8")).hexdigest()[:24].upper()


def q(value: str) -> str:
    if re.fullmatch(r"[A-Za-z0-9_./$]+", value) and "//" not in value:
        return value
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def fmt(value, indent: int = 0) -> str:
    pad = "\t" * indent
    if isinstance(value, bool):
        return "YES" if value else "NO"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, str):
        return q(value)
    if isinstance(value, list):
        if not value:
            return "()"
        inner = "".join(f"{pad}\t{fmt(v, indent + 1)},\n" for v in value)
        return f"(\n{inner}{pad})"
    if isinstance(value, dict):
        if not value:
            return "{}"
        inner = "".join(f"{pad}\t{q(str(k))} = {fmt(v, indent + 1)};\n" for k, v in value.items())
        return f"{{\n{inner}{pad}}}"
    raise TypeError(type(value))


def collect_sources():
    all_app_files = sorted(
        p.relative_to(ROOT).as_posix()
        for p in (ROOT / "FieldCam").rglob("*.swift")
    )
    core_root = ROOT / "FieldCamCore" / "Sources" / "FieldCamCore"
    all_core_files = sorted(
        p.relative_to(ROOT).as_posix()
        for p in core_root.rglob("*.swift")
    )
    ui_test_root = ROOT / UI_TEST_NAME
    ui_test_files = sorted(
        p.relative_to(ROOT).as_posix()
        for p in ui_test_root.rglob("*.swift")
    )
    real_prefix = "FieldCam/Devices/Real/"
    virtual_prefix = "FieldCam/Devices/Virtual/"
    shared_app_files = [p for p in all_app_files if not p.startswith(real_prefix) and not p.startswith(virtual_prefix)]
    real_device_files = [p for p in all_app_files if p.startswith(real_prefix)]
    virtual_device_files = [p for p in all_app_files if p.startswith(virtual_prefix)]
    simulator_files = [p for p in all_core_files if Path(p).name == "SensorSimulator.swift"]
    shared_core_files = [p for p in all_core_files if p not in simulator_files]
    return {
        "all_app": all_app_files,
        "shared_app": shared_app_files,
        "real_device": real_device_files,
        "virtual_device": virtual_device_files,
        "all_core": all_core_files,
        "shared_core": shared_core_files,
        "simulator_core": simulator_files,
        "ui_test": ui_test_files,
    }


def main() -> int:
    source_sets = collect_sources()
    all_app_files = source_sets["all_app"]
    core_files = source_sets["all_core"]
    ui_test_files = source_sets["ui_test"]
    if not all_app_files or not core_files or not ui_test_files:
        print("No Swift sources found. Run from the repository root.", file=sys.stderr)
        return 1
    if len(source_sets["simulator_core"]) != 1:
        print("Expected exactly one SensorSimulator.swift core source.", file=sys.stderr)
        return 1
    app_sources = source_sets["shared_app"] + source_sets["real_device"] + source_sets["shared_core"]
    virtual_sources = source_sets["shared_app"] + source_sets["virtual_device"] + core_files
    asset_rel = "FieldCam/Resources/Assets.xcassets"
    plist_rel = "FieldCam/Resources/Info.plist"
    plist_virtual_rel = "FieldCam/Resources/Info-Virtual.plist"
    privacy_rel = "FieldCam/Resources/PrivacyInfo.xcprivacy"
    if not (ROOT / asset_rel).exists():
        print(f"Missing asset catalog: {asset_rel}", file=sys.stderr)
        return 1
    if not (ROOT / plist_rel).exists():
        print(f"Missing Info.plist: {plist_rel}", file=sys.stderr)
        return 1
    if not (ROOT / plist_virtual_rel).exists():
        print(f"Missing virtual-device Info.plist: {plist_virtual_rel}", file=sys.stderr)
        return 1

    # ---- Build the group tree -------------------------------------------------
    def new_group(name: str, path: str | None, children: list[str], source_tree: str = "<group>") -> dict:
        g = {"isa": "PBXGroup", "children": children, "sourceTree": source_tree}
        if path is not None:
            g["path"] = path
        if name:
            g["name"] = name
        return g

    objects: dict[str, dict] = {}
    group_children: dict[str, list[str]] = {}
    group_meta: dict[str, tuple[str, str | None]] = {}

    def ensure_group(key: str, name: str, path: str | None, parent: str | None) -> str:
        if key not in group_meta:
            group_meta[key] = (name, path)
            group_children[key] = []
            if parent is not None:
                group_children.setdefault(parent, []).append(oid("group", key))
        return oid("group", key)

    main_key = "__main__"
    ensure_group(main_key, "", None, None)

    # App files: nested groups mirroring the directory structure under FieldCam/.
    app_group_id = ensure_group("FieldCam", "FieldCam", "FieldCam", main_key)
    for rel in all_app_files:
        parts = Path(rel).parts  # FieldCam / Sub / ... / File.swift
        sub_dirs = parts[1:-1]
        parent_key = "FieldCam"
        for depth, sub in enumerate(sub_dirs):
            key = "/".join(parts[: 2 + depth])
            ensure_group(key, sub, sub, parent_key)
            parent_key = key
        file_id = oid("fileref", rel)
        objects[file_id] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "sourcecode.swift",
            "path": parts[-1],
            "sourceTree": "<group>",
        }
        group_children[parent_key].append(file_id)

    # Resources group.
    res_group_key = "FieldCam/Resources"
    ensure_group(res_group_key, "Resources", "Resources", "FieldCam")
    asset_id = oid("fileref", asset_rel)
    objects[asset_id] = {
        "isa": "PBXFileReference",
        "lastKnownFileType": "folder.assetcatalog",
        "path": "Assets.xcassets",
        "sourceTree": "<group>",
    }
    plist_id = oid("fileref", plist_rel)
    objects[plist_id] = {
        "isa": "PBXFileReference",
        "lastKnownFileType": "text.plist.xml",
        "path": "Info.plist",
        "sourceTree": "<group>",
    }
    plist_virtual_id = oid("fileref", plist_virtual_rel)
    objects[plist_virtual_id] = {
        "isa": "PBXFileReference",
        "lastKnownFileType": "text.plist.xml",
        "path": "Info-Virtual.plist",
        "sourceTree": "<group>",
    }
    group_children[res_group_key].extend([asset_id, plist_id, plist_virtual_id])
    privacy_id = None
    if (ROOT / privacy_rel).exists():
        privacy_id = oid("fileref", privacy_rel)
        objects[privacy_id] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "text.xml",
            "path": "PrivacyInfo.xcprivacy",
            "sourceTree": "<group>",
        }
        group_children[res_group_key].append(privacy_id)

    # Core group (flat).
    core_group_id = ensure_group("FieldCamCore", "FieldCamCore", "FieldCamCore/Sources/FieldCamCore", main_key)
    for rel in core_files:
        file_id = oid("fileref", rel)
        objects[file_id] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "sourcecode.swift",
            "path": Path(rel).name,
            "sourceTree": "<group>",
        }
        group_children["FieldCamCore"].append(file_id)

    # UI test group (flat: FieldCamUITests at the repository root).
    ensure_group(UI_TEST_NAME, UI_TEST_NAME, UI_TEST_NAME, main_key)
    for rel in ui_test_files:
        file_id = oid("fileref", rel)
        objects[file_id] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "sourcecode.swift",
            "path": Path(rel).name,
            "sourceTree": "<group>",
        }
        group_children[UI_TEST_NAME].append(file_id)

    # Products group.
    product_id = oid("product", PROJECT_NAME)
    objects[product_id] = {
        "isa": "PBXFileReference",
        "explicitFileType": "wrapper.application",
        "includeInIndex": 0,
        "path": f"{PROJECT_NAME}.app",
        "sourceTree": "BUILT_PRODUCTS_DIR",
    }
    virtual_product_id = oid("product", VIRTUAL_APP_NAME)
    objects[virtual_product_id] = {
        "isa": "PBXFileReference",
        "explicitFileType": "wrapper.application",
        "includeInIndex": 0,
        "path": f"{VIRTUAL_APP_NAME}.app",
        "sourceTree": "BUILT_PRODUCTS_DIR",
    }
    ui_test_product_id = oid("product", UI_TEST_NAME)
    objects[ui_test_product_id] = {
        "isa": "PBXFileReference",
        "explicitFileType": "wrapper.cfbundle",
        "includeInIndex": 0,
        "path": f"{UI_TEST_NAME}.xctest",
        "sourceTree": "BUILT_PRODUCTS_DIR",
    }
    products_group_id = oid("group", "__products__")
    objects[products_group_id] = {
        "isa": "PBXGroup",
        "children": [product_id, virtual_product_id, ui_test_product_id],
        "name": "Products",
        "sourceTree": "<group>",
    }
    group_children.setdefault(main_key, []).append(products_group_id)

    # Materialize PBXGroup objects.
    for key, children in group_children.items():
        if key not in group_meta:
            continue
        name, path = group_meta[key]
        gid = oid("group", key)
        group = {"isa": "PBXGroup", "children": children, "sourceTree": "<group>"}
        if path is not None:
            group["path"] = path
        if name and key == "FieldCamCore":
            group["name"] = name
        elif name and key not in ("FieldCam",) and path is None:
            group["name"] = name
        elif key == "FieldCam":
            group["name"] = "FieldCam"
        objects[gid] = group
    # Explicit name for FieldCam group (keeps display tidy).
    objects[oid("group", "FieldCam")]["name"] = "FieldCam"

    main_group_id = oid("group", main_key)

    # ---- Build phases and build files ----------------------------------------
    resource_paths = [asset_rel] + ([privacy_rel] if privacy_id is not None else [])

    def make_build_files(rel_paths: list[str], owner: str) -> list[str]:
        ids: list[str] = []
        for rel in rel_paths:
            bf_id = oid("buildfile", owner, rel)
            objects[bf_id] = {"isa": "PBXBuildFile", "fileRef": oid("fileref", rel)}
            ids.append(bf_id)
        return ids

    def make_phase(isa: str, owner: str, name: str, files: list[str]) -> str:
        phase_id = oid("phase", owner, name)
        objects[phase_id] = {
            "isa": isa,
            "buildActionMask": 2147483647,
            "files": files,
            "runOnlyForDeploymentPostprocessing": 0,
        }
        return phase_id

    sources_phase_id = make_phase("PBXSourcesBuildPhase", PROJECT_NAME, "sources", make_build_files(app_sources, PROJECT_NAME))
    frameworks_phase_id = make_phase("PBXFrameworksBuildPhase", PROJECT_NAME, "frameworks", [])
    resources_phase_id = make_phase("PBXResourcesBuildPhase", PROJECT_NAME, "resources", make_build_files(resource_paths, PROJECT_NAME))

    virtual_sources_phase_id = make_phase("PBXSourcesBuildPhase", VIRTUAL_APP_NAME, "sources", make_build_files(virtual_sources, VIRTUAL_APP_NAME))
    virtual_frameworks_phase_id = make_phase("PBXFrameworksBuildPhase", VIRTUAL_APP_NAME, "frameworks", [])
    virtual_resources_phase_id = make_phase("PBXResourcesBuildPhase", VIRTUAL_APP_NAME, "resources", make_build_files(resource_paths, VIRTUAL_APP_NAME))

    # UI test target build files and phases.
    ui_sources_phase_id = make_phase("PBXSourcesBuildPhase", UI_TEST_NAME, "sources", make_build_files(ui_test_files, UI_TEST_NAME))
    ui_frameworks_phase_id = make_phase("PBXFrameworksBuildPhase", UI_TEST_NAME, "frameworks", [])
    ui_resources_phase_id = make_phase("PBXResourcesBuildPhase", UI_TEST_NAME, "resources", [])

    # ---- Target ---------------------------------------------------------------
    target_id = oid("target", PROJECT_NAME)
    objects[target_id] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": oid("configlist", "target"),
        "buildPhases": [sources_phase_id, frameworks_phase_id, resources_phase_id],
        "buildRules": [],
        "dependencies": [],
        "name": PROJECT_NAME,
        "productName": PROJECT_NAME,
        "productReference": product_id,
        "productType": "com.apple.product-type.application",
    }
    virtual_target_id = oid("target", VIRTUAL_APP_NAME)
    objects[virtual_target_id] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": oid("configlist", VIRTUAL_APP_NAME),
        "buildPhases": [virtual_sources_phase_id, virtual_frameworks_phase_id, virtual_resources_phase_id],
        "buildRules": [],
        "dependencies": [],
        "name": VIRTUAL_APP_NAME,
        "productName": VIRTUAL_APP_NAME,
        "productReference": virtual_product_id,
        "productType": "com.apple.product-type.application",
    }
    ui_test_target_id = oid("target", UI_TEST_NAME)
    ui_proxy_id = oid("proxy", UI_TEST_NAME)
    ui_dependency_id = oid("dependency", UI_TEST_NAME)
    objects[ui_test_target_id] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": oid("configlist", "uitests"),
        "buildPhases": [ui_sources_phase_id, ui_frameworks_phase_id, ui_resources_phase_id],
        "buildRules": [],
        "dependencies": [ui_dependency_id],
        "name": UI_TEST_NAME,
        "productName": UI_TEST_NAME,
        "productReference": ui_test_product_id,
        "productType": "com.apple.product-type.bundle.ui-testing",
    }

    # ---- Build configurations -------------------------------------------------
    project_debug_id = oid("config", "project", "Debug")
    project_release_id = oid("config", "project", "Release")
    target_debug_id = oid("config", "target", "Debug")
    target_release_id = oid("config", "target", "Release")
    virtual_debug_id = oid("config", VIRTUAL_APP_NAME, "Debug")
    virtual_release_id = oid("config", VIRTUAL_APP_NAME, "Release")

    common_project = {
        "ALWAYS_SEARCH_USER_PATHS": False,
        "CLANG_ANALYZER_NONNULL": True,
        "CLANG_ENABLE_MODULES": True,
        "CLANG_ENABLE_OBJC_ARC": True,
        "COPY_PHASE_STRIP": False,
        "ENABLE_STRICT_OBJC_MSGSEND": True,
        "GCC_C_LANGUAGE_STANDARD": "gnu17",
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
        "MTL_FAST_MATH": True,
        "SDKROOT": "iphoneos",
        "SWIFT_VERSION": SWIFT_VERSION,
        "TARGETED_DEVICE_FAMILY": "1",
    }
    project_debug = {
        **common_project,
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": True,
        "GCC_DYNAMIC_NO_PIC": False,
        "GCC_NO_COMMON_BLOCKS": True,
        "GCC_OPTIMIZATION_LEVEL": "0",
        "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
        "ONLY_ACTIVE_ARCH": True,
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    }
    project_release = {
        **common_project,
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": False,
        "GCC_NO_COMMON_BLOCKS": True,
        "SWIFT_COMPILATION_MODE": "wholemodule",
        "SWIFT_OPTIMIZATION_LEVEL": "-O",
        "VALIDATE_PRODUCT": True,
    }
    common_target = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "21",
        "DEVELOPMENT_TEAM": "",
        "ENABLE_PREVIEWS": True,
        "GENERATE_INFOPLIST_FILE": False,
        "INFOPLIST_FILE": plist_rel,
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
        "MARKETING_VERSION": "1.2.2",
        "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SUPPORTS_MACCATALYST": False,
        "SWIFT_EMIT_LOC_STRINGS": True,
        "SWIFT_VERSION": SWIFT_VERSION,
        "TARGETED_DEVICE_FAMILY": "1",
    }
    objects[project_debug_id] = {"isa": "XCBuildConfiguration", "buildSettings": project_debug, "name": "Debug"}
    objects[project_release_id] = {"isa": "XCBuildConfiguration", "buildSettings": project_release, "name": "Release"}
    objects[target_debug_id] = {"isa": "XCBuildConfiguration", "buildSettings": common_target, "name": "Debug"}
    objects[target_release_id] = {"isa": "XCBuildConfiguration", "buildSettings": common_target, "name": "Release"}

    objects[oid("configlist", "project")] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [project_debug_id, project_release_id],
        "defaultConfigurationIsVisible": 0,
        "defaultConfigurationName": "Release",
    }
    objects[oid("configlist", "target")] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [target_debug_id, target_release_id],
        "defaultConfigurationIsVisible": 0,
        "defaultConfigurationName": "Release",
    }

    common_virtual_target = {
        **common_target,
        "INFOPLIST_FILE": plist_virtual_rel,
        "PRODUCT_BUNDLE_IDENTIFIER": VIRTUAL_BUNDLE_ID,
    }
    virtual_debug_target = {
        **common_virtual_target,
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG VIRTUAL_DEVICE",
    }
    objects[virtual_debug_id] = {"isa": "XCBuildConfiguration", "buildSettings": virtual_debug_target, "name": "Debug"}
    objects[virtual_release_id] = {"isa": "XCBuildConfiguration", "buildSettings": common_virtual_target, "name": "Release"}
    objects[oid("configlist", VIRTUAL_APP_NAME)] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [virtual_debug_id, virtual_release_id],
        "defaultConfigurationIsVisible": 0,
        "defaultConfigurationName": "Release",
    }

    ui_test_debug_id = oid("config", "uitests", "Debug")
    ui_test_release_id = oid("config", "uitests", "Release")
    common_ui_test_target = {
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "21",
        "DEVELOPMENT_TEAM": "",
        "GENERATE_INFOPLIST_FILE": True,
        "IPHONEOS_DEPLOYMENT_TARGET": DEPLOYMENT_TARGET,
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
        "MARKETING_VERSION": "1.2.2",
        "PRODUCT_BUNDLE_IDENTIFIER": UI_TEST_BUNDLE_ID,
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SWIFT_VERSION": SWIFT_VERSION,
        "TARGETED_DEVICE_FAMILY": "1",
        "TEST_TARGET_NAME": VIRTUAL_APP_NAME,
    }
    objects[ui_test_debug_id] = {"isa": "XCBuildConfiguration", "buildSettings": common_ui_test_target, "name": "Debug"}
    objects[ui_test_release_id] = {"isa": "XCBuildConfiguration", "buildSettings": common_ui_test_target, "name": "Release"}
    objects[oid("configlist", "uitests")] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [ui_test_debug_id, ui_test_release_id],
        "defaultConfigurationIsVisible": 0,
        "defaultConfigurationName": "Release",
    }

    # ---- Project --------------------------------------------------------------
    project_id = oid("project", PROJECT_NAME)
    objects[project_id] = {
        "isa": "PBXProject",
        "attributes": {
            "BuildIndependentTargetsInParallel": 1,
            "LastSwiftUpdateCheck": "1600",
            "LastUpgradeCheck": "1600",
            "TargetAttributes": {
                target_id: {
                    "CreatedOnToolsVersion": "16.0",
                },
                virtual_target_id: {
                    "CreatedOnToolsVersion": "16.0",
                },
                ui_test_target_id: {
                    "CreatedOnToolsVersion": "16.0",
                    "TestTargetID": virtual_target_id,
                },
            },
        },
        "buildConfigurationList": oid("configlist", "project"),
        "compatibilityVersion": "Xcode 14.0",
        "developmentRegion": "en",
        "hasScannedForEncodings": 0,
        "knownRegions": ["en", "Base"],
        "mainGroup": main_group_id,
        "productRefGroup": products_group_id,
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [target_id, virtual_target_id, ui_test_target_id],
    }
    objects[ui_proxy_id] = {
        "isa": "PBXContainerItemProxy",
        "containerPortal": project_id,
        "proxyType": 1,
        "remoteGlobalIDString": virtual_target_id,
        "remoteInfo": VIRTUAL_APP_NAME,
    }
    objects[ui_dependency_id] = {
        "isa": "PBXTargetDependency",
        "target": virtual_target_id,
        "targetProxy": ui_proxy_id,
    }

    # ---- Serialize pbxproj ------------------------------------------------------
    section_order = [
        ("PBXBuildFile", "PBXBuildFile"),
        ("PBXContainerItemProxy", "PBXContainerItemProxy"),
        ("PBXFileReference", "PBXFileReference"),
        ("PBXFrameworksBuildPhase", "PBXFrameworksBuildPhase"),
        ("PBXGroup", "PBXGroup"),
        ("PBXNativeTarget", "PBXNativeTarget"),
        ("PBXProject", "PBXProject"),
        ("PBXResourcesBuildPhase", "PBXResourcesBuildPhase"),
        ("PBXSourcesBuildPhase", "PBXSourcesBuildPhase"),
        ("PBXTargetDependency", "PBXTargetDependency"),
        ("XCBuildConfiguration", "XCBuildConfiguration"),
        ("XCConfigurationList", "XCConfigurationList"),
    ]
    lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 56;", "\tobjects = {", ""]
    for isa, title in section_order:
        lines.append(f"/* Begin {title} section */")
        for obj_id in sorted(k for k, v in objects.items() if v.get("isa") == isa):
            obj = objects[obj_id]
            lines.append(f"\t\t{obj_id} /* {isa} */ = {{")
            # Stable key order: isa first, then remaining keys sorted.
            keys = ["isa"] + sorted(k for k in obj if k != "isa")
            for key in keys:
                val = obj[key]
                rendered = fmt(val, 3)
                if "\n" in rendered:
                    lines.append(f"\t\t\t{q(key)} = {rendered};")
                else:
                    lines.append(f"\t\t\t{q(key)} = {rendered};")
            lines.append("\t\t};")
        lines.append(f"/* End {title} section */")
        lines.append("")
    lines.append("\t};")
    lines.append(f"\trootObject = {project_id} /* Project object */;")
    lines.append("}")
    pbxproj = "\n".join(lines) + "\n"

    proj_dir = ROOT / f"{PROJECT_NAME}.xcodeproj"
    scheme_dir = proj_dir / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)
    with (proj_dir / "project.pbxproj").open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(pbxproj)

    # ---- Shared scheme ----------------------------------------------------------
    ui_test_build_entry = f'''         <BuildActionEntry\n            buildForTesting = "YES"\n            buildForRunning = "NO"\n            buildForProfiling = "NO"\n            buildForArchiving = "NO"\n            buildForAnalyzing = "NO">\n            <BuildableReference\n               BuildableIdentifier = "primary"\n               BlueprintIdentifier = "{ui_test_target_id}"\n               BuildableName = "{UI_TEST_NAME}.xctest"\n               BlueprintName = "{UI_TEST_NAME}"\n               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">\n            </BuildableReference>\n         </BuildActionEntry>'''
    ui_test_testable = f'''         <TestableReference\n            skipped = "NO"\n            parallelizable = "NO">\n            <BuildableReference\n               BuildableIdentifier = "primary"\n               BlueprintIdentifier = "{ui_test_target_id}"\n               BuildableName = "{UI_TEST_NAME}.xctest"\n               BlueprintName = "{UI_TEST_NAME}"\n               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">\n            </BuildableReference>\n         </TestableReference>'''
    virtual_app_build_entry = f'''         <BuildActionEntry\n            buildForTesting = "YES"\n            buildForRunning = "NO"\n            buildForProfiling = "NO"\n            buildForArchiving = "NO"\n            buildForAnalyzing = "YES">\n            <BuildableReference\n               BuildableIdentifier = "primary"\n               BlueprintIdentifier = "{virtual_target_id}"\n               BuildableName = "{VIRTUAL_APP_NAME}.app"\n               BlueprintName = "{VIRTUAL_APP_NAME}"\n               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">\n            </BuildableReference>\n         </BuildActionEntry>'''
    virtual_app_macro = f'''      <MacroExpansion>\n         <BuildableReference\n            BuildableIdentifier = "primary"\n            BlueprintIdentifier = "{virtual_target_id}"\n            BuildableName = "{VIRTUAL_APP_NAME}.app"\n            BlueprintName = "{VIRTUAL_APP_NAME}"\n            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">\n         </BuildableReference>\n      </MacroExpansion>'''
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "{PROJECT_NAME}.app"
               BlueprintName = "{PROJECT_NAME}"
               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
{virtual_app_build_entry}
{ui_test_build_entry}
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
{ui_test_testable}
      </Testables>
{virtual_app_macro}
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{PROJECT_NAME}.app"
            BlueprintName = "{PROJECT_NAME}"
            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "{PROJECT_NAME}.app"
            BlueprintName = "{PROJECT_NAME}"
            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
'''
    with (scheme_dir / f"{PROJECT_NAME}.xcscheme").open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(scheme)

    # A second shared scheme launches the virtual app directly. It is the main scheme with the
    # primary app reference repointed at FieldCamVirtualDevice and the redundant virtual build
    # entry removed; the UI-test target and test macro stay unchanged.
    virtual_scheme = (
        scheme
        .replace(f'BlueprintIdentifier = "{target_id}"', f'BlueprintIdentifier = "{virtual_target_id}"')
        .replace(f'BuildableName = "{PROJECT_NAME}.app"', f'BuildableName = "{VIRTUAL_APP_NAME}.app"')
        .replace(f'BlueprintName = "{PROJECT_NAME}"', f'BlueprintName = "{VIRTUAL_APP_NAME}"')
        .replace(virtual_app_build_entry + "\n", "")
    )
    with (scheme_dir / f"{VIRTUAL_APP_NAME}.xcscheme").open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(virtual_scheme)

    # Validate both Info.plists.
    for plist in (plist_rel, plist_virtual_rel):
        with (ROOT / plist).open("rb") as fh:
            plistlib.load(fh)

    print(f"Generated {proj_dir.relative_to(ROOT)}")
    print(f"  Production app Swift sources: {len(app_sources)} ({len(source_sets['shared_app'])} shared app + {len(source_sets['real_device'])} real device + {len(source_sets['shared_core'])} core)")
    print(f"  Virtual device Swift sources: {len(virtual_sources)} ({len(source_sets['shared_app'])} shared app + {len(source_sets['virtual_device'])} virtual device + {len(core_files)} core)")
    print(f"  UI test Swift sources: {len(ui_test_files)} ({', '.join(Path(p).name for p in ui_test_files)})")
    print(f"  Resources: {asset_rel}")
    if privacy_id is not None:
        print(f"  Privacy manifest: {privacy_rel}")
    print(f"  Targets: {PROJECT_NAME} ({target_id}), {VIRTUAL_APP_NAME} ({virtual_target_id}), {UI_TEST_NAME} ({ui_test_target_id})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
