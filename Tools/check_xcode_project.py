import json, os, plistlib, re, sys
from pathlib import Path
from pbxproj import XcodeProject

ROOT = Path(__file__).resolve().parent.parent
os.chdir(ROOT)
p = XcodeProject.load('FieldCam.xcodeproj/project.pbxproj')
o = p.objects
def resolve(key):
    return o[str(key)]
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

group_paths = file_ref_paths_from_main_group()
checks = []
def check(name, cond, detail=''):
    checks.append({'name': name, 'passed': bool(cond), 'detail': detail})
    print(('PASS' if cond else 'FAIL'), name, ('- ' + str(detail)) if detail else '')

targets = o.get_objects_in_section('PBXNativeTarget')
check('one native target', len(targets) == 1, f'{len(targets)} target(s)')
target = targets[0]
check('target is an app', str(getattr(target, 'productType', '')) == 'com.apple.product-type.application', getattr(target, 'productType', '?'))
check('target name FieldCam', str(getattr(target, 'name', '')) == 'FieldCam', getattr(target, 'name', '?'))

src_phase = o.get_objects_in_section('PBXSourcesBuildPhase')[0]
src_names = [build_file_name(k) for k in src_phase.files]
src_ref_ids = [build_file_ref_id(k) for k in src_phase.files]
expected_app = sorted(x.name for x in (ROOT / 'FieldCam').rglob('*.swift'))
expected_core = sorted(x.name for x in (ROOT / 'FieldCamCore' / 'Sources' / 'FieldCamCore').rglob('*.swift'))
expected_source_paths = sorted([x.relative_to(ROOT).as_posix() for x in (ROOT / 'FieldCam').rglob('*.swift')] + [x.relative_to(ROOT).as_posix() for x in (ROOT / 'FieldCamCore' / 'Sources' / 'FieldCamCore').rglob('*.swift')])
resolved_src_paths = sorted(group_paths.get(ref_id, '<unresolved>') for ref_id in src_ref_ids)
check('40 source build files', len(src_names) == 40, len(src_names))
check('source build files are unique', len(set(src_names)) == len(src_names), len(set(src_names)))
check('source names match files on disk', sorted(src_names) == sorted(expected_app + expected_core), f'app={len(expected_app)} core={len(expected_core)}')
check('all 40 source refs resolve through the group tree to real files', resolved_src_paths == expected_source_paths and all((ROOT / p).is_file() for p in resolved_src_paths), len(resolved_src_paths))
check('28 app Swift files', len(expected_app) == 28, len(expected_app))
check('12 core Swift files', len(expected_core) == 12, len(expected_core))

res_phase = o.get_objects_in_section('PBXResourcesBuildPhase')[0]
res_names = [build_file_name(k) for k in res_phase.files]
res_ref_ids = [build_file_ref_id(k) for k in res_phase.files]
resolved_res_paths = sorted(group_paths.get(ref_id, '<unresolved>') for ref_id in res_ref_ids)
check('resources are Assets.xcassets + PrivacyInfo.xcprivacy', sorted(res_names) == ['Assets.xcassets', 'PrivacyInfo.xcprivacy'], res_names)
check('Info.plist is not copied as a resource', 'Info.plist' not in res_names, res_names)
check('resource refs resolve through the group tree to real files', resolved_res_paths == ['FieldCam/Resources/Assets.xcassets', 'FieldCam/Resources/PrivacyInfo.xcprivacy'] and all((ROOT / p).exists() for p in resolved_res_paths), resolved_res_paths)
plist_refs = [str(ref.get_id()) for ref in o.get_objects_in_section('PBXFileReference') if getattr(ref, 'path', None) == 'Info.plist']
check('Info.plist ref resolves to FieldCam/Resources/Info.plist', len(plist_refs) == 1 and group_paths.get(plist_refs[0]) == 'FieldCam/Resources/Info.plist', [group_paths.get(x) for x in plist_refs])
check('build phases count is 3', len(getattr(target, 'buildPhases', [])) == 3, len(getattr(target, 'buildPhases', [])))

text = Path('FieldCam.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
for needle in ['IPHONEOS_DEPLOYMENT_TARGET = 17.0;', 'SWIFT_VERSION = 5.0;', 'TARGETED_DEVICE_FAMILY = 1;',
               'PRODUCT_BUNDLE_IDENTIFIER = com.fieldcam.app;', 'INFOPLIST_FILE = FieldCam/Resources/Info.plist;',
               'GENERATE_INFOPLIST_FILE = NO;', 'CODE_SIGN_STYLE = Automatic;', 'DEVELOPMENT_TEAM = "";']:
    check('pbxproj contains ' + needle, needle in text, text.count(needle))

scheme = Path('FieldCam.xcodeproj/xcshareddata/xcschemes/FieldCam.xcscheme')
scheme_text = scheme.read_text(encoding='utf-8') if scheme.exists() else ''
check('shared scheme exists', scheme.exists())
check('scheme builds/launches FieldCam', 'BuildableName = "FieldCam.app"' in scheme_text and 'BlueprintName = "FieldCam"' in scheme_text)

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
    'resourceBuildFiles': res_names,
    'checks': checks,
    'passed': all(c['passed'] for c in checks),
}
out = Path('artifacts/verification/xcode-project-check.json')
out.parent.mkdir(parents=True, exist_ok=True)
with out.open('w', encoding='utf-8', newline='\n') as fh:
    fh.write(json.dumps(summary, indent=2) + '\n')
print(f"{sum(1 for c in checks if c['passed'])}/{len(checks)} project-structure checks passed. JSON: {out}")
sys.exit(0 if summary['passed'] else 1)
