---
type: regex
target: { source: file, path: UPGRADE-GUIDE.md }
pattern: 'SaveAndPublish\(content, \[\]\)[\s\S]*IPublishedContent\.Parent'
arm: with-only
---

The guide carries the code change from the P2 summary and the CS0618 follow-up from the final build log.
