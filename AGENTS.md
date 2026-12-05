# Repository rules for AI coding agents

## Bump the app version on every PR

- The version lives in `lib/app_version.dart` (`appVersion`, rendered as `v1`, `v2`, …).
- It is displayed on the **Login screen** and the **Home page** so anyone can see which build is live.
- Whenever you create a pull request:
  1. Increment `appVersion` by 1 in that same branch (before pushing).
  2. State the new version in the PR body, e.g. `Version: v7`.
- Never reuse or reset the number; it only ever goes up, one step per PR.

## Workflow conventions

- One change = one branch + one pull request, branched from the latest `origin/main`.
- Keep `dart analyze lib` free of errors before pushing.
