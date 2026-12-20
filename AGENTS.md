# AGENTS.md: platform

Instructions for AI coding agents working in this repository. `CLAUDE.md` is a symlink to this file, so Claude Code reads the same instructions.

## What this repo is

Shared tooling for every kubernetes-learning-platform repo. Nothing here runs as a service, but a change here can affect **every** repo.

| Folder | What it holds |
|---|---|
| `.github/actions/` | The shared PR checks (`dotnet-ci`, `node-ci`, `proto-ci`, `pr-title`, `pr-assign`, `copilot-review`) that every repo's `ci.yml` and `pr.yml` use, and `update-branch`, the update bot's commit step |
| `.github/workflows/` | Reusable workflows (`on: workflow_call`) for releases, images, deploys and the update bot, and this repo's own `ci.yml` and `pr.yml` |
| `lint/` | Canonical `.editorconfig`, `Directory.Build.props` and `biome.json`, plus `sync.sh` to copy them into a repo |
| `dev/` | The local dev Compose file: Postgres, RabbitMQ and Caddy, one origin on `localhost:8080` |

The course VM (16 vCPU, 32 GB) runs everything and is reached only over Tailscale. The stack is a Helm chart on single-node k3s ([ADR 0005](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0005-stack-on-k3s-with-helm.md)), and k3s's Traefik serves our Cloudflare domain with a DNS-01 certificate. `envmgr` runs under systemd on the host.

- **Owner:** Filip.
- **Status:** the shared checks in `.github/actions/`, `proto-release.yml`, `release-version.yml`, `sandbox-release.yml`, `container-publish.yml`, `stack-updated.yml`, this repo's `ci.yml` and `pr.yml`, the update bot (`contracts-bump.yml`, `lint-sync.yml`, `update-push.yml`, `lint-updated.yml`, `.github/actions/update-branch/`), `lint/` and the dev Compose in `dev/` exist. `node-ci` runs `npm test` when a repo has a `test` script; `dotnet-ci` doesn't run tests yet (platform#42). Everything else is planned in the setup issues.
- **Design:** `README.md` here, and ARCHITECTURE §8 and ADR 0003 in the `docs` repo. Where they disagree, the `docs` repo wins.

## Layout

```
platform/
├── .github/workflows/   # ci, pr (this repo's own), proto-release, contracts-bump, lint-sync, update-push,
│                        # lint-updated, container-publish, stack-updated, release-version, sandbox-release
├── .github/actions/     # dotnet-ci, node-ci, proto-ci, pr-title, pr-assign, copilot-review,
│                        # update-branch (action.yml, commit.sh)
├── lint/                # .editorconfig, Directory.Build.props, biome.json, sync.sh
├── scripts/             # labels.json and sync-labels.sh: the labels of every repo, run by Filip
├── deploy/helm/kubelab/ # the stack's Helm chart; ci/values.yaml is what CI renders it with
└── dev/                 # docker-compose.dev.yml, Caddyfile.dev
```

Scripts outside `lint/` and `dev/` go in `scripts/`.

## Build and check

There is no build. Before saying a change is done:

- Run `actionlint` on changed workflows and `shellcheck` on changed scripts, when they are installed.
- For a shared action or a reusable workflow, check every repo that uses it at `@main` and say which ones the change affects.
- For the chart, run `helm lint` and `helm template` with `deploy/helm/kubelab/ci/values.yaml`, as CI does, and try a change on a local cluster: a first install in an empty namespace, then an upgrade. A probe or init container that runs a tool from another image runs as the pod's user, which that image may not know; `pg_isready` then needs `-U`.
- For `dev/`, bring the stack up with `docker compose -f dev/docker-compose.dev.yml up -d --wait` and check the routes on `localhost:8080`.

## Rules

- **Names.** File names and job ids are kebab-case. Every `name:` that people read, of workflows, jobs and steps, is sentence case, with acronyms spelled as usual (CI, PR, .NET). PR checks are jobs in each repo's own `ci.yml` ("CI") and `pr.yml` ("PR") that use the actions here, so a check reads `CI / .NET` or `PR / Title`.
- **Required check names.** The rulesets require checks by job name: `Title`, and `Platform`, `.NET`, `Node`, `Protobuf`, `Tests` and the two `Native AOT (…)` jobs where they exist. Renaming one of those jobs blocks every merge in its repo until the ruleset is updated. The update bot also runs `dotnet-ci`, `node-ci` and `proto-ci` through `update-push.yml` with their `ref` input, so keep `ref` working.
- **Blast radius.** A change to a shared action's or a reusable workflow's inputs, outputs or behaviour breaks every caller at `@main`. Keep it backward compatible or update the callers in the same piece of work. An action runs with its job's permissions, so a step that needs a new permission needs it in every caller's job. A new permission in a called reusable workflow must also be granted by every caller, or the caller's workflow won't start. Update the callers in the same piece of work.
- **Package reads.** `dotnet-ci` and `node-ci` pass `github.token` as `GITHUB_PACKAGES_TOKEN` to the restore step only, for the `contracts` packages, so their jobs grant `packages: read`. So does every caller of `update-push.yml`, `contracts-bump.yml` and `lint-sync.yml` grants `packages: read`, `contracts`' `lint-sync` caller included.
- **Workflow security.** Reusable workflows are `on: workflow_call`, and every run step in an action sets `shell: bash`. `permissions` defaults to `{}`, and each job grants only what it needs. Never put `${{ github.event.* }}` or other untrusted input directly into `run:`; pass it through `env:`. Third-party actions are pinned to a full commit SHA with the version in a comment (`# vX.Y.Z`), which Dependabot keeps current. Every job has `timeout-minutes`.
- **Secrets.** Only `*.env.example` files are committed. Never real env files, tokens, Tailscale auth keys, the Cloudflare token or GitHub App keys.
- **Scripts** start with `set -euo pipefail` and quote their variables.
- **Container images (platform#19).** `container-publish.yml` builds on native x64 and arm64 runners, pushes each architecture by digest, then tags one multi-arch index with the commit SHA and `vX.Y.Z` with a version, never `latest`. The version also reaches the Dockerfile as the `VERSION` build argument. It fails when called from a pull request. A new GHCR package is private and its visibility can only be changed by hand in its settings; all four images (`sandbox-node`, `sandbox-workstation`, `api`, `web`) are public (Filip, 2026-12-18), so nothing secret may go into them. Keep `cache-mode` at `min` for an image with an SDK stage; `max` made the workstation build three times as long. The README's Container images section has the inputs and a sample caller.
- **Deploy files.** Image tags are pinned, never `latest`. The stack is one Helm chart in `deploy/helm/kubelab/` (ADR 0005; the README's section The chart has its values and Secrets), with one Ingress that routes `/` to `web` and `/api` and `/ws` to `api`, the same routes as `dev/Caddyfile.dev`: change both together. Traefik listens only on the VM's Tailscale address. `envmgr` stays a systemd unit on the host.
- **Dev Compose.** `dev/` publishes its ports on `127.0.0.1` only and uses the same Caddy routes as production. Its Postgres and RabbitMQ credentials are local-only defaults, written in the README; no real secret goes there. RabbitMQ's fixed `hostname` is part of where it stores its data, so changing it loses the queues. Its health check runs as `rabbitmq` through `gosu`: run as root during a slow first start, it creates the Erlang cookie before RabbitMQ does, and RabbitMQ then can't read it and exits.
- **Network isolation.** Sandboxes reach only `envmgr`'s harness endpoint (`10.67.0.1:7071`). `envmgr`'s gRPC port accepts only the stack. Sandboxes can't reach RabbitMQ. The tailnet ACL allows only SSH and the app's HTTPS port. Never widen any of these without the user's say-so.
- **Machine setup lives in `infra`.** Every machine is set up by the Ansible playbook in the private `infra` repo ([ADR 0006](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0006-staging-and-infra-as-code.md)). Sandboxes are created by `envmgr`, not here.
- **Self-hosted runners.** One per server, registered only to the private `infra` repo. Only its deploy workflows and `sandbox-template.yml` run on them, all started from `infra`. The org's runner group blocks public repos, and that stays so.
- **Update bot (platform#31).** `contracts-bump.yml` (on `contracts-published`, and on `sandbox-published` in `api`, where it moves `SandboxClient`) and `lint-sync.yml` (on `lint-updated`) commit their change through the API with `.github/actions/update-branch/`, so GitHub signs it, then `update-push.yml` runs the repo's shared check on it and fast-forwards `main`, or opens a PR assigned to the `*` code owners if the check fails. Never push to `main` without that check, and never force-push it. The App's client ID is the org variable `UPDATE_BOT_APP_ID` and its key the org secret `UPDATE_BOT_PRIVATE_KEY`; tokens are minted per repo with only the permissions the step needs. The App is on the `main` ruleset bypass list in `contracts`, `sandbox`, `api` and `web`, and nothing else gets a bypass except repo admins. `lint-updated.yml` sends `lint-updated` only from pushes to `platform/main`, and the callers run only on `repository_dispatch`, never on a PR, because the App's key must not reach PR code. How the bump finds the version is in the README's Update bot section.
- **Releases (platform#20).** `release-version.yml` picks the version for both `proto-release.yml` and `sandbox-release.yml`, so a change to its rules changes how `contracts` and `sandbox` version. `sandbox-release.yml`'s file names (`harness-<rid>`, `envmgr-<rid>`, `sbx-<rid>`, `SHA256SUMS`) are what the staging deploy in `infra` downloads; renaming one breaks that deploy. It also builds the `sandbox-node` and `sandbox-workstation` images, through `container-publish.yml`, next to the binaries, and publishes nothing until all of them are built; keep it that way. The README's Releases section has the version rules.
- **Labels (platform#25).** `scripts/labels.json` is every repo's label set; `scripts/sync-labels.sh` applies it with `gh` as Filip and deletes labels outside it that nothing uses. A new label goes in the file first. It's a script, not a workflow, because the update bot App has no Issues permission and isn't installed on every repo. The script runs on macOS's bash 3.2, so no `mapfile` and no bash 4 features.
- **PR assignment.** The `pr-assign` action runs from `pr.yml` on `pull_request`, skips forks and bots, and never checks out PR code. Don't switch `pr.yml` to `pull_request_target`.
- **Copilot reviews cost credits.** The `copilot-review` action requests one review per `feat` PR only, and `pr.yml` runs that job only on `opened` and `ready_for_review`. Don't make it run more often.
- **Lint configs.** A change in `lint/` changes the rules for every repo. Say which repos it affects. `lint/sync.sh` copies `.editorconfig` always, `Directory.Build.props` with `--dotnet` and `biome.json` with `--node`, and records the `platform` commit and the flags in the repo's `.lint-sync`; `--check` only reports drift. It rewrites `.lint-sync` when a copy or the flags change, or when the recorded commit isn't in the checkout's history or holds other copies (a squash-merged PR branch), and otherwise leaves it alone, so a `lint/` change that doesn't touch a repo's copies makes the bot push nothing. Test a `sync.sh` change against a throwaway repo before saying it works. After a merge, the update bot syncs the other repos, so a rule that breaks a repo's build ends up as a PR for its owner. Platform's own root `.editorconfig` stays identical to `lint/.editorconfig`: run `lint/sync.sh .` after changing it. The `$schema` version in `biome.json` is the Biome version every repo pins. Biome's Markdown formatter and linter are off, so docs keep the same hand-written style in every repo.

## Commits, branches and PRs

- **Always ask the user before creating a branch, committing or pushing.** Show the commit message when you ask.
- **Commits:** Conventional Commits only, one line: `type: short description`, lowercase, no trailing period. No body. No `Co-Authored-By` or any other attribution.
- **Types:** `feat`, `fix`, `docs`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`, `style`. Add `!` for a breaking change.
- **Branches:** use the name in the `Branch:` line of the issue being worked on. Don't make one up. `gh issue develop <number> --name <branch> --checkout` creates it linked to the issue.
- **Where changes land:** every change goes through a PR from the issue's branch. README, `AGENTS.md` and other doc updates go in the PR of the feature they describe, not in separate commits. When a change in another repo makes this repo's docs wrong, fix them in a small `docs:` PR here. Only the `docs` repo commits straight to `main`.
- **PRs:** the title follows the commit format, at most 72 characters; it becomes the squash commit on `main`. Dependabot's titles can be longer, so shorten the subject when you merge one. The description is one or two plain sentences, plus `Closes #<number>`. Merging needs one approval from someone other than the author, and the branch must be up to date with `main`. Filip is requested as reviewer on every PR (`.github/CODEOWNERS`), and the author is assigned automatically. Only Filip merges.
- **Public repo:** everything committed is public at once. Never commit secrets, real `.env` files or personal data; push protection only catches known token formats.

## Keep docs in sync

When a change touches this repo's design, layout, commands or conventions, update `AGENTS.md`, `README.md` and `.github/copilot-instructions.md` in the same change. If it changes a design fact, update ARCHITECTURE §8 or ADR 0003 in the `docs` repo too, and mention it to the user.

The commit, branch and PR rules above are the same in every repo's `AGENTS.md`. If they change, change them everywhere.

## Writing style

Plain, professional wording in docs and comments. No emoji, no marketing tone. Files are UTF-8 with LF line endings, following `.editorconfig`.
