#!/usr/bin/env python3
"""Independently validate FieldCam artifacts produced by fieldcam-simtest.

This validator deliberately uses only the Python standard library (zipfile,
csv, hashlib, json, datetime) so it shares no code with the Swift writer. It
checks archive CRCs, manifest hashes/sizes, CSV row counts, JSON counts,
toggle gating, timestamp windows, export-all byte identity, and catalog data.

Usage:
    python Tools/validate_artifacts.py [--artifacts artifacts/simtest]
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import io
import json
import math
import re
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

EXPECTED_HEADERS = {
    'data/location.csv': [
        'timestamp_iso', 'timestamp_unix', 'latitude_deg', 'longitude_deg',
        'altitude_m', 'horizontal_accuracy_m', 'vertical_accuracy_m', 'speed_mps',
        'course_deg', 'floor',
    ],
    'data/orientation.csv': [
        'timestamp_iso', 'timestamp_unix', 'roll_deg', 'pitch_deg', 'yaw_deg',
        'true_heading_deg', 'magnetic_heading_deg', 'heading_accuracy_deg', 'posture',
    ],
    'data/heading.csv': [
        'timestamp_iso', 'timestamp_unix', 'true_heading_deg',
        'magnetic_heading_deg', 'accuracy_deg',
    ],
    'data/sensors.csv': [
        'timestamp_iso', 'timestamp_unix', 'elapsed_s', 'user_accel_x_g',
        'user_accel_y_g', 'user_accel_z_g', 'gravity_x_g', 'gravity_y_g',
        'gravity_z_g', 'gyro_x_rad_s', 'gyro_y_rad_s', 'gyro_z_rad_s',
        'mag_x_uT', 'mag_y_uT', 'mag_z_uT', 'mag_accuracy', 'attitude_roll_deg',
        'attitude_pitch_deg', 'attitude_yaw_deg', 'pressure_hPa', 'relative_altitude_m',
    ],
}

HEADER_MAP = {
    'location': 'data/location.csv',
    'orientation': 'data/orientation.csv',
    'heading': 'data/heading.csv',
    'sensors': 'data/sensors.csv',
}


def parse_time(value):
    if not isinstance(value, str):
        return None
    try:
        return datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        return None


def as_utc(value):
    parsed = parse_time(value)
    if parsed is None:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def finite(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def sha256_hex(data):
    return hashlib.sha256(data).hexdigest()


class Validator:
    def __init__(self):
        self.checks = []

    def check(self, condition, name, detail=''):
        self.checks.append({'name': name, 'passed': bool(condition), 'detail': str(detail)})
        return bool(condition)

    @property
    def failures(self):
        return [c for c in self.checks if not c['passed']]

    # -- generic archive helpers ----------------------------------------------
    def _safe_names(self, infos, prefix):
        names = [info.filename for info in infos]
        self.check(len(names) == len(set(names)), f'{prefix}: archive entry names are unique', f'{len(names)} entries')
        self.check(
            all(not n.startswith('/') and not n.startswith('\\') and '..' not in n.split('/') and '\\' not in n for n in names),
            f'{prefix}: archive entry names are relative and traversal-free',
        )
        self.check(all(not n.endswith('/') for n in names), f'{prefix}: archive contains no directory entries')
        self.check(all(i.compress_type in (0, 8) for i in infos), f'{prefix}: only stored/deflate compression is used',
                   'methods=' + ','.join(sorted({str(i.compress_type) for i in infos})))
        self.check(all((i.flag_bits & 0x1) == 0 for i in infos), f'{prefix}: archive entries are not encrypted')

    def _validate_csv(self, members, path, expected_rows, prefix, start, end):
        raw = members.get(path)
        if raw is None:
            return
        text = raw.decode('utf-8')
        rows = list(csv.reader(io.StringIO(text)))
        header = rows[0] if rows else []
        self.check(header == EXPECTED_HEADERS[path], f'{prefix}: {path} header matches the documented schema')
        data_rows = rows[1:]
        self.check(len(data_rows) == expected_rows, f'{prefix}: {path} row count matches sample count',
                   f'rows={len(data_rows)} expected={expected_rows}')
        self.check(all(len(r) == len(header) for r in data_rows), f'{prefix}: {path} every row has the expected column count')
        timestamp_column = header.index('timestamp_iso') if 'timestamp_iso' in header else 0
        previous = None
        timestamps_ok = True
        in_window = True
        numeric_ok = True
        for row in data_rows:
            if len(row) != len(header):
                continue
            stamp = as_utc(row[timestamp_column])
            if stamp is None:
                timestamps_ok = False
                continue
            if previous is not None and stamp < previous:
                timestamps_ok = False
            previous = stamp
            if start is not None and end is not None and not (start <= stamp <= end):
                in_window = False
            for value in row:
                if re.fullmatch(r'-?\d+(\.\d+)?([eE][-+]?\d+)?', value):
                    if not math.isfinite(float(value)):
                        numeric_ok = False
        self.check(timestamps_ok, f'{prefix}: {path} timestamps are parseable and nondecreasing')
        self.check(in_window, f'{prefix}: {path} rows fall inside the manifest window (start inclusive, end exclusive-ish)')
        self.check(numeric_ok, f'{prefix}: {path} numeric fields are finite')

    def _validate_samples_window(self, samples, start, end, prefix, label):
        stamps = []
        for sample in samples:
            stamp = as_utc(sample.get('timestamp'))
            if stamp is None:
                self.check(False, f'{prefix}: {label} sample timestamps parse', f'bad timestamp {sample.get("timestamp")!r}')
                return
            stamps.append(stamp)
        self.check(all(start <= s <= end for s in stamps), f'{prefix}: {label} sample timestamps fall inside the manifest window')
        self.check(all(stamps[i] <= stamps[i + 1] for i in range(len(stamps) - 1)),
                   f'{prefix}: {label} sample timestamps are nondecreasing')

    # -- capture bundle --------------------------------------------------------
    def validate_capture(self, record, library_root):
        uid = record['id']
        tag = f'[{record.get("title", uid)} #{uid[:8]}]'
        zip_path = library_root / 'Captures' / record['zipFileName']
        if not self.check(zip_path.is_file(), f'{tag}: capture ZIP exists'):
            return
        file_bytes = zip_path.read_bytes()
        self.check(record['zipFileName'] == uid + '.zip', f'{tag}: ZIP filename is derived from the capture id')
        self.check(record['zipByteSize'] == len(file_bytes), f'{tag}: record zipByteSize matches the file',
                   f'{record["zipByteSize"]} vs {len(file_bytes)}')
        thumb_name = record.get('thumbnailFileName')
        if thumb_name:
            thumb_path = library_root / 'Thumbnails' / thumb_name
            self.check(thumb_path.is_file(), f'{tag}: thumbnail file exists')
            self.check(thumb_name == uid + '.jpg', f'{tag}: thumbnail filename is derived from the capture id')
        try:
            zf = zipfile.ZipFile(io.BytesIO(file_bytes))
        except Exception as error:  # noqa: BLE001
            self.check(False, f'{tag}: archive opens with Python zipfile', repr(error))
            return
        with zf:
            infos = zf.infolist()
            self._safe_names(infos, tag)
            self.check(zf.testzip() is None, f'{tag}: every archive entry passes CRC-32 validation')
            members = {info.filename: zf.read(info.filename) for info in infos}
        self.check('README.txt' in members and 'manifest.json' in members, f'{tag}: README.txt and manifest.json are present')
        self.check('metadata.json' in members, f'{tag}: metadata.json is present')
        metadata = {}
        try:
            parsed_metadata = json.loads(members['metadata.json'])
            metadata_ok = isinstance(parsed_metadata, dict)
            if metadata_ok:
                metadata = parsed_metadata
            self.check(metadata_ok, f'{tag}: metadata.json parses as JSON', type(parsed_metadata).__name__)
        except Exception as error:  # noqa: BLE001
            self.check(False, f'{tag}: metadata.json parses as JSON', repr(error))
        try:
            manifest = json.loads(members['manifest.json'])
        except Exception as error:  # noqa: BLE001
            self.check(False, f'{tag}: manifest.json parses as JSON', repr(error))
            return
        self.check(manifest.get('schemaVersion') == 1, f'{tag}: manifest schemaVersion is 1')
        self.check(manifest.get('generator') == 'FieldCam 1.0', f'{tag}: manifest generator is FieldCam 1.0')
        self.check(manifest.get('id') == uid, f'{tag}: manifest id matches the library record')
        # Renaming is a library-index operation: the original immutable manifest title
        # may legitimately differ from the current library title.
        self.check(isinstance(manifest.get('title'), str) and bool(manifest.get('title'))
                   and isinstance(record.get('title'), str) and bool(record.get('title')),
                   f'{tag}: manifest and library titles are non-empty',
                   f'manifest={manifest.get("title")!r} library={record.get("title")!r}')
        self.check(manifest.get('kind') == record.get('kind'), f'{tag}: manifest kind matches the library record')
        self.check(manifest.get('source') == record.get('source'), f'{tag}: manifest source matches the library record')
        self.check(parse_time(manifest.get('createdAt')) is not None, f'{tag}: manifest createdAt is ISO-8601 UTC')
        options = manifest.get('options', {})
        self.check(isinstance(options, dict) and all(k in options for k in (
            'recordLocation', 'recordOrientation', 'recordSensors', 'sensorSampleRateHz',
            'preRollSeconds', 'postRollSeconds', 'videoEnabled')), f'{tag}: manifest records all capture options')
        self.check(options.get('videoEnabled') == (record.get('kind') == 'video'),
                   f'{tag}: videoEnabled agrees with the capture kind')
        window = manifest.get('window', {})
        window_start = as_utc(window.get('start'))
        window_end = as_utc(window.get('end'))
        window_ok = window_start is not None and window_end is not None and window_start <= window_end
        self.check(window_ok, f'{tag}: manifest window is ordered and parseable')
        window_duration = (window_end - window_start).total_seconds() if window_ok else 0.0
        if window_ok:
            expected_duration = (window_end - window_start).total_seconds()
            self.check('durationSeconds' not in window or abs((window.get('durationSeconds') or 0) - expected_duration) < 0.002,
                       f'{tag}: any serialized window durationSeconds matches end - start')
            self.check(isinstance(window.get('shutter'), str) and window_start <= as_utc(window.get('shutter')) <= window_end,
                       f'{tag}: shutter time lies inside the capture window')
        start = window_start if window_ok else None
        end = window_end if window_ok else None
        self.check(window_ok and start is not None and end is not None, f'{tag}: time window available for data checks')

        # File list integrity.
        file_list = manifest.get('files', [])
        listed_paths = [f.get('path') for f in file_list]
        self.check(len(listed_paths) == len(set(listed_paths)), f'{tag}: manifest file paths are unique')
        self.check(all(f.get('role') and isinstance(f.get('byteSize'), int) and re.fullmatch(r'[0-9a-f]{64}', f.get('sha256', '') or '')
                       for f in file_list), f'{tag}: every manifest file entry has role, size and 64-hex SHA-256')
        self.check(set(listed_paths) == set(members) - {'README.txt', 'manifest.json'},
                   f'{tag}: manifest file list exactly matches archive payload entries',
                   f'listed={len(listed_paths)} archive={len(members) - 2}')
        content_ok = True
        for item in file_list:
            payload = members.get(item.get('path'))
            if payload is None or len(payload) != item.get('byteSize') or sha256_hex(payload) != item.get('sha256'):
                content_ok = False
        self.check(content_ok, f'{tag}: every member size and SHA-256 matches the manifest')
        skipped_meta = set(members) - {'README.txt', 'manifest.json'}
        self.check(all(p in skipped_meta for p in listed_paths), f'{tag}: manifest references only archived payload files')
        metadata_app = metadata.get('app') if isinstance(metadata.get('app'), dict) else {}
        device = manifest.get('device') or {}
        self.check(
            metadata.get('schemaVersion') == 1
            and metadata_app.get('name') == device.get('appName')
            and metadata_app.get('id') == device.get('appId')
            and metadata_app.get('version') == device.get('appVersion')
            and metadata_app.get('build') == device.get('appBuild')
            and all(isinstance(metadata_app.get(k), str) and metadata_app.get(k) for k in ('name', 'id', 'version', 'build')),
            f'{tag}: metadata app identity matches manifest device fields',
            metadata_app,
        )
        metadata_zip = metadata.get('zip') if isinstance(metadata.get('zip'), dict) else {}
        metadata_captured = parse_time(metadata_zip.get('capturedAt'))
        metadata_exported = parse_time(metadata_zip.get('exportedAt'))
        self.check(
            metadata_zip.get('id') == uid
            and metadata_zip.get('fileName') == record['zipFileName']
            and metadata_captured is not None and parse_time(manifest.get('createdAt')) == metadata_captured,
            f'{tag}: metadata ZIP identity matches the capture',
            {k: metadata_zip.get(k) for k in ('id', 'fileName', 'capturedAt')},
        )
        self.check(
            metadata_exported is not None and metadata_captured is not None and metadata_exported >= metadata_captured,
            f'{tag}: metadata exportedAt is ISO-8601 and not before capture time',
            metadata_zip.get('exportedAt'),
        )
        metadata_listing = [f for f in file_list if f.get('path') == 'metadata.json']
        self.check(
            len(metadata_listing) == 1 and metadata_listing[0].get('role') == 'metadata',
            f'{tag}: metadata.json is listed with the metadata role',
            metadata_listing,
        )
        media = manifest.get('media', {})
        media_bytes = members.get(media.get('path'))
        self.check(media_bytes is not None, f'{tag}: declared media file exists in the archive')
        self.check(media_bytes is not None and len(media_bytes) == media.get('byteSize') and sha256_hex(media_bytes) == media.get('sha256'),
                   f'{tag}: media size and SHA-256 match the manifest')
        media_info = next((f for f in file_list if f.get('path') == media.get('path')), None)
        self.check(media_info is not None and media_info.get('role') == 'media', f'{tag}: media is listed with the media role')
        self.check(record.get('mediaSHA256') == media.get('sha256') and record.get('mediaPath') == media.get('path')
                   and record.get('mediaContentType') == media.get('contentType'), f'{tag}: library media metadata matches the manifest')
        expected_media_type = 'image/jpeg' if record.get('kind') == 'photo' else 'video/mp4'
        self.check(media.get('contentType') == expected_media_type, f'{tag}: media content type matches the capture kind')
        if media_bytes is not None:
            if expected_media_type == 'image/jpeg':
                self.check(media_bytes[:3] == b'\xff\xd8\xff' and media_bytes[-2:] == b'\xff\xd9', f'{tag}: media is a complete JPEG stream')
            else:
                self.check(media_bytes[4:8] == b'ftyp', f'{tag}: media starts with an ISO-BMFF ftyp box')
        expected_duration = media.get('durationSeconds') if isinstance(media.get('durationSeconds'), (int, float)) else window_duration
        self.check(abs(record.get('durationSeconds', -1) - expected_duration) < 0.002,
                   f'{tag}: library duration matches manifest media/window duration',
                   f'{record.get("durationSeconds")} vs {expected_duration:.3f}')
        self.check(record.get('sampleCounts') == {
            'locations': next((f.get('recordCount') or 0 for f in file_list if f.get('role') == 'location-csv'), 0),
            'headings': next((f.get('recordCount') or 0 for f in file_list if f.get('role') == 'heading-csv'), 0),
            'orientations': next((f.get('recordCount') or 0 for f in file_list if f.get('role') == 'orientation-csv'), 0),
            'sensors': next((f.get('recordCount') or 0 for f in file_list if f.get('role') == 'sensors-csv'), 0),
            'estimatedVelocities': next((f.get('recordCount') or 0 for f in file_list if f.get('role') == 'estimated-velocity-csv'), 0),
        }, f'{tag}: library sample counts agree with manifest recordCounts')

        # Presence/gating matrix for the three optional data domains.
        domains = {
            'location': ('recordLocation', ['data/location.json', 'data/location.csv', 'data/location.geojson'], 'location-csv'),
            'orientation': ('recordOrientation', ['data/orientation.json', 'data/orientation.csv', 'data/heading.csv'], 'orientation-csv'),
            'sensors': ('recordSensors', ['data/sensors.json', 'data/sensors.csv', 'data/sensors_summary.json'], 'sensors-csv'),
        }
        for domain, (option_key, required_paths, count_role) in domains.items():
            count = next((f.get('recordCount') or 0 for f in file_list if f.get('role') == count_role), 0)
            present = [p for p in required_paths if p in members]
            self.check(bool(options.get(option_key)) == bool(present),
                       f'{tag}: {domain} files are present exactly when the {option_key} toggle is on',
                       f'toggle={options.get(option_key)} files={len(present)}')
            self.check((count > 0) == bool(present), f'{tag}: {domain} record count matches file presence')
            self.check((record.get({'location': 'hasLocation', 'orientation': 'hasOrientation', 'sensors': 'hasSensors'}[domain]) is True) == bool(present),
                       f'{tag}: library has-{domain} flag matches bundled data')
            self.check(((manifest.get('summary') or {}).get(domain) is not None) == bool(present),
                       f'{tag}: manifest {domain} summary is present exactly when data is bundled')
        summary = manifest.get('summary') or {}
        for domain in ('location', 'orientation', 'sensors'):
            if domains[domain][1][0] in members:
                self.check(isinstance(summary.get(domain), dict), f'{tag}: {domain} summary object exists')

        # --- Location ---
        if 'data/location.json' in members:
            loc = json.loads(members['data/location.json'])
            self.check(loc.get('captureId') == uid, f'{tag}: location.json captureId matches')
            samples = loc.get('samples', [])
            count = loc.get('count')
            self.check(count == len(samples), f'{tag}: location.json count equals the number of samples', f'{count} vs {len(samples)}')
            self.check(all(finite(s.get('latitude')) and -90 <= s['latitude'] <= 90 and finite(s.get('longitude')) and -180 <= s['longitude'] <= 180 for s in samples),
                       f'{tag}: location latitudes/longitudes are finite and in range')
            self.check(all(finite(s.get('speed')) and s['speed'] >= 0 and finite(s.get('course')) and 0 <= s['course'] < 360 for s in samples),
                       f'{tag}: location speed/course fields are in range')
            self.check(all(finite(s.get('horizontalAccuracy')) and s['horizontalAccuracy'] > 0 for s in samples),
                       f'{tag}: location horizontal accuracy is positive')
            if start and end:
                self._validate_samples_window(samples, start, end, tag, 'location')
            self.check(summary.get('location', {}).get('sampleCount') == len(samples), f'{tag}: location summary sampleCount matches')
            if samples:
                first, last = samples[0], samples[-1]
                loc_summary = summary.get('location', {})
                self.check(loc_summary.get('start', {}).get('latitude') == first['latitude'] and loc_summary.get('end', {}).get('latitude') == last['latitude'],
                           f'{tag}: location summary start/end match the first and last sample')
                self.check(record.get('startLatitude') == first['latitude'] and record.get('endLatitude') == last['latitude'],
                           f'{tag}: library start/end latitude matches the samples')
            geo = json.loads(members['data/location.geojson'])
            features = geo.get('features', [])
            self.check(geo.get('type') == 'FeatureCollection' and features, f'{tag}: location.geojson is a non-empty FeatureCollection')
            lines = [f for f in features if f.get('geometry', {}).get('type') == 'LineString']
            points = [f for f in features if f.get('geometry', {}).get('type') == 'Point']
            self.check(len(lines) == 1, f'{tag}: location.geojson contains exactly one LineString track')
            self.check(len(points) == len(samples), f'{tag}: location.geojson contains one Point per location sample',
                       f'points={len(points)} samples={len(samples)}')
            if lines:
                coords = lines[0]['geometry'].get('coordinates', [])
                self.check(len(coords) == len(samples), f'{tag}: GeoJSON track coordinate count matches samples')
                self.check(all(isinstance(c, list) and len(c) >= 2 and -180 <= c[0] <= 180 and -90 <= c[1] <= 90 for c in coords),
                           f'{tag}: GeoJSON track coordinates are valid lon/lat pairs')
                self.check(lines[0].get('properties', {}).get('captureId') == uid, f'{tag}: GeoJSON track captureId matches')
            self.check(all(isinstance(p['geometry'].get('coordinates'), list) and len(p['geometry']['coordinates']) >= 2 for p in points),
                       f'{tag}: GeoJSON sample points have at least lon/lat coordinates')
            self._validate_csv(members, 'data/location.csv', len(samples), tag, start, end)

        # --- Orientation / heading ---
        if 'data/orientation.json' in members:
            ori = json.loads(members['data/orientation.json'])
            self.check(ori.get('captureId') == uid, f'{tag}: orientation.json captureId matches')
            headings = ori.get('headingSamples', [])
            orientations = ori.get('orientationSamples', [])
            self.check(ori.get('headingSampleCount') == len(headings), f'{tag}: orientation.json heading count matches')
            self.check(ori.get('orientationSampleCount') == len(orientations), f'{tag}: orientation.json orientation count matches')
            self.check(all(finite(s.get('trueHeading')) and 0 <= s['trueHeading'] < 360 for s in headings),
                       f'{tag}: true headings are in [0, 360)')
            self.check(all(finite(s.get('rollDegrees')) and finite(s.get('pitchDegrees')) and finite(s.get('yawDegrees')) for s in orientations),
                       f'{tag}: orientation roll/pitch/yaw fields are finite')
            self.check(all(s.get('posture') in ('portrait', 'portraitUpsideDown', 'landscapeLeft', 'landscapeRight', 'faceUp', 'faceDown', 'unknown') for s in orientations),
                       f'{tag}: posture values are from the documented enum')
            if start and end:
                self._validate_samples_window(headings, start, end, tag, 'heading')
                self._validate_samples_window(orientations, start, end, tag, 'orientation')
            self.check(summary.get('orientation', {}).get('headingSampleCount') == len(headings) and summary.get('orientation', {}).get('orientationSampleCount') == len(orientations),
                       f'{tag}: orientation summary counts match')
            heading_file = next((f for f in file_list if f.get('role') == 'heading-csv'), {})
            if heading_file:
                self._validate_csv(members, 'data/heading.csv', heading_file.get('recordCount', 0), tag, start, end)
                self.check(heading_file.get('recordCount') == len(headings), f'{tag}: heading.csv count matches heading samples')
            self._validate_csv(members, 'data/orientation.csv', len(orientations), tag, start, end)

        # --- Sensors ---
        if 'data/sensors.json' in members:
            sensors = json.loads(members['data/sensors.json'])
            self.check(sensors.get('captureId') == uid, f'{tag}: sensors.json captureId matches')
            samples = sensors.get('samples', [])
            self.check(sensors.get('count') == len(samples), f'{tag}: sensors.json count matches sample count')
            keys = ('userAccelerationXG', 'userAccelerationYG', 'userAccelerationZG', 'gravityXG',
                    'gravityYG', 'gravityZG', 'rotationRateXRadS', 'rotationRateYRadS',
                    'rotationRateZRadS', 'magneticFieldXMicrotesla', 'magneticFieldYMicrotesla',
                    'magneticFieldZMicrotesla', 'pressureHectopascals', 'relativeAltitudeMeters')
            self.check(all(all(finite(s.get(k)) for k in keys if k in s) for s in samples),
                       f'{tag}: sensor acceleration/rotation/magnetic/pressure values are finite')
            self.check(all(finite(s.get('pressureHectopascals')) and 850 <= s['pressureHectopascals'] <= 1080 for s in samples),
                       f'{tag}: barometric pressure is in a plausible sea-level-adjusted range')
            self.check(all(0.85 <= math.sqrt(sum(s[k] ** 2 for k in ('gravityXG', 'gravityYG', 'gravityZG'))) <= 1.15 for s in samples),
                       f'{tag}: gravity vector magnitude is approximately 1 g')
            self.check(all(20 <= math.sqrt(sum(s[k] ** 2 for k in ('magneticFieldXMicrotesla', 'magneticFieldYMicrotesla', 'magneticFieldZMicrotesla'))) <= 80 for s in samples),
                       f'{tag}: magnetic field magnitude is in the plausible 20-80 uT range')
            if start and end:
                self._validate_samples_window(samples, start, end, tag, 'sensor')
            sensor_file = next((f for f in file_list if f.get('role') == 'sensors-csv'), {})
            self._validate_csv(members, 'data/sensors.csv', sensor_file.get('recordCount', 0), tag, start, end)
            self.check(len(samples) == sensor_file.get('recordCount'), f'{tag}: JSON and CSV sensor sample counts agree')
            sensors_summary = json.loads(members['data/sensors_summary.json'])
            self.check(sensors_summary.get('captureId') == uid, f'{tag}: sensors_summary.json captureId matches')
            self.check(sensors_summary.get('summary', {}).get('sampleCount') == len(samples), f'{tag}: sensors summary sampleCount matches')
            self.check(summary.get('sensors', {}).get('sampleCount') == len(samples), f'{tag}: manifest sensors summary sampleCount matches')

        # README sanity.
        readme = members.get('README.txt', b'').decode('utf-8', errors='replace')
        self.check(str(uid) in readme and str(manifest.get('title', '')) in readme, f'{tag}: README names the capture id and title')
        expected_source = 'SIMULATED (synthetic camera and sensors)' if record.get('source') == 'simulated' else 'Device hardware'
        self.check(expected_source in readme, f'{tag}: README declares the correct capture source')
        self.check(('GPS / location:            ' + ('ON' if options.get('recordLocation') else 'OFF')) in readme,
                   f'{tag}: README GPS toggle matches options')
        self.check(('Orientation / bearing:     ' + ('ON' if options.get('recordOrientation') else 'OFF')) in readme,
                   f'{tag}: README orientation toggle matches options')
        self.check(('Motion sensors/barometer:  ' + ('ON' if options.get('recordSensors') else 'OFF')) in readme,
                   f'{tag}: README sensor toggle matches options')

    # -- export-all -------------------------------------------------------------
    def validate_export(self, export_path, library, library_root):
        tag = f'[export {export_path.name}]'
        name = export_path.name
        self.check(bool(re.fullmatch(r'FieldCam-Export-\d{8}-\d{6}\.zip', name)), f'{tag}: export filename follows FieldCam-Export-YYYYMMDD-HHmmss.zip')
        data = export_path.read_bytes()
        try:
            zf = zipfile.ZipFile(io.BytesIO(data))
        except Exception as error:  # noqa: BLE001
            self.check(False, f'{tag}: export ZIP opens', repr(error))
            return
        with zf:
            infos = zf.infolist()
            self._safe_names(infos, tag)
            self.check(zf.testzip() is None, f'{tag}: export ZIP passes CRC validation')
            members = {i.filename: zf.read(i.filename) for i in infos}
        required = {'README.txt', 'export_manifest.json', 'catalog.csv'}
        self.check(required <= set(members), f'{tag}: README, export manifest and catalog are present')
        manifest = json.loads(members['export_manifest.json'])
        self.check(manifest.get('schemaVersion') == 1 and manifest.get('generator') == 'FieldCam 1.0', f'{tag}: export manifest identity is valid')
        self.check(manifest.get('archiveName') == name, f'{tag}: export manifest archiveName matches the filename')
        captures = manifest.get('captures', [])
        self.check(manifest.get('captureCount') == len(captures) == len(library['records']), f'{tag}: export manifest count matches the library')
        self.check(parse_time(manifest.get('exportedAt')) is not None, f'{tag}: exportedAt is ISO-8601')
        by_id = {c.get('id'): c for c in captures}
        expected_capture_entries = {'captures/' + r['zipFileName'] for r in library['records']}
        actual_capture_entries = {n for n in members if n.startswith('captures/')}
        self.check(expected_capture_entries == actual_capture_entries, f'{tag}: archive contains every library capture and nothing extra')
        self.check(set(members) == required | expected_capture_entries, f'{tag}: export has exactly README, manifest, catalog and captures')
        total = 0
        embedded_ok = True
        metadata_ok = True
        for record in library['records']:
            entry = by_id.get(record['id'])
            embedded = members.get('captures/' + record['zipFileName'])
            original = (library_root / 'Captures' / record['zipFileName']).read_bytes()
            if entry is None or embedded is None or original != embedded:
                embedded_ok = False
            if entry is None:
                metadata_ok = False
                continue
            total += len(original)
            if entry.get('archivePath') != 'captures/' + record['zipFileName']:
                metadata_ok = False
            if entry.get('title') != record.get('title') or entry.get('kind') != record.get('kind') or entry.get('source') != record.get('source'):
                metadata_ok = False
            if entry.get('zipByteSize') != len(original) or entry.get('sampleCounts') != record.get('sampleCounts'):
                metadata_ok = False
        self.check(embedded_ok, f'{tag}: every embedded capture ZIP is byte-identical to the library copy')
        self.check(metadata_ok, f'{tag}: export manifest metadata matches every library record')
        self.check(manifest.get('totalCaptureZipBytes') == total, f'{tag}: export manifest total bytes matches the embedded captures')
        self.check(len(captures) == len(by_id), f'{tag}: export manifest capture ids are unique')
        # Catalog.
        catalog_rows = list(csv.reader(io.StringIO(members['catalog.csv'].decode('utf-8'))))
        expected_columns = ['id', 'title', 'created_at_utc', 'kind', 'source', 'duration_s', 'zip_file',
                            'zip_bytes', 'has_location', 'has_orientation', 'has_sensors',
                            'location_samples', 'heading_samples', 'orientation_samples', 'sensor_samples',
                            'start_latitude', 'start_longitude', 'end_latitude', 'end_longitude',
                            'simulated', 'scenario', 'seed']
        self.check(catalog_rows and catalog_rows[0] == expected_columns, f'{tag}: catalog header matches the documented schema')
        self.check(len(catalog_rows) - 1 == len(library['records']), f'{tag}: catalog row count matches the library')
        catalog_by_id = {row[0]: row for row in catalog_rows[1:] if row}
        catalog_ok = True
        for record in library['records']:
            row = catalog_by_id.get(record['id'])
            if row is None or len(row) != len(expected_columns):
                catalog_ok = False
                continue
            if row[1] != record.get('title') or row[3] != record.get('kind') or row[4] != record.get('source'):
                catalog_ok = False
            if row[6] != 'captures/' + record['zipFileName'] or row[7] != str(record['zipByteSize']):
                catalog_ok = False
        self.check(catalog_ok, f'{tag}: every catalog row matches its library record')
        readme = members['README.txt'].decode('utf-8', errors='replace')
        self.check('FieldCam data export' in readme and f'Captures:       {len(library["records"])} ' in readme,
                   f'{tag}: export README states the capture count and header')
        self.check(name in readme and manifest.get('exportedAt', '') in readme, f'{tag}: export README references the archive name and export time')

    # -- top level --------------------------------------------------------------
    def validate(self, artifacts_dir):
        library_root = artifacts_dir / 'library'
        library_path = library_root / 'library.json'
        if not self.check(library_path.is_file(), 'library.json exists'):
            return
        library = json.loads(library_path.read_text(encoding='utf-8'))
        self.check(library.get('schemaVersion') == 1, 'library schemaVersion is 1')
        records = library.get('records', [])
        self.check(len(records) >= 1, 'library contains captures', f'count={len(records)}')
        ids = [r.get('id') for r in records]
        self.check(len(ids) == len(set(ids)) and all(re.fullmatch(r'[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}', str(i)) for i in ids),
                   'library capture ids are unique uppercase UUIDs')
        self.check(all((library_root / 'Captures' / r['zipFileName']).is_file() for r in records), 'every library record has a capture ZIP')
        self.check(len(list((library_root / 'Captures').glob('*.zip'))) == len(records), 'no orphan capture ZIPs exist')
        for record in records:
            try:
                self.validate_capture(record, library_root)
            except Exception as error:  # noqa: BLE001
                self.check(False, f'[{record.get("title")}] validator completed without exception', repr(error))
        # No temp files left behind by atomic writes.
        leftovers = [p.name for p in library_root.rglob('*') if p.is_file() and (p.name.endswith('.tmp') or p.name.startswith('.'))]
        self.check(not leftovers, 'library contains no temporary/partial files', ', '.join(leftovers))
        exports = sorted((library_root / 'Exports').glob('*.zip'))
        self.check(len(exports) >= 1, 'at least one export-all ZIP exists', f'count={len(exports)}')
        for export_path in exports:
            try:
                self.validate_export(export_path, library, library_root)
            except Exception as error:  # noqa: BLE001
                self.check(False, f'[export {export_path.name}] validator completed without exception', repr(error))
        # Last-export bookkeeping.
        if exports:
            latest_manifest = None
            with zipfile.ZipFile(exports[-1]) as zf:
                latest_manifest = json.loads(zf.read('export_manifest.json'))
            exported_at = latest_manifest.get('exportedAt')
            self.check(all(r.get('lastExportedAt') == exported_at for r in records),
                       'every library record records the latest export-all timestamp')
            self.check(all(r.get('exportedToPhotosAt') is None or parse_time(r.get('exportedToPhotosAt')) is not None for r in records),
                       'export-to-Photos timestamps are either absent or valid ISO-8601')

        # Harness self-report.
        report_path = artifacts_dir / 'verification-report.json'
        if self.check(report_path.is_file(), 'harness verification-report.json exists'):
            report = json.loads(report_path.read_text(encoding='utf-8'))
            self.check(report.get('passed') is True, 'harness report passed flag is true')
            failed = [c for c in report.get('checks', []) if not c.get('passed')]
            self.check(not failed, 'harness report contains no failed checks', f'{len(failed)} failed')
            self.check(len(report.get('checks', [])) > 100, 'harness report contains the full check list', f'{len(report.get("checks", []))} checks')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--artifacts', default=str(ROOT / 'artifacts' / 'simtest'))
    parser.add_argument('--output', default=None)
    args = parser.parse_args()
    artifacts_dir = Path(args.artifacts)
    validator = Validator()
    validator.validate(artifacts_dir)
    failed = validator.failures
    report = {
        'generatedAt': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.000Z'),
        'validator': 'Tools/validate_artifacts.py (Python stdlib only)',
        'artifacts': str(artifacts_dir),
        'passed': not failed,
        'totalChecks': len(validator.checks),
        'passedChecks': len(validator.checks) - len(failed),
        'failedChecks': len(failed),
        'checks': validator.checks,
    }
    output_path = Path(args.output) if args.output else artifacts_dir / 'validation-report.json'
    with output_path.open('w', encoding='utf-8', newline='\n') as fh:
        fh.write(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    for failure in failed:
        print(f"[FAIL] {failure['name']} - {failure['detail']}")
    print(f"{report['passedChecks']}/{report['totalChecks']} checks passed. Result: {'PASS' if report['passed'] else 'FAIL'}. Report: {output_path}")
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())
