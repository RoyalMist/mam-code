---
title: CI hides the agent tools from mise instead of listing which tools to install
author: Prism
date: 2026-11-08
branch: main
cost: { minutes: 10, tokens: 315793 }
id: l-4208ad2d
scope: repo
status: active
src: agent
touches:
  - ".agents/skills/impeccable/SKILL.md"
  - ".agents/skills/impeccable/agents/impeccable_asset_producer.toml"
  - ".agents/skills/impeccable/agents/impeccable_documenter.toml"
  - ".agents/skills/impeccable/agents/impeccable_finish_reviewer.toml"
  - ".agents/skills/impeccable/agents/impeccable_manual_edit_applier.toml"
  - ".agents/skills/impeccable/agents/openai.yaml"
  - ".agents/skills/impeccable/reference/adapt.md"
  - ".agents/skills/impeccable/reference/adapt.native.md"
  - ".agents/skills/impeccable/reference/android.md"
  - ".agents/skills/impeccable/reference/animate.md"
---

## Decided
CI keeps the agent-only tools (trail and the skills CLI) out of mise entirely with one workflow-level env var. CI never uses them, and mise's npm installer (aube) refuses any npm package first published less than 30 days ago (minimumPackageAge = 43200 minutes). A new agent tool can therefore break every CI job, and nothing in the error points at the workflow. mise-action keeps reading everything else from the project's mise config.

## Tried and ruled out
- Passing install_args to mise-action ("elixir erlang grype"): the mise-action step passes, but BUILD still fails, because `mise run <task>` first installs every tool in the config (task.run_auto_install, on by default) and pulls trail back in.
- Exempting the package via minimum_release_age_excludes: it turns off a supply-chain check to install a tool CI doesn't use, and we never confirmed that mise passes that list on to aube.
- Setting npm.package_manager=npm: turns the age check off for every npm tool.

## Watch out
Add any new agent-only npm tool from the mise config to the same list, or CI fails until the package is 30 days old. Tools CI does need (elixir, erlang, grype) must stay off the list.

In the code:
- .github/workflows/ci.yml top-level env: MISE_DISABLE_TOOLS: "npm:@trailhq/trail-code,npm:skills"
- mise.toml [tools] declares those packages for local development
