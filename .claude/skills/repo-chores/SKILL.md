---
name: repo-chores
description: Routine maintenance for the user's active GitHub repositories - language toolchain versions, vulnerable or outdated dependencies, GitHub Actions pins, supply-chain settings, Dependabot alerts and PRs, CHANGELOG and tags. Language-specific steps live in per-ecosystem playbooks. Use when the user asks to do chores, check over their repos, or bump dependencies.
---

# Repo chores

The user maintains a few active GitHub repositories and does not want to merge Dependabot PRs blindly. This skill does the routine work quietly and walks the user through anything that needs a decision. Think of it as a maintainer with a twitchy nose, not a bot: spotting odd things matters as much as bumping versions.

## Projects

This skill runs from its own repo: the user clones it, starts Claude in it, and asks for chores. Everything specific to the user lives in the git-ignored `local/` folder at the top of that repo.

Local project folders are listed in `local/projects.md`, one path per line. If the file is missing or empty, this is probably the first run: stop, ask the user which projects to add, and write them there.

A line can carry a note after ` -- `. Notes are the user's known-knowns about that project (a flagged library the code never calls, an odd pin, a quirk of the build). A finding a note covers goes in the report as one line, "ar via syft: 4 advisories, known (see note)", and isn't raised as a question. Everything else, including a new finding in the same project, is handled as normal. Notes are only written or changed when the user asks.

Work through the projects one at a time. Finish (or park) one before starting the next.

## Playbooks

The language-specific steps live in playbooks, one file per ecosystem. The shared ones are in this skill's `playbooks/` folder. Load one for each manifest a project has:

| Manifest | Playbook |
| --- | --- |
| `go.mod` | `playbooks/go.md` |
| `composer.json` | `playbooks/composer.md` |

A project can need more than one. If a project has a manifest with no playbook yet (`package.json`, `pyproject.toml`...), say so in the report, apply the user's hardening for that tool from their global CLAUDE.md, and do the general steps only.

**Local playbooks.** The user can keep their own in `local/playbooks/` (top of the repo, git-ignored). Read every file there at the start of a run.

- A local playbook with the same name as a shared one (`local/playbooks/go.md`) adds to it. Load both. Where they disagree, the local one wins.
- A local playbook with a new name adds an ecosystem. Its first lines say which projects it applies to.
- If a local and a shared playbook contradict each other in a way you can't resolve, don't pick one quietly: it goes in the "To settle" list.

The first line of every project report names the playbooks loaded, local ones marked: `Playbooks: go (+ local go), docker-image (local)`.

## Principles

- **Bump everything.** Every dependency with a newer version gets bumped, whether or not the vulnerable code is reachable.
- **Urgency decides when to release, not whether to bump.** A high or critical vulnerability that the code actually reaches means "tag a patch release today". Everything else goes out with the next release.
- **Settle every finding before changing anything.** After the read-only checks, the user sees every finding in one short list and decides each one: do it now, file it in the project's tracker, or leave it. Only then does a branch get started. Findings go to the user directly, never into another session or a tracker of your own.
- **Routine work in one quiet batch, decisions one at a time.** Patch and minor bumps that pass the playbook's checks (tests, build, vulnerability scan) are reported as a single line. Anything in "Raise, don't bump" below is a separate conversation, with the homework done first.
- **Never report a bump you haven't verified locally.**
- **Prove every change before it merges.** Anything only a release run can prove (workflow and Actions changes) goes in the same release as the rest, never after it. Never change how a project's CI or release works to make up for your own ordering mistakes.
- **Nothing new at the end.** The closing message only contains things the user has already seen and settled. Mentioning something in passing inside a long reply does not count as raising it. If you find something new while working, stop and raise it on its own, as a question, before going on.
- **Keep messages short:** what happened, what you are asking, one question.
- **Changes go on a branch, never straight onto main/master.** The user's flow is: `agent-brancher start` a short-lived branch, commit with `agent-commit`, then `agent-brancher finish` to fast-forward it back. Don't skip the branch because the change looks small.
- **Other git writes belong to the user.** Apart from `agent-brancher` and `agent-commit`: no raw git commit, stash, checkout, switch, reset, tag or push unless the user asks for that specific action. Their setup blocks most git writes anyway, and `git push` is always denied to you: print the push commands for the user instead.
- **Commands for the user to run start with `cd <project> &&`.** This session runs from the repo-chores folder, so a bare `! bothy ...` typed at the prompt runs in the wrong place.

## Before the projects: the machine

Once per run, before any project, run the "Machine check" section of every playbook the run's projects need. If a tool is behind, stop and ask the user to update it, as the playbook says. Don't start the projects that need it until it is current.

## Per project

### 1. Look before touching anything

Report the git state first:

- current branch, and the default branch: `gh repo view --json defaultBranchRef --jq .defaultBranchRef.name`
- uncommitted or untracked files: `git status --short`
- ahead/behind the default branch: run `git fetch origin` first, then `git rev-list --left-right --count origin/<default>...HEAD`. If the fetch isn't possible, give the date of the last one (`stat -f %Sm .git/FETCH_HEAD`) rather than saying "level with origin".

Every check below is read-only and fine to run from any branch.

**Uncommitted work on the default branch:** describe it (which files, and what the diff looks like - "go.mod/go.sum only, routine bumps to these modules"), carry on with the read-only checks, and make it the first finding to settle: keep it as part of the chores, or leave it alone? If keep, `agent-brancher start` brings it onto the chores branch. If leave it, report only for this project. Never revert it.

**On any other branch:** ask once: "Is this the branch where the real work happens?" A project still in development, with no release yet, may live on a feature branch while the default branch lags behind. If yes, and the tree is clean, the chores go directly on that branch: no `agent-brancher` (it only works off main/master), commits with `agent-commit` as usual, and the merge is the user's. If no, report only: it is probably work in progress.

### Making changes

Only once every finding is settled (see "Report"), `agent-brancher start chores-<YYYY-MM-DD>` from the default branch (or work on the user's working branch, if they said so above). Never reuse a branch name within a run: a second branch the same day is `chores-<YYYY-MM-DD>-2`. Before every edit, check you are still on that branch with a clean or chores-only tree (`git branch --show-current`, `git status --short`). If not, stop and say so.

Offer to commit in sensible groups (dependencies, toolchain, Actions, supply-chain settings, CHANGELOG), and only commit once the user says yes, with `agent-commit`, naming each file. When the user is happy, `agent-brancher finish` previews the merge back and prints a token; `finish --yes TOKEN` does it.

### 2. The playbooks

For each playbook the project needs, run its toolchain, dependency and supply-chain checks. Its findings go into the same "To settle" list as everything else.

### 3. Raise, don't bump

Each of these gets its own conversation. Do the homework first so the chat starts from facts, not "there's a new version, want it?". Playbooks add their own items to this list.

- **A major version jump.** Find which functions and classes the code uses from the old version (grep the imports and call sites), read the new version's release notes, changelog or migration guide, and report what happened to each one the code uses. "You use these four functions, two were renamed and one now returns an error."
- **A reachable high or critical vulnerability.** Show where it is reached (file:line) and the severity. The decision is whether to fix and tag a patch release now.
- **A dependency that looks deliberately held back** - a comment next to it, an old pin, an exclusion.
- **An archived upstream** (`gh repo view <owner>/<repo> --json isArchived`).
- **A bump that breaks the tests or the build.**
- **Anything else that makes your nose twitch.** Don't assume odd things in the repo are deliberate choices - earlier agents may have made them. Ask.

### 4. GitHub Actions

Actions should be pinned by commit SHA with the version in a comment: `uses: actions/checkout@<sha> # v4.2.2`. For each action in `.github/workflows/`:

- latest release: `gh api repos/<owner>/<repo>/releases/latest --jq .tag_name`
- latest release within the current major: `gh api repos/<owner>/<repo>/releases --paginate --jq '.[] | select(.tag_name | startswith("v4.")) | .tag_name' | head -1`
- commit SHA for a tag: `gh api repos/<owner>/<repo>/commits/<tag> --jq .sha`
- known advisories: `gh api '/advisories?ecosystem=actions&affects=<owner>/<repo>' --jq '.[] | {ghsa_id, severity, summary}'`. This search ignores the version, so check each hit against the pinned version: `gh api /advisories/<GHSA-id> --jq '.vulnerabilities[] | {vulnerable_version_range, first_patched_version}'`

Bumps within the same major version are routine. A major bump is a decision: read its release notes for breaking changes (runtime changes, renamed inputs). An unpinned action (`@v4`, `@main`) should be pinned; that is routine, but mention it. Flag workflows with no explicit `permissions:` block. Workflow changes are only proven by a release run, so they ship in the same release as the rest.

Workflows can also pin tool versions; the playbooks say how to check those.

### 5. Docker

Dockerfiles should pin their base image by digest. The playbooks cover the build steps inside them.

### 6. Dependabot

- alerts switched on? `gh api -i 'repos/{owner}/{repo}/vulnerability-alerts' | head -1`: 204 means on, 404 off. If off, the alerts call below fails with a 403. Make switching them on a finding, and recommend it unless a project note says otherwise. Once the user agrees: `gh api -X PUT 'repos/{owner}/{repo}/vulnerability-alerts'`.
- open PRs: `gh pr list --author 'app/dependabot' --state open`
- open alerts: `gh api 'repos/{owner}/{repo}/dependabot/alerts?state=open' --jq '.[] | {number, package: .dependency.package.name, severity: .security_advisory.severity, summary: .security_advisory.summary}'`

Treat these as a to-do list to cross-check against your own findings. Never merge them. Once your own bump covers a PR it is redundant: offer to close it. If Dependabot and a playbook's scanner disagree about something, mention it.

### 7. CHANGELOG and tags

- tags, newest first: `git tag --sort=-v:refname` (plain `git tag` sorts as strings, so v0.9.0 comes after v0.34.0)
- if there is a CHANGELOG.md, check it has an entry for every tag since the last documented one, not just the newest. Use the changelog skill to draft entries.
- suggest the next semver tag. Dependency, toolchain and Actions bumps are a patch.
- the CHANGELOG entry is committed on the chores branch, before `agent-brancher finish`.

## Report

Keep it short. If everything is clean, say so in a sentence and move on to the next project. Otherwise, every finding goes in one numbered list:

```
## example-cli (Go, CLI)

Playbooks:  go
Branch:     main, clean, level with origin (fetched just now)
Toolchain:  go.mod go 1.26, toolchain 1.27.1; CI stable
Clean:      supply chain, Dependabot (2 open PRs, both covered by 1)

To settle:
1. 7 routine module bumps (patch/minor), none raise the go directive.
2. actions/checkout v4.2.1 -> v4.2.2, and setup-go is unpinned.
3. CI doesn't run go mod verify.
4. GO-2026-1234 (golang.org/x/net, high) is reached from cmd/serve.go:88. Fix and tag a patch today?
5. github.com/example/bar has a v2. You use 4 of its functions; 2 changed.

Do 1-3 now? Then 4 and 5 one at a time.
```

Then:

1. Settle every finding. Routine items can go in one question; decisions one at a time, as a conversation. Each ends as: do now, file in the project's tracker (only when the user says so), or leave.
2. Start the branch (see "Making changes"), do the agreed work, verify it, and report the result in a line.
3. Offer to commit in sensible groups with `agent-commit`, CHANGELOG entry included, then offer `agent-brancher finish`.
4. Close with one short message: what changed, the suggested tag, and the commands for the user to run, default branch first:

   ```
   git push origin <default>
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```
