# Bundled sticker segmentation model

`u2netp.onnx` is the source U²-Net portrait/object segmentation model. Android
ships the equivalent, portable `u2netp.nnef.tar` graph with only `tract-nnef`
(pinned to 0.23.9). The ONNX importer is a development dependency; the facade,
CLI helpers and extra operator registries are excluded from production builds.
The model and inference runtime are excluded from iOS builds. iOS uses Apple
Vision foreground instance masks (iOS 17 or later), followed by the same Rust
WebP encoder, size limits and validation. Older iOS versions return an
unsupported error without bundling a fallback model.

- Source: <https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx>
- Architecture/source project: <https://github.com/xuebinqin/U-2-Net>
- License: Apache-2.0
- License text distributed with the app: `assets/licenses/u2net.txt`
- SHA-256: `309c8469258dda742793dce0ebea8e6dd393174f89934733ecc8b14c76f4ddd8`

## Regenerating the Android artifact

From the repository root:

```sh
cargo run --manifest-path rust/Cargo.toml --release --example prepare_sticker_model
cargo test --manifest-path rust/Cargo.toml bundled_nnef_matches_original_onnx_outputs
```

The converter verifies the source digest and writes a deterministic archive
after architecture-independent type inference and decluttering. Kernel
optimization still runs on the Android CPU when the app loads the model.
No weights are quantized or retrained.
The comparison test checks every output tensor for three deterministic inputs
against the original ONNX inference pipeline, with an absolute tolerance of
`1e-5`, and rejects non-finite output values.

- NNEF artifact size: 4,790,272 bytes
- NNEF SHA-256: `b2a8817ff77fc8248429eeb26694296e406cae308e8e0ecdc28d19c41c6fcf4d`

When replacing the source model or tract version, regenerate the artifact,
review the comparison test, and update the digests here and in the Android
loader. Run a release build and check sticker creation on an Android device.

# Bundled face filter models

The live camera filters (`rust/src/services/face_filter`) find the face with
two MediaPipe models, run by the same `tract-nnef` runtime on Android and iOS.
MediaPipe's own library is not used: it reports usage metrics to Google. The
models are plain data and nothing leaves the device.

- `face_detector.nnef.tar`: BlazeFace short range, float16, from
  `face_detector.tflite` inside
  <https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/latest/face_landmarker.task>
  (SHA-256 of the `.tflite`:
  `b4578f35940bf5a1a655214a1cce5cab13eba73c1297cd78e1a04c2380b0152f`)
- `face_mesh.nnef.tar`: face mesh with 468 landmarks, 192 px, from
  <https://storage.googleapis.com/mediapipe-assets/face_landmark.tflite>
  (SHA-256 `1055cb9d4a9ca8b8c688902a3a5194311138ba256bcc94e336d8373a5f30c814`)
- `canonical_face.bin`: vertices (`f32`) and triangles (`u16`) of MediaPipe's
  `canonical_face_model.obj`
- License: Apache-2.0, distributed as `assets/licenses/mediapipe.txt`

To regenerate them, put both `.tflite` files into `rust/target/face_models`,
then run, with `numpy onnx tflite` installed for Python:

```sh
python3 rust/scripts/convert_face_models.py rust/target/face_models
cargo run --manifest-path rust/Cargo.toml --release --example prepare_face_models
```

and update the digests in `rust/src/services/face_filter/tracker.rs`.
