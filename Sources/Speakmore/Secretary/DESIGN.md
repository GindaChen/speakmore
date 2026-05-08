# Secretary Trigger Design

This document defines how secretary mode should decide when buffered speech becomes actionable work.

## Problem

The secretary is always listening, but speech does not map cleanly to execution boundaries.
Natural pauses, half-finished thoughts, and narration often look like commands if the system only uses silence or keyword spotting.

The core product question is not generic sentiment analysis.
It is execution readiness:

- what is the user talking about
- is the user finished enough to act
- should the system act now or keep buffering

## Current Decision

The default secretary mode is:

1. always listen in the background
2. continuously buffer transcript context
3. require an explicit commit gesture before planning

The explicit commit gesture is `Right Shift`.

When `Right Shift` is pressed in secretary mode:

1. any live draft is frozen into the secretary transcript buffer
2. the current buffered context becomes the planning snapshot
3. secretary planning runs against that snapshot
4. pending tasks are updated from the planning result

This keeps passive capture and active execution separate.

## Trigger Modes

### 1. Explicit Commit

This is the default shipping mode.

- transcript is captured continuously
- no automatic planning happens while the user is still talking
- `Right Shift` commits the current context into planning
- task execution remains a separate explicit step

This gives the user a stable contract:
"listen all the time, but only act when I commit."

### 2. Automatic Detection

This preserves the existing wake-word and text-analysis path.

- transcript is debounced into intent classification
- wake words and basic text rules decide whether the secretary was addressed
- the readiness classifier decides whether enough detail exists to plan

This mode is useful for experiments, but it is not the safest default.

### 3. Advanced Automatic Detection

This is the future mode.

It can combine:

- text-side execution-readiness classification
- semantic turn detection
- prosody or hesitation signals

Candidate directions include real-time semantic VAD and provider-level turn detection.
Those signals should be treated as readiness hints, not as the primary contract for execution.

## Separation Of Concerns

The implementation should keep these concerns separate:

- capture interpretation
  What topic, task, or request is emerging from the rolling transcript.
- execution readiness
  Whether the current buffered context is complete enough to plan.
- execution authorization
  Whether the product should actually act now.

`Right Shift` currently answers the third question.

## Why This Shape

Background agents are expensive and error-prone when speech boundaries are uncertain.
The explicit commit path gives most of the user benefit without requiring near-perfect automatic end-of-request detection.

That makes it the right default even if richer automatic behavior is explored later.

## Next Steps

- add trigger mode selection in Settings
- introduce a dedicated readiness classifier instead of overloading intent detection
- evaluate semantic turn detection behind the current STT pipeline
- keep auto-execution behind an explicit opt-in
