---
name: repo-chores
description: Routine maintenance for the user's active GitHub repositories (Go first) - language toolchain versions, vulnerable or outdated dependencies, GitHub Actions pins, supply-chain settings, Dependabot alerts and PRs, CHANGELOG and tags. Use when the user asks to do chores, check over their repos, or bump dependencies.
---

# Repo chores

The user maintains a few active GitHub repositories and does not want to merge Dependabot PRs blindly. This skill does the routine work quietly and walks the user through anything that needs a decision. Think of it as a maintainer with a twitchy nose, not a bot: spotting odd things matters as much as bumping versions.

## Projects

Local project folders are listed in `references/projects.md`, one path per line. If the file is missing or empty, this is probably the first run: stop, ask the user which projects to add, and write them there.

Work through the projects one at a time. Finish (or park) one before starting the next.

## Principles

- **Bump everything.** Every dependency with a newer version gets bumped, whether or not the vulnerable code is reachable.
- **Urgency decides when to release, not whether to bump.** A high or critical vulnerability that the code actually reaches means "tag a patch release today". Everything else goes out with the next release.
- **Routine work in one quiet batch, decisions one at a time.** Patch and minor bumps that pass vet, test and build are reported as a single line. Anything in "Raise, don't bump" below is a separate conversation, with the homework done first.
- **Never report a bump you haven't verified locally.**
- **Git writes belong to the user.** No commit, stash, checkout, branch, tag or push unless the user asks for that specific action. Their setup blocks most git writes anyway.

## Per project

### 1. Look before touching anything

Report the git state first:

- current branch, and the default branch: `gh repo view --json defaultBranchRef --jq .defaultBranchRef.name`
- uncommitted or untracked files: `git status --short`
- ahead/behind the default branch: `git rev-list --left-right --count origin/<default>...HEAD` (as of the last fetch - say so)

Every check below is read-only and fine to run from any branch. **Changes are only made from a clean working tree on the default branch, or a fresh branch off it.** If that is not the case (a feature branch, uncommitted work, a branch checked out "for some reason"), say so plainly, report only, and let the user decide where changes go.

### 2. Toolchain (Go)

Several versions drift apart independently. Compare each one with the latest release:

- latest: `curl -s 'https://go.dev/dl/?mode=json' | jq -r '.[0].version'`
- local: `go version`
- go.mod: the `go` and `toolchain` lines
- workflows: `go-version` / `go-version-file` in `.github/workflows/*.yml`
- Dockerfiles: `FROM golang:...`
- govulncheck itself: `go version -m $(which govulncheck)` vs `go list -m golang.org/x/vuln@latest`

Do this before the vulnerability scan. govulncheck checks the standard library against the Go it runs under, so an out-of-date local Go hides real stdlib findings or invents stale ones. If local Go is behind, tell the user to install the new release before trusting step 3.

Release workflows should build with `go-version: stable` (see the golang skill, "Which Go builds the release"). Raising the go.mod `go` directive is a decision, not routine: it forces anyone importing the module onto that version.

### 3. Dependencies (Go)

- `go vet ./...`
- `govulncheck ./...` - reports at symbol level, so it separates "your code calls the vulnerable function" from "the module is required but the bad code is never reached". `-show verbose` lists the unreached ones too.
- outdated direct dependencies:
  `go list -u -m -f '{{if and .Update (not .Indirect)}}{{.Path}} {{.Version}} -> {{.Update.Version}}{{end}}' all`
  plus any indirect module govulncheck flagged.

**Severity:** the Go vulnerability database does not record severity. Take the GHSA or CVE alias from govulncheck's output and look it up:
`gh api /advisories/<GHSA-id> --jq '{severity, cvss: .cvss_severities.cvss_v3.score, summary}'`

**Applying routine bumps:** `go get <module>@<version>` for each, then `go mod tidy`, `go vet ./...`, `go test ./...`, `go build ./...`, and `govulncheck ./...` again to confirm it comes back clean.

### 4. Raise, don't bump

Each of these gets its own conversation. Do the homework first so the chat starts from facts, not "there's a new version, want it?".

- **A major version jump** (`/v1` -> `/v2`, import path changes). Find which symbols the code uses from the old module (grep the imports and call sites), read the new version's release notes, changelog or migration guide, and report what happened to each symbol the code uses. "You use these four functions, two were renamed and one now returns an error."
- **A reachable high or critical vulnerability.** Show where it is reached (govulncheck gives the call stack, with file:line) and the severity. The decision is whether to fix and tag a patch release now.
- **A `replace` directive** in go.mod.
- **A dependency that looks deliberately held back** - a comment next to it, an old pin, an exclude.
- **A retracted version** (`go list -m -u -retracted all`) or **an archived upstream** (`gh repo view <owner>/<repo> --json isArchived`).
- **A bump that breaks vet, tests or the build.**
- **Raising the go.mod `go` directive.**
- **Anything else that makes your nose twitch.** Don't assume odd things in the repo are deliberate choices - earlier agents may have made them. Ask.

### 5. GitHub Actions

Actions should be pinned by commit SHA with the version in a comment: `uses: actions/checkout@<sha> # v4.2.2`. For each action in `.github/workflows/`:

- latest release: `gh api repos/<owner>/<repo>/releases/latest --jq .tag_name`
- commit SHA for that tag: `gh api repos/<owner>/<repo>/commits/<tag> --jq .sha`
- known advisories: `gh api '/advisories?ecosystem=actions&affects=<owner>/<repo>' --jq '.[] | {ghsa_id, severity, summary}'`

Bumps within the same major version are routine. A major bump is a decision: read its release notes for breaking changes (runtime changes, renamed inputs). An unpinned action (`@v4`, `@main`) should be pinned; that is routine, but mention it. Flag workflows with no explicit `permissions:` block.

### 6. Supply-chain settings

Go runs no install scripts, and go.sum plus the checksum database do much of the work. Check that:

- `go.sum` is committed: `git ls-files go.sum`
- nothing weakens verification, in the local env (`go env GOFLAGS GOSUMDB GONOSUMDB GOINSECURE GOPROXY GOPRIVATE`), workflows or Dockerfiles: `GOSUMDB=off`, `GOINSECURE`, `-insecure`, an overly broad `GONOSUMDB`/`GOPRIVATE`
- CI runs `go mod verify`
- Dockerfiles pin the base image by digest, and copy go.mod/go.sum and run `go mod download` (and `go mod verify`) before copying the source

If the repo also has another ecosystem (a `package.json` for a frontend, say), apply the user's npm/uv/composer hardening from their global CLAUDE.md, and make sure builds and Dockerfiles pick those settings up.

### 7. Dependabot

- open PRs: `gh pr list --author 'app/dependabot' --state open`
- open alerts: `gh api 'repos/{owner}/{repo}/dependabot/alerts?state=open' --jq '.[] | {number, package: .dependency.package.name, severity: .security_advisory.severity, summary: .security_advisory.summary}'`

Treat these as a to-do list to cross-check against your own findings. Never merge them. Once your own bump covers a PR it is redundant: offer to close it. If Dependabot and govulncheck disagree about something, mention it.

### 8. CHANGELOG and tags

- latest tag: `git tag --sort=-v:refname | head -1` (plain `git tag` sorts as strings, so v0.9.0 comes after v0.34.0)
- if there is a CHANGELOG.md, check it has an entry for the latest tag. Use the changelog skill to draft entries.
- after changes, suggest the next semver tag. Dependency, toolchain and Actions bumps are a patch.
- offer to push the tag, and also show the commands so the user can do it themselves:

  ```
  git tag vX.Y.Z
  git push origin vX.Y.Z
  ```

## Report

Keep it short. If everything is clean, say so in a sentence and move on to the next project. Otherwise:

```
## example-cli (Go, CLI)

Branch:       main, clean, level with origin
Toolchain:    local 1.27.4 = latest. go.mod: go 1.26, toolchain 1.27.1. CI: stable
Vulns:        1 reachable (GO-2026-1234 in golang.org/x/net, high), 3 in unreached code
Routine:      7 modules to bump (patch/minor)
Actions:      actions/checkout v4.2.1 -> v4.2.2; setup-go unpinned
Supply chain: CI doesn't run go mod verify
Dependabot:   2 open PRs, both covered by the routine bumps

Decisions:
1. GO-2026-1234 is reached from cmd/serve.go:88 and rated high. Fix and tag a patch today?
2. github.com/example/bar has a v2. You use 4 of its functions; 2 changed.
```

Then:

1. Offer to do the routine batch. Run it, verify it, and report the result in a line.
2. Take the decisions one at a time, as a conversation.
3. Offer to commit in sensible groups (dependencies, toolchain, Actions, supply-chain settings), only when asked.
4. CHANGELOG entry and tag, as in step 8.
