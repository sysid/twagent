<p align="left">
  <img src="resources/twagent-logo.png" alt="twagent logo" width="300">
</p>

Unified configuration framework for AI coding agents — Claude Code, Copilot CLI,
Pi, Codex, VS Code, opencode. **One canonical TOML, one CLI, two deploy modes.**

## What you get

- **One config** at `~/.config/twagent/config.toml` describes every skill,
  subagent, prompt, instruction template, and MCP server you care about.
- **One CLI** (`twagent apply`) renders Jinja templates, symlinks file
  artifacts, and compiles MCP configuration in each agent's native shape.
- **Runtime secrets** stay as `${VAR}` references (or Codex's environment-backed
  fields), so `twagent` never writes resolved credentials.
- **Two deploy modes**: globally (each agent's default profile to
  `~/.claude/`, `~/.copilot/`, etc.) or locally (into the current directory).
- **Deduplicated end to end**: an artifact reaches an agent exactly once, no
  matter how many profiles ask for it — overlapping bundles never cost you
  context window. See [Deduplication](#deduplication).

```sh
twagent apply --global                          # sync everything globally
twagent apply -s tw-claude                      # local: drop a profile into cwd
twagent apply --global -s e2e-emea              # swap MCP env for the day
twagent apply --global -s e2e-emea -a copilot-cli  # one agent only
```

## Mental model

```
  ┌──────────────┐    ┌─────────────┐
  │  Registries  │ →  │   Profiles  │ →  apply (local | global)
  │              │    │ (composable │        │
  │ instructions │    │   bundles)  │        ▼
  │ skills       │    │             │   per-agent paths
  │ subagents    │    │  extends... │   (global or cwd-relative)
  │ prompts      │    │             │
  │ servers      │    │             │
  └──────────────┘    └─────────────┘
```

- **Artifacts** live in registries — globally unique `name` + `source` path.
- **Profiles** bundle artifact references, composable via `extends`.
- **Agents** declare capabilities and per-kind paths (global *and* per-project).
- **`global_profile`** is the bridge: each agent names exactly one profile as
  its default loadout. When you run `twagent apply --global`, the agent's
  `global_profile` is resolved (including all `extends` chains) and the
  resulting artifacts are deployed to the agent's `paths.global.*` locations.
- **`--select`** is polymorphic (profile or artifact names, mixed) and
  exhaustive (only kinds in the selection deploy).

### How `global_profile` works

```toml
[agents.copilot-cli]
global_profile = "tw-copilot"   # ← this is the default loadout

[profiles.tw-copilot]
extends      = ["core", "pr_review", "web_research"]
instructions = ["AGENT-md"]

[profiles.core]
skills = ["bkmr-memory", "twmux", "skill-creator", "tw-comprehend"]

[profiles.pr_review]
skills = ["tw-review", "tw-add-pr-review", "tw-check-pr"]
```

Running `twagent apply --global` resolves the full `extends` tree and deploys
all referenced skills, instructions, and servers to the agent's global paths.
Each agent can have a **different** `global_profile`, so Claude, Copilot, and
Pi can share profiles (via `extends`) while each carrying a distinct default
set.

Without a `global_profile`, `apply --global` skips that agent entirely — it
only deploys agents that declare one.

## Deduplication

Profiles are meant to overlap. Two bundles that both want `tw-ai-add` is a
feature, not a mistake — so twagent guarantees the artifact reaches the agent
**once**. Every duplicate skill an agent loads is a skill description burnt in
its context window for nothing.

```toml
[profiles.wiki]
skills = ["tw-ai-add", "twiki-query", "twiki-lint", "twiki-ingest", "tw-aws-add"]

[profiles.core]
skills = ["twmux", "skill-creator", "bkmr-memory", "tw-ai-add", "tw-aws-add"]
```

```sh
$ twagent apply -s wiki,core
# 10 references in → 8 skills resolved. tw-ai-add and tw-aws-add collapse.
# (Locally, layer 3 below may then drop more: whatever is already global.)
```

Four layers, each doing a different job:

| # | Collapses | When |
|---|---|---|
| 1 | Repeats inside one `extends` tree, including plugin members | Always. Depth-first, parent-first, **first occurrence wins**; a `visited` set makes diamond inheritance and cycles safe. |
| 2 | Repeats across several `--select` names | Always. Profiles, plugins and bare artifact names merge into one first-seen-wins list per kind. |
| 3 | A project copy of something already deployed globally | Local `apply` only, **on by default**. Agents read both layers, so a local copy of a global skill is loaded twice. `--no-dedup` forces the local copy. |
| 4 | Anything that survived 1–3 | Always. Deploy is keyed by artifact name, and the name *is* the symlink name — one directory entry per name, by construction. |

Layers 1, 2 and 4 are unconditional; there is no flag to switch them off.
Layer 3 is the one that saves real context, and the only one you can opt out of:

```sh
twagent apply -s wiki            # skips skills already in ~/.claude/skills
twagent apply -s wiki --no-dedup # deploys them locally anyway
twagent apply -s wiki -n         # dry run: prints what dedup skipped
```

Two things are deliberately **not** deduplicated: MCP configuration and
instruction templates. Both are merged or rendered files rather than directories
of symlinks, so "the same one twice" is not a state they can reach.

→ Details: [Dedup against the global
layer](docs/reference/commands.md#dedup-against-the-global-layer) and
[Composition semantics](docs/overview.md).

## Install

```bash
uv tool install twagent
# or, from a clone:
make install
```

Python 3.13+. Optional: `fzf >= 0.35` improves the `--interactive` picker.

## First deploy

```sh
twagent edit --init                # bootstrap a commented starter config
$EDITOR ~/.config/twagent/config.toml
twagent apply --global -n          # preview
twagent apply --global             # deploy
```

→ Full walkthrough: [Quick Start](docs/quick-start.md) (10 min) and
[Tutorial](docs/tutorial.md) (30 min, two-agent setup).

## Documentation

| Read | When |
|---|---|
| [Overview](docs/overview.md) | What twagent is, who it's for, supported agents. |
| [Quick Start](docs/quick-start.md) | First deploy in 10 minutes. |
| [Tutorial](docs/tutorial.md) | Realistic two-agent setup with project overlay and MCP secrets. |
| [Reference: Commands](docs/reference/commands.md) | Every command, every flag. |
| [Reference: Configuration](docs/reference/config.md) | Full TOML schema with worked examples. |
| [FAQ](docs/faq.md) | Common questions and gotchas. |
| [Keeping MCP configuration current](#keeping-mcp-configuration-current) | An agent release changed its MCP syntax. |

## Keeping MCP configuration current

Agents change their MCP syntax between releases, and one wrong key can make an agent skip a server
or reject its whole config file. Never patch the generated MCP entries: `twagent apply` overwrites
them.

| What | Where | Role |
|---|---|---|
| Agent syntax | `~/dev/s/private/vimwiki/ai/agents/mcp.md`, "Client configuration" | **Source of truth**: tested syntax per agent, and the versions it was tested with (`verified-against`). Private maintainer notes, not part of this repository. |
| Translators | [`src/twagent/mcp.py`](src/twagent/mcp.py) | Implement that syntax, one `mcp_format` per agent. |
| Your servers | `~/.config/twagent/config.toml` | Agent-neutral. An agent's syntax change does not belong here. |

```
new agent release ─► 1. update mcp.md ─► syntax changed? ─ no ─► done
                                               │ yes
                                               ▼
                     4. install, apply ◄─ 3. docs ◄─ 2. test, then translator
```

**When:** after upgrading Claude Code, Copilot CLI or Codex, or when an agent skips a server or
refuses its config. Compare the installed versions with `verified-against` in `mcp.md`:

```sh
claude --version; copilot --version; codex --version
```

1. **Update the source of truth.** Give an agent the prompt in `mcp.md`, section "Keep this file
   current (agent prompt)". It reads the changelogs, tests the syntax against scratch configs,
   updates the file and names the affected translators. It does not change twagent.
2. **Update the translator, test first.** Write a failing test in `tests/test_mcp.py`, then change
   `src/twagent/mcp.py`:

   | Change | Edit |
   |---|---|
   | Top-level key, transport name, header nesting | the agent's entry in `FORMAT_REGISTRY` |
   | Keys renamed, added or dropped for one agent | `_build_claude_code_server` or `_build_codex_server`; a new `builder` for any other agent |
   | Same change for every JSON agent (Claude Code included) | `_build_server_dict` |

3. **Update the docs.** Correct the translation tables in the
   [configuration reference](docs/reference/config.md#server--serversname).
4. **Install, deploy, verify.**

   ```sh
   make test && make lint && make ty
   make install                  # once per clone: editable, later changes apply directly
   twagent apply --global -n     # preview the generated config
   twagent apply --global
   twagent diff                  # no output: everything is in sync
   claude mcp list; copilot mcp list; codex mcp list   # is every expected server there?
   ```

`mcp.md` does not cover the `vscode` and `opencode` formats. Check those against the agent's own
documentation.

## Develop

```sh
uv sync
make test
make format
make lint
make build
```

### Releasing

`.github/workflows/build.yml` checks every pull request and `main` on Python 3.13 to 3.15. A release
goes through a pull request:

1. `make bump-patch` (or `bump-minor`, `bump-major`) opens the pull request `release/vX.Y.Z` with
   the version bump and a preview of the release notes.
2. Merge it and wait for the build on `main`.
3. `make release` tags the merge commit and creates the GitHub release. It refuses when the pull
   request is not merged or the build of its merge commit is not green.
4. The tag starts `.github/workflows/release.yml`, which publishes to PyPI through Trusted
   Publishing. `make pypi-version` shows the version on PyPI next to the local one.

## License

BSD-3-Clause.
