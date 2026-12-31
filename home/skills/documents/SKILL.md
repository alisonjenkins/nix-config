---
name: documents
description: >-
  Use when asked to produce, read, edit or extract from a real document file, such as a report, memo, letter, deck, spreadsheet or template as .docx, .pdf, .pptx or .xlsx, when planning or building a consulting-style, strategy or board deck, a storyline or a ghost deck, when drafting long-form writing alongside the user, when writing an announcement or update aimed at other people, or when making an animated GIF for Slack. Routes to the specialist skill that does the work. Not for source code or markdown in a repo.
metadata:
  summary: "Use for .docx, .pdf, .pptx or .xlsx files, spreadsheets, memos, reports, decks, strategy storylines, long-form drafting; routes to the specialist skill."
---

# Documents

This family keeps the specialist document skills out of the baseline listing
until relevant. Each entry below is a full skill: **invoke it** rather than
working from this page.

| The ask | Invoke |
|---|---|
| Word documents: create, read, edit, find-and-replace, tracked changes, comments, letterheads, tables of contents | `/docx` |
| PDFs: read, extract, split/merge, fill forms | `/pdf` |
| Ordinary PowerPoint work: build, edit, extract slides, fill a template | `/pptx` |
| Consulting-style, strategy or board decks: storyline, action titles, ghost deck, sourced numbers | `/hire-your-mck`, or `/pptx` if it is not in the skill list |
| Excel workbooks: read, write, formulas, formatting | `/xlsx` |
| Long-form writing worked on **with** the user over several turns: specs, essays, proposals | `/doc-coauthoring` |
| Announcements, status updates, and other writing aimed at colleagues | `/internal-comms` |
| Animated GIFs sized and paced for Slack | `/slack-gif-creator` |

## Availability

These leaves are installed for Claude Code. Another runtime may lack them: check
before promising a `.docx`, and say the format is unavailable rather than
improvising a substitute. Claude cloud sessions have no `/hire-your-mck`: use
`/pptx` there.

## Choosing

- The **file format asked for** decides the first four. "Report" with no
  format: ask before generating a binary file.
- **Two deck skills.** `hire-your-mck` builds a new deck from an argument and
  its evidence. It cannot edit an existing `.pptx` or fill a company template:
  that is `pptx`.
- `doc-coauthoring` is a *process* (drafting alongside the user), not a
  format; it composes with the format skills.
- None of these cover source code, config files, or markdown in a repo. That
  is ordinary editing; see `programming`.
