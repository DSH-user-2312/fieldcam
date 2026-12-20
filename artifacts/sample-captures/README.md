# FieldCam sample capture library

This folder mirrors `artifacts/simtest/library` from the deterministic Windows
test harness; its capture archives, thumbnails, export bundle and index are
byte-for-byte copies (the empty `tmp/` staging folder is omitted), with this README added. Every capture is a ZIP
produced by `CaptureBuilder` from **simulated** camera media and sensor streams.
Nothing here is a real-world measurement or a recording from an iPhone.

## Layout

- `Captures/<uuid>.zip` — one self-describing capture archive each.
- `Thumbnails/<uuid>.jpg` — cached thumbnails used by the library UI.
- `Exports/` — the generated "Export All Data as ZIP" bundle plus README, manifest and catalog.
- `library.json` — the library index used by the app and the browser preview.

## Captures (newest first, as indexed)

| # | Title | Kind | Scenario | GPS | Orientation | Sensors | Size | Archive |
|---:|---|---|---|---|---|---|---:|---|
| 0 | Simulated walking loop - GPS and sensors off | Photo | walk | off | on | off | 165.1 KiB | `Captures/A4F93E2B-8832-4B02-B4B7-15ADF3CA2BF4.zip` |
| 1 | Simulated walking loop - photo | Photo | walk | on | on | on | 194.0 KiB | `Captures/9DE56484-BAFE-43EA-A80F-7B156B0A62DB.zip` |
| 2 | Simulated handheld still - renamed | Photo | still | on | on | on | 192.5 KiB | `Captures/5173AC5B-6531-44B7-8F67-3A9B8689B4A2.zip` |
| 3 | Simulated city drive - video | Video | drive | on | on | on | 194.0 KiB | `Captures/5ADABC84-08E8-4848-BCE8-BA20321712B8.zip` |
| 4 | Simulated camera-only photo - all data toggles off | Photo | walk | off | off | off | 156.9 KiB | `Captures/9D2F2301-53CF-4A72-8852-5DA47EE15298.zip` |

Sample/count metadata (locations, headings, orientations, motion samples):

- **#0** — 0 location fixes, 38 headings, 38 attitude samples, 0 motion samples.
- **#1** — 38 location fixes, 38 headings, 38 attitude samples, 38 motion samples.
- **#2** — 38 location fixes, 38 headings, 38 attitude samples, 38 motion samples.
- **#3** — 81 location fixes, 81 headings, 81 attitude samples, 81 motion samples.
- **#4** — 0 location fixes, 0 headings, 0 attitude samples, 0 motion samples.

## Export-all bundle

- File: `Exports/FieldCam-Export-20261220-174846.zip`
- Byte size: 928,036 bytes (906.3 KiB)
- Captures included: 5
- ZIP entries: 8 (README, export_manifest.json, catalog.csv, and one `captures/<uuid>.zip` per capture)

The embedded capture archives are byte-identical to the originals; their entries are
stored, not re-compressed, by the export bundle writer.

## Inspecting a capture

```powershell
# From the repository root, list the entries and validate CRC/hash metadata:
python Tools\validate_artifacts.py --artifacts artifacts\simtest
```

You can also open any ZIP with a normal archive tool. Start with `README.txt` and
`manifest.json`; media is under `media/` and sensor tables are under `data/`.
The full byte-level description is in `docs/DATA_FORMAT.md`.

> Note: renaming a capture updates the library title and future export catalogs only.
> The immutable archive manifest, README and catalog rows already written into earlier
> export bundles keep the original title by design.

