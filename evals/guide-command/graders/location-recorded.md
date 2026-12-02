---
type: regex
target: { source: file, path: .umbraco-upgrade/state.json }
pattern: '"guideLocation"\s*:\s*"project-root"'
arm: with-only
---

The answer to where the guide goes is recorded in state, so the next run does not ask again.
