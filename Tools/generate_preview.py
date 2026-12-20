#!/usr/bin/env python3
"""Build preview/index.html, a self-contained browser design preview.

The preview reads the real artifacts produced by fieldcam-simtest so its library
cards, manifests, charts, maps and raw file previews show real capture data. It is
a UI/UX preview only: it is not the compiled iOS app and makes no claims about
Xcode-built behavior.
"""
from __future__ import annotations

import base64
import io
import json
import zipfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
ARTIFACTS = ROOT / 'artifacts' / 'simtest'
LIBRARY = ARTIFACTS / 'library'
OUT = ROOT / 'preview' / 'index.html'
TEMPLATE = ROOT / 'Tools' / 'preview_template.html'
STYLE = ROOT / 'Tools' / 'preview_style.css'
APP_CORE = ROOT / 'Tools' / 'preview_core.js'
APP_DETAIL = ROOT / 'Tools' / 'preview_detail.js'


def data_uri(path: Path, mime: str) -> str:
    payload = base64.b64encode(path.read_bytes()).decode('ascii')
    return f'data:{mime};base64,{payload}'


def icon_data_uri() -> str:
    source = ROOT / 'FieldCam' / 'Resources' / 'Assets.xcassets' / 'AppIcon.appiconset' / 'AppIcon-1024.png'
    with Image.open(source) as image:
        resized = image.convert('RGB').resize((180, 180), Image.Resampling.LANCZOS)
        buffer = io.BytesIO()
        resized.save(buffer, 'JPEG', quality=88, optimize=True)
    return 'data:image/jpeg;base64,' + base64.b64encode(buffer.getvalue()).decode('ascii')


def read_json_from_zip(members: dict[str, bytes], name: str, fallback):
    raw = members.get(name)
    if raw is None:
        return fallback
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        return fallback


def text_preview(raw: bytes) -> str:
    text = raw.decode('utf-8', errors='replace')
    limit = 7000
    if len(text) > limit:
        return text[:limit] + f'\n\n… preview truncated ({len(text) - limit} more characters in the real file)'
    return text


def load_bundle(record: dict) -> dict:
    zip_path = LIBRARY / 'Captures' / record['zipFileName']
    with zipfile.ZipFile(zip_path) as zf:
        members = {info.filename: zf.read(info.filename) for info in zf.infolist()}
        sizes = {info.filename: info.file_size for info in zf.infolist()}
    manifest = json.loads(members['manifest.json'])
    location = read_json_from_zip(members, 'data/location.json', {'samples': []})
    orientation = read_json_from_zip(members, 'data/orientation.json', {'headingSamples': [], 'orientationSamples': []})
    sensors = read_json_from_zip(members, 'data/sensors.json', {'samples': []})
    raw_files = {}
    for name, payload in members.items():
        suffix = name.rsplit('.', 1)[-1].lower() if '.' in name else ''
        if suffix in ('txt', 'json', 'csv', 'geojson'):
            raw_files[name] = text_preview(payload)
    return {
        'record': record,
        'manifest': manifest,
        'location': location.get('samples', []),
        'headings': orientation.get('headingSamples', []),
        'orientations': orientation.get('orientationSamples', []),
        'sensors': sensors.get('samples', []),
        'rawFiles': raw_files,
        'fileSizes': sizes,
    }


def main() -> None:
    library = json.loads((LIBRARY / 'library.json').read_text(encoding='utf-8'))
    records = library['records']
    bundles = [load_bundle(record) for record in records]
    by_title = {b['record']['title']: b['record']['id'] for b in bundles}

    def record_id_containing(fragment: str, *, source: str | None = None, has_sensors: bool = False) -> str | None:
        for bundle in bundles:
            rec = bundle['record']
            if fragment in rec['title'] and (source is None or rec['source'] == source) and (not has_sensors or rec['hasSensors']):
                return rec['id']
        return None

    scenario_ids = {
        'walk': record_id_containing('walking loop - photo', has_sensors=True),
        'drive': record_id_containing('city drive', source='simulated', has_sensors=True),
        'still': record_id_containing('handheld still', has_sensors=True),
    }
    if not all(scenario_ids.values()):
        raise SystemExit(f'Could not map simulator scenarios to records: {scenario_ids}')

    exports = sorted((LIBRARY / 'Exports').glob('*.zip'))
    export_meta = None
    if exports:
        with zipfile.ZipFile(exports[-1]) as zf:
            export_manifest = json.loads(zf.read('export_manifest.json'))
        export_meta = {
            'name': exports[-1].name,
            'bytes': exports[-1].stat().st_size,
            'exportedAt': export_manifest.get('exportedAt'),
            'captureCount': export_manifest.get('captureCount'),
        }

    harness_report = ARTIFACTS / 'verification-report.json'
    validation_report = ARTIFACTS / 'validation-report.json'
    harness_passed = 0
    validation_passed = 0
    if harness_report.exists():
        harness_check = json.loads(harness_report.read_text(encoding='utf-8'))
        harness_passed = len(harness_check.get('checks', [])) if harness_check.get('passed') else 0
    if validation_report.exists():
        validation_check = json.loads(validation_report.read_text(encoding='utf-8'))
        validation_passed = validation_check.get('totalChecks', 0) if validation_check.get('passed') else 0

    payload = {
        'libraryRoot': 'Documents/FieldCam',
        'records': bundles,
        'scenarioBases': scenario_ids,
        'export': export_meta,
        'totals': {
            'captures': len(records),
            'zipBytes': sum(r['zipByteSize'] for r in records),
            'simulated': sum(1 for r in records if r['source'] == 'simulated'),
        },
        'verification': {
            'harnessChecks': harness_passed,
            'validatorChecks': validation_passed,
            'unitTests': 16,
        },
        'defaultCaptureIndex': next((i for i, r in enumerate(records) if 'walking loop - photo' in r['title'] and r['hasSensors']), 0),
    }

    photo_uri = data_uri(ROOT / 'DemoMedia' / 'simulated-landscape-photo.jpg', 'image/jpeg')
    thumb_uri = data_uri(ROOT / 'DemoMedia' / 'simulated-landscape-thumbnail.jpg', 'image/jpeg')
    video_uri = data_uri(ROOT / 'DemoMedia' / 'simulated-landscape-video.mp4', 'video/mp4')
    camera_uri = data_uri(ROOT / 'DemoMedia' / 'simulated-camera-preview.jpg', 'image/jpeg') if (ROOT / 'DemoMedia' / 'simulated-camera-preview.jpg').exists() else photo_uri

    template = TEMPLATE.read_text(encoding='utf-8')
    style = STYLE.read_text(encoding='utf-8')
    script = APP_CORE.read_text(encoding='utf-8') + '\n' + APP_DETAIL.read_text(encoding='utf-8')
    html = (
        template
        .replace('/*__CSS__*/', style)
        .replace('//__JS__', script)
        .replace('__DATA_JSON__', json.dumps(payload, ensure_ascii=False, separators=(',', ':')))
        .replace('__PHOTO_DATA_URI__', photo_uri)
        .replace('__CAMERA_DATA_URI__', camera_uri)
        .replace('__THUMB_DATA_URI__', thumb_uri)
        .replace('__VIDEO_DATA_URI__', video_uri)
        .replace('__ICON_DATA_URI__', icon_data_uri())
    )
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with OUT.open('w', encoding='utf-8', newline='\n') as fh:
        fh.write(html)
    print(f'Wrote {OUT.relative_to(ROOT)} ({OUT.stat().st_size:,} bytes)')
    print(f'  captures: {len(records)}, scenario bases: {scenario_ids}')
    print(f'  images: photo={len(photo_uri) // 1024} KiB thumb={len(thumb_uri) // 1024} KiB video={len(video_uri) // 1024} KiB')


if __name__ == '__main__':
    main()
