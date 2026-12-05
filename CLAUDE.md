# DrowsyGuard
iOS 18 app (SwiftUI). Project file is generated: edit `project.yml`, run `xcodegen`. Never commit `*.xcodeproj` edits.

**Read `TEAM_PLAN.md` first.** It holds the product flow, who owns what, and the API contract.

## Rules
- Stay inside your role in `TEAM_PLAN.md`. The API contract and shared models change only after telling the team.
- No secrets in the app or the repo. LLM and other keys live on the backend only.
- Drive screen is voice-first: nothing the driver must read or tap while moving.
- Microphone, HealthKit and the Control Center control must be tested on a real iPhone.
- Note: the starter code (`AlertnessMonitor`, `StartAlertnessIntent`) predates the plan and needs reworking to match it.
