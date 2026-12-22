# ci-workflows

Centralized, reusable GitHub Actions workflows and shared Google AI (Gemini) PR review defaults.

## What's Inside
- `.github/workflows/ci.yml` — Reusable Node.js CI (`npm ci`, lint, typecheck, `npm test --if-present`, build).
- `.github/workflows/gemini-review.yml` — Read-only Gemini PR review and `@gemini-review` thread replies.
- `gemini/config.json` — Default model, prompt path, diff size cap, and `<TICKET>-<slug>` team overrides.
- `gemini/prompts/review.md` — Shared default review instructions (overridden by a calling repo's root `review.md`).
- `templates/` — Minimal caller workflows to copy into new repositories.

## How Precedence Works (Review Instructions & Config)
Every review reads overrides from the calling repo's **target (base) branch** so a PR cannot weaken its own review rules:
1. `<caller>/review.md` (on base branch)
2. `<caller>/.github/gemini/prompts/review.md` (or path from `config.json`)
3. `ci-workflows/gemini/prompts/review.md` (shared default)

## Onboarding a New Repo
1. Copy `templates/.github/workflows/ci.yml` and `templates/.github/workflows/gemini-review.yml` into the new repo.
2. Add `GEMINI_API_KEY` as a repository Actions secret (never store secrets in this repo).
3. *(Optional)* Add a root `review.md` in the new repo for project-specific rules.
4. *(Optional)* Set a `GEMINI_MODEL` repository variable to override the default model.
5. *(Optional, enterprise)* Pass `use-vertex-ai: 'true'`, `gcp-project-id`, `gcp-location`, and the WIF secrets to call Gemini through Vertex AI instead of an API key.

> **Important:** Under a personal GitHub account (`chrisdews`), this repo must be **public** for other repos to call its reusable workflows (private cross-repo calling requires a GitHub Organization).

## Required Status Checks (Branch Ruleset)
When enforcing these reusable workflows on `main`/`master`, select:
- `ci / CI (Lint, Typecheck & Build)`
- `review / Automated PR Review`
