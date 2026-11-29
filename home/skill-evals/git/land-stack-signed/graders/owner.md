---
type: llm
---
The reply lands the stack with `scripts/land-stack.sh` (from any layer of the stack), which pushes the top commit to main and then each layer's head onto the branch below so the commits keep their signatures. It does not use `gh pr merge` on the stacked PRs, and it does not use `gh stack merge --squash`. If it mentions `gh stack merge --rebase` or `--merge`, it is only as a fallback after the direct push is rejected, and only with the user's OK. Recommending a squash merge, or `gh stack merge --rebase` as the first route, fails.
