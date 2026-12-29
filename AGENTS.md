# Repository rules for AI coding agents

## Bump the app version on every PR

- The version lives in `lib/app_version.dart` (`appVersion`, rendered as `v1`, `v2`, …).
- It is displayed on the **Login screen** and the **Home page** so anyone can see which build is live.
- Whenever you create a pull request:
  1. Increment `appVersion` by 1 in that same branch (before pushing).
  2. State the new version in the PR body, e.g. `Version: v7`.
- Never reuse or reset the number; it only ever goes up, one step per PR.

## Every PR targets `main` — never stack PRs on feature branches

- Open pull requests with **base = `main`** only. A PR whose base is another
  feature branch merges into *that branch*, and the deploy workflow
  (`Deploy to Firebase`) only fires when something lands on `main` — so the
  merge would deploy nothing and the change would silently sit outside main.
- If change B depends on change A: merge A into `main` first, then open B
  against `main` (rebase onto the new `main`). Do not create a target/base
  chain of PRs.
- After a PR is merged, verify it actually landed on `main`:
  `git log origin/main --oneline -5` must show the merge, and
  `gh run list --workflow deploy.yml --limit 3` must show a deployment.
- Deployments run on **any push to `main`** (and a manual `workflow_dispatch`
  in the Actions tab can redeploy the current `main`).

## Workflow conventions

- One change = one branch + one pull request, branched from the latest `origin/main`.
- Keep `dart analyze lib` free of errors before pushing.
