---
title: Changing the Erlang build platform means regenerating the mise lockfile
author: TFOUACHE
date: 2026-12-03
branch: main
cost: { minutes: 2, tokens: 14964 }
id: l-916798a1
scope: repo
status: active
src: agent
touches:
  - mise.toml
  - mix.exs
  - mix.lock
  - ".mise/locks/npm-skills/1.10.0/aube-lock.yaml"
  - ".mise/locks/npm-skills/1.10.0/package.json"
  - ".mise/locks/npm-trailhq-trail-code/0.30.5/aube-lock.yaml"
  - ".mise/locks/npm-trailhq-trail-code/0.30.5/package.json"
  - mise.lock
  - ".github/workflows/ci.yml"
---

## Decided
The Erlang build platform (erlang.precompiled_os in mise settings) matches the CI runners and the Docker base image: ubuntu-26.04 everywhere.

## Watch out
mise.lock records the precompiled_os option along with each Erlang entry. When you change the setting, the lockfile goes stale, and CI's `mise install --locked` fails with "erlang@X is not in the lockfile" (elixir is then skipped as a dependent). Run `mise lock erlang` after changing it and commit mise.lock with the change.
Running `mise install --locked` locally can also fail on tools from your global mise config (e.g. gh). Pass the project's tool names to check only those.

In the code: mise.toml [settings] erlang.precompiled_os, mise.lock [tools.erlang.options], .github/workflows/ci.yml runs-on, Dockerfile FROM.
