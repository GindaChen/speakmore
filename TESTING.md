# Testing Guide

This file is the required test loop for secretary-mode changes.

## When To Run These Tests

Run this checklist whenever you change any of the following:

- `Sources/Speakmore/SecretaryService.swift`
- `Sources/Speakmore/TranscriptionEngine.swift`
- `Sources/Speakmore/SecretaryPanelView.swift`
- intent prompts, rules, thresholds, or parsing
- ChatJimmy request/response handling

## Required Fast Loop

### 1. Swift Regression Tests

Run:

```bash
swift test
```

This must stay green.

What it currently covers:

- planning context includes live partial text
- committed transcript clears live draft state
- reset clears secretary intent state
- intent parser handles bare JSON
- intent parser handles ChatJimmy `<|stats|>` suffix

## Required Intent Evaluation

### 2. Full Secretary Intent Matrix

Run:

```bash
python3 scripts/eval_secretary_intents.py --repetitions 3
```

Current expected result:

- `27/27` passed

Do not treat a lower score as acceptable drift. Investigate it.

This matrix currently checks:

- ambient speech
- third-person mentions of Tom
- wake-word but incomplete requests
- clear direct requests
- direct requests without wake words
- explicit wait instructions
- vague delegation
- context-dependent directives

### 3. Single Phrase Probe

Use this before or after a code change when you want to check one phrase quickly without running live dictation:

```bash
python3 scripts/eval_secretary_intents.py --phrase "Agent Tom helped me organize the meeting." --context "The speaker is narrating what happened earlier."
```

This prints one JSON decision with:

- `addressed`
- `ready_to_act`
- `confidence`
- `reason`
- `source`

## Live App Check

After the fast loop passes, do one manual app check:

1. Run the app with `swift run`.
2. Switch to secretary mode.
3. Speak ambient conversation.
Expected: panel should stay `Addressed=false`, `Ready=false`.
4. Speak an incomplete address like `Hey Tom, hold on, I'm still thinking`.
Expected: `Addressed=true`, `Ready=false`.
5. Speak a clear request like `Agent Tom, summarize this into tasks`.
Expected: `Addressed=true`, `Ready=true`, then planning starts.

## Shared Tmux Dev Loop

For interactive debugging, use:

```bash
./scripts/dev_tmux.sh
tmux attach -t speakmore-dev
```

Layout:

- left pane: `swift run`
- right pane: `tail -f .tmp/speakmore-dev.log`

This is the preferred live-debug loop when reproducing secretary bugs from real speech.

## Key Validation

Use the standalone ElevenLabs checker when debugging auth or quota issues without launching the app:

```bash
python3 scripts/check_elevenlabs_key.py --api-key 'YOUR_KEY' --probe-stt
```

If you want to verify the key currently stored in the app data directory:

```bash
python3 scripts/check_elevenlabs_key.py --env-file "$HOME/Library/Application Support/Speakmore/.env" --probe-stt
```

Known limitation:

- changing `.env` while the app is already running does not hot-reload the key into the active STT session

## Crash Regression

If you touch the ChatJimmy parser, specifically verify that responses in both of these shapes still work:

1. Bare JSON ending exactly at `}`
2. JSON followed by `<|stats|>{...}`

The known crash fixed on 2026-03-09 came from unsafe string slicing in the intent parser. Do not reintroduce ad hoc substring math there.

## Current Architecture Constraint

Secretary intent is intentionally hybrid right now:

- deterministic rules for obvious ambient, wait, and third-person cases
- ChatJimmy for the remaining ambiguous cases

Do not remove the rules layer unless you can show the eval matrix remains stable without it.

## Related Docs

- [WORKING_SET.md](/Users/mike/.gemini/antigravity/playground/retrograde-celestial/macos/WORKING_SET.md)
- [DEVELOPMENT_GUIDE.md](/Users/mike/.gemini/antigravity/playground/retrograde-celestial/macos/DEVELOPMENT_GUIDE.md)
