#!/usr/bin/env python3
"""Copy the latest harness library into artifacts/sample-captures and write its README."""
from __future__ import annotations

import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SIMTEST = ROOT / 'artifacts' / 'simtest'
SOURCE = SIMTEST / 'library'
TARGET = ROOT / 'artifacts' / 'sample-captures'


def human_size(value: int) -> str:
    if value >= 1024 * 1024:
        return f'{value / (1024 * 1024):.2f} MB'
    if value >= 1024:
        return f'{value / 1024:.1f} KiB'
    return f'{value} B'


def enabled(flag: bool) -> str:
    return 'on' if flag else 'off'


def main() -> None:
    library_path = SOURCE / 'library.json'
    report_path = SIMTEST / 'verification-report.json'
    if not library_path.exists():
        raise SystemExit(f'Missing {library_path}. Run the fieldcam-simtest harness first.')
    if not report_path.exists():
        raise SystemExit(f'Missing {report_path}. Run the fieldcam-simtest harness first.')
    library = json.loads(library_path.read_text(encoding='utf-8'))
    report = json.loads(report_path.read_text(encoding='utf-8'))
    export_all = report.get('exportAll')
    if not export_all:
        raise SystemExit('The verification report has no exportAll bundle.')
    export_rel = export_all['zipFile']
    export_name = Path(export_rel).name

    if TARGET.exists():
        shutil.rmtree(TARGET)
    # The app keeps an empty staging folder for atomic ZIP writes; it is not useful in the pack.
    shutil.copytree(SOURCE, TARGET, ignore=shutil.ignore_patterns('tmp'))

    lines: list[str] = []
    lines.append('# FieldCam sample capture library')
    lines.append('')
    lines.append('This folder mirrors `artifacts/simtest/library` from the deterministic')
    lines.append('fieldcam-simtest harness; its capture archives, thumbnails, export bundle and index are')
    lines.append('byte-for-byte copies (the empty `tmp/` staging folder is omitted), with this README added. Every capture is a ZIP')
    lines.append('produced by `CaptureBuilder` from **simulated** camera media and sensor streams.')
    lines.append('Nothing here is a real-world measurement or a recording from an iPhone.')
    lines.append('')
    lines.append('## Layout')
    lines.append('')
    lines.append('- `Captures/<uuid>.zip` — one self-describing capture archive each.')
    lines.append('- `Thumbnails/<uuid>.jpg` — cached thumbnails used by the library UI.')
    lines.append('- `Exports/` — the generated "Export All Data as ZIP" bundle plus README, manifest and catalog.')
    lines.append('- `library.json` — the library index used by the app and the browser preview.')
    lines.append('')
    lines.append('## Captures (newest first, as indexed)')
    lines.append('')
    lines.append('| # | Title | Kind | Scenario | GPS | Orientation | Sensors | Size | Archive |')
    lines.append('|---:|---|---|---|---|---|---|---:|---|')
    for index, record in enumerate(library['records']):
        lines.append(
            '| {idx} | {title} | {kind} | {scenario} | {gps} | {ori} | {sens} | {size} | `Captures/{zip_name}` |'.format(
                idx=index,
                title=record['title'].replace('|', '\\|'),
                kind='Video' if record['kind'] == 'video' else 'Photo',
                scenario=record.get('simulationScenario') or '—',
                gps=enabled(record.get('hasLocation', False)),
                ori=enabled(record.get('hasOrientation', False)),
                sens=enabled(record.get('hasSensors', False)),
                size=human_size(record['zipByteSize']),
                zip_name=record['zipFileName'],
            )
        )
    lines.append('')
    lines.append('Sample/count metadata (locations, headings, orientations, motion samples):')
    lines.append('')
    for index, record in enumerate(library['records']):
        counts = record.get('sampleCounts', {})
        lines.append(
            f"- **#{index}** — {counts.get('locations', 0)} location fixes, "
            f"{counts.get('headings', 0)} headings, {counts.get('orientations', 0)} attitude samples, "
            f"{counts.get('sensors', 0)} motion samples."
        )
    lines.append('')
    lines.append('## Export-all bundle')
    lines.append('')
    lines.append(f'- File: `Exports/{export_name}`')
    lines.append(f"- Byte size: {export_all['bytes']:,} bytes ({human_size(export_all['bytes'])})")
    lines.append(f"- Captures included: {export_all['captureCount']}")
    lines.append(f"- ZIP entries: {export_all['entryCount']} (README, export_manifest.json, catalog.csv, and one `captures/<uuid>.zip` per capture)")
    lines.append('')
    lines.append('The embedded capture archives are byte-identical to the originals; their entries are')
    lines.append('stored, not re-compressed, by the export bundle writer.')
    lines.append('')
    lines.append('## Inspecting a capture')
    lines.append('')
    lines.append('```powershell')
    lines.append('# From the repository root, list the entries and validate CRC/hash metadata:')
    lines.append('python Tools\\validate_artifacts.py --artifacts artifacts\\simtest')
    lines.append('```')
    lines.append('')
    lines.append('You can also open any ZIP with a normal archive tool. Start with `README.txt`,')
    lines.append('`metadata.json` (app/ZIP identity) and `manifest.json`; media is under `media/` and')
    lines.append('sensor tables are under `data/`.')
    lines.append('The full byte-level description is in `docs/DATA_FORMAT.md`.')
    lines.append('')
    lines.append('> Note: renaming a capture updates the library title and future export catalogs only.')
    lines.append('> The immutable archive manifest, README and catalog rows already written into earlier')
    lines.append('> export bundles keep the original title by design.')
    lines.append('')
    with (TARGET / 'README.md').open('w', encoding='utf-8', newline='\n') as fh:
        fh.write('\n'.join(lines) + '\n')

    print(f'Copied {len(library["records"])} capture archives into {TARGET}')
    print(f'Export bundle: Exports/{export_name} ({export_all["bytes"]:,} bytes)')
    print(f'Wrote {TARGET / "README.md"}')


if __name__ == '__main__':
    main()
