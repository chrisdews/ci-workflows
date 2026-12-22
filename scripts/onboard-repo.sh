#!/usr/bin/env bash
set -euo pipefail

# Onboard or sync one or more GitHub repositories with shared workflows from
# chrisdews/ci-workflows, AI issue labels, Actions PR permission, and optional
# Actions secrets/variables.
#
# Can be run locally from a clone of ci-workflows OR remotely via curl:
#   curl -fsSL https://raw.githubusercontent.com/chrisdews/ci-workflows/main/scripts/onboard-repo.sh | bash -s -- my-repo

TEMPLATES_REPO="${CI_WORKFLOWS_REPO:-chrisdews/ci-workflows}"
TEMPLATES_REF="${CI_WORKFLOWS_REF:-main}"
SYNC_BRANCH="chore/sync-ci-workflows"

ALL_REPOS=false
DRY_RUN=false
DIRECT_PUSH=false
WORKFLOWS_CSV="ci,gemini-review,ai-issue-to-pr"
EXCLUDE_CSV=""
SKIP_WORKFLOWS=false
SKIP_LABELS=false
SKIP_SETTINGS=false
SKIP_SECRETS=false
TARGET_REPOS=()

usage() {
  cat <<'EOF'
Usage:
  onboard-repo.sh [OPTIONS] <repo> [<repo> ...]
  onboard-repo.sh [OPTIONS] --all

Target repos can be "owner/name" or just "name" (defaults to your GitHub login).

Options:
  --all                 Onboard all non-archived, non-fork repos you own
                        (automatically skips .github and ci-workflows)
  --dry-run             Show what would change without modifying GitHub
  --direct              Commit workflow files directly to default branch
                        (default: open/update a PR on chore/sync-ci-workflows)
  --workflows LIST      Comma-separated workflows to sync
                        (default: ci,gemini-review,ai-issue-to-pr)
  --exclude LIST        Comma-separated repo names to skip with --all
  --skip-workflows      Do not sync .github/workflows/*.yml
  --skip-labels         Do not create AI workflow labels
  --skip-settings       Do not enable "Allow Actions to create PRs"
  --skip-secrets        Do not sync GEMINI_API_KEY / AI_PR_TOKEN / GEMINI_MODEL
  -h, --help            Show this help message

Environment variables (synced when set, never printed):
  GEMINI_API_KEY        Set as repo Actions secret GEMINI_API_KEY
  AI_PR_TOKEN           Set as repo Actions secret AI_PR_TOKEN
  GEMINI_MODEL          Set as repo Actions variable GEMINI_MODEL

Examples:
  # Dry-run across all your repos
  ./scripts/onboard-repo.sh --all --dry-run

  # Onboard a single repo with secrets
  GEMINI_API_KEY="AIza..." AI_PR_TOKEN="github_pat_..." ./scripts/onboard-repo.sh my-app

  # Run from anywhere without cloning ci-workflows
  curl -fsSL https://raw.githubusercontent.com/chrisdews/ci-workflows/main/scripts/onboard-repo.sh | bash -s -- my-app
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --all) ALL_REPOS=true; shift ;;
    --dry-run) DRY_RUN=true; shift ;;
    --direct) DIRECT_PUSH=true; shift ;;
    --workflows) WORKFLOWS_CSV="${2:-}"; shift 2 ;;
    --exclude) EXCLUDE_CSV="${2:-}"; shift 2 ;;
    --skip-workflows) SKIP_WORKFLOWS=true; shift ;;
    --skip-labels) SKIP_LABELS=true; shift ;;
    --skip-settings) SKIP_SETTINGS=true; shift ;;
    --skip-secrets) SKIP_SECRETS=true; shift ;;
    -h|--help) usage; exit 0 ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      TARGET_REPOS+=("$1")
      shift
      ;;
  esac
done

for CMD in gh jq base64; do
  if ! command -v "$CMD" >/dev/null 2>&1; then
    echo "Error: required command '$CMD' is not installed." >&2
    exit 1
  fi
done

if ! gh auth status >/dev/null 2>&1; then
  echo "Error: gh CLI is not authenticated. Run 'gh auth login' first." >&2
  exit 1
fi

GH_USER=$(gh api user --jq '.login')

if [ "$ALL_REPOS" = false ] && [ "${#TARGET_REPOS[@]}" -eq 0 ]; then
  echo "Error: specify at least one repo or pass --all." >&2
  usage >&2
  exit 1
fi

# Locate local templates dir if running from a clone of ci-workflows; else fetch raw from GitHub.
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fi
LOCAL_TEMPLATES_DIR=""
if [ -n "$SCRIPT_DIR" ] && [ -d "${SCRIPT_DIR}/../templates/.github/workflows" ]; then
  LOCAL_TEMPLATES_DIR=$(cd "${SCRIPT_DIR}/../templates/.github/workflows" && pwd)
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# Parse requested workflow names
WORKFLOW_FILES=()
OLD_IFS="$IFS"
IFS=','
for WF in $WORKFLOWS_CSV; do
  WF=$(printf '%s' "$WF" | tr -d '[:space:]')
  [ -z "$WF" ] && continue
  case "$WF" in
    *.yml|*.yaml) WORKFLOW_FILES+=("$WF") ;;
    *) WORKFLOW_FILES+=("${WF}.yml") ;;
  esac
done
IFS="$OLD_IFS"

if [ "$SKIP_WORKFLOWS" = false ]; then
  mkdir -p "${TMP_DIR}/workflows"
  for WF_FILE in "${WORKFLOW_FILES[@]}"; do
    if [ -n "$LOCAL_TEMPLATES_DIR" ] && [ -f "${LOCAL_TEMPLATES_DIR}/${WF_FILE}" ]; then
      cp "${LOCAL_TEMPLATES_DIR}/${WF_FILE}" "${TMP_DIR}/workflows/${WF_FILE}"
    else
      RAW_URL="https://raw.githubusercontent.com/${TEMPLATES_REPO}/${TEMPLATES_REF}/templates/.github/workflows/${WF_FILE}"
      if ! curl -fsSL "$RAW_URL" -o "${TMP_DIR}/workflows/${WF_FILE}"; then
        echo "Error: could not fetch template ${WF_FILE} from ${RAW_URL}" >&2
        exit 1
      fi
    fi
  done
fi

is_excluded() {
  local name="$1"
  local full="$2"
  [ "$name" = ".github" ] && return 0
  [ "$name" = "ci-workflows" ] && return 0
  [ -z "$EXCLUDE_CSV" ] && return 1
  local old_ifs="$IFS"
  IFS=','
  for ex in $EXCLUDE_CSV; do
    ex=$(printf '%s' "$ex" | tr -d '[:space:]')
    if [ "$name" = "$ex" ] || [ "$full" = "$ex" ]; then
      IFS="$old_ifs"
      return 0
    fi
  done
  IFS="$old_ifs"
  return 1
}

if [ "$ALL_REPOS" = true ]; then
  while IFS= read -r repo_full; do
    [ -z "$repo_full" ] && continue
    repo_name="${repo_full#*/}"
    if is_excluded "$repo_name" "$repo_full"; then
      continue
    fi
    TARGET_REPOS+=("$repo_full")
  done < <(gh repo list "$GH_USER" --source --no-archived --limit 200 --json nameWithOwner --jq '.[].nameWithOwner')
fi

if [ "${#TARGET_REPOS[@]}" -eq 0 ]; then
  echo "No matching repositories found."
  exit 0
fi

sync_labels() {
  local repo="$1"
  local labels=(
    "ai-ready|0E8A16|Trigger automated AI PR creation"
    "ai-task|5319E7|Work ticket structured for AI implementation"
    "ai-in-progress|FBCA04|AI agent is currently implementing this issue"
    "ai-pr-open|1D76DB|AI has opened a pull request for this issue"
    "ai-failed|D93F0B|Automated AI implementation failed; check workflow logs"
  )

  for entry in "${labels[@]}"; do
    local name color desc
    name="${entry%%|*}"
    local rest="${entry#*|}"
    color="${rest%%|*}"
    desc="${rest#*|}"
    if [ "$DRY_RUN" = true ]; then
      echo "  [dry-run] ensure label: ${name}"
    else
      gh label create "$name" --repo "$repo" --color "$color" --description "$desc" 2>/dev/null || true
    fi
  done
  if [ "$DRY_RUN" = false ]; then
    echo "  [ok] labels ensured (ai-ready, ai-task, ai-in-progress, ai-pr-open, ai-failed)"
  fi
}

sync_actions_settings() {
  local repo="$1"
  local current_perm="read"
  local current_can_pr="false"
  local perm_json=""

  if perm_json=$(gh api "repos/${repo}/actions/permissions/workflow" 2>/dev/null); then
    current_perm=$(printf '%s' "$perm_json" | jq -r '.default_workflow_permissions // "read"')
    current_can_pr=$(printf '%s' "$perm_json" | jq -r '.can_approve_pull_request_reviews // false')
  fi

  if [ "$current_can_pr" = "true" ]; then
    echo "  [skip] Actions PR permission already enabled"
    return 0
  fi

  if [ "$DRY_RUN" = true ]; then
    echo "  [dry-run] enable Actions PR creation permission (keeping default_workflow_permissions=${current_perm})"
    return 0
  fi

  if gh api -X PUT "repos/${repo}/actions/permissions/workflow" \
      -f default_workflow_permissions="$current_perm" \
      -F can_approve_pull_request_reviews=true >/dev/null 2>&1; then
    echo "  [ok] enabled Allow GitHub Actions to create and approve pull requests"
  else
    echo "  [warn] could not update Actions workflow permissions (check repo admin access)"
  fi
}

sync_secrets() {
  local repo="$1"
  local any_set=false

  if [ -n "${GEMINI_API_KEY:-}" ]; then
    any_set=true
    if [ "$DRY_RUN" = true ]; then
      echo "  [dry-run] set secret GEMINI_API_KEY"
    else
      printf '%s' "$GEMINI_API_KEY" | gh secret set GEMINI_API_KEY --repo "$repo"
      echo "  [ok] set secret GEMINI_API_KEY"
    fi
  fi

  if [ -n "${AI_PR_TOKEN:-}" ]; then
    any_set=true
    if [ "$DRY_RUN" = true ]; then
      echo "  [dry-run] set secret AI_PR_TOKEN"
    else
      printf '%s' "$AI_PR_TOKEN" | gh secret set AI_PR_TOKEN --repo "$repo"
      echo "  [ok] set secret AI_PR_TOKEN"
    fi
  fi

  if [ -n "${GEMINI_MODEL:-}" ]; then
    any_set=true
    if [ "$DRY_RUN" = true ]; then
      echo "  [dry-run] set variable GEMINI_MODEL=${GEMINI_MODEL}"
    else
      gh variable set GEMINI_MODEL --body "$GEMINI_MODEL" --repo "$repo"
      echo "  [ok] set variable GEMINI_MODEL=${GEMINI_MODEL}"
    fi
  fi

  if [ "$any_set" = false ]; then
    echo "  [skip] no GEMINI_API_KEY / AI_PR_TOKEN / GEMINI_MODEL env vars exported"
  fi
}

sync_workflows() {
  local repo="$1"
  local default_branch="$2"

  local base_sha=""
  if ! base_sha=$(gh api "repos/${repo}/git/ref/heads/${default_branch}" --jq '.object.sha' 2>/dev/null); then
    echo "  [warn] repo appears empty (no '${default_branch}' branch); skipping workflows"
    return 0
  fi

  local changed_files=()
  for wf_file in "${WORKFLOW_FILES[@]}"; do
    local local_b64
    local_b64=$(base64 < "${TMP_DIR}/workflows/${wf_file}" | tr -d '\r\n')
    local remote_b64=""
    remote_b64=$(gh api "repos/${repo}/contents/.github/workflows/${wf_file}?ref=${default_branch}" --jq '.content // ""' 2>/dev/null | tr -d '\r\n' || true)
    if [ "$local_b64" != "$remote_b64" ]; then
      changed_files+=("$wf_file")
    fi
  done

  if [ "${#changed_files[@]}" -eq 0 ]; then
    echo "  [skip] all workflows already up to date on ${default_branch}"
    return 0
  fi

  if [ "$DRY_RUN" = true ]; then
    if [ "$DIRECT_PUSH" = true ]; then
      echo "  [dry-run] would update directly on ${default_branch}: ${changed_files[*]}"
    else
      echo "  [dry-run] would open PR (${SYNC_BRANCH} -> ${default_branch}) updating: ${changed_files[*]}"
    fi
    return 0
  fi

  local target_branch="$default_branch"
  if [ "$DIRECT_PUSH" = false ]; then
    target_branch="$SYNC_BRANCH"
    if gh api "repos/${repo}/git/ref/heads/${SYNC_BRANCH}" >/dev/null 2>&1; then
      gh api -X PATCH "repos/${repo}/git/refs/heads/${SYNC_BRANCH}" \
        -f sha="$base_sha" \
        -F force=true >/dev/null
    else
      gh api -X POST "repos/${repo}/git/refs" \
        -f ref="refs/heads/${SYNC_BRANCH}" \
        -f sha="$base_sha" >/dev/null
    fi
  fi

  for wf_file in "${changed_files[@]}"; do
    local remote_path=".github/workflows/${wf_file}"
    local content_b64
    content_b64=$(base64 < "${TMP_DIR}/workflows/${wf_file}" | tr -d '\r\n')
    local existing_sha=""
    existing_sha=$(gh api "repos/${repo}/contents/${remote_path}?ref=${target_branch}" --jq '.sha // ""' 2>/dev/null || true)

    local payload_file="${TMP_DIR}/payload.json"
    if [ -n "$existing_sha" ]; then
      jq -n \
        --arg msg "chore: sync ${wf_file} from ${TEMPLATES_REPO}" \
        --arg content "$content_b64" \
        --arg branch "$target_branch" \
        --arg sha "$existing_sha" \
        '{message: $msg, content: $content, branch: $branch, sha: $sha}' > "$payload_file"
    else
      jq -n \
        --arg msg "chore: add ${wf_file} from ${TEMPLATES_REPO}" \
        --arg content "$content_b64" \
        --arg branch "$target_branch" \
        '{message: $msg, content: $content, branch: $branch}' > "$payload_file"
    fi

    if ! gh api -X PUT "repos/${repo}/contents/${remote_path}" --input "$payload_file" >/dev/null 2>&1; then
      echo "  [error] failed to write ${remote_path}. If your gh token lacks 'workflow' scope, run: gh auth refresh -s workflow" >&2
      return 1
    fi
  done

  if [ "$DIRECT_PUSH" = true ]; then
    echo "  [ok] updated on ${default_branch}: ${changed_files[*]}"
  else
    local existing_pr=""
    existing_pr=$(gh pr list --repo "$repo" --head "$SYNC_BRANCH" --state open --json url --jq '.[0].url // empty')
    if [ -n "$existing_pr" ]; then
      echo "  [ok] updated existing PR: ${existing_pr}"
    else
      local pr_body
      pr_body="Syncs shared reusable workflow callers from \`${TEMPLATES_REPO}\`:\n"
      for wf_file in "${changed_files[@]}"; do
        pr_body="${pr_body}\n- \`.github/workflows/${wf_file}\`"
      done
      pr_body="${pr_body}\n\nThe **AI Task (Auto-PR)** Issue Form is inherited automatically from \`${GH_USER}/.github\`."
      local pr_url
      pr_url=$(gh pr create \
        --repo "$repo" \
        --base "$default_branch" \
        --head "$SYNC_BRANCH" \
        --title "chore: sync shared CI & AI workflows" \
        --body "$(printf '%b' "$pr_body")")
      echo "  [ok] opened PR: ${pr_url}"
    fi
  fi
}

echo "Syncing ${#TARGET_REPOS[@]} repository(ies) using templates from ${TEMPLATES_REPO}@${TEMPLATES_REF}..."
if [ "$DRY_RUN" = true ]; then
  echo "(dry-run mode — no changes will be written)"
fi

FAILURES=0
for raw_repo in "${TARGET_REPOS[@]}"; do
  if [[ "$raw_repo" == */* ]]; then
    repo="$raw_repo"
  else
    repo="${GH_USER}/${raw_repo}"
  fi

  echo ""
  echo "==> ${repo}"

  repo_json=""
  if ! repo_json=$(gh api "repos/${repo}" 2>/dev/null); then
    echo "  [error] repository not found or inaccessible: ${repo}" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  is_archived=$(printf '%s' "$repo_json" | jq -r '.archived')
  default_branch=$(printf '%s' "$repo_json" | jq -r '.default_branch')

  if [ "$is_archived" = "true" ]; then
    echo "  [skip] repository is archived"
    continue
  fi

  if [ "$SKIP_WORKFLOWS" = false ]; then
    if ! sync_workflows "$repo" "$default_branch"; then
      FAILURES=$((FAILURES + 1))
      continue
    fi
  fi

  if [ "$SKIP_LABELS" = false ]; then
    sync_labels "$repo"
  fi
  if [ "$SKIP_SETTINGS" = false ]; then
    sync_actions_settings "$repo"
  fi
  if [ "$SKIP_SECRETS" = false ]; then
    sync_secrets "$repo"
  fi
done

echo ""
if [ "$FAILURES" -gt 0 ]; then
  echo "Done with ${FAILURES} failure(s)." >&2
  exit 1
fi
echo "Done!"
