# repo-chores

A Claude Code skill that does the routine maintenance on your repositories: toolchain versions, vulnerable and outdated dependencies, GitHub Actions pins, supply-chain settings, Dependabot, and CHANGELOG and tags.

> **Treat with caution.** This is a new project. So far it has only been run on one developer's (fairly varied) projects: Laravel apps on bothy and lando, Go CLIs, Python projects managed with uv, a couple of macOS apps in Swift, and one in Rust. Read the skill and the script before you let an agent loose with them, as you should with any agent skill you find on GitHub.

## What it does

You start Claude in this repo and ask it to do the chores. It works through your projects one at a time. For each one it runs a read-only fact sheet script, judges the results with the playbook for each ecosystem the project uses, and shows you every finding in one short list. You decide each one: do it now, file it, or leave it. Only then does it start a branch, make the agreed changes, run the tests and offer to commit.

Routine patch and minor bumps go through as one quiet batch. Anything that needs a decision is raised on its own, with the homework done first: a major version jump (which functions your code uses and what changed), a vulnerability your code actually reaches, or one in CISA's Known Exploited Vulnerabilities catalogue. For a major upgrade that needs real code changes, it can hand the findings to a separate named Claude Code session in that project.

The push commands are printed for you to run, unless you've marked the project hands-off (see [Hands-off projects](#hands-off-projects)).

## What it covers

The skill lives in `.claude/skills/repo-chores/`, with one playbook per ecosystem in its `playbooks/` folder:

| Ecosystem | Playbook |
| --- | --- |
| Go | `playbooks/go.md` |
| Composer (Laravel, run through bothy or lando) | `playbooks/composer.md` |
| npm (frontend builds) | `playbooks/npm.md` |
| Python (uv) | `playbooks/python.md` |
| Swift (Xcode projects, including XcodeGen) | `playbooks/swift.md` |
| Rust | `playbooks/rust.md` |
| Laravel for Rust (run through bothy) | `playbooks/laravel-rust.md`, with the Rust and npm ones |

Every project also gets the general checks: GitHub Actions pinned by SHA with a permissions block, Docker and CI images pinned by digest, `.dockerignore` keeping secrets out of images, a Dependabot config with a cooldown for each ecosystem (and whether Dependabot is actually running), and tags against the CHANGELOG.

## Prerequisites

- [Claude Code](https://claude.com/claude-code)
- `git`, `jq`, `curl`, and the GitHub CLI `gh`, logged in
- `agent-brancher` and `agent-commit` from [agent-commit](https://github.com/ohnotnow/agent-commit). The skill makes its branches and commits with these, so every change is previewed before it happens. `agent-release`, from the same place, is only needed for hands-off projects.
- For each ecosystem you use:
  - Go: `go` and `govulncheck`
  - Laravel: [bothy](https://github.com/ohnotnow/bothy) or [lando](https://lando.dev/) for running Composer inside the app's container
  - npm 11.10.0 or later (for `min-release-age`)
  - [uv](https://docs.astral.sh/uv/) 0.9.17 or later
  - Swift: Xcode
  - Rust: `cargo` and `cargo-audit` (Rust 1.100 or later for the `min-publish-age` cooldown)
- `docker`, optionally, to check whether pinned image digests are still current

## Getting started

```bash
git clone https://github.com/ohnotnow/repo-chores.git
cd repo-chores
claude
```

Then ask for the chores. On the first run it asks which projects to look after and writes their folders to `local/projects.md`, one path per line. A line can carry a note after ` -- ` for things you already know about that project, such as a flagged library the code never calls. Known findings are then reported in a line instead of being raised again.

## Hands-off projects

The skill keeps a git-ignored `local/history.md`: when each project was last done, what you decided, and what was filed, so you aren't asked the same thing twice. You can read and edit it.

Once you're happy with how it treats a project, you can mark that project `Hands-off: yes` there. Routine updates are then done and released without asking, bigger things are filed in the project's [ait](https://github.com/ohnotnow/agent-issue-tracker) tracker, and you get one summary at the end. It still stops for anything unusual: a failed check, a first visit, an actively exploited vulnerability, or a choice that's yours to make.

Releases go through `agent-release`, which works out the version, runs the project's checks itself and refuses anything that isn't a routine patch. It only handles Go projects on GitHub so far.

## When you don't know the language

`local/about-me.md` is a short note about which languages you know well and which you don't. Everyone who clones the repo has their own, and the skill asks if it needs to. For a language you're new to, it explains the terms, only asks questions you can answer without knowing the language, and has a second agent check the bigger decisions.

## Local playbooks

Anything specific to you or your team goes in the git-ignored `local/` folder. A file in `local/playbooks/` with the same name as a shared playbook adds to it, and wins where they disagree. A file with a new name adds an ecosystem or a convention of your own: your own base images being exempt from digest pinning, say, or which git host is primary once an app is in production.

## The fact sheet

```bash
.claude/skills/repo-chores/chores-facts.sh [--fresh] <project-folder>
```

You can run it yourself. It prints labelled sections of facts (versions, pins, dates, advisories, which fixes need a major, newer versions of pinned images) and no verdicts. It changes nothing apart from a `git fetch`.

A check that can't run prints `COULD NOT CHECK` with the reason, and the summary at the end counts them. The skill treats each one as a finding.

Lookups that are the same for every project (advisory ids, the KEV catalogue, EPSS scores of how likely a vulnerability is to be exploited, latest releases, image dates) are cached in `$XDG_CACHE_HOME/repo-chores`, or `~/Library/Caches/repo-chores` on macOS and `~/.cache/repo-chores` elsewhere. They're kept from half a day to a week depending on how fast they go stale. `--fresh` ignores the cache, which is worth doing on the day a big advisory lands.

It's written for the bash 3.2 that macOS ships. It's meant to work on Linux too, but hasn't been run there yet.

## What it won't do

- Push or merge without your say-so, unless you've marked the project hands-off
- Run lock-file commands (`composer update`, `npm update`, `uv lock --upgrade-package ...`) without asking first
- Start or stop your local stacks, or migrate, seed or wipe a database
- Read `.env` or `auth.json` files

## Contributing

This was built for me and my team, and made public so that other people can use it as a starting point. The best way to make it yours is to fork it, add your own projects, and change the playbooks to suit how you work.

If the script gets something wrong, or you've found a case it doesn't handle, please [open an issue](https://github.com/ohnotnow/repo-chores/issues). The fact sheet's output for that section helps a lot, but check it for anything private first.

If you change the script in your fork, check it with `bash -n` and run it against a project or two, including one with nothing to report.

## Licence

MIT. See [LICENSE](LICENSE).
