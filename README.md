# ci-workflows

Centralized, reusable GitHub Actions workflows and shared Google AI (Gemini) PR review defaults.

## What's Inside
- `.github/workflows/ci.yml` — Reusable Node.js CI (`npm ci`, lint, typecheck, `npm test --if-present`, build).
- `.github/workflows/gemini-review.yml` — Read-only Gemini PR review and `@gemini-review` thread replies.
- `.github/workflows/ai-issue-to-pr.yml` — Reusable Gemini CLI issue-to-PR pipeline (triggers on `ai-ready` label or `workflow_dispatch`, verifies changes with auto-retry, opens a PR).
- `gemini/config.json` — Default model, prompt path, diff size cap, and `<TICKET>-<slug>` team overrides.
- `gemini/prompts/review.md` — Shared default review instructions (overridden by a calling repo's root `review.md`).
- `templates/` — Minimal caller workflows to copy into new repositories.

## How Precedence Works (Review Instructions & Config)
Every review reads overrides from the calling repo's **target (base) branch** so a PR cannot weaken its own review rules:
1. `<caller>/review.md` (on base branch)
2. `<caller>/.github/gemini/prompts/review.md` (or path from `config.json`)
3. `ci-workflows/gemini/prompts/review.md` (shared default)

## Onboarding a New Repo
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
When enforcing these reusable workflows on `main`/`master`, select:
- `ci / CI (Lint, Typecheck & Build)`
- `review / Automated PR Review`
