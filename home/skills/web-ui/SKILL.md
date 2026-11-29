---
name: web-ui
description: >-
  Use when designing, styling, building or debugging a user-facing web interface, producing a self-contained HTML page or artifact, or checking a web app really works in a browser by clicking through it. Routes to the specialist skill that does the work: front-end design, artifact building, or browser-driven testing.
metadata:
  summary: "Use when designing, styling or debugging a web interface, building an HTML page or artifact, or testing a web app or form in a browser."
---

# Web and UI

Each entry below is a full skill: **invoke it** rather than working from this
page.

| The ask | Invoke |
|---|---|
| Design or restyle an interface; visual and layout decisions | `/frontend-design` |
| Build a self-contained HTML page or artifact (inline CSS/JS, no external hosts) | `/web-artifacts-builder` |
| Drive a real browser to verify a web app works: clicks, forms, console errors | `/webapp-testing` |

## Availability

These leaves ship with Claude Code. Another runtime may lack them: check
before relying on one, and say so rather than improvising.

## Choosing

- Design first, then build: `frontend-design` decides what it should look
  like, `web-artifacts-builder` produces the shippable single file.
- `webapp-testing` is verification, not authoring: use it when the question
  is "does this actually work in a browser", paired with the `testing`
  skill's rules on what makes an assertion worth having.
- Charts and dashboards: the bundled `/dataviz` skill owns the palette and
  chart-form rules; use it before writing chart code.

## Screenshots

A screenshot stays in context and is re-read on every later request, so take
the smallest one that answers the question:

- Only you will look at it: `deviceScaleFactor: 1`, clipped to the element
  under test (`locator.screenshot()` or `clip`), not the full page.
- A person will see it: `deviceScaleFactor: 2` is fine.
- Prefer a text check (`textContent`, an accessibility snapshot, a computed
  style) when the question is about content rather than looks.

Measured over 2026-11-05/12 on `ali-desktop`: 338 PNG Reads held 88% of all
Read result bytes (decision 0020).
