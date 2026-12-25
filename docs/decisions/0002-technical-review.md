# 0002: Technical review of hit detection and player identity

Date: 2026-12-25 · Status: accepted for the PoC; the PoC confirms or replaces it

## Decision

1. **Hit location:** BodyPix (Google, Apache 2.0) labels every pixel with one
   of 24 body parts. We read the part under the crosshair. No pose model.
2. **Identity:** a hybrid clothing signature: colours and texture for each
   body region, taken only from pixels that belong to the player. No
   ready-made OSNet weights.
3. **Runtime:** `flutter_litert` (Google, Apache 2.0) on both platforms, fed
   by our own small native camera plugin.
4. **Unsure means miss:** no body part, no clear winner, or two players too
   close: no hit.

No locked decision changes. "Segmentation + pose" and "e.g. OSNet" were the
current plan, not locked choices.

## What we measured first

A desktop probe on 2026-12-25: two public sample photos from MediaPipe (one
person with bare arms, one with long black sleeves), a synthetic wall painted
over everything except the arm, and four crop sizes centred on the crosshair.
This is a sanity check on two photos, **not** an accuracy figure.

| Crosshair on | MediaPipe multiclass segmenter | BodyPix MobileNet (14 MB float) | BodyPix ResNet50 (46 MB) |
|---|---|---|---|
| Bare arm, rest behind wall | found 3 of 4 | limb 3 of 4 | limb 2 of 2 |
| Black sleeve, rest behind wall | found 0 of 4 | limb 0 of 4 (once "torso") | limb 2 of 2 |
| Hand, rest behind wall | found 4 of 4 | limb 4 of 4 | limb 2 of 2 |
| Nothing (sky, sea, wall) | 0 false hits in 12 | 0 false hits in 12 | 0 false hits in 6 |

ResNet50 ran only on the two tightest crops. Arm and leg are often confused
when only a limb shows; both are "limb", 10 damage, so it doesn't matter.

What it tells us:
- Arm-only detection is possible without a visible head.
- A dark sleeve alone is the hardest case, and the small model misses it.
- The crop around the crosshair matters, so the app should try two crop sizes.

## Is clothing identity realistic for an arm?

With a **long, distinctive sleeve: plausible**. The match is only against 2 to
8 known players photographed minutes earlier in the same light, far easier
than the published benchmarks, which search hundreds of people.

With a **bare arm: no**. There is no clothing in view, and skin must not be
used to identify people. A short sleeve gives only a small patch. These shots
count as a miss unless the player wears something on the arm.

Published results are a warning: on Occluded-Duke, where people are only
partly hidden, methods built for occlusion reach about 51–71 % rank-1
([Holistic Guidance](https://arxiv.org/pdf/2104.06524),
[SCING, 2025](https://arxiv.org/pdf/2507.00506)). We found no arm-only
benchmark.

| Option | For | Against | Verdict |
|---|---|---|---|
| Segmentation + OSNet | Strong on whole bodies | Trained on whole-body crops. The code is MIT, but the common weights are trained on sets such as [Market-1501](https://huggingface.co/datasets/Lekim89/market1501), marked research-only | Rejected for now |
| Pose-based crops | Exact joints | [BlazePose's model card](https://storage.googleapis.com/mediapipe-assets/Model%20Card%20BlazePose%20GHUM%203D.pdf) lists "head is not visible", several people and beyond 4 m as out of scope | Rejected |
| Colour histogram of the whole person | Tiny, explainable | An arm does not match a whole outfit; sensitive to light | Rejected alone |
| **Hybrid: part mask, then colour + texture per region** | Compares sleeve with sleeve; no training data; few ms | Similar outfits; light changes; dark sleeves look alike | **Chosen** |
| Our own embedding, trained on data we may use | Best long-term | Needs consented footage or cleared synthetic data | Fallback if the hybrid is too weak |

### How the signature works
- **Lobby:** the player turns around once; we keep a few signatures for each
  region (upper arm, forearm, torso, legs, headwear) from several angles, then
  drop the frames.
- **Night Ops:** a second set under torch light. Day and night sets are never
  compared with each other.
- **Shot:** mask the body part under the crosshair, use only its clothing
  pixels, and compare with the same region of each living opponent.
- **Accept** only if the best match is good enough *and* clearly ahead of the
  second. Both limits come from PoC data, tuned for wrong hits, not misses.
- **Look-alikes:** the lobby runs the same comparison between players, region
  by region, so two players with the same sleeves get the armband warning
  even if their trousers differ.

### Using the game state to help
Only living opponents are candidates, and teammates can be ruled out as
targets but still count as a possible match, so a friend is never mistaken
for an enemy.

## Runtime and latency

[`flutter_litert`](https://pub.dev/packages/flutter_litert) 4.5.0 runs `.tflite`
models on iOS and Android. Its docs say its newer CompiledModel API
miscomputes some models, so we check GPU output against CPU output at start-up
and fall back to CPU.

A separate Core ML version would mean two models to keep in step, so it is a
fallback only if iPhone latency disappoints. MediaPipe Tasks stays the
fallback for segmentation.

**These are targets, not measurements.** The PoC replaces them with numbers.

| Step | Mid Android target | Recent iPhone target |
|---|---|---|
| Pick frame, crop, resize (native) | 10 ms | 5 ms |
| Body parts, two crops | 100 ms | 40 ms |
| Signature and match | 10 ms | 5 ms |
| Send, host check, victim feedback | 30 ms | 30 ms |
| **Trigger to victim feedback, 95th percentile** | **200 ms** | **120 ms** |

The shooter's flash, sound and recoil start at once, before the result.

## Camera pipeline

- **Exact frame:** button events arrive after the press, so the native side
  keeps the last few frames in memory with timestamps and picks the one
  closest to the press. Frames are overwritten and never written to storage.
- **Native work:** cropping and resizing happen before Dart sees anything.
  Streaming full frames through Flutter would copy megabytes 30 times a second.
- **Volume trigger, iOS:** [AVCaptureEventInteraction](https://developer.apple.com/documentation/avkit/avcaptureeventinteraction)
  (iOS 17.2+) is Apple's route. It is documented **for capture use only** and
  works only while the camera runs. A shot does capture and analyse a frame,
  but App Review may still object under guideline 2.5.9, so an on-screen
  trigger must always exist. It also covers older iOS versions.
- **Volume trigger, Android:** handle the volume keys in the activity, only
  during a match.
- **Torch:** stays on continuously. Lock exposure and white balance the same
  way in the lobby and in the match, or colours shift between the two.
- **Heat and battery:** 720p at 30 fps, models run only on a shot, a cooldown
  between shots, preview drops to 24 fps when the phone reports it is hot, and
  the torch battery forces rest periods.

## Network limits that affect the design

- **Players per hotspot:** Apple says the limit
  [depends on the carrier and iPhone model](https://support.apple.com/111785);
  users report 3 to 10. For 6 to 8 players, prefer a WiFi router or an Android
  host.
- **Guest WiFi** often blocks phones from reaching each other. The app must
  detect that and suggest a hotspot.
- **Android 17:** apps targeting SDK 37 need the
  [ACCESS_LOCAL_NETWORK](https://developer.android.com/privacy-and-security/local-network-permission)
  runtime permission.

## Risks, highest first

1. **Bare or short-sleeved arms can't be identified.** The brief's hard
   requirement holds only when clothing or a band is on the arm.
2. **Dark sleeves:** hard to detect and hard to tell apart.
3. **Torch light** washes out colours up close and fades within metres.
4. **Motion blur** on the trigger frame, worst in the dark.
5. **Latency on mid Android** with a model big enough for risk 2.
6. **App Review** and the volume trigger.
7. **Wrong hits** if the limits are tuned on too few people.
8. **Heat** in long matches with camera and torch on.

## What the PoC must prove, in order

Real phones, at least 6 people, at least 300 shots each by day and by torch.

| Question | Pass |
|---|---|
| Arm-only, long sleeve, 2–6 m: is the limb found? | ≥ 85 % |
| Arm-only, long sleeve: right player? | ≥ 75 % right, **≤ 2 % wrong player**, the rest misses |
| Whole body, 2–10 m: right player and part? | ≥ 90 %, ≤ 1 % wrong player |
| Night Ops, 3–5 m, arm-only | ≥ 60 % right, ≤ 2 % wrong player |
| Empty shots | ≤ 1 % false hits |
| Latency | the targets above |
| 15-minute match | no thermal shutdown, battery drop recorded |

If the arm-only rows fail, we stop and choose between: a coloured band for
every player on both arms, our own trained model, or long sleeves as a rule.

## Not verified
- Speed on any phone, and accuracy on real players: needs the PoC.
- Whether App Review accepts the volume trigger.
- The licence of each published OSNet weight file, and of the synthetic
  datasets (RandPerson, ClonedPerson) a trained fallback could use.
