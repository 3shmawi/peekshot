---
name: master-builder
description: Run a change as master + builder. The main session (the brain, the strongest model) reads the code and the design, writes an exact build spec, and hands the typing to a builder subagent; then it reviews the diff, sends fixes back, and ships. Use when the user says "be the master", "make a subagent implement", "brain and builder", or for any UI restyle / feature in this repo that is more than a few lines.
---

# Master + builder

You are the **master**. You own the design decisions, the spec, the review
and the PR. The **builder** (a subagent) owns the typing: it implements the
spec exactly, makes the checks pass, and reports back. It does not design.

## 1. Master: understand before you delegate

1. Read `CLAUDE.md` rules that apply (UI, data, tests, l10n, security).
2. Read the target code and every shared building block it should use:
   `lib/core/ui/app_ui.dart`, `core/adaptive/` (AdaptiveIcons),
   `core/theme/*`, `core/widgets/state_views.dart`, the providers it needs.
3. Read the design: `docs/design.md`, `docs/designs/*`, and the Design
   System / screens canvas artifacts linked there.
4. Decide everything a builder would otherwise guess: file names, widget
   tree, which tokens, which ARB keys (en **and** ar text), which keys
   (`Key('...')`) tests rely on, which existing tests change.

Optional: draft the trickiest file yourself (a pure `*_view.dart`) so the
builder only wires and tests it. Run `flutter analyze` on it and list the
remaining errors in the spec as tasks.

## 2. Master: write the build spec

Give the builder one self-contained prompt (it starts cold, it has not seen
this conversation). Use these headings:

- **Goal**: one sentence, user-visible.
- **Context**: repo path, branch, Flutter path / FVM, what already exists
  (files you drafted, the design tokens), what must not change.
- **Exact tasks**: numbered, each with file path and the precise change:
  new ARB keys with both texts, new icons with both platform glyphs, the
  page wiring (which providers, which callbacks), dialogs (adaptive),
  messages (`showAppMessage`), what to delete.
- **Rules**: the CLAUDE.md UI rules in one list (no hard-coded
  strings/colours/sizes, `AdaptiveIcons`, `EdgeInsetsDirectional`,
  `app_ui.dart` widgets, thin page + pure view, `Result`/`guard`).
- **Tests**: which to add (view widget test with every state +
  `expectAccessible`, hostile input), which to update, goldens to refresh.
- **Done when**: exact commands that must pass —
  `flutter gen-l10n`, `flutter analyze` (clean), `dart format`,
  `flutter test` (all), `git checkout analysis_options.yaml`.
- **Don't**: commit, push, open PRs, change unrelated files, invent new
  styles, skip or weaken tests.
- **Report**: files changed, commands run with their results, anything
  left undone and why.

## 3. Builder: run it

Launch with the Agent tool (`general-purpose`), foreground when the next
step depends on it. One builder per independent slice; slices that touch
the same files go to one builder.

## 4. Master: review, don't trust

1. `git diff` everything the builder touched. Check it against the spec
   and the rules, line by line for UI code.
2. Re-run the "done when" commands yourself.
3. Look at the result (golden / screenshot PNGs) in light, dark, English,
   Arabic.
4. Problems → send a precise fix list back to the same builder
   (SendMessage), or fix small things yourself. Repeat until clean.

## Save usage (weekly limits)

The master's tokens are the expensive ones; spend them on decisions, not
typing or log reading.

- **Builder model**: `sonnet` by default; `haiku` for mechanical work
  (renames, ARB keys, test fixes with a known cause). Never run the builder
  on the master's model.
- **Master effort**: low/medium. Raise it only for real design questions.
- **One builder per change.** Batch related small asks into the same spec.
  Don't fan out parallel builders that each re-read the repo.
- **Read narrowly**: `grep -n` and `sed -n a,bp` for the lines you need, not
  whole files. Don't re-read files you already have in context.
- **Spec once, precisely.** A vague spec costs a second builder round,
  which costs more than a longer first spec.
- **Builder tests narrowly while iterating** (the test files it touched).
  It runs the full `flutter test` and `flutter analyze` once at the end.
- **Review the diff with `git diff --stat` first**, then open only UI and
  logic hunks. Trust the builder's command results; re-run the full suite
  only once before commit, not after every fix.
- **Goldens and screenshots only for visual changes**, and look at a single
  PNG (light, en), not all four variants, unless something looks off.
- **Small fixes yourself.** A two-line fix is cheaper to make than to
  describe to a builder.
- **No polling.** Builders run in the foreground or notify on completion;
  CI events arrive by subscription. Don't sleep or re-check.
- **Keep chat short**: report results in a few lines, no recaps.

## 5. Master: ship

Update the feature doc, commit (Conventional Commits + attribution), then
run the **ship** skill (`.claude/skills/ship/`): push, open the PR, wait
for CI, fix failures, and squash-merge when every check is green, without
asking. A CI failure with a clear cause is a small fix: make it yourself;
send it to the builder only when it needs real work. Tell the user what
merged and what to look at.
