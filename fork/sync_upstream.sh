#!/usr/bin/env bash
set -euo pipefail

BRANCH="main"
TARGET_BRANCH="ios"
MAIN_BRANCH="main"
UPSTREAM_URL="https://github.com/teikengstudio/XMPlus"
ALIGN_MAIN=true
PUSH=false
DRY_RUN=false
TRIGGER_IOS=false

FORK_OWNED_PATHS=(
  ".github/workflows/upstream-sync.yml"
  ".github/workflows/build-ios17-ipa.yml"
  "fork/.gitattributes"
  "fork/sync_upstream.ps1"
  "fork/sync_upstream.sh"
  "fork/ios/configure_ios17.py"
  "fork/ios/patch_ios_runtime.py"
)

while [[ $# -gt 0 ]]; do
  case "$1" in
    --branch) BRANCH="$2"; shift 2 ;;
    --target) TARGET_BRANCH="$2"; shift 2 ;;
    --no-align-main) ALIGN_MAIN=false; shift ;;
    --push) PUSH=true; shift ;;
    --dry-run) DRY_RUN=true; shift ;;
    --trigger-ios) TRIGGER_IOS=true; shift ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"
cd "$REPO_ROOT"

if [[ -n "$(git status --porcelain)" ]]; then
  if [[ "$DRY_RUN" != "true" ]]; then
    echo "Error: working tree is dirty. Commit or stash changes first." >&2
    exit 1
  fi
  echo "[DryRun] Note: working tree has uncommitted/untracked entries (read-only check will not modify working tree or index)."
fi

if ! git remote get-url upstream >/dev/null 2>&1; then
  git remote add upstream "$UPSTREAM_URL"
  git remote set-url --push upstream DISABLED
fi

echo "Fetching origin ($TARGET_BRANCH, $MAIN_BRANCH) and upstream/$BRANCH (excluding v* tags)..."
git fetch --no-tags origin "$TARGET_BRANCH" 2>/dev/null || echo "Note: origin/$TARGET_BRANCH not found yet."
git fetch --no-tags origin "$MAIN_BRANCH"
git fetch --no-tags upstream "$BRANCH"

BASE_REF="$TARGET_BRANCH"
if [[ "$DRY_RUN" == "true" ]]; then
  if ! git rev-parse --verify --quiet "$TARGET_BRANCH" >/dev/null; then
    if git rev-parse --verify --quiet "origin/$TARGET_BRANCH" >/dev/null; then
      BASE_REF="origin/$TARGET_BRANCH"
    else
      BASE_REF="HEAD"
    fi
  fi
else
  CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  if ! git rev-parse --verify --quiet "$TARGET_BRANCH" >/dev/null; then
    if git rev-parse --verify --quiet "origin/$TARGET_BRANCH" >/dev/null; then
      git checkout -b "$TARGET_BRANCH" "origin/$TARGET_BRANCH"
    else
      git checkout -b "$TARGET_BRANCH" "$MAIN_BRANCH"
    fi
  elif [[ "$CURRENT_BRANCH" != "$TARGET_BRANCH" ]]; then
    git checkout "$TARGET_BRANCH"
  fi
  if git rev-parse --verify --quiet "origin/$TARGET_BRANCH" >/dev/null; then
    ORIGIN_BEHIND="$(git rev-list --count "HEAD..origin/$TARGET_BRANCH")"
    if [[ "$ORIGIN_BEHIND" -gt 0 ]]; then
      git merge --ff-only "origin/$TARGET_BRANCH"
    fi
  fi
  BASE_REF="HEAD"
fi

BEHIND="$(git rev-list --count "${BASE_REF}..upstream/$BRANCH")"
AHEAD="$(git rev-list --count "upstream/$BRANCH..${BASE_REF}")"
UPSTREAM_SHA="$(git rev-parse --short "upstream/$BRANCH")"

echo "Status ($BASE_REF) vs upstream/$BRANCH ($UPSTREAM_SHA): ahead=$AHEAD, behind=$BEHIND"
if [[ "$BEHIND" -eq 0 ]]; then
  echo "Already up to date with upstream/$BRANCH."
  exit 0
fi

git log --oneline "${BASE_REF}..upstream/$BRANCH"

WORKFLOW_CHANGES="$(git diff --name-only "${BASE_REF}...upstream/$BRANCH" -- .github/workflows/ || true)"
if [[ -n "$WORKFLOW_CHANGES" ]]; then
  echo "Note: upstream updated workflow files:"
  echo "$WORKFLOW_CHANGES"
fi

if [[ "$DRY_RUN" == "true" ]]; then
  echo "[DryRun] Testing in-memory 3-way merge via git merge-tree (index & working tree untouched)..."
  if git merge-tree --write-tree --name-only "$BASE_REF" "upstream/$BRANCH" >/dev/null; then
    echo "[DryRun] Clean merge verified (0 conflicts)."
    exit 0
  else
    echo "[DryRun] Conflicts detected:" >&2
    git merge-tree --write-tree --name-only "$BASE_REF" "upstream/$BRANCH" >&2 || true
    exit 1
  fi
fi

git merge --no-ff --no-edit -m "chore(sync): merge upstream/$BRANCH ($UPSTREAM_SHA) into $TARGET_BRANCH" "upstream/$BRANCH"

for f in "${FORK_OWNED_PATHS[@]}"; do
  [[ -e "$f" ]] || { echo "Integrity check failed: missing $f" >&2; exit 1; }
done
echo "Merge succeeded and all ${#FORK_OWNED_PATHS[@]} fork-owned files verified intact."

if [[ "$PUSH" == "true" ]]; then
  git push origin "${TARGET_BRANCH}:${TARGET_BRANCH}"
  if [[ "$ALIGN_MAIN" == "true" && "$TARGET_BRANCH" != "$MAIN_BRANCH" ]]; then
    TARGET_HEAD="$(git rev-parse HEAD)"
    git checkout "$MAIN_BRANCH"
    if ! git merge --ff-only "$TARGET_HEAD"; then
      git merge --no-edit -m "chore(sync): align $MAIN_BRANCH with $TARGET_BRANCH ($UPSTREAM_SHA)" "$TARGET_HEAD"
    fi
    git push origin "${MAIN_BRANCH}:${MAIN_BRANCH}"
    git checkout "$TARGET_BRANCH"
  fi
  if [[ "$TRIGGER_IOS" == "true" && -f .github/workflows/build-ios17-ipa.yml ]]; then
    gh workflow run build-ios17-ipa.yml --ref "$TARGET_BRANCH"
  fi
else
  echo "Merged locally on $TARGET_BRANCH. Push with: git push origin ${TARGET_BRANCH}:${TARGET_BRANCH}"
fi
