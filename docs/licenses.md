# Licences

Every model, and every package that is not part of the kit, with the licence
we checked. Check the **weights and training data**, not just the code. No AGPL (rules out Ultralytics YOLO) and nothing
marked research-only.

## In use
| What | Licence | Used for |
|---|---|---|
| `crypto` (Dart team) | BSD-3-Clause | Signing messages in `packages/peekshot_link` |
| BodyPix 2, converted to 8-bit `.tflite` (Google) | Apache 2.0 | Body parts, in `poc/` only |
| `flutter_litert` 4.5.0 (Google) | Apache 2.0 | Running the models, in `poc/` only |
| `camera` 0.12.2 (Flutter team) | BSD-3-Clause | Camera, in `poc/` only |

## Cleared for the PoC (checked 2026-12-25)
| What | Licence | Where checked |
|---|---|---|
| MediaPipe multiclass selfie segmenter | Apache 2.0 | Google model card |

BodyPix: checked in the `tfjs-models` LICENSE and `body-pix/package.json`. Its
licence covers the published models; Google's pages don't list the
training data in detail.

## Rejected
| What | Why |
|---|---|
| Ultralytics YOLO | AGPL-3.0 |
| OSNet ready-made weights | Code is MIT, but common weights are trained on research-only data such as Market-1501 |
| BlazePose for this use | Licence is fine (Apache 2.0); its model card excludes our conditions |
