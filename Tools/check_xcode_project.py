import json, os, plistlib, re, sys
from pathlib import Path
import xml.etree.ElementTree as ET
from pbxproj import XcodeProject

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)
p = XcodeProject.load('FieldCam.xcodeproj/project.pbxproj')
o = p.objects


def resolve(key):
    return o[str(key)]


def ref_id(value):
    if value is None:
        return ''
    if hasattr(value, 'get_id'):
        return str(value.get_id())
    match = re.match(r'([0-9A-Fa-f]{24})', str(value))
    return match.group(1).upper() if match else str(value)


def build_file_name(key):
    bf = resolve(key)
    ref = resolve(bf.fileRef)
    return ref.path


def build_file_ref_id(key):
    return str(resolve(key).fileRef)


def file_ref_paths_from_main_group():
    """Resolve each file reference to a project-relative path through its PBXGroup chain."""
    project = o.get_objects_in_section('PBXProject')[0]
    main_group = resolve(project.mainGroup)
    resolved = {}

    def walk(group, parent_path):
        group_path = getattr(group, 'path', None)
        base = Path(parent_path) / group_path if group_path else Path(parent_path)
        source_tree = getattr(group, 'sourceTree', None)
        if source_tree not in (None, '<group>'):
            raise ValueError(f'unexpected group sourceTree {source_tree!r} on {group_path!r}')
        for child_key in getattr(group, 'children', []):
            child_id = str(child_key)
            child = resolve(child_id)
            isa = str(getattr(child, 'isa', ''))
            if isa == 'PBXGroup':
                walk(child, base.as_posix())
            elif isa == 'PBXFileReference':
                child_path = getattr(child, 'path', None)
                child_tree = getattr(child, 'sourceTree', None)
                if child_path and child_tree in (None, '<group>'):
                    resolved[child_id] = (base / child_path).as_posix()
                elif child_path:
                    resolved[child_id] = f'<{child_tree}>/{child_path}'

    walk(main_group, '')
    return resolved


def phases_by_isa(target):
    phases = {}
    for key in getattr(target, 'buildPhases', []):
        phase = resolve(str(key))
        phases[str(getattr(phase, 'isa', ''))] = phase
    return phases


group_paths = file_ref_paths_from_main_group()
checks = []


def check(name, cond, detail=''):
    checks.append({'name': name, 'passed': bool(cond), 'detail': detail})
    print(f"{'PASS' if cond else 'FAIL'} {name}" + (f' - {detail}' if detail else ''))


native_targets = o.get_objects_in_section('PBXNativeTarget')
targets = {str(getattr(t, 'name', '?')): t for t in native_targets}
check('two native targets (app + UI tests)', len(native_targets) == 2, f'{len(native_targets)} target(s): {sorted(targets)}')
app_target = targets.get('FieldCam')
ui_target = targets.get('FieldCamUITests')
if app_target is None or ui_target is None:
    print('FATAL: app or UI test target missing')
    sys.exit(1)
app_target_id = ref_id(app_target.get_id())
ui_target_id = ref_id(ui_target.get_id())
check('FieldCam target is an app', str(getattr(app_target, 'productType', '')) == 'com.apple.product-type.application', getattr(app_target, 'productType', '?'))
check('FieldCamUITests target is a UI test bundle', str(getattr(ui_target, 'productType', '')) == 'com.apple.product-type.bundle.ui-testing', getattr(ui_target, 'productType', '?'))

dependencies = getattr(ui_target, 'dependencies', [])
dep_target_ids = [ref_id(getattr(resolve(str(dep_id)), 'target', None)) for dep_id in dependencies]
check('UI test target depends on FieldCam', app_target_id in dep_target_ids, dep_target_ids)

# ---- App target -----------------------------------------------------------------
app_phases = phases_by_isa(app_target)
check('app target has source/framework/resource phases', sorted(app_phases) == ['PBXFrameworksBuildPhase', 'PBXResourcesBuildPhase', 'PBXSourcesBuildPhase'], sorted(app_phases))
src_phase = app_phases['PBXSourcesBuildPhase']
src_names = [build_file_name(k) for k in src_phase.files]
src_ref_ids = [build_file_ref_id(k) for k in src_phase.files]
expected_app = sorted(x.name for x in (ROOT / 'FieldCam').rglob('*.swift'))
expected_core = sorted(x.name for x in (ROOT / 'FieldCamCore' / 'Sources' / 'FieldCamCore').rglob('*.swift'))
expected_source_paths = sorted([x.relative_to(ROOT).as_posix() for x in (ROOT / 'FieldCam').rglob('*.swift')] + [x.relative_to(ROOT).as_posix() for x in (ROOT / 'FieldCamCore' / 'Sources' / 'FieldCamCore').rglob('*.swift')])
resolved_src_paths = sorted(group_paths.get(ref_id, '<unresolved>') for ref_id in src_ref_ids)
check('40 app/core source build files', len(src_names) == 40, len(src_names))
check('app source build files are unique', len(set(src_names)) == len(src_names), len(set(src_names)))
check('app source names match files on disk', sorted(src_names) == sorted(expected_app + expected_core), f'app={len(expected_app)} core={len(expected_core)}')
check('all 40 app/core source refs resolve through the group tree to real files', resolved_src_paths == expected_source_paths and all((ROOT / p).is_file() for p in resolved_src_paths), len(resolved_src_paths))
check('28 app Swift files', len(expected_app) == 28, len(expected_app))
check('12 core Swift files', len(expected_core) == 12, len(expected_core))

res_phase = app_phases['PBXResourcesBuildPhase']
res_names = [build_file_name(k) for k in res_phase.files]
res_ref_ids = [build_file_ref_id(k) for k in res_phase.files]
resolved_res_paths = sorted(group_paths.get(ref_id, '<unresolved>') for ref_id in res_ref_ids)
check('resources are Assets.xcassets + PrivacyInfo.xcprivacy', sorted(res_names) == ['Assets.xcassets', 'PrivacyInfo.xcprivacy'], res_names)
check('Info.plist is not copied as a resource', 'Info.plist' not in res_names, res_names)
check('resource refs resolve through the group tree to real files', resolved_res_paths == ['FieldCam/Resources/Assets.xcassets', 'FieldCam/Resources/PrivacyInfo.xcprivacy'] and all((ROOT / p).exists() for p in resolved_res_paths), resolved_res_paths)
plist_refs = [str(ref.get_id()) for ref in o.get_objects_in_section('PBXFileReference') if getattr(ref, 'path', None) == 'Info.plist']
check('Info.plist ref resolves to FieldCam/Resources/Info.plist', len(plist_refs) == 1 and group_paths.get(plist_refs[0]) == 'FieldCam/Resources/Info.plist', [group_paths.get(x) for x in plist_refs])
check('app target build phases count is 3', len(getattr(app_target, 'buildPhases', [])) == 3, len(getattr(app_target, 'buildPhases', [])))

# ---- UI test target --------------------------------------------------------------
ui_phases = phases_by_isa(ui_target)
check('UI test target build phases count is 3', len(getattr(ui_target, 'buildPhases', [])) == 3, len(getattr(ui_target, 'buildPhases', [])))
ui_src_phase = ui_phases['PBXSourcesBuildPhase']
ui_src_names = [build_file_name(k) for k in ui_src_phase.files]
ui_src_ref_ids = [build_file_ref_id(k) for k in ui_src_phase.files]
expected_ui_paths = sorted(x.relative_to(ROOT).as_posix() for x in (ROOT / 'FieldCamUITests').rglob('*.swift'))
resolved_ui_paths = sorted(group_paths.get(ref_id, '<unresolved>') for ref_id in ui_src_ref_ids)
check('UI test source build files', sorted(ui_src_names) == sorted(Path(p).name for p in expected_ui_paths) and len(ui_src_names) == len(expected_ui_paths), ui_src_names)
check('UI test sources resolve through the group tree to real files', resolved_ui_paths == expected_ui_paths and all((ROOT / p).is_file() for p in resolved_ui_paths), resolved_ui_paths)
check('UI test target has no app resources', len(getattr(ui_phases['PBXResourcesBuildPhase'], 'files', [])) == 0)

text = Path('FieldCam.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
for needle in ['IPHONEOS_DEPLOYMENT_TARGET = 17.0;', 'SWIFT_VERSION = 5.0;', 'TARGETED_DEVICE_FAMILY = 1;',
               'PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app;', 'INFOPLIST_FILE = FieldCam/Resources/Info.plist;',
               'GENERATE_INFOPLIST_FILE = NO;', 'CODE_SIGN_STYLE = Automatic;', 'DEVELOPMENT_TEAM = "";',
               'TEST_TARGET_NAME = FieldCam;', 'PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app.uitests;',
               'GENERATE_INFOPLIST_FILE = YES;']:
    check('pbxproj contains ' + needle, needle in text, text.count(needle))

project = o.get_objects_in_section('PBXProject')[0]
project_target_ids = sorted(ref_id(x) for x in getattr(project, 'targets', []))
check('project lists both targets', project_target_ids == sorted([app_target_id, ui_target_id]), project_target_ids)

# ---- Shared scheme ---------------------------------------------------------------
scheme = Path('FieldCam.xcodeproj/xcshareddata/xcschemes/FieldCam.xcscheme')
scheme_text = scheme.read_text(encoding='utf-8') if scheme.exists() else ''
check('shared scheme exists', scheme.exists())
scheme_root = ET.fromstring(scheme_text) if scheme_text else None
testable_names = []
testable_ids = []
build_names = []
if scheme_root is not None:
    for ref in scheme_root.findall('.//TestAction/Testables/TestableReference/BuildableReference'):
        testable_names.append(ref.get('BlueprintName'))
        testable_ids.append(ref.get('BlueprintIdentifier'))
    for ref in scheme_root.findall('.//BuildAction/BuildActionEntries/BuildActionEntry/BuildableReference'):
        build_names.append(ref.get('BlueprintName'))
check('scheme builds app and UI tests', sorted(build_names) == ['FieldCam', 'FieldCamUITests'], build_names)
check('scheme test action includes the UI test bundle', testable_names == ['FieldCamUITests'] and testable_ids == [ui_target_id], f'{testable_names} {testable_ids}')

# ---- App metadata -----------------------------------------------------------------
info = plistlib.loads(Path('FieldCam/Resources/Info.plist').read_bytes())
required_strings = ['NSCameraUsageDescription', 'NSMicrophoneUsageDescription', 'NSLocationWhenInUseUsageDescription', 'NSMotionUsageDescription', 'NSPhotoLibraryAddUsageDescription']
check('Info.plist parseable and usage strings present', all(bool(info.get(k)) for k in required_strings), sorted(required_strings))
check('Info.plist enables Files visibility', info.get('UIFileSharingEnabled') is True and info.get('LSSupportsOpeningDocumentsInPlace') is True)
check('Info.plist portrait iPhone only', info.get('UISupportedInterfaceOrientations') == ['UIInterfaceOrientationPortrait'] and info.get('UIRequiredDeviceCapabilities') == ['arm64'], info.get('UISupportedInterfaceOrientations'))
privacy = plistlib.loads(Path('FieldCam/Resources/PrivacyInfo.xcprivacy').read_bytes())
api_types = {x['NSPrivacyAccessedAPIType']: x['NSPrivacyAccessedAPITypeReasons'] for x in privacy.get('NSPrivacyAccessedAPITypes', [])}
check('privacy manifest not tracking', privacy.get('NSPrivacyTracking') is False)
check('privacy reasons present', api_types == {
    'NSPrivacyAccessedAPICategoryUserDefaults': ['CA92.1'],
    'NSPrivacyAccessedAPICategoryFileTimestamp': ['C617.1'],
    'NSPrivacyAccessedAPICategoryDiskSpace': ['85F4.1'],
}, api_types)

summary = {
    'object': 'xcode-project-structure',
    'sourceBuildFiles': len(src_names),
    'appSwiftFiles': len(expected_app),
    'coreSwiftFiles': len(expected_core),
    'uiTestSwiftFiles': len(expected_ui_paths),
    'resourceBuildFiles': res_names,
    'nativeTargets': sorted(targets),
    'checks': checks,
    'passed': all(c['passed'] for c in checks),
}
out = Path('artifacts/verification/xcode-project-check.json')
out.parent.mkdir(parents=True, exist_ok=True)
with out.open('w', encoding='utf-8', newline='\n') as fh:
    fh.write(json.dumps(summary, indent=2) + '\n')
print(f"{sum(1 for c in checks if c['passed'])}/{len(checks)} project-structure checks passed. JSON: {out}")
sys.exit(0 if summary['passed'] else 1)
