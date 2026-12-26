# Pin the developer specification tools

## Why
Different build dates produced different CLI versions, including development snapshots. An install failure could leave a developer image without either command.

## What Changes
Require OpenSpec 2.4.2 and Spec Kit 1.5.1 in the developer base. Verify the commands during build. Preserve local skill additions during the separate refresh.

## Capabilities
### Modified Capabilities
- shared-ai-cli-tooling — require versioned specification tooling in the developer family.

## Impact
Developer images inherit the pair. The factory validation lock, other image families and repository templates retain their existing owners.
