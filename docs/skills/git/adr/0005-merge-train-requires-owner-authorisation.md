# 0005. Merge train requires the owner's authorisation

- Status: Accepted
- Date: 2026-11-30

## Context

The merge train ([0004](0004-batch-merges-with-a-merge-train.md)) lands
every open PR that carries `queue:ready`, is green, signed and free of
fixups. Its only check on who is behind a PR was the PR author: the repo
owner, or any bot.

That left two holes:

- **The label is the approval.** Anyone with triage access can add a
  label. Adding `queue:ready` to a PR landed it on the default branch with
  no review from the repo owner.
- **"Any bot" is too wide.** The bot test matched `[bot]` and `app/` login
  shapes and the `is_bot` flag. Any GitHub App installed on a repo, not
  only Renovate, could open a PR the train would land.

The repo owner asked on 2026-11-30 for the rule to be: the train lands a
labelled PR only if the owner approved its current head, or the PR is
authored by the owner or by Renovate. The owner cannot approve her own
PRs, so her PRs need no review.

## Decision

`merge-train.sh` asks a separate helper, `scripts/merge-train-gate.sh`,
about every candidate before it checks CI. The helper reads the REST API
and authorises a PR at a given head SHA only when both of these hold:

1. **The owner, or Renovate on its own PR, applied the label.** The last
   `labeled` or `unlabeled` event for `queue:ready` in the issue events
   must be a `labeled` event whose actor is the owner. Renovate's label
   counts only on a PR Renovate authored. A label added or re-added by
   anyone else denies the PR, even if the owner labelled it earlier.
2. **One of these is true:**
   - The PR author is the owner.
   - The PR author is Renovate and every commit on the PR is authored by
     Renovate.
   - The owner's latest review that is not a comment is `APPROVED`, on
     exactly the head SHA the train will merge.

Identity is GitHub's numeric account id and account type, never a login,
display name or branch name. The owner is id `1176328`, type `User`.
Renovate is id `29139614`, type `Bot`. A login can be renamed, and an App
can pick a name that looks like another's, but the id cannot be reused.

The helper also checks that GitHub's head SHA equals the SHA the train
read from `gh pr list`. The train merges that exact SHA, so an approval on
it covers what lands.

Any failed lookup, or JSON the helper cannot read, skips the PR for this
run. The timer runs again in 15 minutes. The gate never fails open.

## Alternatives rejected

- **Trust the label only when the owner applied it.** Fixes the label
  hole, but an outsider could still push to their own branch after the
  label. Approval on the exact head closes that.
- **Approval required for every PR.** GitHub does not let the owner
  approve her own PRs, so her PRs would never land.
- **A required-review branch protection rule.** It blocks the owner's own
  PRs for the same reason, and the train fast-forwards the default branch
  directly, which a review rule does not see.
- **Match Renovate on its login, `renovate[bot]`.** An App with a
  look-alike name, or a User account renamed to it, would pass.
- **Check commit authors on the owner's PRs too.** Her commits are made
  by agents under a different git identity, so GitHub cannot link them to
  her account. The check would deny every one of her PRs.
- **Retry failed lookups inside the helper.** A skipped PR costs one timer
  interval. Retrying would add code for no safety gain.

## Consequences

- An outsider's PR lands only after the owner approves its latest commit.
  Any push after the approval needs a new one.
- A dismissed approval, or a later "changes requested", stops the PR.
- Bots other than Renovate need an approval. Today none of them labels
  PRs: nix-config's flake.lock updater keeps its own auto-merge.
- A Renovate PR that someone else pushed a commit to needs an approval.
- Every candidate costs three or four extra REST calls per run.
- **Residual risk.** A collaborator with write access can push to the
  owner's own PR branch after she labels it. The gate cannot tell that
  push apart, because her own commits are not linked to her account
  either. The push still has to be signed when the repo's train requires
  signatures, and it still has to pass CI. Keep write access to the
  owner alone.
- Agents act with the owner's token, so a label an agent adds counts as
  hers. Guard 5 of 0004 still holds: agents never add `queue:ready`
  unless the user names the merge train.
- Renovate's own label counts only on its own PRs. Today no repo's
  Renovate config adds `queue:ready`; this keeps that option open.

## Revisit when

- Someone other than the owner gets write access to a train repo.
- Another bot needs to land PRs without review.
- Agent commits are made under an identity GitHub links to the owner.
