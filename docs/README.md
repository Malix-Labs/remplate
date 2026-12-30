# Remplate

Sync Templates Cleanly

## Usage

### Sync locally (any git URL, remote, or local path)

```sh
nix run github:Malix-Labs/remplate -- https://github.com/<OWNER>/<TEMPLATE>.git
```

Creates or updates `root-template` (or `root-template-<name>` for adopted/additional templates) with a single-parent squashed snapshot commit (preserving single-root history), and prints the sync plan as JSON.

Pass `--push` to push the sync branch to `origin` (`--force-with-lease`), or `--pr` (implies `--push`) to also open/update the pull request via `gh`. Pass `--repo <OWNER>/<REPO>` to clone into a temporary directory and run without an existing local clone:

```sh
nix run github:Malix-Labs/remplate -- --pr --repo <OWNER>/<REPO> --ref <REF> --branch <BRANCH> https://github.com/<OWNER>/<TEMPLATE>.git
```

### Configuration (`.config/remplate.toml`)

Commit `.config/remplate.toml` to share sync settings across local runs and CI:

```toml
template = "https://github.com/<OWNER>/<TEMPLATE>.git"
ref = "main"
branch = "root-template"
base = "main"
trailer = "Co-authored-by: Name <email>"
exclude = [".github/workflows"]
```

All keys are optional; unknown keys fail validation. Scalar CLI flags override the config file, while `--exclude` merges with `exclude`. The config is read from the target base branch commit. Workflow and action inputs accept CI plumbing only (`token`, `checkout`, `install-nix`, `app-client-id`).

### Reusable GitHub Workflow

> **Note:** GitHub's default `GITHUB_TOKEN` cannot create or update files under `.github/workflows/`. When an upstream template updates workflow files, pass either a GitHub App (`app-client-id` + `secrets.app-private-key`) or a PAT (`secrets.REMPLATE_TOKEN`) with `contents: write`, `pull-requests: write`, and `workflows: write`. Otherwise the job fails with a copy-pasteable local `--pr --repo` command in the job summary.

<!-- editorconfig-checker-disable -->
```yaml
name: "Template Sync"

on:
  schedule:
    - cron: "0 0 * * *"
  workflow_dispatch:

permissions:
  contents: write
  pull-requests: write

jobs:
  sync:
    if: ${{ !github.event.repository.is_template }}
    uses: Malix-Labs/remplate/.github/workflows/sync.yml@main
    secrets: inherit
```
<!-- editorconfig-checker-enable -->

Because GitHub suppresses downstream `push` workflows for tags pushed with `GITHUB_TOKEN`, repos that trigger deployments or publishes on `v*` tags have two options with `CIX/.github/workflows/release.yml`:

- **Option A (GitHub App token, recommended):** pass `with.environment` (containing `APP_ID`, `CLIENT_ID`, `USER_ID` variables and `PRIVATE_KEY` secret) and `secrets: inherit` so tag pushes fire `on: push: tags: ['v*']` workflows natively.
- **Option B (no GitHub App):** chain downstream `workflow_call` jobs off `release.yml`'s `released` and `tag` outputs (`needs: release`, `if: needs.release.outputs.released == 'true'`).

### Composite GitHub Action (e.g. with a GitHub App token)

<!-- editorconfig-checker-disable -->
```yaml
jobs:
  sync:
    if: ${{ !github.event.repository.is_template }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/create-github-app-token@v3
        id: app-token
        with:
          client-id: ${{ vars.CLIENT_ID }}
          private-key: ${{ secrets.PRIVATE_KEY }}
          permission-contents: "write"
          permission-pull-requests: "write"
          permission-workflows: "write"
      - uses: Malix-Labs/remplate@main
        with:
          token: ${{ steps.app-token.outputs.token }}
```
<!-- editorconfig-checker-enable -->
