# Licences

Every model, and every package that is not part of the kit, with the licence
we checked. Check the **weights and training data**, not just the code. No AGPL (rules out Ultralytics YOLO) and nothing
marked research-only.

## In use
| What | Licence | Used for |
|---|---|---|
| `crypto` (Dart team) | BSD-3-Clause | Signing messages in `packages/peekshot_link` |

Models move here in the PR that adds them.

## Cleared for the PoC (checked 2026-12-25)
| What | Licence | Where checked |
|---|---|---|
| BodyPix 2 (MobileNet, ResNet50) | Apache 2.0 | `tfjs-models` LICENSE and `body-pix/package.json` |
| `flutter_litert` 4.5.0 | Apache 2.0 | pub.dev licence tag, publisher google.dev |
| MediaPipe multiclass selfie segmenter | Apache 2.0 | Google model card |

BodyPix's licence covers the published models; Google's pages don't list the
training data in detail.

## Rejected
| What | Why |
|---|---|
| Ultralytics YOLO | AGPL-3.0 |
| OSNet ready-made weights | Code is MIT, but common weights are trained on research-only data such as Market-1501 |
| BlazePose for this use | Licence is fine (Apache 2.0); its model card excludes our conditions |
