# Remplate

Sync Templates Cleanly

## Usage

### Sync locally (any git URL, remote, or local path)

```sh
nix run github:Malix-Labs/remplate -- https://github.com/<OWNER>/<TEMPLATE>.git
```

Creates or updates `root-template` (or `root-template-<name>` for adopted/additional templates) with a single-parent squashed snapshot commit (preserving single-root history), and prints the sync plan as JSON.

### Reusable GitHub Workflow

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

### Broadcast from a Template Repository (push-triggered)

Run inside your template repository to sync all downstream repositories immediately on push (requires a GitHub App installation token or PAT with `contents:write`, `pull-requests:write`, and `workflows:write`):

<!-- editorconfig-checker-disable -->
```yaml
name: "Template Broadcast"

on:
  push:
    branches:
      - main
      - "release/*"
  workflow_dispatch:

jobs:
  token:
    if: ${{ github.event.repository.is_template }}
    runs-on: ubuntu-latest
    outputs:
      token: ${{ steps.app-token.outputs.token }}
    steps:
      - uses: actions/create-github-app-token@v3
        id: app-token
        with:
          client-id: ${{ vars.CLIENT_ID }}
          private-key: ${{ secrets.PRIVATE_KEY }}
          owner: ${{ github.repository_owner }}
          permission-contents: "write"
          permission-pull-requests: "write"
          permission-workflows: "write"

  broadcast:
    needs: token
    uses: Malix-Labs/remplate/.github/workflows/broadcast.yml@main
    secrets:
      token: ${{ needs.token.outputs.token }}
```
<!-- editorconfig-checker-enable -->
