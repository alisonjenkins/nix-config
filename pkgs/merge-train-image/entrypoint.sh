#!/usr/bin/env bash
# Container entrypoint for the merge train (decision git/0006).
#
# Prepares a dedicated checkout and git identity for a non-interactive run,
# then hands over to merge-train.sh, which does all the landing work:
#
#   1. checks the environment and the mounted secrets, naming what is missing;
#   2. writes git config to $HOME: identity, an HTTPS credential helper that
#      reads $GH_TOKEN from the environment (the token is never written to
#      disk), and SSH commit signing with the mounted train key;
#   3. clones the repo into $TRAIN_CHECKOUT on first use, otherwise fetches
#      and throws away anything a killed run left behind (the checkout is used
#      by nothing else);
#   4. execs the merge train (binary, else merge-train.sh) with QUEUE_REQUIRE_SIGNED=true.
#
# Environment:
#   GH_TOKEN                 fine-grained token for the one repo (required)
#   TRAIN_REPO               owner/name, e.g. alisonjenkins/nix-config (required)
#   TRAIN_CHECKOUT           persistent checkout path (required)
#   TRAIN_SIGNING_KEY        path to the SSH private key that signs train merges (required)
#   TRAIN_GIT_NAME           commit author name (required)
#   TRAIN_GIT_EMAIL          commit author email (required)
#   TRAIN_GIT_URL            clone URL (default https://github.com/$TRAIN_REPO.git;
#                            tests point it at a local bare repo)
#   MERGE_TRAIN_BIN          Rust merge-train binary to exec (set by the image;
#                            wins over MERGE_TRAIN_SCRIPT)
#   MERGE_TRAIN_SCRIPT       merge-train.sh to exec when no binary is set
#   QUEUE_*                  passed through to merge-train.sh
set -euo pipefail

log() {
  printf '%s merge-train-entrypoint: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"
}

die() {
  echo "error: $*" >&2
  exit 1
}

missing=()
for var in GH_TOKEN TRAIN_REPO TRAIN_CHECKOUT TRAIN_SIGNING_KEY TRAIN_GIT_NAME TRAIN_GIT_EMAIL HOME; do
  if [[ -z "${!var:-}" ]]; then
    missing+=("$var")
  fi
done
if [[ -z "${MERGE_TRAIN_BIN:-}" && -z "${MERGE_TRAIN_SCRIPT:-}" ]]; then
  missing+=("MERGE_TRAIN_BIN or MERGE_TRAIN_SCRIPT")
fi
if ((${#missing[@]} > 0)); then
  die "missing environment: ${missing[*]} (see the CronJob in home-cluster clusters/home-cluster-1/flux-system/merge-train)"
fi

# home-cluster commits the Secret with PENDING placeholders so Flux can apply
# it before the owner fills it in. Until then there is nothing to do.
if [[ "$GH_TOKEN" == "PENDING" ]] ||
  { [[ -r "$TRAIN_SIGNING_KEY" ]] && [[ "$(head -c 7 "$TRAIN_SIGNING_KEY")" == "PENDING" ]]; }; then
  log "token_not_provisioned: the merge-train-github Secret still holds PENDING; nothing landed (see docs/merge-train.md in home-cluster)"
  exit 0
fi

if [[ ! "$TRAIN_REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
  die "TRAIN_REPO must be owner/name, got '$TRAIN_REPO'"
fi
if [[ ! -r "$TRAIN_SIGNING_KEY" ]]; then
  die "signing key not readable at $TRAIN_SIGNING_KEY (is the merge-train-github Secret mounted?)"
fi
if [[ -n "${MERGE_TRAIN_BIN:-}" ]]; then
  if [[ ! -x "$MERGE_TRAIN_BIN" ]]; then
    die "merge-train binary missing or not executable: $MERGE_TRAIN_BIN"
  fi
elif [[ ! -x "$MERGE_TRAIN_SCRIPT" ]]; then
  die "merge-train script missing or not executable: $MERGE_TRAIN_SCRIPT"
fi
if [[ ! -d "$HOME" || ! -w "$HOME" ]]; then
  die "HOME ($HOME) is not a writable directory"
fi

git_url="${TRAIN_GIT_URL:-https://github.com/$TRAIN_REPO.git}"

# ssh-keygen refuses a private key that others can read, and a Secret volume
# hands it over root-owned with fsGroup permissions. Copy it to a 0600 file.
key_copy="$HOME/.train-signing-key"
install -m 0600 /dev/null "$key_copy"
cat "$TRAIN_SIGNING_KEY" >"$key_copy"
if ! pubkey="$(ssh-keygen -y -f "$key_copy" 2>&1)"; then
  die "TRAIN_SIGNING_KEY is not a usable unencrypted SSH private key: $pubkey"
fi

export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
: >"$GIT_CONFIG_GLOBAL"
git config --global user.name "$TRAIN_GIT_NAME"
git config --global user.email "$TRAIN_GIT_EMAIL"
git config --global commit.gpgsign true
git config --global gpg.format ssh
git config --global gpg.ssh.program ssh-keygen
git config --global user.signingkey "$key_copy"
git config --global init.defaultBranch main
# Plain pointers are enough to merge; nothing here needs LFS content.
git config --global filter.lfs.smudge "cat"
git config --global filter.lfs.process ""
git config --global filter.lfs.required false
# Reads the token from the environment at each request.
# shellcheck disable=SC2016 # expanded by git's shell, not this one
git config --global credential.https://github.com.helper \
  '!f() { test "$1" = get || exit 0; echo username=x-access-token; echo "password=$GH_TOKEN"; }; f'
export GIT_TERMINAL_PROMPT=0

if [[ -d "$TRAIN_CHECKOUT/.git" ]]; then
  log "reusing checkout $TRAIN_CHECKOUT"
  cd "$TRAIN_CHECKOUT"
  git remote set-url origin "$git_url"
  # A run killed mid-merge (deadline, eviction) leaves its state here; the
  # checkout belongs to the train alone, so drop it.
  git merge --abort 2>/dev/null || true
  git reset --quiet --hard
  git clean -fdxq
  git fetch --quiet --prune origin
else
  if [[ -e "$TRAIN_CHECKOUT" && -n "$(ls -A "$TRAIN_CHECKOUT" 2>/dev/null)" ]]; then
    die "$TRAIN_CHECKOUT exists, is not empty and is not a git checkout; refusing to clone over it"
  fi
  log "cloning $TRAIN_REPO into $TRAIN_CHECKOUT"
  # Blobless: every commit for the merge-base, fixup and signature checks,
  # but file contents only for the trees the train checks out.
  git clone --quiet --filter=blob:none "$git_url" "$TRAIN_CHECKOUT"
  cd "$TRAIN_CHECKOUT"
fi

git config gpg.ssh.allowedSignersFile "$HOME/.allowed-signers"
printf '%s %s\n' "$TRAIN_GIT_EMAIL" "$pubkey" >"$HOME/.allowed-signers"

export QUEUE_WORKTREE="$TRAIN_CHECKOUT"
export QUEUE_ALLOWED_REPOS="${QUEUE_ALLOWED_REPOS:-$TRAIN_REPO}"
export QUEUE_REQUIRE_SIGNED=true
export GH_REPO="$TRAIN_REPO"

log "starting merge train for $TRAIN_REPO"
if [[ -n "${MERGE_TRAIN_BIN:-}" ]]; then
  exec "$MERGE_TRAIN_BIN" "$@"
fi
exec bash "$MERGE_TRAIN_SCRIPT" "$@"
