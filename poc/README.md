# Peekshot PoC

Answers one question before we build the game: **can a phone tell which body
part and which player is under the crosshair, even when only an arm shows?**
Pass marks: [technical review](../docs/decisions/0002-technical-review.md).

A separate app (`com.mohager.peekshot.poc`) that never goes to a store.
Pictures stay in memory and are replaced by the next one. The results are
numbers only: players are P1 to P8, no names.

## Install
**Android:** GitHub → Actions → **PoC app** → latest run → Artifacts →
`peekshot-poc-apk`. Unzip and open the APK on the phone.

**iPhone**, on a Mac with the phone connected:
```bash
cd poc && flutter pub get && open ios/Runner.xcworkspace
```
In Xcode choose your team under Signing & Capabilities, then:
```bash
cd poc && flutter run --release
```

## Test
Best with 6 people, some in long sleeves, at least two dressed alike. Both a
mid-range Android and an iPhone.

1. **Check the picture:** fire once. The small picture must be upright and
   centred on what the crosshair shows. If not, stop and report it.
2. **Capture** each player from about 3 m, whole body in view, crosshair on
   the chest: front, back, left, right.
3. **Shoot.** First set who you aim at, the situation, body part and
   distance; then fire. The app compares its answer with yours.
   - `armOnly`: only an arm sticks out from behind a wall. 2, 4 and 6 m.
   - `open`: the whole person. 2, 5 and 10 m.
   - `empty`: walls, trees, furniture, clothes on a chair.
   - Move around, as in a game. Don't leave out bad shots.
4. **Night Ops:** dark place, torch on, capture everyone **again**, then
   repeat at 3 and 5 m.
5. Repeat with the other model (**Model: small / large**).
6. **Results → Copy all numbers** and send the text. Closing the app deletes
   everything, so copy first.

Aim for 300 shots by day and 300 by torch over all players. Even 50 arm-only
shots already tell us whether the idea is in trouble.

## Known limits
- On-screen trigger only. The volume button needs native code and doesn't
  affect accuracy.
- Runs on the processor, not the graphics chip, and prepares the picture in
  Dart, so times are the slow end of what is possible.
- Two people who overlap in the picture count as one body.
- White balance isn't locked, so colours can drift between capture and shot.
- The limits for "sure enough" are first guesses; the numbers will set them.

## Models
`assets/models/`, BodyPix by Google, Apache 2.0, made with
`tool/convert_models.py`. On 56 crops of two sample photos:

| | Small, 3.4 MB | Large, 24 MB |
|---|---|---|
| Right part, body in the open | 31 of 32 | 31 of 32 |
| Right part, arm or hand from behind a wall | 5 of 12 | 8 of 12 |
| False hits on background | 0 of 12 | 0 of 12 |

Two photos are a sanity check, not an accuracy figure.
