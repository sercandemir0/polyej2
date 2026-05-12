# SuperSplat Backend Pipeline

## Goal
Turn an iPhone RoomPlan capture bundle into viewer-ready Gaussian splat assets that the app can open in `SplatTourWebView`.

## Input Bundle
The iOS app exports a `TourCapture-*` directory:

- `manifest.json`: frame list, camera-to-world transform, intrinsics, image size, timestamp, and sharpness.
- `frames/frame_0000.jpg`: RGB frames captured from ARKit.
- `room.usdz`: RoomPlan parametric room export.
- `room.json`: lightweight room object and surface counts for diagnostics.

## API Contract
The MVP client assumes this contract:

- `POST /tours`
  - Request: capture bundle as a zip or multipart directory upload.
  - Response: `{ "jobId": "..." }`.
- `GET /tours/{jobId}`
  - Response while processing: `{ "state": "queued" | "running", "progress": 0.0-1.0, "message": "..." }`.
  - Response on failure: `{ "state": "failed", "message": "..." }`.
  - Response on success: `{ "state": "succeeded", "sceneUrl": "...", "settingsUrl": "...", "posterUrl": "..." }`.

## Processing Stages
1. Validate `manifest.json` and reject bundles without enough overlapping frames.
2. Normalize images and convert ARKit camera matrices into the training pipeline coordinate system.
3. Run pose refinement with COLMAP/OpenMVG when ARKit poses drift or sparse reconstruction quality is low.
4. Train a 3D Gaussian Splat scene using the RGB frames and camera parameters.
5. Convert and optimize output with `splat-transform`:
   - Prefer `.sog` for compressed viewer delivery.
   - Use `.compressed.ply` as a compatibility fallback.
   - Optionally generate `lod-meta.json` for large scans.
6. Emit `settings.json` using the SuperSplat Viewer schema with an initial camera pose.

## Output Bundle
The app can open any successful result shaped like:

- `scene.sog` or `scene.compressed.ply`
- `settings.json`
- `poster.jpg` or `poster.png`
- optional `collision.glb`

The iOS viewer loads the result with:

```text
index.html?content=scene.sog&settings=settings.json&poster=poster.jpg
```

## Risks
- ARKit poses may be good enough for preview but not production-quality splat training.
- Indoor captures need high overlap; the current 0.5 second sampling interval may need adaptive capture density.
- Training is GPU-heavy and should stay off-device for the MVP.
- Viewer files can be large, so backend output should default to SOG or LOD assets rather than raw PLY.
