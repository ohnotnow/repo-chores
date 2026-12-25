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

### What the user knows

`local/about-me.md` is the user's own note on which languages they know well and which they don't. Read it at the start of a run. Each person who clones this repo has their own. If it is missing, ask one short question the first time a run reaches a language they haven't mentioned ("How well do you know Rust and its tools?"), and write down what they say. Don't guess from the projects they own.

For a language they know well, work as the rest of this file says. For one they don't, their "yes" can't catch your mistakes, so:

- **Only ask what they can answer without knowing the language.** Say what would change for them or the app, what could go wrong, what waiting would cost, and which you'd choose. Not "`aws-lc-sys` is new, OK?" but "This makes builds slower and adds a C encryption library. The framework needs it, so I'd accept it. Waiting costs nothing."
- **Settle the technical questions yourself, with evidence.** If the answer needs the language, find it out: the changelog, the source, a trial build. If you can't, say so and suggest leaving it.
- **Explain each term in a plain sentence the first time it comes up in a session,** by comparison with something they know where that helps ("a crate is a Rust package, like a Composer package"). If a term isn't needed, leave it out.
- **Check before you promise.** Work out what an update would really do, with the project's cooldown applied, before asking for a yes. If it turns out differently, say so plainly.
- **Get a second opinion on the bigger things:** a major version of a framework or of something the app is built on, a crate or package you had to vet, or a fix that needed a workaround. Start a new agent, read-only, and give it the project's folder, the diff or plan, and the question "what is wrong with this, or missing?", without your reasoning. Tell the user what it found, and anything you disagree with.
- **Never suggest `Hands-off: yes`,** however smoothly it has gone.

### History

`local/history.md` is what earlier runs left behind: a section per project with the date of the last run, what was released, what the user decided, and what was filed. Read it at the start of a run. If it doesn't exist, create it at the end of the first project.

- **Its main job is to stop you asking twice.** A finding the history says was decided or filed gets at most one line ("bubbletea v2: filed as aec-oqlrK"), unless something has changed since: a new advisory, the old line dying, the filed issue closed. Then raise it as new, and say what changed.
- **Record what the user decided and why, not rules of your own.** Write down what was said, with the date. A casual "ok" to one bump is not a policy.
- **Don't record what git already knows** beyond the last release: no lists of versions or commits.
- **It doesn't change the checks.** A project that has always been fine gets the same checks as one you've never seen.
- Update a project's section when you finish it, not at the end of the run, so an interrupted run leaves a true record.

### Hands-off projects

A project whose history says `Hands-off: yes` is one where the user trusts the run to get on with it, as they would a member of their team. Only the user can set that, and it is never the default: suggest it if a project keeps being routine (and is in a language the user knows well), but don't write it until they agree. Every other project works as the rest of this file describes, with every finding settled first.

For a hands-off project:

- **Just do it:** patch and minor bumps, language and Actions versions (Actions majors too, once you've read the release notes and nothing in them affects the workflow), CHANGELOG, commits, the merge, and a patch release. No need to ask first. It goes in the closing summary.
- **Do the release, file the rest:** a major version of a library, odd code, anything that needs real thought. Do the homework in "Raise, don't bump", write it up in the project's `ait` as an issue a stranger could act on, and record the id in the history. Look for an existing issue first (`ait search`), so nothing is filed twice. If the project has no `ait` database, don't create one: put it in the summary instead.
- **Stop and ask, for that project only** (carry on with the others):
  - it is your first visit: there is no history for it
  - a check, a test or the build fails, or `agent-release` refuses or asks for the owner
  - the release would change more than housekeeping files
  - something is in CISA's Known Exploited catalogue, or fixing a reachable high or critical vulnerability needs more than a routine bump
  - it needs the user's hands, such as trying the app or restarting a service
  - it is about how the user wants to run things, not about code: GitHub settings, who can contribute, public wording. You will feel sure about some of these and be wrong. Ask once, then record the answer.
- **Stop the whole run** if a release fails (`agent-release` exits 3). The same change is probably about to go into the next project. Never delete or move the tag.

Releases go through `agent-release`: `agent-release patch` for a release, `agent-release push` for a change that doesn't earn a CHANGELOG entry. Read the preview before confirming. If it isn't installed, or the user's settings block it, do everything up to the merge and print the commands in the summary instead. Don't look for another way to push. Pass `--owner-approved` only after the user has said yes to that release in this conversation.

Close the run with one short summary: how many were released, what is waiting for the user, and what is new in the trackers. Then one line per project. Nothing from the history that hasn't changed.

## Playbooks

The language-specific steps live in playbooks, one file per ecosystem. The shared ones are in this skill's `playbooks/` folder. Load one for each manifest a project has:

| Manifest | Playbook |
| --- | --- |
| `go.mod` | `playbooks/go.md` |
| `composer.json` | `playbooks/composer.md` |
| `package.json` | `playbooks/npm.md` |
| `pyproject.toml`, `requirements*.txt`, `setup.py`, `Pipfile` | `playbooks/python.md` |
| `Package.swift`, `*.xcodeproj`, `*.xcworkspace` | `playbooks/swift.md` |
| `Cargo.toml` | `playbooks/rust.md` |
| `Cargo.toml` that depends on `laravel-rust` | `playbooks/laravel-rust.md` as well |

A project can need more than one. If a project has a manifest with no playbook yet (`Gemfile`, `pom.xml`...), say so in the report, apply the user's hardening for that tool from their global CLAUDE.md, and do the general steps only.

**Local playbooks.** The user can keep their own in `local/playbooks/` (top of the repo, git-ignored). Read every file there at the start of a run.

- A local playbook with the same name as a shared one (`local/playbooks/go.md`) adds to it. Load both. Where they disagree, the local one wins.
- A local playbook with a new name adds an ecosystem. Its first lines say which projects it applies to.
- If a local and a shared playbook contradict each other in a way you can't resolve, don't pick one quietly: it goes in the "To settle" list.

The first line of every project report names the playbooks loaded, local ones marked: `Playbooks: go (+ local go), docker-image (local)`.

## Principles

- **Bump everything.** Every dependency with a newer version gets bumped, whether or not the vulnerable code is reachable.
- **Urgency decides when to release, not whether to bump.** A high or critical vulnerability that the code actually reaches means "tag a patch release today". Everything else can wait for the end of the project's chores.
- **Leave nothing under "Unreleased".** In a project that releases by tag, a chores run that earns a CHANGELOG entry ends in a patch tag that day. Entries left for "the next release" turn into mystery changes a month later, and a workflow change is only proven when a release runs. Section 7 says what earns an entry.
- **Settle every finding before changing anything,** except in a hands-off project (above). After the read-only checks, the user sees every finding in one short list and decides each one: do it now, file it in the project's tracker, or leave it. Only then does a branch get started. Findings go to the user directly, never into another session or a tracker of your own.
- **Routine work in one quiet batch, decisions one at a time.** Patch and minor bumps that pass the playbook's checks (tests, build, vulnerability scan) are reported as a single line. Anything in "Raise, don't bump" below is a separate conversation, with the homework done first.
- **Never report a bump you haven't verified locally.**
- **Prove every change before it merges.** Anything only a release run can prove (workflow and Actions changes) goes in the same release as the rest, never after it. When several projects get the same workflow change, ask the user to release one first and check it passes. Never change how a project's CI or release works to make up for your own ordering mistakes.
- **Nothing new at the end.** The closing message only contains things the user has already seen and settled. Mentioning something in passing inside a long reply does not count as raising it. If you find something new while working, stop and raise it on its own, as a question, before going on. (In a hands-off project, new findings follow its three lists instead, and the summary is where the user first hears of them.)
- **Keep messages short:** what happened, what you are asking, one question.
- **Changes go on a branch, never straight onto main/master.** The user's flow is: `agent-brancher start` a short-lived branch, commit with `agent-commit`, then `agent-brancher finish` to fast-forward it back. Don't skip the branch because the change looks small.
- **Other git writes belong to the user.** Apart from `agent-brancher` and `agent-commit`, and `agent-release` in a hands-off project: no raw git commit, stash, checkout, switch, reset, tag or push unless the user asks for that specific action. Their setup blocks most git writes anyway, and `git push` is always denied to you: print the push commands for the user instead.
- **Commands for the user to run start with `cd <project> &&`.** This session runs from the repo-chores folder, so a bare `! bothy ...` typed at the prompt runs in the wrong place.

## Before the projects: the machine

**First, the tools every run needs:**

```bash
for t in git gh jq curl agent-commit agent-brancher; do command -v "$t" >/dev/null || echo "missing: $t"; done; gh auth status >/dev/null 2>&1 || echo "gh is not signed in"
```

- **`agent-commit` or `agent-brancher` missing:** say so before starting, and that they come from https://github.com/ohnotnow/agent-commit (its README has the install steps). Offer a choice: install them first, or do a report-only run, which checks every project and lists the findings but changes nothing. **Never fall back to plain git for branches or commits,** even if the user's settings would allow it: the previews those tools show are how the user keeps control. Don't install them yourself.
- **`git`, `gh`, `jq` or `curl` missing, or `gh` not signed in:** stop and ask the user to sort it out. The fact sheet needs all of them.
- `agent-release` is only for hands-off projects, so don't mention it unless there is one.
- Other skills and tools this file names (`ait`, the changelog and golang skills) are optional. If one isn't there, do that part by hand, or put it in the report.

Once per run, before any project, run the "Machine check" section of every playbook the run's projects need. If a tool is behind, stop and ask the user to update it, as the playbook says. Don't start the projects that need it until it is current.

For a tool installed with Homebrew, the fact sheet compares three versions: the latest release, the one Homebrew has published, and the one this Mac's Homebrew knows about. Give the user the command it names. If the Mac's Homebrew is stale, `brew upgrade` on its own quietly installs an old version, so the command is `brew update` first. If Homebrew hasn't packaged the latest release yet, the choice is to wait or install it another way: that is the user's call. Upgrading one formula can move a library others share (a Rust upgrade once left node and libgit2 unable to start), so after any `brew upgrade`, ask the user to run `brew outdated` and upgrade what it lists before trusting the tools.

## Per project

### 1. Look before touching anything

**Start with the fact sheet:** `.claude/skills/repo-chores/chores-facts.sh <project-folder>`. It is read-only, takes under a minute, and prints the facts most checks below need: git state, Dependabot (config, PR history, alerts), Actions, every image with its pin and Docker Hub date, the Dockerfiles' build steps, the composer, npm and go sections for the manifests present, and which of the advisories found are known to be exploited (CISA KEV) or likely to be (EPSS). Lookups that are the same for every project are cached between runs (half a day to a week, depending on how fast they go stale); add `--fresh` to ignore the cache, for example on the day a big advisory lands. It gives facts, not verdicts: judge them with this file and the playbooks. Run a playbook's commands by hand only for what the script doesn't cover (reachability, major-version homework, the browser check) or to dig into something it printed.

A check that couldn't run prints "COULD NOT CHECK" with the reason, and the summary at the end counts them. Each one is a finding in its own right: never report that area as clean.

The script is young, so trust your nose over it. If a line looks odd (a "none" where you'd expect plenty, a count that doesn't fit what you know about the project), check it by hand before believing it. Say what you found: a script that misled you needs fixing, and fixing it is part of looking after this skill.

Report the git state first:

- current branch, and the default branch: `gh repo view --json defaultBranchRef --jq .defaultBranchRef.name`
- uncommitted or untracked files: `git status --short`
- ahead/behind the default branch: run `git fetch origin` first, then `git rev-list --left-right --count origin/<default>...HEAD`. If the fetch isn't possible, give the date of the last one (`stat -f %Sm .git/FETCH_HEAD`) rather than saying "level with origin".

Every check below is read-only and fine to run from any branch.

**Uncommitted work on the default branch:** describe it (which files, and what the diff looks like - "go.mod/go.sum only, routine bumps to these modules"), carry on with the read-only checks, and make it the first finding to settle: keep it as part of the chores, or leave it alone? If keep, `agent-brancher start` brings it onto the chores branch. If leave it, report only for this project. Never revert it.

**On any other branch:** ask once: "Is this the branch where the real work happens?" A project still in development, with no release yet, may live on a feature branch while the default branch lags behind. If yes, and the tree is clean, the chores go directly on that branch: no `agent-brancher` (it only works off main/master), commits with `agent-commit` as usual, and the merge is the user's. If no, report only: it is probably work in progress.

### Making changes

Only once every finding is settled (see "Report"), `agent-brancher start chores-<YYYY-MM-DD>` from the default branch (or work on the user's working branch, if they said so above). Never reuse a branch name within a run: a second branch the same day is `chores-<YYYY-MM-DD>-2`. Before every edit, check you are still on that branch with a clean or chores-only tree (`git branch --show-current`, `git status --short`). If not, stop and say so.

Offer to commit in sensible groups (dependencies, toolchain, Actions, supply-chain settings, CHANGELOG), and only commit once the user says yes (already given in a hands-off project), with `agent-commit`, naming each file. When the user is happy, `agent-brancher finish` previews the merge back and prints a token; `finish --yes TOKEN` does it.

### 2. The playbooks

For each playbook the project needs, run its toolchain, dependency and supply-chain checks. Its findings go into the same "To settle" list as everything else.

### 3. Raise, don't bump

Each of these gets its own conversation. Do the homework first so the chat starts from facts, not "there's a new version, want it?". Playbooks add their own items to this list.

- **A major version jump**, including a vulnerability whose fix the fact sheet says "NEEDS A MAJOR". Find which functions and classes the code uses from the old version (grep the imports and call sites), read the new version's release notes, changelog or migration guide, and report what happened to each one the code uses. "You use these four functions, two were renamed and one now returns an error."

  When the move means real code changes, suggest doing them in a session of its own in that project rather than in this chores run. Many developers don't know Claude Code sessions can message each other, so explain it in a line: they start one in their own terminal with a name, `cd <project> && claude -n <project>-<package>-upgrade`, and this session hands over the homework directly. Once they say it's running, find it with ListAgents and send the findings with SendMessage: the package, the versions from and to, the advisories the move fixes, each call site (file:line) and what changed for it, and the project's test command. Write it for a session that knows nothing of this run. Send only when the developer says so.
- **A reachable high or critical vulnerability.** Reachable means the app's own code calls it, directly or through a dependency on a path the app actually uses: phpseclib reached only through a login provider the app never uses doesn't count. Show where it is reached (file:line) and the severity. The decision is whether to fix and tag a patch release now.
- **A vulnerability in CISA's Known Exploited catalogue, or with a high EPSS score** (the fact sheet's "exploitation" section). KEV means attackers are using it now, whatever its severity label says; EPSS is the chance of exploitation in the next 30 days, and most scores are well under 0.1. Raise one of these first, reachable or not, with the fix version. If the fix is newer than the project's cooldown, ask the developer whether to bypass it for this one package (Composer's `--no-cooldown`, or the playbook's equivalent): only they can judge whether the fix is known good. Many advisories have no CVE (the fact sheet lists them), so a quiet section is not an all-clear.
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

**GitLab CI.** If the project has a `.gitlab-ci.yml`, each `image:` (and `services:`) line should name a current tag pinned by digest, e.g. `docker:28@sha256:...`. A floating or frozen tag (`docker:stable`, `latest`) is a finding: check when Docker Hub last updated it, `curl -s https://hub.docker.com/v2/repositories/library/<image>/tags/<tag> | jq -r .last_updated` (for an image outside `library/`, use `<namespace>/<image>`). Images named by a variable (`$QA_IMAGE_NAME`) are the project's own builds: skip them.

**Projects that deploy from GitLab.** GitHub may only be a mirror, so look at `git remote -v` and ask where pushes should go before giving any push commands. If a pipeline deploys the app, an urgent fix means a deploy, not a tag: ask "deploy today?".

**Database images follow production.** A database service in CI, or in a stack file CI deploys, should match what that app runs in production, even when that is old (an end-of-life MySQL can be deliberate). Pinning its current tag by digest is routine; changing the engine or major version is a decision: ask the developer what the app's production database is.

### 5. Docker

Dockerfiles, and CI images, should pin their base image by digest. Get the digest for a tag with `docker buildx imagetools inspect <image>:<tag>` (the `Digest:` line). The exception is a base image the team publishes itself: leaving it on a tag, so every app picks up rebuilds, is a reasonable choice. If you can't tell whose image it is, ask once and record the answer in the history. If the team's own image hasn't been updated for months, ask whether something has replaced it.

A Dockerfile that copies the whole project folder (`COPY . ...`) needs a `.dockerignore` that keeps secrets out of the image: `.env`, plus whatever the playbooks name. CI usually builds from a clean checkout, where those files don't exist, but a build from the developer's own folder would bake them in. Compare it with `.gitignore`: a local-only file that looks like it holds secrets (`.env.production`, `.env.backup`, a key file) and isn't in `.dockerignore` is a finding. Not every `.env*` file, though: tracked ones such as a CI test config may be needed in the image.

A digest that matches its tag only means the tag hasn't moved: the version can still be far behind. The fact sheet lists newer versions after NEWER, the newest in the same minor and major first, for images on Docker Hub. For one the project ships or runs, read the release notes for security fixes. Database images follow production, so a newer one there is only worth a mention.

Stack and compose files that CI deploys (a QA or production stack) get the same digest check for each `image:`. Local development compose files (`compose.dev.yml` and the like) belong to the developer's tooling: leave them.

**Keys passed as build arguments.** The fact sheet prints these as `credentials line:`. Build arguments can show up in build logs and in the image's history, so suggest Docker's build secrets (`RUN --mount=type=secret,...` in the Dockerfile, `--secret` on `docker build`). Look for a `RUN echo` that prints one, too: it is usually forgotten debugging. How much this matters depends on who can read those logs, so ask before calling it a security problem.

**A project whose output is an image.** Its dependencies are the versions set at the top of its Dockerfile (`ARG ..._VERSION`) and in its build matrix. Compare each with the latest release. Within the same major version is routine; adding or dropping a language version is a decision. Only a build proves the change: ask the user to run one, and check every variant passes.

The playbooks cover the build steps inside the Dockerfile.

### 6. Dependabot

- alerts switched on? `gh api -i 'repos/{owner}/{repo}/vulnerability-alerts' | head -1`: 204 means on, 404 off. If off, the alerts call below fails with a 403. Make switching them on a finding, and recommend it unless a project note says otherwise. Once the user agrees: `gh api -X PUT 'repos/{owner}/{repo}/vulnerability-alerts'`.
- config: `.github/dependabot.yml` should have an entry, with a `cooldown`, for every ecosystem the project uses: each manifest a playbook was loaded for (`composer`, `npm`, `gomod`...), `github-actions` if there are workflows, and `docker` for every folder with a Dockerfile. A missing entry or cooldown is a finding.
- pull requests switched off? The fact sheet says so. That is the owner's choice, made to keep unwanted PRs away: never a finding, and never suggest switching them back on. Dependabot still runs, and the fact sheet lists its branches instead. Do check that the README and contributing notes don't still invite pull requests.
- at its limit? Dependabot stops opening version PRs for an ecosystem once five are open (or `open-pull-requests-limit`). The fact sheet says AT THE LIMIT. An old, full list means it has gone quiet, so don't read "no new PRs" as "nothing new".
- is it actually running? An empty PR list can mean Dependabot is failing quietly. List every PR it has ever opened, by ecosystem: `gh pr list --author 'app/dependabot' --state all --limit 200 --json headRefName --jq '.[].headRefName' | cut -d/ -f2 | sort | uniq -c`. An ecosystem in `dependabot.yml` that has outdated packages (or open alerts) but no PR ever is a finding: ask the user to look at the repo's Insights → Dependency graph → Dependabot → "Recent update jobs" for the error (there's no `gh` command for it).
- open PRs: `gh pr list --author 'app/dependabot' --state open`
- open alerts: `gh api 'repos/{owner}/{repo}/dependabot/alerts?state=open' --jq '.[] | {number, package: .dependency.package.name, severity: .security_advisory.severity, summary: .security_advisory.summary}'`

Treat these as a to-do list to cross-check against your own findings. Never merge them. Once your own bump covers a PR it is redundant: offer to close it. If Dependabot and a playbook's scanner disagree about something, mention it.

### 7. CHANGELOG and tags

- tags, newest first: `git tag --sort=-v:refname` (plain `git tag` sorts as strings, so v0.9.0 comes after v0.34.0)
- if there is a CHANGELOG.md, check it has an entry for every tag since the last documented one, not just the newest. Use the changelog skill to draft entries.
- what earns an entry: a change to what ships, or to how it is built or published (dependencies, toolchain, release workflow). A `dependabot.yml`, a GitHub setting or a README tweak on its own doesn't: that is just a push, with no tag.
- suggest the next semver tag. Dependency, toolchain and Actions bumps are a patch. Turn "Unreleased" into that version, and update the compare links at the bottom of the file if it has them.
- no tags at all: one line in the report ("no releases yet"). Don't suggest a first tag or push for a release process, and leave the tag lines out of the closing commands.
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

   **Use AskUserQuestion for choices with obvious options:** the routine list (a multi-select of which to do now), lock-file commands ("Is it OK if I run these?"), commit groups and the `agent-brancher finish` confirmation. Keep each question readable on its own, since the dialog can hide what came before it. Don't use it to open a "Raise, don't bump" item: those start as a conversation, because the best answers are often not one of the options. Offer a picker at the end of one only once the choices are clear.
2. Start the branch (see "Making changes"), do the agreed work, verify it, and report the result in a line.
3. Offer to commit in sensible groups with `agent-commit`, CHANGELOG entry included, then offer `agent-brancher finish`.
4. Update the project's section in `local/history.md`.
5. Close with one short message: what changed, the suggested tag, and the commands for the user to run, default branch first:

   ```
   git push origin <default>
   git tag vX.Y.Z
   git push origin vX.Y.Z
   ```
