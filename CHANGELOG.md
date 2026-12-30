# Changelog

## [0.4.0] - 2026-12-30

### Features

- remove template/ref/branch workflow inputs in favor of .config/remplate.toml (<https://github.com/Malix-Labs/remplate/commit/dbf97c4fc9eaed95036f78b25ab6feac29d0cb5f>)

## [0.3.0] - 2026-12-30

### Features

- support .config/remplate.toml and clean up health files (<https://github.com/Malix-Labs/remplate/commit/825e8b9afb03d55410bcd3fe2cc54359633907e8>)
- support .config/remplate.toml and drop exclude workflow input (<https://github.com/Malix-Labs/remplate/commit/b7685987d4269372aa5843bc9dfded48e8067b31>)

## [0.2.1] - 2026-12-28

### Bug Fixes

- take excluded paths from target base so workflows match main (<https://github.com/Malix-Labs/remplate/commit/98d393d2c8cae02e468393b7824d322e15e61bf5>)

## [0.2.0] - 2026-12-24

### Features

- add --exclude option to skip specified paths during sync (<https://github.com/Malix-Labs/remplate/commit/d213d4c70c4367f445b391ce03f1163acced29c0>)

## [0.1.0] - 2026-12-20

### Bug Fixes

- **ci:** add sync timeout and SHA-pin actions in action.yml (<https://github.com/Malix-Labs/remplate/commit/bac9d82a195aa1d564494c2f1cc6bf69b813300f>)
- pass --no-force-if-includes and fetch remote-tracking ref before push (<https://github.com/Malix-Labs/remplate/commit/79fbecb8d2293d2f4ab6ea9c48df3d6824e8f801>)
- **ci:** mint least-privilege GitHub App tokens inside broadcast.yml jobs (<https://github.com/Malix-Labs/remplate/commit/1eef966799ef0eb0ef89cc8d1fa5402018b7a315>)
- **ci:** clean up step summary markdown and mermaid gitGraph (<https://github.com/Malix-Labs/remplate/commit/a85a9fd8fc0dc4160a779a1b33d6c897f0efb828>)
- **ci:** remove duplicate hestia-gc concurrency group to avoid deadlock (<https://github.com/Malix-Labs/remplate/commit/3d4b28ac044e179a869d36d0270c93d7b07b356c>)
- **ci:** preflight skip, pinned action_path, fetch before force-with-lease, dynamic gitGraph (<https://github.com/Malix-Labs/remplate/commit/d261eae96e88bc4c619c19d5c8e68a44988522e3>)
- support commit.gpgsign, --trailer flag, and 7-char short SHAs (<https://github.com/Malix-Labs/remplate/commit/8f3cd67545b8fd14220d66f3acee5f69a853c4c1>)
- **nu:** replace deprecated str downcase with str lowercase (<https://github.com/Malix-Labs/remplate/commit/b953f62511898ac787e9a00bd7fd85b61433f69a>)

### Features

- use bare GitHub URLs in PR body (<https://github.com/Malix-Labs/remplate/commit/273ef7da032ff2da7f02f44311e16ba8857052ed>)
- add --push, --pr, --repo and workflows-permission guidance (<https://github.com/Malix-Labs/remplate/commit/600c524fc053a3b37113b41983907275cf514b74>)
- **ci:** support optional REMPLATE_TOKEN and GitHub App inputs in sync.yml (<https://github.com/Malix-Labs/remplate/commit/c0cea63179f11669bccb887faaee88f56fccbede>)
- **ci:** add reusable broadcast.yml workflow for push-triggered template syncing (<https://github.com/Malix-Labs/remplate/commit/0889f13529614c381a2dc34362e0372b60031efc>)
- **ci:** extract composite action.yml and wrap it in sync.yml (<https://github.com/Malix-Labs/remplate/commit/98850b06d7f46d62fa56c63dd240a43e0b3f41f5>)
- **ci:** add step summary with gitGraph and Co-authored-by support (<https://github.com/Malix-Labs/remplate/commit/cb95223311ebf344394ceba4a3ea16b46d9dfd55>)
- add remplate single-root template sync CLI and unit tests (<https://github.com/Malix-Labs/remplate/commit/31cfe87bf77f937cc354337aa3c55c9a3751ffe0>)
