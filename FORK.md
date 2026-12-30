# nacrejs fork

This repository is a fork of
[NativeScript/v8-buildscripts](https://github.com/NativeScript/v8-buildscripts)
that publishes the V8 static libraries consumed by **nacre**, so nacre never
downloads V8 from NativeScript. The upstream [README](README.md) still describes
how the build works; this file only covers what differs and how the fork is
kept current.

## What nacre gets

Each `v8-<V8 version>-nacre-<n>` tag produces a GitHub release with:

| Platform | Archives |
|---|---|
| Android | `android-arm64-v8a`, `android-x86_64`, `android-armeabi-v7a`, `android-x86` |
| iOS | `ios-arm64-device`, `ios-arm64-simulator`, `ios-x64-simulator` |
| macOS | `macos-arm64` |
| Shared | `src-headers`, `SHA256SUMS` |

nacre pins a tag and verifies the archives with `sha256sum -c SHA256SUMS`.

## Keep the diff against upstream small

Every line we change in an upstream file is a future merge conflict.

- **Configuration over edits.** The Apple variants are chosen by the repository
  variable `IOS_VARIANTS` (a JSON array), not by editing the matrix. Ours is
  `["arm64-device","arm64-simulator","x64-simulator"]`; unset builds all seven
  upstream variants. Mac Catalyst and tvOS remain buildable with
  `scripts/matrix/build-ios.sh`.
- **Add files, don't modify them.** nacre-specific V8 patches go in new
  `patches/nacre_*.patch` files rather than into upstream's patches.
- **Upstream what is generic.** Changes that would help NativeScript too (the
  macOS arm64 target, the idempotent release step) should be proposed upstream;
  once merged there they stop being ours to maintain.

Fork-only changes today: `build-macos.sh` and the `macos` job, the `IOS_VARIANTS`
switch, the idempotent release step, `sync-upstream.yml` and this file.

## Following upstream

[`sync-upstream.yml`](.github/workflows/sync-upstream.yml) runs every Monday
(and on demand). When upstream `main` has new commits it merges them into the
`sync/upstream` branch and opens a PR against `main`, flagging any
`config.env` change. A conflict opens an issue instead.

- **Merge, never rebase.** Published tags must stay on `main`'s history.
- **Nothing to set up.** Actions may open PRs in this repo, and the sync
  dispatches *Build V8 matrix* on `sync/upstream` itself, so the PR shows the
  build result. A conflict opens an issue instead; if PR creation is ever
  refused, an *Upstream sync available* issue carries a one-click compare
  link. Upstream changes to workflow files can't be pushed by `GITHUB_TOKEN`;
  merge those by hand.
- Manually: `git fetch upstream && git merge upstream/main`.

## Releasing

1. Merge the sync PR (or your change) into `main` and let *Build V8 matrix*
   pass.
2. Tag and push: `git tag v8-<V8 version>-nacre-<n> && git push origin <tag>`.
   `<n>` restarts at 1 for every new V8 version. Don't reuse upstream's
   `v8-<version>-<n>` names — they may exist locally from `git fetch upstream`.
3. The tag build publishes the release. If a job dies waiting for a macOS
   runner, `gh run rerun <run-id> --failed`; the release step updates an
   existing release instead of failing.

## CI cost

Without R2 every run compiles from scratch (about 2.5–3 h). Setting the secrets
`R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` and the variable
`R2_BUCKET` enables the artifact and sccache caches described in the workflow.

`cla.yml` runs NativeScript's CLA check on PRs; it is inherited from upstream
and kept to avoid a conflict, but can be disabled in the Actions tab.
