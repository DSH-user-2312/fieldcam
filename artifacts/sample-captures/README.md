# FieldCam sample capture library

This folder mirrors `artifacts/simtest/library` from the deterministic
fieldcam-simtest harness; its capture archives, thumbnails, export bundle and index are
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
| 0 | Simulated walking loop - GPS and sensors off | Photo | walk | off | on | off | 165.6 KiB | `Captures/D9ABE137-9B97-46E3-B4B4-14BD100389DA.zip` |
| 1 | Simulated walking loop - photo | Photo | walk | on | on | on | 194.5 KiB | `Captures/48EC8D30-B902-45B7-95C9-A5E171152A49.zip` |
| 2 | Simulated handheld still - renamed | Photo | still | on | on | on | 193.0 KiB | `Captures/499C4353-325C-4D23-85C5-6FFF0D5CDE56.zip` |
| 3 | Simulated city drive - video | Video | drive | on | on | on | 194.5 KiB | `Captures/15B4D2A9-5C4C-41C2-86C6-B2FEE510E6B6.zip` |
| 4 | Simulated camera-only photo - all data toggles off | Photo | walk | off | off | off | 157.4 KiB | `Captures/D2CED126-ECBC-4BBC-A6C8-1395DFA7619B.zip` |

Sample/count metadata (locations, headings, orientations, motion samples):

- **#0** — 0 location fixes, 38 headings, 38 attitude samples, 0 motion samples.
- **#1** — 38 location fixes, 38 headings, 38 attitude samples, 38 motion samples.
- **#2** — 38 location fixes, 38 headings, 38 attitude samples, 38 motion samples.
- **#3** — 81 location fixes, 81 headings, 81 attitude samples, 81 motion samples.
- **#4** — 0 location fixes, 0 headings, 0 attitude samples, 0 motion samples.

## Export-all bundle

- File: `Exports/FieldCam-Export-20261221-153640.zip`
- Byte size: 930,647 bytes (908.8 KiB)
- Captures included: 5
- ZIP entries: 8 (README, export_manifest.json, catalog.csv, and one `captures/<uuid>.zip` per capture)

The embedded capture archives are byte-identical to the originals; their entries are
stored, not re-compressed, by the export bundle writer.

## Inspecting a capture

```powershell
# From the repository root, list the entries and validate CRC/hash metadata:
python Tools\validate_artifacts.py --artifacts artifacts\simtest
```

You can also open any ZIP with a normal archive tool. Start with `README.txt`,
`metadata.json` (app/ZIP identity) and `manifest.json`; media is under `media/` and
sensor tables are under `data/`.
The full byte-level description is in `docs/DATA_FORMAT.md`.

> Note: renaming a capture updates the library title and future export catalogs only.
> The immutable archive manifest, README and catalog rows already written into earlier
> export bundles keep the original title by design.

