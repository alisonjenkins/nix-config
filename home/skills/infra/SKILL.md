---
name: infra
description: >-
  Use when deploying, changing cluster or cloud state, debugging a running service or a failed activation, or reaching for kubectl, terraform, aws, gh, deploy-rs, nixos-rebuild, darwin-rebuild, home-manager switch, or just switch/deploy. Also AccessDenied/IAM debugging. Carries the infrastructure-as-code-first rule and when live-system changes need the user's OK first.
metadata:
  summary: "Use for deploy, kubectl, terraform, aws, deploy-rs, nixos-rebuild, home-manager switch, failed activation, IAM AccessDenied; IaC first."
---

# Infrastructure

## The rule

**Infrastructure as code first.** Propose the change in the IaC repo and let
CI/CD apply it. Direct mutation (cloud consoles, ad-hoc `kubectl edit`, `aws`
writes) is sometimes acceptable for personal infra, but **always ask the user
first**. Never mutate live infra unprompted.

Reading live state is always fine and usually the right first step: check
what is deployed before proposing a change to what should be.

## Working rules

- **Idempotence.** Check current state before mutating. Every operation is
  safe to re-run.
- **Retry transient failures** with backoff before giving up. When a subtask
  is unrecoverable, deliver the rest and report the gap.
- Timestamps in reports and logs are ISO8601 UTC.
- Prefer machine-and-human-readable output (`--json`, `-o json`, markdown
  tables) over free-form dumps.
- Resolve tools through the devshell or `nix-shell` rather than assuming they
  are on `PATH`.
- Answer questions about a vendor's limits or features (AWS, a Helm chart,
  an operator) from its current docs, not memory, and cite the page.

## Routing

| Working with | Read |
|---|---|
| This flake: build, switch, deploy-rs, remote hosts | [nix.md](nix.md) |
| Clusters, pods, workload debugging | [kubernetes.md](kubernetes.md) |
| Providers, modules, plan/apply | [terraform.md](terraform.md) |
| Accounts, credentials, cloud resources | [aws.md](aws.md) |
| Issues, PRs, releases, repo and code search | [github.md](github.md) |
