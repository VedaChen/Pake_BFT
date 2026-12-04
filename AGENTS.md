# AGENTS.md - BFT Packaging

This fork exists to package the BFT app with `.github/workflows/pake-cli.yaml`. Agents working here only handle packaging. Everything after the build — downloading the release, deploying to the server, notifying operations — is done manually by people, not by agents.

## Packaging runbook

1. **Pick the version from the live download manifest, never from GitHub Releases.** Fetch `https://sc.baifentu.net/web_app/download/latest.json` and take the highest `version` across all platform entries. The workflow's `prepare` job rejects any `app_version` that is not strictly higher than that maximum and fails within seconds. GitHub Releases lag the manifest: releases showed v1.1.60 while the manifest was already at 1.1.63, and dispatching 1.1.61 failed the gate.
2. **Dispatch** the workflow on `main` with `app_version` set above that maximum (`gh workflow run pake-cli.yaml --ref main -f app_version=X.Y.Z`, or the Actions dispatch API). `merge_artifact` and `publish_release` default to `true`.
3. **Outputs**: the workflow publishes a GitHub Release `v<version>` with the five installers plus one aggregate `baifentu-installers-v<version>.zip` (a `bft/` folder holding the installers, a regenerated `latest.json`, and a links txt). The agent's job ends when the run finishes: report whether it went green or red.

## Mechanics

- A run uses the workflow file as of dispatch time; a workflow change takes effect only on the next dispatch.
- The concurrency group cancels an earlier queued or running dispatch on the same ref when a new one starts.
- Never dispatch the same version twice: `gh release create` fails at the end because the tag already exists.
- Caching already exists: `setup-env` in build mode restores the pnpm cache and `swatinem/rust-cache` (shared key per OS). Do not add a second rust-cache step to the build job; two cache steps managing `src-tauri/target` conflict.
