# ci-workflows

Centralized, reusable GitHub Actions workflows and shared Google AI (Gemini) PR review defaults.

## What's Inside
- `.github/workflows/ci.yml` — Reusable Node.js CI (`npm ci`, lint, typecheck, `npm test --if-present`, build).
- `.github/workflows/gemini-review.yml` — Read-only Gemini PR review (posts resolvable inline review threads) and `@gemini-review` thread replies.
- `.github/workflows/ai-pr-fix.yml` — Separate opt-in auto-fix workflow (triggers on `@gemini-fix`, `auto-fix` label, or `workflow_dispatch`), verifies changes, pushes to the PR branch, and resolves addressed threads.
- `.github/workflows/ai-issue-to-pr.yml` — Reusable Gemini CLI issue-to-PR pipeline (triggers on `ai-ready` label or `workflow_dispatch`, verifies changes with auto-retry, opens a PR).
- `gemini/config.json` — Default model, prompt path, diff size cap, and `<TICKET>-<slug>` team overrides.
- `gemini/prompts/review.md` — Shared default review instructions (overridden by a calling repo's root `review.md`).
- `templates/` — Minimal caller workflows to copy into new repositories.
- `scripts/onboard-repo.sh` — One-command CLI to sync workflows, AI labels, Actions PR permission, and secrets/variables to one repo or `--all` your repos.

## How Precedence Works (Review Instructions & Config)
Every review reads overrides from the calling repo's **target (base) branch** so a PR cannot weaken its own review rules:
1. `<caller>/review.md` (on base branch)
2. `<caller>/.github/gemini/prompts/review.md` (or path from `config.json`)
3. `ci-workflows/gemini/prompts/review.md` (shared default)

## Onboarding a New Repo (1-Command Setup)

Run `scripts/onboard-repo.sh` from anywhere (requires authenticated `gh` CLI with `workflow` scope — run `gh auth refresh -s workflow` once if needed):

```bash
# Preview across all your non-archived, non-fork repos
curl -fsSL https://raw.githubusercontent.com/chrisdews/ci-workflows/main/scripts/onboard-repo.sh | bash -s -- --all --dry-run

# Onboard a single repo (opens a PR with workflows + sets labels, Actions PR permission & secrets)
curl -fsSL https://raw.githubusercontent.com/chrisdews/ci-workflows/main/scripts/onboard-repo.sh \
  | GEMINI_API_KEY="your-key" AI_PR_TOKEN="your-pat" bash -s -- my-repo

# Roll out to all your repos at once
curl -fsSL https://raw.githubusercontent.com/chrisdews/ci-workflows/main/scripts/onboard-repo.sh \
  | GEMINI_API_KEY="your-key" AI_PR_TOKEN="your-pat" bash -s -- --all
```

Useful flags: `--direct` (commit straight to default branch instead of opening a PR), `--workflows ci,gemini-review,ai-issue-to-pr`, `--exclude repo1,repo2`, `--skip-secrets`, `--dry-run`.

### Manual Onboarding
1. Copy the caller workflows you want from `templates/.github/workflows/` (`ci.yml`, `gemini-review.yml`, `ai-issue-to-pr.yml`) into the new repo.
2. Add `GEMINI_API_KEY` as a repository Actions secret (never store secrets in this repo).
3. *(Optional)* Add a root `review.md` (or `AGENTS.md`) in the new repo for project-specific rules.
4. *(Optional)* Set a `GEMINI_MODEL` repository variable to override the default model.
5. *(For `ai-issue-to-pr.yml`)*
   - Enable **Allow GitHub Actions to create and approve pull requests** under **Settings → Actions → General**.
   - Create the `ai-ready` label once (status labels `ai-task`, `ai-in-progress`, `ai-pr-open`, `ai-failed` are auto-created on first run).
   - *(Recommended)* Add `AI_PR_TOKEN` (fine-grained PAT with **Contents**, **Issues**, and **Pull requests** *Read and write*) so AI-opened PRs automatically trigger `CI` and `Gemini PR Review`.
   - The **AI Task (Auto-PR)** Issue Form is inherited automatically across all `chrisdews/*` repos from [`chrisdews/.github`](https://github.com/chrisdews/.github).
6. *(Optional, enterprise)* Pass `use-vertex-ai: 'true'`, `gcp-project-id`, `gcp-location`, and the WIF secrets to call Gemini through Vertex AI instead of an API key.

> **Important:** Under a personal GitHub account (`chrisdews`), this repo must be **public** for other repos to call its reusable workflows (private cross-repo calling requires a GitHub Organization).

## Required Status Checks (Branch Ruleset)
When enforcing these reusable workflows on `main`/`master`, enable **Require conversation resolution before merging** and select:
- `ci / CI (Lint, Typecheck & Build)`
- `review / Automated PR Review`
