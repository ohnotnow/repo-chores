# Go playbook

Loaded for a project with a `go.mod`. The steps here slot into the main skill's flow: the machine check runs once per run, the rest per project.

## Machine check

- local Go: `go version` vs `curl -s 'https://go.dev/dl/?mode=json' | jq -r '.[0].version'`
- govulncheck: the `mod golang.org/x/vuln` line of `go version -m "$(command -v govulncheck)"` vs `go list -m golang.org/x/vuln@latest`

govulncheck checks the standard library against the Go it runs under, so an out-of-date Go hides real stdlib findings or invents stale ones. If either is behind, stop and ask the user to run `! update-go`, which moves the machine onto the latest Go and rebuilds govulncheck with it. If they don't have `update-go`, ask them to install the Go release and run `go install golang.org/x/vuln/cmd/govulncheck@latest`. Don't start the Go projects until both are current.

## Toolchain

Compare each of the project's Go versions with the latest release (from the machine check):

- go.mod: the `go` and `toolchain` lines
- workflows: `go-version` / `go-version-file` in `.github/workflows/*.yml`
- Dockerfiles: `FROM golang:...`

Release workflows should build with `go-version: stable` (see the golang skill, "Which Go builds the release"). A workflow with `go-version-file: go.mod` builds with go.mod's `toolchain` line, or else its `go` line, however current the Mac is, so `govulncheck ./...` on the Mac can come back clean while the shipped binaries carry stdlib vulnerabilities. The fact sheet scans the latest release's binary (`govulncheck -mode binary`) for this reason: binary mode gives symbols but no call stack, so for reachability, find where the app calls those symbols. A binary built with `-ldflags="-s -w"` has no symbols either, so govulncheck lists every advisory for that Go version, used or not. The fact sheet marks that count UNRELIABLE and lists only the advisories in packages the code includes: report those, never the full count, and look for the calls. Raising the go.mod `go` directive is a decision, not routine: it forces anyone importing the module onto that version.

Workflows can also pin Go tools, such as `go run golang.org/x/vuln/cmd/govulncheck@v1.8.0` or `go install ...@vX`. Compare each with its module's latest (`go list -m golang.org/x/vuln@latest`). Bumping these is routine.

## Dependencies

- `go vet ./...`
- `govulncheck ./...` - reports at symbol level, so it separates "your code calls the vulnerable function" from "the module is required but the bad code is never reached". `-show verbose` lists the unreached ones too.
- outdated direct dependencies:
  `go list -u -m -f '{{if and .Update (not .Indirect)}}{{.Path}} {{.Version}} -> {{.Update.Version}}{{end}}' all`
  plus any indirect module govulncheck flagged, including one your own bump just brought in: check the govulncheck output after bumping for advisories that weren't there before.
- newer majors: `go list -u` never crosses a major version, because a new major is a new module path. The fact sheet looks for the next `/vN` of each direct module, and prints any deprecation notice, which often names a new address (`use charm.land/bubbletea/v2 instead`). When the old line has stopped getting releases, say so. It skips `golang.org/x`, `gopkg.in` and `+incompatible` modules.

**Severity:** the Go vulnerability database does not record severity, and plain govulncheck output shows only the GO- id. Get its aliases with `curl -s https://vuln.go.dev/ID/<GO-id>.json | jq .aliases`, then look up the GHSA:
`gh api /advisories/<GHSA-id> --jq '{severity, cvss: .cvss_severities.cvss_v3.score, summary}'`
If the only alias is a CVE: `gh api '/advisories?cve_id=<CVE>' --jq '.[] | {ghsa_id, severity}'`. Some ids have no GHSA yet, or a severity of `unknown`: judge those from the advisory's own summary on vuln.go.dev and from reachability, and say in the report that the severity is your own reading.

**A "routine" bump can raise the go directive**, which makes it a decision. Before bumping, read the candidate's own go.mod: `curl -s https://proxy.golang.org/<module>/@v/<version>.mod | rg '^go '` (in the module path, write each capital letter as `!` plus the lower-case letter). After `go get`, diff the `go` line in go.mod as a backstop.

**Applying routine bumps:** `go get <module>@<version>` for each named module, not `go get -u`, which also upgrades indirect dependencies and can pull in untagged pseudo-versions. Then `go mod tidy`, `go vet ./...`, `go test ./...`, `go build ./...`, and `govulncheck ./...` again to confirm it comes back clean.

## Raise, don't bump (Go additions)

On top of the main skill's list:

- **A major version jump** changes the import path (`/v1` -> `/v2`), so grep the imports and call sites to find the symbols in use.
- **A reachable vulnerability:** govulncheck gives the call stack, with file:line.
- **A `replace` directive** in go.mod.
- **An `exclude`** in go.mod, or a dependency with a comment next to it.
- **A retracted version:** `go list -m -u -retracted all`. The reason is in the newest version's go.mod. Move to the newest version outside the retracted range that is past the cooldown.
- **Raising the go.mod `go` directive.**

## Supply chain

Go runs no install scripts, and go.sum plus the checksum database do much of the work. Check that:

- `go.sum` is committed: `git ls-files go.sum`
- nothing weakens verification, in the local env (`go env GOFLAGS GOSUMDB GONOSUMDB GOINSECURE GOPROXY GOPRIVATE`), workflows or Dockerfiles: `GOSUMDB=off`, `GOINSECURE`, `-insecure`, an overly broad `GONOSUMDB`/`GOPRIVATE`
- CI runs `go mod verify`
- Dockerfiles copy go.mod/go.sum and run `go mod download` (and `go mod verify`) before copying the source
