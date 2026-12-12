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
    - cron: "0 6 * * 1"
  workflow_dispatch:

permissions:
  contents: write
  pull-requests: write

jobs:
  sync:
    uses: Malix-Labs/remplate/.github/workflows/sync.yml@main
    secrets:
      token: ${{ secrets.GITHUB_TOKEN }}
```
<!-- editorconfig-checker-enable -->
