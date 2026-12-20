# platform

> **Shared tooling for every repo:** shared CI checks and workflows, canonical lint configs, the team's conventions, and the files that set up and deploy the course VM.

Part of [kubernetes-learning-platform](https://github.com/kubernetes-learning-platform/docs), a live Kubernetes lab with an optional AI helper. The [docs repository](https://github.com/kubernetes-learning-platform/docs) describes the overall system.

**Owner:** Filip · **Status:** the CI workflows, the `contracts` and `sandbox` releases, the update bot and `lint/` exist; the rest lands in Milestone 1 and later. Nothing in here runs as a service.

---

## Overview

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/platform-dark.svg">
  <img src="assets/platform-light.svg" width="100%" alt="Left to right: the contracts, sandbox, api and web repos call four reusable workflows in platform. proto-ci publishes to GitHub Packages, release-binary publishes envmgr and the harness to GitHub Releases, sandbox-template builds the sandbox template, and container-publish pushes the api and web images to GHCR. The releases, the template and the images all end up on the course VM, which the team reaches over Tailscale.">
</picture>

`platform` holds what the other repos share, apart from product code: CI workflows, lint rules, the VM install script and deployment files. Nothing here runs as a service.

| Folder | Purpose |
|---|---|
| `.github/workflows/` | Reusable CI workflows that every repo calls |
| `lint/` | Shared formatting and analysis rules for C#, TypeScript and Protobuf |
| `dev/` | Docker Compose file for local development |

### Delivery path

1. A pull request in any repo runs checks from this one. The repo's own `ci.yml` and `pr.yml` call them in a few lines each.
2. A merge or a tag publishes what that repo produces: packages from `contracts`, binaries and the sandbox template from `sandbox`, container images from `api` and `web`.
3. Deploys run from the private `infra` repo, which also sets up every machine with Ansible ([ADR 0006](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0006-staging-and-infra-as-code.md)). Every release goes to staging on its own, and a chosen version goes to the course VM by hand.
4. The VM is reached only over Tailscale. No port is open to the internet.

Built so far: the shared checks (`dotnet-ci`, `node-ci`, `proto-ci`, `pr-title`, `pr-assign`, `copilot-review`), this repo's own `ci.yml` and `pr.yml`, `proto-release.yml`, `release-version.yml`, `sandbox-release.yml`, `container-publish.yml`, `stack-updated.yml`, the update bot (`contracts-bump.yml`, `lint-sync.yml`, `update-push.yml`, `lint-updated.yml` and `.github/actions/update-branch/`), `lint/` and the dev Compose in `dev/`. The remaining sections describe the planned layout.

## Shared checks

Every repo's PR checks run from two files of its own: `ci.yml`, named "CI", and `pr.yml`, named "PR". Their jobs use the composite actions in `.github/actions/` at `@main`, so the steps live here once, and each job sets its own runner, timeout and permissions. A check's name is its job's name, so a PR shows `CI / .NET` or `PR / Title`.

| Action | Does | Used by |
|---|---|---|
| `dotnet-ci` | Lint copies, `dotnet format --verify-no-changes`, Release build | `sandbox`, `api` |
| `node-ci` | Lint copies, `npm ci`, `biome ci` (lint and format check), `npm run build`, `tsc --noEmit`, and `npm test` when `package.json` has a `test` script | `web` |
| `proto-ci` | Lint copies, `buf lint`, `buf format`, and on PRs `buf breaking` against the base commit: a break fails unless the PR title has `!`, and the check is skipped while the base has no `.proto` files. Then `buf generate`, and the same .NET and TypeScript checks as the two actions above for the two packages. | `contracts` |
| `pr-title` | Fails a PR whose title isn't a Conventional Commit (max 72 characters except for Dependabot, no trailing period) | every repo |
| `pr-assign` | Assigns each PR to the person who opened it. Skips forks and bots. | every repo |
| `copilot-review` | Requests one Copilot review when a `feat` PR opens or is marked ready. Skips other types, drafts, bots, forks, Markdown-only PRs and the `skip-copilot` label. | every repo but `infra` and `.github-private` |
| `update-branch` | Commits the update bot's change through the GitHub API. See [Update bot](#update-bot). | `contracts-bump.yml`, `lint-sync.yml` |

"Lint copies" means the action fetches `platform` at the commit in the repo's `.lint-sync` and runs `lint/sync.sh --check` with the repo's flags, so a hand edit fails. `node-ci` runs a repo's tests. `dotnet-ci` doesn't yet; its test step comes once the .NET repos have tests (platform#42).

A repository's `ci.yml`:

```yaml
name: CI

on:
  pull_request:

permissions: {}

jobs:
  dotnet:
    name: .NET
    runs-on: ubuntu-latest
    timeout-minutes: 15
    permissions:
      contents: read
      packages: read
    steps:
      - name: Check the repo
        uses: kubernetes-learning-platform/platform/.github/actions/dotnet-ci@main
```

CI runs on pull requests only. Branches must be up to date with `main` before merging, so the PR checks already cover what lands there, and a second run on `main` would repeat them. `contracts` uses `proto-ci` instead, with `types: [opened, edited, reopened, synchronize]` under `pull_request`, so adding `!` to a PR title re-runs the breaking check.

| Action | Inputs (default) | Job in `ci.yml` | Timeout | Permissions |
|---|---|---|---|---|
| `dotnet-ci` | `dotnet-version` (`10.0.x`) | `.NET` | 15 min | `contents: read`, `packages: read` |
| `node-ci` | `node-version` (`24`), `working-directory` (`.`) | `Node` | 15 min | `contents: read`, `packages: read` |
| `proto-ci` | `buf-version` (`1.75.0`), `dotnet-version`, `node-version`, `dotnet-project` (`dotnet/KubernetesLearning.Contracts`), `ts-directory` (`ts`) | `Protobuf` | 20 min | `contents: read` |

All three also take `ref`, the commit to check. It is empty on PRs, which check the PR's commit; the update bot sets it to its update commit.

A Node package needs a `package-lock.json`, a `build` script, and `@biomejs/biome` and `typescript` as dev dependencies.

`dotnet-ci` and `node-ci` pass the job's `GITHUB_TOKEN` to `dotnet restore` or `npm ci` as `GITHUB_PACKAGES_TOKEN`, which the repo's `nuget.config` or `.npmrc` reads to install the `contracts` packages, so their jobs grant `packages: read`. So does every workflow that reaches them through the update bot: a called workflow can't get a permission its caller didn't grant, so it wouldn't start.

A repository's `pr.yml` runs on `pull_request` with `types: [opened, edited, reopened, synchronize, ready_for_review]` and has three jobs, two minutes each:

| Job | Runs on | Permissions | Action |
|---|---|---|---|
| `Title` | every event | none | `pr-title` |
| `Assign author` | `opened`, `reopened` | `pull-requests: write` | `pr-assign` |
| `Copilot review` | `opened`, `ready_for_review` | `pull-requests: write` | `copilot-review` |

`platform`'s own `ci.yml` has one job, `Platform`: actionlint, shellcheck on every `*.sh`, `lint/sync.sh --check .` and the chart checks. Its `pr.yml` checks out `.github/actions` and uses the actions by path, so a PR here runs the actions it changes.

**Names.** File names and job ids are kebab-case. Every `name:` that people read, of workflows, jobs and steps, is sentence case, with acronyms spelled as usual: CI, PR, .NET.

**Required checks.** The rulesets require checks by job name: `Title` in every repo with a ruleset, plus `Platform`, `.NET`, `Node`, `Protobuf`, `Tests`, `Native AOT (linux-x64)` and `Native AOT (linux-arm64)` where those jobs exist. Renaming a job means changing its ruleset at the same time. Add a new job to the ruleset only once it has reported: a required check that has never reported blocks every merge.

## Reusable workflows

Everything that doesn't run on PRs stays a reusable workflow (`on: workflow_call`), called in a few lines.

| Workflow | Does | Used by |
|---|---|---|
| `proto-release.yml` | On a push to `main`: picks the version with `release-version.yml`, packs and publishes both packages to GitHub Packages, pushes the `vX.Y.Z` tag, and sends `contracts-published` to the consumers once the update bot App exists. Reruns are safe. | `contracts` |
| `contracts-bump.yml` | Sets a new version of `contracts`, or of `SandboxClient` with `package: sandbox-client`, runs the repo's shared check on it, then pushes `build: bump contracts to X.Y.Z` to `main` with the update bot's token, or opens a PR from `deps/contracts-X.Y.Z` if the check fails. Does nothing in a repo that doesn't reference the package. See [Update bot](#update-bot). | `sandbox`, `api`, `web` |
| `lint-sync.yml` | Runs `lint/sync.sh` at the `platform` commit sent after a change to `lint/`, with the flags in the repo's `.lint-sync`, runs the repo's shared check, then pushes `chore: sync lint configs` to `main`, or opens a PR from `chore/lint-sync-<short sha>` if the check fails. It pushes nothing when no copy changed. | `contracts`, `sandbox`, `api`, `web` |
| `update-push.yml` | The shared last step of the two above: runs the repo's shared check on the update commit, then fast-forwards `main` to it, or opens the PR. | `contracts-bump.yml`, `lint-sync.yml` |
| `lint-updated.yml` | Runs on pushes to `platform`'s `main` that change `lint/`, never on PRs, and sends `lint-updated` with the commit to `contracts`, `sandbox`, `api` and `web`. Skipped while `UPDATE_BOT_APP_ID` isn't set, like the notification in `proto-release.yml`. | `platform` |
| `container-publish.yml` | Builds an image with buildx on native x64 and arm64 runners, pushes each by digest, then joins them into one multi-arch image on GHCR, tagged with the commit SHA, and `vX.Y.Z` when given a version. Never `latest`, and never from a pull request. See [Container images](#container-images). | `sandbox` (node and workstation images, from sandbox#12 and #13), later `api`, `web` and scenario images |
| `stack-updated.yml` | Sends `infra` a `stack-updated` dispatch, so it deploys the stack: with the image's name and commit when `api` or `web` calls it, and with nothing after a push to `platform`'s `main` that changes `deploy/helm/`. Callers pass `UPDATE_BOT_PRIVATE_KEY`. | `api`, `web`, `platform` |
| `release-version.yml` | Picks the version to publish from the pushed commit's subject, or none. See [Releases](#releases). | `proto-release.yml`, `sandbox-release.yml` |
| `sandbox-release.yml` | On a push to `main` that `release-version.yml` gives a version: builds the harness as Native AOT, and `envmgr` and `sbx` as self-contained single files, for linux-x64 and linux-arm64 on native runners, and next to them the `sandbox-node` and `sandbox-workstation` images through `container-publish.yml`. Once all of that is built, publishes `KubernetesLearning.SandboxClient` to GitHub Packages, pushes the `vX.Y.Z` tag, and creates a GitHub Release with the six binaries and `SHA256SUMS`. Reruns are safe. | `sandbox` |
| `sandbox-template.yml` | Builds the qcow2 sandbox template with Packer, with the pinned harness and scenario images. Runs on a **self-hosted runner** with KVM. Public repos can't use those runners, so it is started from the private `infra` repo. | `infra` |

## Container images

`container-publish.yml` publishes one image to `ghcr.io/<owner>/<image>`. Its inputs are `image` (the name, such as `api` or `sandbox-node`), `context` (`.`), `dockerfile` (empty: the `Dockerfile` in the context), `version` (empty, or `X.Y.Z`) and `cache-mode` (`min` or `max`). Its output, `digest`, is the multi-arch index's digest, for pinning an image as `image@sha256:…`.

- **Build:** one job per architecture, `linux/amd64` on `ubuntu-24.04` and `linux/arm64` on `ubuntu-24.04-arm`, so nothing is emulated. Each pushes its image by digest only, with no tag, and keeps a GitHub Actions cache per image and architecture. `cache-mode: min` keeps the image's own layers. `max` keeps every build stage too, which is slow with an SDK stage: saving one took 95 s, and downloading it again takes 9 s. `sandbox-node` uses `max`, so a release that doesn't change it keeps the same layers and a host pulls nothing new.
- **Tag:** a last job joins the two digests into one multi-arch index with `docker buildx imagetools create`, and tags it with the commit SHA, and with `vX.Y.Z` when `version` is set. Nothing is ever tagged `latest`, so a deploy always names an exact image.
- **Pull requests:** the workflow fails when called from a pull request. PR CI only builds the project; images come from pushes to `main` and from tags.
- **Labels:** `org.opencontainers.image.source`, `revision` and, with a version, `version`. The source label links the package to the calling repo, so the package inherits that repo's access permissions, though not its visibility.
- **Build secret:** the caller's `GITHUB_TOKEN` is passed as the `github-packages-token` build secret, which the `api` and `web` Dockerfiles use to restore the `contracts` packages; it never ends up in an image layer.
- **Version:** with `version` set, the build gets it as the `VERSION` build argument. A Dockerfile that builds a versioned program declares `ARG VERSION` with a default for local builds; the others ignore it.
- **Visibility:** GHCR creates a new package private, and there is no API to change that. To make one public, change it once in the package's settings (Danger Zone, Change visibility) after its first publish; the organization must allow public packages. All four images (`sandbox-node`, `sandbox-workstation`, `api` and `web`) are public (Filip, 2026-12-18), so the hosts pull them with no login, and nothing secret may go into them.

A caller grants `contents: read` and `packages: write`. A repo that publishes on every push to `main`:

```yaml
name: images

on:
  push:
    branches: [main]

permissions: {}

jobs:
  api:
    permissions:
      contents: read
      packages: write
    uses: kubernetes-learning-platform/platform/.github/workflows/container-publish.yml@main
    with:
      image: api
```

A release workflow passes the version it publishes, `version: ${{ needs.release.outputs.version }}`, and the image gets both tags.

## Releases

`contracts` and `sandbox` publish a release for each merge to `main` whose squashed PR title calls for one. Nobody makes tags by hand. `release-version.yml` reads the pushed commit's subject:

| Subject | Version |
|---|---|
| `feat:` or `fix:` | The latest `vX.Y.Z` tag with the patch bumped |
| Any type with `!`, such as `feat!:` | The minor bumped while the major is 0, otherwise the major |
| Any other type, such as `docs:`, `chore:`, `ci:` or `build:` | Nothing is published |
| A commit that already has a `vX.Y.Z` tag | That version again, so a rerun finishes a failed release |

The first release of a repo is `0.1.0`. The caller's `release.yml` runs on pushes to `main`, grants `contents: write` and `packages: write`, and uses `concurrency: release` so two releases never race for the same tag:

```yaml
name: release

on:
  push:
    branches: [main]

permissions: {}

concurrency:
  group: release
  cancel-in-progress: false

jobs:
  release:
    permissions:
      contents: write
      packages: write
    uses: kubernetes-learning-platform/platform/.github/workflows/sandbox-release.yml@main
```

For `sandbox`, the binaries, the package and the node and workstation images are built side by side, and only when all of them are built does the last job push the package and the tag and create the GitHub Release. So a build that fails publishes no release, though an image may already have its `vX.Y.Z` tag, which the next run overwrites.

A `sandbox` release holds `harness-<rid>`, `envmgr-<rid>` and `sbx-<rid>` for `linux-x64` and `linux-arm64`, plus `SHA256SUMS` for all six. Release files lose their executable bit, so whatever installs them sets it again. The binaries report the release's version, which the harness sends in `Hello`. `KubernetesLearning.SandboxClient` gets the same version on GitHub Packages, and a repo that restores it needs read access to it under the package's Manage Actions access, as for `contracts`.

## Lint configs

The canonical copies live in `lint/`. Every repo commits its own copy at its root, made with `lint/sync.sh` from a `platform` checkout:

```bash
lint/sync.sh --dotnet --node ../contracts
```

| File | Copied | Sets |
|---|---|---|
| `.editorconfig` | always | UTF-8, LF, final newline, 4-space indent (2 for web, config and Markdown files), and the C# style and naming rules: PascalCase for types, members and constants, camelCase for private fields (no `_` prefix), parameters and locals |
| `Directory.Build.props` | with `--dotnet` | `TreatWarningsAsErrors`, `AnalysisLevel=latest-recommended`, `EnforceCodeStyleInBuild`, nullable reference types, the latest C# version, and XML docs, which the unused-usings rule needs to run on build |
| `biome.json` | with `--node` | Biome's recommended lint rules, formatting for TypeScript, JavaScript, JSON and CSS (2 spaces, 100 columns), import sorting and Tailwind directives. Biome adds the Next.js and React rules when `package.json` lists them, and skips files in `.gitignore`. Markdown is off, so the docs keep the same hand-written style as in the repos without Biome. |

| Repo | Flags |
|---|---|
| `contracts` | `--dotnet --node` |
| `sandbox`, `api` | `--dotnet` |
| `web` | `--node` |
| `platform` | none |

`docs` isn't synced. It has no code, so it keeps its own `.editorconfig`.

`sync.sh` also writes `.lint-sync` in the repo: the `platform` commit the copies came from, and the flags. A later run without flags reuses them. The file is rewritten when a copy or the flags change, and also when the recorded commit isn't in the history of the `platform` checkout or holds other copies. That happens after syncing from a `platform` PR branch: the squash merge leaves the branch commit off `main`, and the next sync from `main` moves the pin onto it even though the copies are the same. Otherwise a `lint/` change that doesn't touch a repo's copies leaves its `.lint-sync` alone. `platform` itself has none. `sync.sh` refuses to run from uncommitted changes in `lint/`, because `.lint-sync` must name a commit that holds the copied files, and it won't write through a symlink.

After a change to `lint/` merges, the [update bot](#update-bot) runs `lint-sync.yml` in each repo with lint copies. It syncs, runs the repo's shared check, then pushes `chore: sync lint configs` to `main`, or opens a PR for the repo's owner if the check fails. Only the first sync, while scaffolding a repo, is done by hand.

`--check` changes nothing: it prints a diff for each copy that differs and exits 1. The shared checks fetch `platform` at the commit in `.lint-sync` and run it, so a hand edit fails, but a newer change in `platform` doesn't block a repo while its sync is pending. Don't edit the copies in a repo. Settings for one repo go in its project files, in a nested `Directory.Build.props` that imports the root one, or in a nested `biome.json` with `"extends": "//"`.

| Language | Checked with |
|---|---|
| C# | `dotnet format --verify-no-changes` and the build. Most style rules fail both; `this.` and `Int32` for `int` (IDE0003, IDE0049) fail only `dotnet format`. Underscores in names (CA1707) are allowed under `tests/`, for test names like `Method_Condition_Result`. |
| TypeScript | `biome ci` and `tsc --noEmit`. Repos pin `@biomejs/biome` to the version in `biome.json`'s `$schema` (2.6.4). |
| Protobuf | `buf lint` |

Projects fresh from `dotnet new` don't pass as generated. Run `dotnet format` once, because the templates ship CRLF line endings and a byte order mark, then seal the template's types (CA1852) and add their access modifiers (IDE0040).

## Update bot

The update bot keeps `sandbox`, `api` and `web` on the latest `contracts` release, `api` on the latest `SandboxClient`, and `contracts`, `sandbox`, `api` and `web` on the latest lint configs, without anyone opening a PR.

| Event | Sent by | Payload | Runs in each repo |
|---|---|---|---|
| `contracts-published` | `contracts`, through `proto-release.yml`, after it publishes a release | `{"version": "X.Y.Z"}` | `contracts-bump.yml` |
| `sandbox-published` | `sandbox`'s `release.yml`, after it publishes a release | `{"version": "X.Y.Z"}` | `contracts-bump.yml` with `package: sandbox-client`, in `api` only |
| `lint-updated` | `platform`'s `lint-updated.yml`, on a push to `main` that changes `lint/` | `{"commit": "<40-character platform commit>"}` | `lint-sync.yml` |

Both reusable workflows work the same way:

1. Check out the repo's `main`, make the change, and stop if nothing changed.
2. Commit the change through the GitHub API with the update bot's token (`.github/actions/update-branch/`), on top of `main`, to the update branch: `deps/contracts-X.Y.Z`, `deps/sandbox-client-X.Y.Z` or `chore/lint-sync-<short sha>`. GitHub signs commits the App makes through the API, so they show as verified like the rest of `main`.
3. `update-push.yml` runs the repo's shared check (`dotnet-ci`, `node-ci` or `proto-ci`) on that commit, the same check a PR gets. In `web` that includes the tests, so an update that breaks one opens a PR instead of landing on `main`.
4. If the check passes, it fast-forwards `main` to the commit and deletes the branch. The App is on the `main` ruleset's bypass list, so this needs no PR. The push to `main` triggers the repo's `push` workflows like any merge.
5. If the check fails, or `main` moved meanwhile, it opens a PR from the update branch instead, assigned to the users who own `*` in the repo's `.github/CODEOWNERS`. If that PR is already open, the branch gets the new commit.

Only the shared check runs. Other jobs in a repo's own `ci.yml`, such as `sandbox`'s Native AOT publish, run only on PRs.

A repo calls both from small workflows that run on `repository_dispatch`. `sandbox`'s:

```yaml
name: Bump contracts
run-name: Bump contracts to ${{ github.event.client_payload.version }}

on:
  repository_dispatch:
    types: [contracts-published]

permissions: {}

concurrency:
  group: contracts-bump

jobs:
  bump:
    name: Bump
    permissions:
      contents: read
      packages: read
    uses: kubernetes-learning-platform/platform/.github/workflows/contracts-bump.yml@main
    with:
      version: ${{ github.event.client_payload.version }}
      ci: dotnet-ci
    secrets:
      app-private-key: ${{ secrets.UPDATE_BOT_PRIVATE_KEY }}
```

```yaml
name: Sync lint configs

on:
  repository_dispatch:
    types: [lint-updated]

permissions: {}

concurrency:
  group: lint-sync

jobs:
  sync:
    name: Sync
    permissions:
      contents: read
      packages: read
    uses: kubernetes-learning-platform/platform/.github/workflows/lint-sync.yml@main
    with:
      commit: ${{ github.event.client_payload.commit }}
      ci: dotnet-ci
    secrets:
      app-private-key: ${{ secrets.UPDATE_BOT_PRIVATE_KEY }}
```

`ci` is the shared check the repo's `ci.yml` uses: `dotnet-ci` in `sandbox` and `api`, `node-ci` in `web`, `proto-ci` in `contracts`. `contracts` has only the `lint-sync` caller. `api` also has `sandbox-client-bump.yml`, the first caller with `sandbox-published`, its own `concurrency` group and `package: sandbox-client`. All callers grant `packages: read`, `contracts` included, because `update-push.yml`'s .NET and Node jobs ask for it. The `concurrency` group runs one update of each kind at a time, so two pushes to `main` don't race. An event older than the repo's state does nothing: `lint-sync` skips a commit that the repo's `.lint-sync` already has in its history, and `contracts-bump` never moves a repo to an older version.

### How the bump finds the version

`contracts-bump.yml` looks only for the names of the package it was asked to move and changes nothing else:

| Package | Where it looks | How it sets the version |
|---|---|---|
| `KubernetesLearning.Contracts` (NuGet) | Every tracked `*.csproj` and `Directory.Packages.props` with `Include="KubernetesLearning.Contracts"` | Rewrites the `Version="…"` on that line |
| `KubernetesLearning.SandboxClient` (NuGet) | The same, with its own name | The same |
| `@kubernetes-learning-platform/contracts` (npm) | Every tracked `package.json` that lists it in `dependencies` or `devDependencies` | `npm install --save-exact --ignore-scripts` in that folder, so `package-lock.json` changes with it |

- **Pin one exact version.** In a .NET repo, prefer Central Package Management: the version once in `Directory.Packages.props`, as `<PackageVersion Include="KubernetesLearning.Contracts" Version="0.1.0" />`, and a `PackageReference` without a version in each project. A `Version` on a `PackageReference` in a project file works too. Keep the element on one line. In `package.json`, pin it without `^` or `~`.
- **No reference, no bump.** A repo that doesn't reference the package gets a notice and no commit.
- **GitHub Packages auth.** GitHub Packages needs a token even to read a public package. The npm install uses the caller's `GITHUB_TOKEN`, so the caller grants `packages: read`. The bump sets both `NODE_AUTH_TOKEN` and `GITHUB_PACKAGES_TOKEN`, so it works with or without the repo's own `.npmrc`. The NuGet change is a text edit; the restore that checks it is `dotnet-ci`'s, with the same token.

### The App

The bot is an organization-owned GitHub App. Workflows read its client ID from the organization variable `UPDATE_BOT_APP_ID` and its private key from the organization secret `UPDATE_BOT_PRIVATE_KEY`, and mint short-lived tokens with `actions/create-github-app-token`, scoped to one repo and to Contents write (plus Pull requests write for the PR).

- **Permissions:** Contents read and write, Pull requests read and write, Metadata read. Nothing else, so it can't change workflow files.
- **Installed on** `contracts`, `sandbox`, `api` and `web` only. `platform` mints its token for those four repos to send `lint-updated`, so the App needs no installation on `platform`.
- **Variable and secret** are available only to `platform`, `contracts`, `sandbox`, `api` and `web`, not to `docs`, `infra` or `.github-private`.
- **Bypass:** the App is on the `main` ruleset bypass list in `contracts`, `sandbox`, `api` and `web`, and in no other repo.
- **Never on PRs:** `lint-updated.yml` runs only on pushes to `main`, and the callers run only on `repository_dispatch`, so no PR code ever runs with the App's key.

## Dependabot

Dependabot keeps the third-party dependencies current; the [update bot](#update-bot) keeps our own (`contracts` and the lint configs). Every repo has a `.github/dependabot.yml` (platform#22):

| Repo | Ecosystems |
|---|---|
| `platform`, `infra`, `docs` | GitHub Actions |
| `sandbox`, `api` | GitHub Actions, NuGet |
| `web` | GitHub Actions, npm |
| `contracts` | GitHub Actions, NuGet (`dotnet/`), npm (`ts/`) |

- **Weekly, one grouped PR per ecosystem,** labelled `ci` or `build`, so they don't flood the repos.
- **Titles** are `ci: bump …` for actions and `build: bump …` for packages. They pass the PR title check, and neither type publishes a `contracts` or `sandbox` release.
- **Ignored:** `KubernetesLearning.*` and `@kubernetes-learning-platform/*`, which the update bot handles; `@biomejs/biome`, pinned to the version in `lint/biome.json`'s `$schema`; major versions of `Microsoft.*` and `Npgsql*`, which follow the .NET 10 SDK; and, in `web`, major versions of `@types/node`, which follow the Node version it runs.
- **Pinned actions:** every third-party action is pinned to a full commit SHA with its version in a comment, such as `actions/checkout@3d3c42e… # v7.0.1`, so Dependabot updates both. `platform`'s own workflows and actions are called at `@main` and left alone. In `platform`, Dependabot also reads the actions in `.github/actions/`.
- **GitHub Packages:** Dependabot reads them through the same Manage Actions access grants as CI, so it needs no token of its own.

## Conventions

- **Conventional Commits, strictly:** `feat: short description`. One line, no body, no co-author trailers.
- **PR titles** use the same format, at most 72 characters, no trailing period. PRs are squash-merged and the squash commit is the PR title, so `main` reads as one clean line per change. The PR's `Title` check fails any PR whose title breaks this.
- **Copilot review:** the `copilot-review` action asks Copilot for one review when a `feat` PR (including `feat!`) opens or is marked ready. Other types get none; request one by hand on the PR if needed. It skips drafts, bots, Markdown-only PRs and PRs labelled `skip-copilot`. It needs Copilot on your own account, which is free through GitHub Student.
- **Branches** are `type/anything`, e.g. `feat/warm-pool`, `fix/harness-reconnect`, `ci/pr-title-check`. Same types as commits, no issue number, not checked by CI. Short-lived, cut from `main`, deleted after merge.
- **Branches for an issue:** every issue names its branch in a `Branch:` line. Create it with `gh issue develop 12 --name feat/warm-pool --checkout`, or with the issue's **Create a branch** button and that name instead of GitHub's suggestion (`12-add-warm-pool`). The branch and its PR stay linked to the issue.
- **Reviews:** `main` is protected by a ruleset in every repo: no force-push or deletion, PRs only, squash merges, the `Title` check must pass on a branch that is up to date with `main`, and one approval from someone other than the author. `.github/CODEOWNERS` requests Filip's review on every PR, and the `pr-assign` action assigns the author. Repo admins can bypass the ruleset.
- **Where changes land:** in the code repos, every change goes through a PR, and its README and doc updates go in the same PR as the feature they describe. The `docs` repo is only documentation, so it commits straight to `main`.
- Types: `feat`, `fix`, `docs`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`, `style`.
- **AI agents:** every repo has an `AGENTS.md` that explains the repo and these rules, and a `CLAUDE.md` symlinked to it. Agents ask before creating a branch or committing. The commit, branch and PR rules are identical in all six; change them everywhere at once.

## Labels

Every repo has the same labels, defined in `scripts/labels.json`: one per Conventional Commit type the team uses (`feat`, `fix`, `docs`, `build`, `ci`, `chore`, `refactor`, `test`), `setup` for starting setup, and `skip-copilot`, which the `copilot-review` action checks. GitHub's default labels are removed. Dependabot puts its own PRs under `build` or `ci`.

`scripts/sync-labels.sh` applies the file to every repo in the organization that has issues, or only to the repos named, and deletes labels that aren't in the file unless an issue or PR still uses them. It runs as Filip with `gh`, like the playbook, because labels need Issues access, which the update bot App doesn't have. Change `labels.json` in a PR, then run it:

```bash
scripts/sync-labels.sh --dry-run
```

```bash
scripts/sync-labels.sh
```

## The course VM

One course-provided VM (16 vCPU, 32 GB RAM, full root access) runs everything ([ADR 0003](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0003-course-vm-hosting.md)). Nothing is public.

| On the VM | Runs |
|---|---|
| **The stack** | `web`, `api`, Postgres and RabbitMQ from one Helm chart on single-node k3s, behind k3s's Traefik ([ADR 0005](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0005-stack-on-k3s-with-helm.md)). The chart is in [`deploy/helm/kubelab/`](#the-chart). |
| **`envmgr`** | A systemd service on the host, because it needs `/dev/kvm` and libvirt |
| **The sandboxes** | QEMU/libvirt VMs on an isolated network if the VM supports nested virtualization, otherwise Sysbox node and workstation containers (OPEN, platform#6). The nodes are Sysbox machines either way ([ADR 0004](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0004-node-machines-in-the-sandbox.md)). |
| **The self-hosted runner** | Deploys and the sandbox template build. Its own user and label, registered only to private repos. |
| **Observability** (testing) | Prometheus, Grafana, Loki and a log collector, with no published port |

- **Access:** the VM is in the team's Tailscale tailnet. A tailnet ACL allows only SSH and the app's HTTPS port. Teammates and graders join the tailnet.
- **HTTPS:** Traefik listens only on the VM's Tailscale address. A DNS-only record on our Cloudflare domain points there, and cert-manager gets the certificate through the DNS-01 challenge.
- **Machine setup:** the VM isn't ours to create, so instead of OpenTofu, one Ansible playbook in the private `infra` repo sets up every machine ([ADR 0006](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0006-staging-and-infra-as-code.md)).

The sandbox template is built by Packer from `sandbox/images/base/` (through `sandbox-template.yml`), not from here. **Sandboxes are not IaC:** `envmgr` creates and deletes them with its own reconcile loop, because a state file per session and a plan/apply cycle on every create would be slow and go stale whenever a VM is deleted outside the tool.

## Deploys and machine setup

Both live in the private [`infra`](https://github.com/kubernetes-learning-platform/infra) repo ([ADR 0006](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0006-staging-and-infra-as-code.md)), not here. An Ansible playbook with our own roles sets up every machine, including the `envmgr` unit, the libvirt network and the sandbox isolation rules. Deploy workflows on self-hosted runners put every release on staging on its own (infra#3) and a chosen version on the course VM by hand (infra#8). Each prod deploy is recorded as a deployment on `api` and `web` (infra#9).

## Secrets

CI-only secrets stay in GitHub. Every secret a VM needs lives in AWS Systems Manager Parameter Store, as a `SecureString` parameter on the standard tier (platform#28). That's free, encrypted with KMS, controlled by IAM, and every read is logged in CloudTrail. Secrets Manager would add rotation we don't need, at $0.40 per secret a month.

| Secret | Used by | Lives in |
|---|---|---|
| Update bot App key | the update bot in GitHub Actions | GitHub org secret |
| Deployment App key (infra#9) | the deploy workflows | GitHub secret in the private `infra` repo |
| Cloudflare DNS token | the certificate's DNS-01 challenge on the course VM | Parameter Store |
| Tailscale auth key | Ansible, when it joins a machine | Parameter Store |
| Postgres password | `api`, Postgres | Parameter Store |
| RabbitMQ credentials, one set for `api` and one for `envmgr` | `api`, `envmgr`, RabbitMQ | Parameter Store |
| Backup upload key: an IAM user that can only `PutObject` under the backup prefix | the nightly `pg_dump` (platform#29) | Parameter Store |
| LLM API key | `api` (Milestone 4) | Parameter Store |
| Grafana admin password | Grafana | Parameter Store |
| AWS credentials | Filip's Mac | the macOS Keychain, through `aws-vault`. CI uses GitHub OIDC and stores no AWS keys. |

- Everything lives in `eu-north-1`, the only region the account allows.
- Parameters sit under `/kubernetes-learning/test/` for the staging hosts and `/kubernetes-learning/prod/` for the course VM.
- The VMs never hold AWS credentials, with one exception: the backup upload key, which can only add dumps ([ADR 0005](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0005-stack-on-k3s-with-helm.md) §5).
- The deploy workflows read the parameters with short-lived credentials from GitHub OIDC (platform#45) and hand them to the stack; with ADR 0005's Helm chart, as Kubernetes Secrets. For the host's own services, such as `envmgr`, Ansible writes each env file, mode `0600`, owned by that service's user (infra#10).
- Nothing is committed in plain text, in any repo. Break-glass copies of the values that can't be regenerated, such as the Cloudflare token, stay in Filip's macOS Keychain.

### The AWS account

Set up and checked by Filip on 2026-11-20, with the KMS key decided on 2026-12-09 (platform#43).

- **The account:** Filip's own account in an AWS-run organization. The organization's management account holds the billing and the credits. Its policies allow only `eu-north-1`, and they count the global STS endpoint as `us-east-1`, so anything that asks STS for credentials, such as the OIDC role in platform#45, uses `eu-north-1`'s endpoint.
- **Console:** Filip signs in with his AWS Builder ID, protected by a passkey. The account has no root user and no root access keys.
- **CLI:** the IAM user `filip`. Its access key lives in `aws-vault`'s own macOS keychain, unlocked with Touch ID, and every session also needs an MFA code; a session lasts 12 hours. The everyday profile hands `aws-vault`'s credentials to the AWS CLI, boto3 and Ansible, and `AWS_PROFILE=filip` makes it the default:

  ```ini
  [profile filip-iam]
  region = eu-north-1
  mfa_serial = arn:aws:iam::<account-id>:mfa/<device-name>

  [profile filip]
  region = eu-north-1
  credential_process = aws-vault --biometrics --prompt=osascript export --format=json --duration=12h filip-iam
  ```

  `aws-vault add filip-iam` stores the key once. Then `aws sts get-caller-identity` answers as `user/filip`, and `aws ssm describe-parameters --region eu-north-1` lists the parameters' names.
- **Encryption:** parameters use the AWS-managed `aws/ssm` key, which is free and already exists in `eu-north-1` (DECIDED 2026-12-09). A customer-managed key would cost $1 a month and only add a key policy on top of IAM.
- **Budget:** "Monthly Budget", $20 a month, emails at 85 % and 100 % of actual spend and at 100 % of forecast. It filters out Credit and Refund records, so it counts usage before credits and warns even while the credits cover it.

## The chart

`deploy/helm/kubelab/` runs `web`, `api`, Postgres and RabbitMQ on `hetzner`'s k3s, as one release called `kubelab` in the namespace `kubelab`. The reasons behind it are in [plans/helm-chart.md](https://github.com/kubernetes-learning-platform/docs/blob/main/plans/helm-chart.md), and `infra` deploys it (infra#15): `stack-updated.yml` tells it when the chart changes here, and `api` and `web` call the same workflow when they publish an image.

```bash
helm upgrade --install kubelab deploy/helm/kubelab --namespace kubelab --values <infra's file> \
  --set-string api.tag=<commit SHA> --set-string web.tag=<commit SHA> --rollback-on-failure --timeout 3m
```

| Value | What it is |
|---|---|
| `host` | The site's name. Required. |
| `api.tag`, `web.tag` | The commit SHAs to run. Required, and never `latest`. |
| `rabbitmq.hostIP` | The host's Tailscale address, where 5672 opens for `envmgr`. Required, because without it the port would open on every address. |
| `api.env` | `api`'s settings that aren't secret, such as `Auth__Methods` and `Sandbox__Mode` |
| `secretsHash` | Change it when a Secret changes, and `api` and RabbitMQ restart |
| `tls.issuer` | The `ClusterIssuer` for the certificate. Empty turns the certificate off, for a cluster without cert-manager. |

**Three Secrets must exist first,** in the same namespace:

| Secret | Keys |
|---|---|
| `kubelab-api` | `ConnectionStrings__Db` (`Host=postgres;Database=kubelab;Username=kubelab;Password=…`), `RabbitMq__Url` (`amqp://api:…@rabbitmq:5672`), `Auth__AllowedEmails`, and the `Auth__GitHub__*` and `Auth__Google__*` values |
| `kubelab-postgres` | `POSTGRES_PASSWORD`, which counts only while the volume is empty |
| `kubelab-rabbitmq` | `definitions.json`, with the users `api` and `envmgr` |

- **On an upgrade, the new `api` image runs with `migrate` first,** in a Job, while the old `api` still serves. If that fails, the upgrade stops and nothing restarts.
- **`api` starts in three steps:** wait for Postgres, run the image with `migrate`, then serve. On a first install that's where the migrations run. A failed migration fails the deploy, and Helm puts the previous version back. It doesn't undo a migration that succeeded, so a migration only removes something once no running version uses it.
- **A deploy of `api` takes it offline for about 10 seconds,** because two can't run at once, and requests can fail for a few seconds after Helm is done. `web` has no gap: the old one keeps answering for 5 seconds after the new one is ready, until Traefik has switched.
- **The data stays** after `helm uninstall`, in the volumes `data-postgres-0` and `data-rabbitmq-0`. Deleting the namespace deletes it.

**Tried on 2026-12-19** on OrbStack's Kubernetes, with a stand-in for `api`'s `migrate`: a first install in 16 seconds; upgrades that keep the data; a broken version and a failing migration, each rolled back with the app working again; a changed RabbitMQ password; Postgres restarting under a running `api`; and `web` kept out of Postgres. `hetzner` accepted the rendered chart in a dry run.

## dev/

`docker-compose.dev.yml` runs Postgres 18 and RabbitMQ 4, each with a named volume, and Caddy, so the stack runs on any laptop, Windows or Mac, without KVM (platform#5). `api` and `next dev` run on the host as usual, and Caddy puts them behind one origin, with the same routes as production. `api` uses the **fake** sandbox, which needs no broker; RabbitMQ is there for building and checking `Sandbox__Mode=Real` (platform#56). No sandbox runs locally: real sandboxes run on the staging sandbox host ([ADR 0006](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0006-staging-and-infra-as-code.md)).

```bash
docker compose -f dev/docker-compose.dev.yml up -d --wait
docker compose -f dev/docker-compose.dev.yml down
```

`--wait` returns once Postgres and RabbitMQ accept connections. `down` keeps the database and the queues; `down -v` deletes both.

| Address | Goes to |
|---|---|
| `http://localhost:8080/api/*` and `/ws/*` | `api` on the host, port 5149 (`dotnet run`), WebSockets included |
| `http://localhost:8080/`, everything else | `next dev` on the host, port 3000, hot reload included |
| `localhost:5432` | Postgres, database `kubelab`, user `kubelab` |
| `localhost:5672` | RabbitMQ, user `kubelab`, the default vhost `/` |
| `http://localhost:15672` | RabbitMQ's management UI, to look at queues and messages. Sign in as `kubelab`, password `kubelab`. |

`api` connects with:

```
ConnectionStrings__Db=Host=localhost;Port=5432;Database=kubelab;Username=kubelab;Password=kubelab
RabbitMq__Url=amqp://kubelab:kubelab@localhost:5672
```

`RabbitMq__Url` is only for `Sandbox__Mode=Real`, which `api` gets with api#26.

These credentials are local-only defaults, not a secret: every port is published on `127.0.0.1` only. Caddy reaches the host through `host.docker.internal`, which Docker Desktop and OrbStack provide; the Compose file also maps it to `host-gateway` for Linux, where `api` and `next dev` then have to listen on all interfaces. A route whose app isn't running returns 502.

## Layout

```
platform/
├── .github/workflows/     # the reusable workflows above, and this repo's own ci.yml and pr.yml
├── .github/actions/       # the shared checks, and update-branch, the update bot's commit step
├── lint/                  # .editorconfig, Directory.Build.props, biome.json, sync.sh
├── scripts/               # labels.json and sync-labels.sh, the labels of every repo
├── deploy/helm/kubelab/   # the stack's Helm chart
└── dev/                   # local dev Compose
```

## Further reading

- [ARCHITECTURE §8 CI/CD & shared tooling](https://github.com/kubernetes-learning-platform/docs/blob/main/ARCHITECTURE.md#8-cicd--shared-tooling-filip)
- [ARCHITECTURE §3 Runtime architecture](https://github.com/kubernetes-learning-platform/docs/blob/main/ARCHITECTURE.md#3-runtime-architecture) (hosting and the sandbox network)
- [ADR 0003](https://github.com/kubernetes-learning-platform/docs/blob/main/adr/0003-course-vm-hosting.md): one course-provided VM, reached over Tailscale

## License

[MIT](LICENSE)
