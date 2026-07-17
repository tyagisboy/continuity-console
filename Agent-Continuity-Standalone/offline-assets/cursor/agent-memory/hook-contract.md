# Hook Event Contract

## beforeSubmitPrompt
- Trigger: runs before each prompt submission.
- Input: prompt submission payload from Cursor.
- Output: JSON object with:
  - `continue` (boolean)
  - `user_message` (optional string)
- Current implementation returns `{ "continue": true }` (fail-open).

## afterAgentResponse
- Trigger: runs after each final assistant response.
- Input: final assistant response payload from Cursor.
- Output: no documented output fields.
- Current implementation returns `{}`.

## Continuity Workflow
1. `beforeSubmitPrompt` appends user turn, checks staleness, periodically rebuilds `current-handoff.md`.
2. `afterAgentResponse` appends assistant turn and updates `decision-index.md`.
