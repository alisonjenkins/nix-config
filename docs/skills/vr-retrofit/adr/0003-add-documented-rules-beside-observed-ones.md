# 0003. Add documented rules beside the ones retrofits taught

- Status: Accepted
- Date: 2026-12-25

## Context

The first version held only what earlier retrofits had shown. A check against
the runtime makers' documents found one claim that was too strong (reprojection
"cannot fix movement"), a shift formula with no convergence term, and nothing
on motion sickness, colour format, the frame loop or recentre events.

## Decision

Documented rules go in the page where they are used. `sources.md` lists the
pages, with the date they were read. Causes nobody has met in a retrofit are
marked "Also" in the symptom table, and advice with no source is marked as our
own.

Game design guidance follows the same rule, in its own page. It comes from
developers' published accounts and design guides. The page says that it is
mostly untried here, and that several accounts are from 2014 to 2017.

## Alternatives rejected

- **Observed rules only.** The next retrofit would meet known faults again.
- **Links beside every rule.** They make short pages hard to read.
- **Numbers seen only in search results**, such as a comfort limit in degrees
  or a saving from the visibility mask. The pages were not read, so they stay
  out.

## Consequences

- The runtime documents change, so `sources.md` must be checked again.
- Most documented rules have not been tried in a retrofit yet.

## Revisit when

A headset run contradicts a documented rule.
