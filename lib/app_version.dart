/// App-wide version mark, rendered on the Login screen and Home page.
///
/// RULE (see AGENTS.md at the repository root): every pull request must
/// increment [appVersion] by 1 in its own branch before it is pushed, so the
/// deployed build always shows a new version — a visible signal that fresh
/// code is live.
const int appVersion = 2;

/// The label shown in the UI, e.g. `v1`, `v2`, …
const String appVersionLabel = 'v$appVersion';
