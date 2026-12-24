#!/usr/bin/env python3
"""Validate a capture exported by the signed FieldCamVirtualDevice build.

The CI simulator UI test launches FieldCamVirtualDevice with a deterministic virtual sensor channel
(scenario/seed/rate/base coordinate), takes a photo through the real shutter pipeline, then copies
the app's Documents/FieldCam library here. This script independently inspects that archive.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import sys
import zipfile
from datetime import datetime
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--library', required=True, help='copied Documents/FieldCam directory')
    parser.add_argument('--scenario', default='walk')
    parser.add_argument('--seed', type=int, default=24680)
    parser.add_argument('--rate', type=float, default=20.0)
    parser.add_argument('--report')
    parser.add_argument('--copy-latest')
    args = parser.parse_args()

    checks: list[dict] = []

    def check(name: str, cond: bool, detail="") -> None:
        checks.append({'name': name, 'passed': bool(cond), 'detail': str(detail)})
        print(('PASS' if cond else 'FAIL'), name, ('- ' + str(detail)) if detail else '')

    def parse_iso(value):
        try:
            return datetime.fromisoformat(str(value).replace('Z', '+00:00'))
        except (TypeError, ValueError):
            return None

    library = Path(args.library)
    check('app library directory exists', library.is_dir(), library)
    index_path = library / 'library.json'
    index: dict = {}
    try:
        index = json.loads(index_path.read_text(encoding='utf-8'))
    except Exception as exc:  # noqa: BLE001 - report the parser failure as evidence
        check('library.json parseable', False, f'{type(exc).__name__}: {exc}')
    else:
        check('library.json parseable', isinstance(index, dict) and isinstance(index.get('records'), list), index_path)

    records = index.get('records', []) if isinstance(index, dict) else []
    matching = [
        record for record in records
        if record.get('source') == 'simulated'
        and record.get('simulationScenario') == args.scenario
        and record.get('simulationSeed') == args.seed
    ]
    check(
        'UI-test simulated capture present',
        len(matching) >= 1,
        f"{len(records)} record(s), {len(matching)} matching {args.scenario}/{args.seed}",
    )

    report = {
        'object': 'simulator-capture-validation',
        'library': str(library),
        'expected': {'scenario': args.scenario, 'seed': args.seed, 'sampleRateHz': args.rate},
        'libraryRecordCount': len(records),
        'matchingRecordCount': len(matching),
        'checks': checks,
    }

    def finish() -> int:
        report['passed'] = all(c['passed'] for c in checks)
        if args.report:
            target = Path(args.report)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8', newline='\n')
        passed = sum(1 for c in checks if c['passed'])
        print(f'{passed}/{len(checks)} simulator capture checks passed.' + (f' Report: {args.report}' if args.report else ''))
        return 0 if report['passed'] else 1

    if not matching:
        return finish()

    record = matching[0]
    report['capture'] = {
        'id': record.get('id'), 'title': record.get('title'), 'createdAt': record.get('createdAt'),
        'zipFileName': record.get('zipFileName'), 'zipByteSize': record.get('zipByteSize'),
    }
    check(
        'library record flags all enabled recorders',
        record.get('hasLocation') is True and record.get('hasOrientation') is True and record.get('hasSensors') is True,
        {k: record.get(k) for k in ('hasLocation', 'hasOrientation', 'hasSensors')},
    )

    zip_name = record.get('zipFileName') or ''
    zip_path = library / 'Captures' / Path(zip_name).name
    check('capture ZIP exists in app library', bool(zip_name) and zip_path.is_file(), zip_path)
    if not zip_path.is_file():
        return finish()
    if args.copy_latest:
        destination = Path(args.copy_latest)
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(zip_path.read_bytes())
        report['archivedCaptureZIP'] = str(destination)

    try:
        archive = zipfile.ZipFile(zip_path)
    except zipfile.BadZipFile as exc:
        check('capture is a valid ZIP', False, exc)
        return finish()

    with archive:
        check('ZIP CRC test passes', archive.testzip() is None)
        names = set(archive.namelist())
        required = {'README.txt', 'manifest.json', 'metadata.json', 'media/photo.jpg'}
        check('ZIP contains README, manifest, metadata and photo media', required <= names, sorted(required - names))
        data_members = {
            'data/location.json', 'data/location.csv', 'data/location.geojson',
            'data/orientation.json', 'data/orientation.csv', 'data/heading.csv',
            'data/sensors.json', 'data/sensors.csv', 'data/sensors_summary.json',
        }
        check('ZIP contains all simulated GPS/heading/motion files', data_members <= names, sorted(data_members - names))
        velocity_members = {
            'data/estimated_velocity.json', 'data/estimated_velocity.csv', 'data/estimated_velocity_summary.json',
        }
        check('ZIP contains the separate GPS-independent estimated velocity files', velocity_members <= names, sorted(velocity_members - names))
        missing = required.union(data_members) - names
        if missing:
            return finish()

        manifest = json.loads(archive.read('manifest.json').decode('utf-8'))
        report['manifest'] = {
            'source': manifest.get('source'), 'kind': manifest.get('kind'), 'createdAt': manifest.get('createdAt'),
            'simulation': manifest.get('simulation'), 'options': manifest.get('options'),
            'device': manifest.get('device'),
        }
        check('manifest is a simulated photo', manifest.get('source') == 'simulated' and manifest.get('kind') == 'photo', f"{manifest.get('source')} / {manifest.get('kind')}")
        simulation = manifest.get('simulation') or {}
        check(
            'manifest records the UI-test simulated sensor channel',
            simulation.get('scenario') == args.scenario
            and simulation.get('seed') == args.seed
            and abs(float(simulation.get('sampleRateHz', 0)) - args.rate) < 1e-9,
            {k: simulation.get(k) for k in ('scenario', 'seed', 'sampleRateHz')},
        )
        options = manifest.get('options') or {}
        check(
            'manifest shows GPS, orientation and motion recorders enabled',
            options.get('recordLocation') is True and options.get('recordOrientation') is True and options.get('recordSensors') is True,
            options,
        )

        metadata = {}
        try:
            parsed_metadata = json.loads(archive.read('metadata.json').decode('utf-8'))
            if isinstance(parsed_metadata, dict):
                metadata = parsed_metadata
        except (KeyError, ValueError) as exc:
            report['metadataError'] = f'{type(exc).__name__}: {exc}'
        report['metadata'] = metadata
        device = manifest.get('device') or {}
        metadata_app = metadata.get('app') if isinstance(metadata.get('app'), dict) else {}
        check(
            'metadata.json records app identity matching the manifest',
            metadata.get('schemaVersion') == 1
            and metadata_app.get('name') == device.get('appName')
            and metadata_app.get('id') == device.get('appId')
            and metadata_app.get('version') == device.get('appVersion')
            and metadata_app.get('build') == device.get('appBuild'),
            metadata_app,
        )
        metadata_zip = metadata.get('zip') if isinstance(metadata.get('zip'), dict) else {}
        metadata_captured = parse_iso(metadata_zip.get('capturedAt'))
        metadata_exported = parse_iso(metadata_zip.get('exportedAt'))
        check(
            'metadata ZIP identity matches the library record and has a valid export time',
            metadata_zip.get('id') == record.get('id')
            and metadata_zip.get('fileName') == record.get('zipFileName')
            and metadata_captured is not None and metadata_captured == parse_iso(manifest.get('createdAt'))
            and metadata_exported is not None and metadata_exported >= metadata_captured,
            {k: metadata_zip.get(k) for k in ('id', 'fileName', 'capturedAt', 'exportedAt')},
        )

        def rows(name: str) -> list[dict[str, str]]:
            text = archive.read(name).decode('utf-8')
            return list(csv.DictReader(io.StringIO(text)))

        location_rows = rows('data/location.csv')
        heading_rows = rows('data/heading.csv')
        orientation_rows = rows('data/orientation.csv')
        sensor_rows = rows('data/sensors.csv')
        counts = {
            'location_rows': len(location_rows), 'heading_rows': len(heading_rows),
            'orientation_rows': len(orientation_rows), 'sensor_rows': len(sensor_rows),
        }
        report['rowCounts'] = counts
        check('simulated sensor channel produced all four tables', all(n >= 10 for n in counts.values()), counts)

        base_lat = float(simulation.get('baseLatitude', 0.0))
        base_lon = float(simulation.get('baseLongitude', 0.0))
        coordinates_ok = False
        try:
            coordinates_ok = bool(location_rows) and all(
                abs(float(row['latitude_deg']) - base_lat) < 0.01
                and abs(float(row['longitude_deg']) - base_lon) < 0.01
                for row in location_rows
            )
        except (KeyError, ValueError, TypeError):
            coordinates_ok = False
        check('GPS rows are finite and stay near the configured simulator base', coordinates_ok, f'base {base_lat}, {base_lon}')

        heading_values: list[float] = []
        try:
            heading_values = [float(row['true_heading_deg']) for row in heading_rows]
            heading_ok = all(0.0 <= value <= 360.0 for value in heading_values)
        except (KeyError, ValueError, TypeError):
            heading_ok = False
        check('heading rows are finite degrees in [0, 360]', heading_ok, heading_rows[0].get('true_heading_deg') if heading_rows else '')

        summary = manifest.get('summary') or {}
        location_summary = summary.get('location') or {}
        orientation_summary = summary.get('orientation') or {}
        sensor_summary = summary.get('sensors') or {}
        check(
            'CSV row counts match manifest summaries',
            len(location_rows) == location_summary.get('sampleCount')
            and len(heading_rows) == orientation_summary.get('headingSampleCount')
            and len(orientation_rows) == orientation_summary.get('orientationSampleCount')
            and len(sensor_rows) == sensor_summary.get('sampleCount'),
            {
                'location': [len(location_rows), location_summary.get('sampleCount')],
                'heading': [len(heading_rows), orientation_summary.get('headingSampleCount')],
                'orientation': [len(orientation_rows), orientation_summary.get('orientationSampleCount')],
                'sensors': [len(sensor_rows), sensor_summary.get('sampleCount')],
            },
        )

        record_counts = record.get('sampleCounts') or {}
        check(
            'library record sample counts match CSV rows',
            record_counts.get('locations') == len(location_rows)
            and record_counts.get('headings') == len(heading_rows)
            and record_counts.get('orientations') == len(orientation_rows)
            and record_counts.get('sensors') == len(sensor_rows),
            record_counts,
        )


        velocity_present = velocity_members <= names
        if velocity_present:
            velocity_rows = rows('data/estimated_velocity.csv')
            velocity_json = json.loads(archive.read('data/estimated_velocity.json').decode('utf-8'))
            velocity_summary = summary.get('estimatedVelocity') or {}
            velocity_ok = False
            try:
                speed_values = [float(row['speed_mps']) for row in velocity_rows]
                velocity_ok = bool(speed_values) and all(0.0 <= value <= 15.0 for value in speed_values)
            except (KeyError, ValueError, TypeError):
                speed_values = []
            check(
                'estimated velocity rows are finite and plausible for walking/running',
                velocity_ok and all(row.get('source') == 'core_motion_pedometer' and row.get('quality') == 'coarse' for row in velocity_rows),
                {'rows': len(velocity_rows), 'speedRange': [min(speed_values), max(speed_values)] if speed_values else []},
            )
            check(
                'estimated velocity count is consistent and separate from GPS speed',
                len(velocity_rows) == velocity_summary.get('sampleCount') == velocity_json.get('count')
                and record_counts.get('estimatedVelocities') == len(velocity_rows)
                and velocity_summary.get('source') == 'core_motion_pedometer'
                and velocity_summary.get('quality') == 'coarse'
                and any(float(row.get('speed_mps', -1)) >= 0 for row in location_rows),
                {'csv': len(velocity_rows), 'manifestSummary': velocity_summary, 'recordCount': record_counts.get('estimatedVelocities')},
            )
            report['estimatedVelocity'] = {
                'rowCount': len(velocity_rows), 'summary': velocity_summary,
                'gpsSummaryMaxSpeed': location_summary.get('maxSpeedMetersPerSecond'),
            }

        media = archive.read('media/photo.jpg')
        media_hash = hashlib.sha256(media).hexdigest()
        report['mediaSHA256'] = media_hash
        check(
            'photo bytes and SHA-256 match manifest and library record',
            len(media) > 0
            and media_hash == (manifest.get('media') or {}).get('sha256')
            and media_hash == record.get('mediaSHA256'),
            f'{len(media)} bytes, {media_hash[:16]}…',
        )
        listed_files = {str(item.get('path')) for item in manifest.get('files', [])}
        check(
            'manifest file list covers metadata, media and simulated data tables',
            required.union(data_members).difference({'README.txt', 'manifest.json'}) <= listed_files,
            sorted(listed_files),
        )

    return finish()


if __name__ == '__main__':
    sys.exit(main())
