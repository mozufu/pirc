# Notes for coding agents

pirc is a self-hosted client for persistent coding-agent sessions and "pots" (agent
personas). It has a Rust Gateway, nodes and an updater in `crates/`, and a Flutter
client (Android, Web, macOS) in `apps/app` and `packages/`. This file says how to
work in the repository. What to build is in `plans/`.

## Read first

- [`plans/README.md`](plans/README.md): the owner's numbered decisions (P1, P2, …),
  the working rules and open work. A decision there overrides older text anywhere
  else.
- [`plans/roadmap.md`](plans/roadmap.md): milestones, their steps and status.
- The plan for your task. Client and UI work: [`plans/client.md`](plans/client.md),
  [`plans/polish.md`](plans/polish.md),
  [`plans/app-ui-consistency.md`](plans/app-ui-consistency.md) (the UI gate) and
  [`plans/app-ui-f.md`](plans/app-ui-f.md) (the order of the UI work).
- [`docs/design/`](docs/design/README.md): the design handoff, tokens and screenshots.
- [`docs/architecture/contracts.md`](docs/architecture/contracts.md): the invariants
  that every change keeps.

## Where you work

- Work in your own git worktree or clone, on your own branch. The root checkout is
  shared. Uncommitted files you did not create there belong to the owner: do not
  edit, commit, stash or delete them.
- Push your branch. Do not push to `main` unless the owner tells you to; the owner's
  reviewer merges.
- Do not touch:
  - `audit/` (local only, never pushed);
  - the untracked `apps/android/`;
  - another contributor's spike: `deploy/docker/spike/`,
    `.github/workflows/docker-spike.yml`, `plans/docker-spike.md`.
- `.env` holds secrets. Never print, log, copy or commit its values.
- Never create tags or releases, edit `release/index.json`, or change repository,
  Actions or package settings. Releases are the owner's.

## Language

- Write everything you commit in English: commit messages, branch names, code,
  comments, tests, plans (`plans/`) and docs. This holds even when the owner writes
  to you in Chinese.
- The exceptions are content that is Chinese by nature: the Traditional Chinese
  catalog (`app_zh.arb` and its generated file), test data that checks Chinese
  text, and the design handoff in `docs/design/` that is already written in
  Chinese. Quote a Chinese UI string by its English meaning, with the original in
  parentheses.
- No emoji anywhere you commit: messages, code, comments, plans or docs.

## Commits

- Use the repository's configured author. Messages are in the form
  `type(scope): summary`, for example
  `fix(app): keep the work draft steady when the connection banner opens`.
- Merge into `main` by rebasing (`git pull --rebase`, fast-forward only). Never
  create a merge commit.
- Do not name any AI agent or tool in a commit, branch or file, and add no
  co-author trailers.
- Make one commit for each problem that can be checked on its own, with its tests.
- The repository is public. Describe intended behaviour. Never describe an unfixed
  security weakness in a commit, file or issue; report it to the owner instead.

## Owner decisions

Product behaviour, protocol and storage changes are the owner's call. When a plan
leaves one open, stop and ask; do not pick one and move on. Do not add P rows to
`plans/README.md` yourself; propose the text.

These changes always need the owner first:

- the Gateway HTTP API in a way an older client cannot use: `API_VERSION` in
  `crates/pirc-gateway/src/capabilities.rs` and `apiVersion` in
  `packages/pirc_client/lib/pirc_client.dart` (P71). New features are announced in
  `GET /api/capabilities`;
- `NODE_PROTOCOL_VERSION` or the updater envelope (P69);
- a database schema change, because it affects updates and rollback;
- a binary size budget in `crates/size-budget.json`.

## Tickets and domain documents

- **Tickets:** Markdown files under `plans/<effort>/`, never GitHub Issues. See
  [`docs/agents/issue-tracker.md`](docs/agents/issue-tracker.md).
- **Triage labels:** five roles on a ticket's `Status:` line. See
  [`docs/agents/triage-labels.md`](docs/agents/triage-labels.md).
- **Domain documents:** one context, `GLOSSARY.md`, and the owner's decisions in
  `plans/README.md`. See [`docs/agents/domain.md`](docs/agents/domain.md).

## Checks

Run fast checks for what you changed, and report what ran, what you skipped and what
failed, separately. CI runs the full suites.

- **Docs:** `bunx prettier --check <files>`.
- **Rust:**
  - `cargo fmt --all --check`;
  - `cargo clippy --locked -p <crate> --all-targets -- -D warnings`;
  - `cargo test --locked -p <crate>`.
  - The toolchain is pinned in `rust-toolchain.toml`.
- **Flutter:** run these from the package you changed.
  - `flutter analyze`;
  - `dart format`;
  - `flutter test` for the touched tests.
  - The SDK is the commit pinned in `.github/workflows/client.yml`.
- **Strings:** change both `apps/app/lib/l10n/app_en.arb` and `app_zh.arb`, then
  run `flutter gen-l10n`. Never edit the generated `app_localizations*.dart` by hand.
  See [`docs/development/localization.md`](docs/development/localization.md).
- **Design tokens:** edit `docs/design/tokens.json`, then run the generator
  `packages/pirc_ui/tool/generate_tokens.dart`. Never edit `tokens.g.dart` by hand.
- **Golden images:** tagged `golden` and skipped by default. Run and update them on
  macOS with `flutter test --run-skipped -t golden`. Look at every image you change
  and compare it with `docs/design/screenshots/`.
- **Conformance snapshots** (`crates/pirc-conformance/tests/snapshots/`) come only
  from Linux CI logs. Never record or accept them locally.
- **Docker:** do not start it locally.

## Reporting to the owner

- Write to the owner in Traditional Chinese. Code, commits and files stay English.
- Mark each claim by its evidence:
  - 實測: you ran it, and say where;
  - 讀碼確認: you read it in the code;
  - 未重現: you tried and it did not happen;
  - 假設: you assumed it.
- List the commits, the branch and the CI runs.
- List the open questions that need the owner's call.
