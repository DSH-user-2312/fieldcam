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


def source_paths(target):
    phases = phases_by_isa(target)
    phase = phases['PBXSourcesBuildPhase']
    names = [build_file_name(k) for k in phase.files]
    paths = sorted(group_paths.get(ref_id(build_file_ref_id(k)), '<unresolved>') for k in phase.files)
    return names, paths


group_paths = file_ref_paths_from_main_group()
checks = []


def check(name, cond, detail=''):
    checks.append({'name': name, 'passed': bool(cond), 'detail': detail})
    print(f"{'PASS' if cond else 'FAIL'} {name}" + (f' - {detail}' if detail else ''))


def swift_paths(folder):
    return sorted(x.relative_to(ROOT).as_posix() for x in (ROOT / folder).rglob('*.swift'))


native_targets = o.get_objects_in_section('PBXNativeTarget')
targets = {str(getattr(t, 'name', '?')): t for t in native_targets}
check('three native targets (production app, virtual app, UI tests)', len(native_targets) == 3, f'{len(native_targets)} target(s): {sorted(targets)}')
app_target = targets.get('FieldCam')
virtual_target = targets.get('FieldCamVirtualDevice')
ui_target = targets.get('FieldCamUITests')
if app_target is None or virtual_target is None or ui_target is None:
    print('FATAL: production, virtual or UI test target missing')
    sys.exit(1)
app_target_id = ref_id(app_target.get_id())
virtual_target_id = ref_id(virtual_target.get_id())
ui_target_id = ref_id(ui_target.get_id())
check('FieldCam target is an app', str(getattr(app_target, 'productType', '')) == 'com.apple.product-type.application', getattr(app_target, 'productType', '?'))
check('FieldCamVirtualDevice target is an app', str(getattr(virtual_target, 'productType', '')) == 'com.apple.product-type.application', getattr(virtual_target, 'productType', '?'))
check('FieldCamUITests target is a UI test bundle', str(getattr(ui_target, 'productType', '')) == 'com.apple.product-type.bundle.ui-testing', getattr(ui_target, 'productType', '?'))

dependencies = getattr(ui_target, 'dependencies', [])
dep_target_ids = [ref_id(getattr(resolve(str(dep_id)), 'target', None)) for dep_id in dependencies]
check('UI test target depends on the virtual app, not the production app', virtual_target_id in dep_target_ids and app_target_id not in dep_target_ids, dep_target_ids)

# ---- Source partitioning ---------------------------------------------------------
all_app = swift_paths('FieldCam')
shared_app = [p for p in all_app if not p.startswith('FieldCam/Devices/Real/') and not p.startswith('FieldCam/Devices/Virtual/')]
real_device = [p for p in all_app if p.startswith('FieldCam/Devices/Real/')]
virtual_device = [p for p in all_app if p.startswith('FieldCam/Devices/Virtual/')]
all_core = swift_paths('FieldCamCore/Sources/FieldCamCore')
simulator_core = [p for p in all_core if Path(p).name == 'SensorSimulator.swift']
shared_core = [p for p in all_core if p not in simulator_core]
expected_prod = sorted(shared_app + real_device + shared_core)
expected_virtual = sorted(shared_app + virtual_device + all_core)
expected_ui = swift_paths('FieldCamUITests')

check('shared app sources exist', bool(shared_app), len(shared_app))
check('real-device source set exists', bool(real_device), len(real_device))
check('virtual-device source set exists', bool(virtual_device), len(virtual_device))
check('exactly one SensorSimulator core source', len(simulator_core) == 1, simulator_core)

prod_phases = phases_by_isa(app_target)
virtual_phases = phases_by_isa(virtual_target)
check('production app target has source/framework/resource phases', sorted(prod_phases) == ['PBXFrameworksBuildPhase', 'PBXResourcesBuildPhase', 'PBXSourcesBuildPhase'], sorted(prod_phases))
check('virtual app target has source/framework/resource phases', sorted(virtual_phases) == ['PBXFrameworksBuildPhase', 'PBXResourcesBuildPhase', 'PBXSourcesBuildPhase'], sorted(virtual_phases))
check('production app target build phases count is 3', len(getattr(app_target, 'buildPhases', [])) == 3, len(getattr(app_target, 'buildPhases', [])))
check('virtual app target build phases count is 3', len(getattr(virtual_target, 'buildPhases', [])) == 3, len(getattr(virtual_target, 'buildPhases', [])))

prod_names, prod_paths = source_paths(app_target)
virt_names, virt_paths = source_paths(virtual_target)
check('production source build files match shared + real + core (minus SensorSimulator)', prod_paths == expected_prod and sorted(prod_names) == sorted(Path(p).name for p in expected_prod) and all((ROOT / p).is_file() for p in prod_paths), f'{len(prod_paths)} files')
check('production source build files are unique', len(set(prod_names)) == len(prod_names), len(set(prod_names)))
check('production excludes the virtual-device backend', not any(p.startswith('FieldCam/Devices/Virtual/') for p in prod_paths), [p for p in prod_paths if p.startswith('FieldCam/Devices/Virtual/')])
check('production excludes the simulator engine', not any(Path(p).name == 'SensorSimulator.swift' for p in prod_paths), [p for p in prod_paths if Path(p).name == 'SensorSimulator.swift'])
check('production includes the real-device backend', sorted(p for p in prod_paths if p.startswith('FieldCam/Devices/Real/')) == sorted(real_device), real_device)
check('virtual app source build files match shared + virtual + all core', virt_paths == expected_virtual and sorted(virt_names) == sorted(Path(p).name for p in expected_virtual) and all((ROOT / p).is_file() for p in virt_paths), f'{len(virt_paths)} files')
check('virtual app source build files are unique', len(set(virt_names)) == len(virt_names), len(set(virt_names)))
check('virtual app excludes the real-device backend', not any(p.startswith('FieldCam/Devices/Real/') for p in virt_paths), [p for p in virt_paths if p.startswith('FieldCam/Devices/Real/')])
check('virtual app includes the virtual-device backend', sorted(p for p in virt_paths if p.startswith('FieldCam/Devices/Virtual/')) == sorted(virtual_device), virtual_device)
check('virtual app includes the simulator engine', any(Path(p).name == 'SensorSimulator.swift' for p in virt_paths), simulator_core)
check('shared-app source count is stable', len(prod_paths) - len(real_device) - len(shared_core) == len(shared_app), f'{len(shared_app)} shared app files')

# ---- Resources / plists -----------------------------------------------------------
plist_refs = [str(ref.get_id()) for ref in o.get_objects_in_section('PBXFileReference') if getattr(ref, 'path', None) == 'Info.plist']
virtual_plist_refs = [str(ref.get_id()) for ref in o.get_objects_in_section('PBXFileReference') if getattr(ref, 'path', None) == 'Info-Virtual.plist']
check('production Info.plist ref resolves to FieldCam/Resources/Info.plist', len(plist_refs) == 1 and group_paths.get(plist_refs[0]) == 'FieldCam/Resources/Info.plist', [group_paths.get(x) for x in plist_refs])
check('virtual Info.plist ref resolves to FieldCam/Resources/Info-Virtual.plist', len(virtual_plist_refs) == 1 and group_paths.get(virtual_plist_refs[0]) == 'FieldCam/Resources/Info-Virtual.plist', [group_paths.get(x) for x in virtual_plist_refs])

for label, target, phases in [('production', app_target, prod_phases), ('virtual', virtual_target, virtual_phases)]:
    res_phase = phases['PBXResourcesBuildPhase']
    res_names = [build_file_name(k) for k in res_phase.files]
    res_ref_ids = [build_file_ref_id(k) for k in res_phase.files]
    resolved_res_paths = sorted(group_paths.get(ref_id, '<unresolved>') for ref_id in res_ref_ids)
    check(f'{label} resources are Assets.xcassets + PrivacyInfo.xcprivacy', sorted(res_names) == ['Assets.xcassets', 'PrivacyInfo.xcprivacy'], res_names)
    check(f'{label} Info.plist is not copied as a resource', 'Info.plist' not in res_names and 'Info-Virtual.plist' not in res_names, res_names)
    check(f'{label} resource refs resolve through the group tree to real files', resolved_res_paths == ['FieldCam/Resources/Assets.xcassets', 'FieldCam/Resources/PrivacyInfo.xcprivacy'] and all((ROOT / p).exists() for p in resolved_res_paths), resolved_res_paths)

# ---- UI test target ---------------------------------------------------------------
ui_phases = phases_by_isa(ui_target)
check('UI test target build phases count is 3', len(getattr(ui_target, 'buildPhases', [])) == 3, len(getattr(ui_target, 'buildPhases', [])))
ui_names, ui_paths = source_paths(ui_target)
check('UI test source build files match files on disk', ui_paths == expected_ui and sorted(ui_names) == sorted(Path(p).name for p in expected_ui), ui_names)
check('UI test target has no app resources', len(getattr(ui_phases['PBXResourcesBuildPhase'], 'files', [])) == 0)

text = Path('FieldCam.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
for needle in ['IPHONEOS_DEPLOYMENT_TARGET = 17.0;', 'SWIFT_VERSION = 5.0;', 'TARGETED_DEVICE_FAMILY = 1;',
               'PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app;', 'PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app.virtual;',
               'INFOPLIST_FILE = FieldCam/Resources/Info.plist;', 'INFOPLIST_FILE = "FieldCam/Resources/Info-Virtual.plist";',
               'GENERATE_INFOPLIST_FILE = NO;', 'CODE_SIGN_STYLE = Automatic;', 'DEVELOPMENT_TEAM = "";',
               'TEST_TARGET_NAME = FieldCamVirtualDevice;', 'PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app.uitests;',
               'GENERATE_INFOPLIST_FILE = YES;']:
    check('pbxproj contains ' + needle, needle in text, text.count(needle))

project = o.get_objects_in_section('PBXProject')[0]
project_target_ids = sorted(ref_id(x) for x in getattr(project, 'targets', []))
check('project lists all three targets', project_target_ids == sorted([app_target_id, virtual_target_id, ui_target_id]), project_target_ids)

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
check('scheme builds production app, virtual app and UI tests', sorted(build_names) == ['FieldCam', 'FieldCamUITests', 'FieldCamVirtualDevice'], build_names)
check('scheme test action includes only the UI test bundle', testable_names == ['FieldCamUITests'] and testable_ids == [ui_target_id], f'{testable_names} {testable_ids}')
macro = []
if scheme_root is not None:
    for ref in scheme_root.findall('.//TestAction/MacroExpansion/BuildableReference'):
        macro.append(ref.get('BlueprintName'))
check('scheme test macro expands the virtual app', macro == ['FieldCamVirtualDevice'], macro)

# ---- Virtual-app shared scheme ---------------------------------------------------
virtual_scheme = Path('FieldCam.xcodeproj/xcshareddata/xcschemes/FieldCamVirtualDevice.xcscheme')
virtual_scheme_text = virtual_scheme.read_text(encoding='utf-8') if virtual_scheme.exists() else ''
check('virtual shared scheme exists', virtual_scheme.exists())
virtual_scheme_root = ET.fromstring(virtual_scheme_text) if virtual_scheme_text else None
virtual_build_names = []
virtual_testable_names = []
virtual_macro = []
virtual_launch = []
if virtual_scheme_root is not None:
    for ref in virtual_scheme_root.findall('.//BuildAction/BuildActionEntries/BuildActionEntry/BuildableReference'):
        virtual_build_names.append(ref.get('BlueprintName'))
    for ref in virtual_scheme_root.findall('.//TestAction/Testables/TestableReference/BuildableReference'):
        virtual_testable_names.append(ref.get('BlueprintName'))
    for ref in virtual_scheme_root.findall('.//TestAction/MacroExpansion/BuildableReference'):
        virtual_macro.append(ref.get('BlueprintName'))
    for ref in virtual_scheme_root.findall('.//LaunchAction/BuildableProductRunnable/BuildableReference'):
        virtual_launch.append(ref.get('BlueprintName'))
check('virtual scheme builds the virtual app and UI tests', sorted(virtual_build_names) == ['FieldCamUITests', 'FieldCamVirtualDevice'], virtual_build_names)
check('virtual scheme launches the virtual app', virtual_launch == ['FieldCamVirtualDevice'], virtual_launch)
check('virtual scheme tests only through the UI-test macro expansion', virtual_testable_names == ['FieldCamUITests'] and virtual_macro == ['FieldCamVirtualDevice'], f'{virtual_testable_names} {virtual_macro}')

# ---- App metadata -----------------------------------------------------------------
required_strings = ['NSCameraUsageDescription', 'NSMicrophoneUsageDescription', 'NSLocationWhenInUseUsageDescription', 'NSMotionUsageDescription', 'NSPhotoLibraryAddUsageDescription']
for label, plist_path in [('production', 'FieldCam/Resources/Info.plist'), ('virtual', 'FieldCam/Resources/Info-Virtual.plist')]:
    info = plistlib.loads(Path(plist_path).read_bytes())
    check(f'{label} Info.plist parseable and usage strings present', all(bool(info.get(k)) for k in required_strings), sorted(required_strings))
    check(f'{label} Info.plist enables Files visibility', info.get('UIFileSharingEnabled') is True and info.get('LSSupportsOpeningDocumentsInPlace') is True)
    check(f'{label} Info.plist allows portrait + landscape on iPhone', set(info.get('UISupportedInterfaceOrientations', [])) == {'UIInterfaceOrientationPortrait', 'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'} and info.get('UIRequiredDeviceCapabilities') == ['arm64'], info.get('UISupportedInterfaceOrientations'))
production_info = plistlib.loads(Path('FieldCam/Resources/Info.plist').read_bytes())
virtual_info = plistlib.loads(Path('FieldCam/Resources/Info-Virtual.plist').read_bytes())
check('production and virtual apps have distinct display names', production_info.get('CFBundleDisplayName') == 'FieldCam' and virtual_info.get('CFBundleDisplayName') == 'FieldCam Virtual', [production_info.get('CFBundleDisplayName'), virtual_info.get('CFBundleDisplayName')])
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
    'nativeTargets': sorted(targets),
    'productionSourceBuildFiles': len(prod_paths),
    'virtualSourceBuildFiles': len(virt_paths),
    'uiTestSwiftFiles': len(expected_ui),
    'sharedAppSwiftFiles': len(shared_app),
    'realDeviceSwiftFiles': len(real_device),
    'virtualDeviceSwiftFiles': len(virtual_device),
    'coreSwiftFiles': len(all_core),
    'coreSharedSwiftFiles': len(shared_core),
    'simulatorCoreSwiftFiles': len(simulator_core),
    'resourceBuildFiles': ['Assets.xcassets', 'PrivacyInfo.xcprivacy'],
    'checks': checks,
    'passed': all(c['passed'] for c in checks),
}
out = Path('artifacts/verification/xcode-project-check.json')
out.parent.mkdir(parents=True, exist_ok=True)
with out.open('w', encoding='utf-8', newline='\n') as fh:
    fh.write(json.dumps(summary, indent=2) + '\n')
print(f"{sum(1 for c in checks if c['passed'])}/{len(checks)} project-structure checks passed. JSON: {out}")
sys.exit(0 if summary['passed'] else 1)
