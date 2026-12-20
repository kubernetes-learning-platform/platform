# Copilot instructions: platform

This repo holds shared tooling for every kubernetes-learning-platform repo: shared GitHub Actions checks and reusable workflows, canonical lint configs, the install script and deploy files for the course VM, and the local dev Compose. Nothing here runs as a service. Changes here affect **every** repo. The full design is in the `docs` repo (ARCHITECTURE.md §8).

## When reviewing, focus on
- **Blast radius.** Call out any change to a shared action's or a reusable workflow's inputs, outputs or behaviour that would break the repos using it at `@main`. Flag a renamed job in a `ci.yml` or `pr.yml`: its name is a required check name in that repo's ruleset. Flag a step that needs a new permission, which every caller's job must also grant.
- **Names.** File names and job ids are kebab-case; every `name:` is sentence case, with acronyms as usual (CI, PR, .NET). Flag kebab-case display names.
- **Workflow security.**
  - Reusable workflows are `on: workflow_call`, and every run step in an action sets `shell: bash`.
  - `permissions` defaults to `{}`, with each job granting only what it needs.
  - Never interpolate `${{ github.event.* }}` or other untrusted input directly into `run:`. Pass it through `env:`.
  - Pin third-party actions to a full commit SHA.
  - Every job has a `timeout-minutes`.
- **Secrets.** Only `*.env.example` files are committed, never real env files, tokens, Tailscale auth keys or the Cloudflare token.
- **Shell scripts.** `set -euo pipefail`, quoted variables, and the scripts should pass shellcheck.
- **Deploy files.** Image tags are pinned, never `latest`. The stack is one Helm chart on single-node k3s (ADR 0005), in `deploy/helm/kubelab/`. Its Ingress objects route `/` to web and `/api` and `/ws` to api, the same routes as `dev/Caddyfile.dev`; flag a change to one without the other. k3s's Traefik listens only on the VM's Tailscale address, with its certificate from cert-manager through DNS-01. `envmgr` runs under systemd on the host, not in the stack. Flag anything that exposes the stack on a public address.
- **Dev Compose.** `dev/` publishes its ports on `127.0.0.1` only, with the same Caddy routes as production: `/api` and `/ws` to `api` on the host's port 5149, everything else to `next dev` on 3000. Its Postgres and RabbitMQ credentials are local-only defaults. Flag a port published on all interfaces or a real secret in it.
- **Network isolation.** Sandboxes on the isolated libvirt network may reach only `10.67.0.1:7071`, and envmgr's gRPC port accepts only the stack. Sandboxes can't reach RabbitMQ. The tailnet ACL allows only SSH and the app's HTTPS port. Flag rule changes that widen any of these.
- **Machine setup lives in `infra`.** Every machine is set up by the Ansible playbook in the private `infra` repo; sandboxes are created by envmgr. Flag setup scripts or VM config files added here.
- **Self-hosted runners.** One per server, registered only to the private `infra` repo. Only its deploy workflows and `sandbox-template.yml` run on them. The repos are public and the runner group blocks public repos. Flag other workflows that target them.
- **Update bot.** `contracts-bump.yml` and `lint-sync.yml` commit through `.github/actions/update-branch/`, and `update-push.yml` fast-forwards a repo's `main` with the App's token only after the repo's shared check passes on that commit; otherwise it opens a PR. Flag changes that let them push without a passing check, force-push `main`, widen the token's permissions, or let any job use the App's key from a pull request. `lint-updated.yml` must stay on pushes to `main`. `pr.yml` must stay on `pull_request`, and the `pr-assign` action must never check out PR code.
- **Container images.** `container-publish.yml` builds each architecture on its own native runner, pushes by digest, and tags only the multi-arch index: the commit SHA, and `vX.Y.Z` with a version. Flag a `latest` tag, a build or push on a pull request, emulated (QEMU) builds, and a token baked into an image instead of passed as a build secret. All four images (`sandbox-node`, `sandbox-workstation`, `api`, `web`) are public, so flag anything secret copied into one.
- **Releases.** `release-version.yml` picks the version for both `proto-release.yml` and `sandbox-release.yml`: `feat` and `fix` bump the patch, `!` bumps the minor while on 0.x, other types publish nothing. Flag a change to those rules, a release job that can publish from a pull request, or a renamed `sandbox-release.yml` file (`harness-<rid>`, `envmgr-<rid>`, `sbx-<rid>`, `SHA256SUMS`), which the staging deploy in `infra` downloads.
- **Lint configs.** A change in `lint/` changes the rules for every repo. Say which repos it affects. Platform's root `.editorconfig` must stay identical to `lint/.editorconfig`, and the Biome version in `biome.json`'s `$schema` is the one every repo pins. Biome's Markdown formatter and linter are off; flag a change that turns them on. `lint/sync.sh` records the `platform` commit and its flags in each repo's `.lint-sync`, and must leave that file alone when no copy changed and the recorded commit is in the checkout's history and holds the same copies.

## Conventions this repo enforces
- PR titles are Conventional Commits (`feat: short description`), one line, at most 72 characters, no trailing period. The `pr-title` action checks this for every repo.
- The `copilot-review` action requests one Copilot review per `feat` PR, because reviews cost AI credits. Flag changes that make it run more often: running its `pr.yml` job on `synchronize`, or dropping a skip (non-`feat` titles, drafts, bots, forks, Markdown-only PRs, the `skip-copilot` label, already reviewed).
- Branches are `type/anything`, e.g. `feat/warm-pool`, taken from the issue's `Branch:` line.
- Files are UTF-8 with LF line endings.

## Don't
- Don't comment on formatting that `.editorconfig` handles.
- Keep reviews short. Skip praise and summaries of the diff.
