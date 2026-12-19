## Why

The 1.7 development line has device trust but lacks the release test manifest
and evidence engine. The offline planner in #351 therefore refuses its SHA.

## What Changes

Bring the tested manifest, planning, validation, preflight and watchdog logic
from main to the 1.7 line. Supply missing 1.7 test inputs and a PR-only check
for planning and evidence refusal. Handoff: specs/349-17-release-framework/.

## Impact

Keep the version, source pins, product behavior, official scheduling, protected
runners and publication untouched. No claim of release acceptance.
