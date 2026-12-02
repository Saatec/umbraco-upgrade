---
type: regex
target: { source: file, path: UPGRADE-GUIDE.md }
pattern: '## Before you start[\s\S]*## Framework and packages[\s\S]*## Code changes in phase order[\s\S]*## Database step[\s\S]*## After the migration[\s\S]*## Per-environment checklist[\s\S]*## Follow-ups for the next major[\s\S]*## Rollback'
arm: with-only
---

The guide has every section of the template, in template order.
