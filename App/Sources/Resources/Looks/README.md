# Looks

28 colour looks (`.cubebin`: `"BKCB"`, version 1, size, title, size³ × RGB Float32; read by `Look` in `Sources/BOKKICore/Look.swift`).

- Copied from `BOKKI Cam/ShotGuide/LUTs` at commit `b1a7cb6` (2026-11-23), on 2026-11-29. Files are unchanged.
- Run `python3 -B tools/sync-camera-looks.py` from the repository root to check CAM names and aliases, Filter and Chart catalogs, and each bundled cube against CAM. The Xcode build reads only the checked-in Swift snapshot.
- After reviewing source changes and updating any affected tables, use `python3 -B tools/sync-camera-looks.py --write` and run LookTests and CameraInteropTests. CameraLookCatalog supplies the display names and the subset that Editor can render. Never infer local support from a Chart preview.
- Only the tables are used. BOKKI Filter's formula looks, face protection and finishing are not in this app.
