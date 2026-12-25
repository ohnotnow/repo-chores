#!/bin/bash
# chores-facts.sh: the read-only fact sheet for one repo-chores project.
#
# Usage: chores-facts.sh [--fresh] <project-folder>
#
# Prints labelled sections of facts (versions, pins, dates, counts) for the
# agent to judge with the playbooks. It gives no verdicts, and it never
# changes the project: no updates, no installs, no starting or stopping
# stacks, no git writes apart from `git fetch`. It never opens auth.json or
# .env files. Scratch files go in a temporary folder that is removed on exit.
#
# Lookups that are the same for every project (advisory ids, KEV, EPSS,
# release and image dates) are cached in $XDG_CACHE_HOME/repo-chores, or
# ~/Library/Caches/repo-chores on macOS, ~/.cache/repo-chores elsewhere.
# What an advisory id maps to is kept a week; anything about danger or
# "latest" is kept half a day to a day; an answer of "none" a day. Only
# answers that succeeded are cached. --fresh ignores the cache (and refills it).
#
# A check that fails prints "COULD NOT CHECK", never "none", and the summary
# at the end counts them. "none" only ever means the command ran and found
# nothing.
#
# Written to run on Linux too, and for the bash 3.2 that macOS ships: no associative arrays, no
# mapfile, no ${var,,}. Loops that count failures read from files, not
# pipes, so the counter survives. Needs git, gh, jq, curl; docker, go,
# govulncheck, npm, bothy and lando are used when present.

PROJECT=""; FRESH=""
for arg in "$@"; do
    case "$arg" in
        --fresh) FRESH=1 ;;
        -*) PROJECT="" ; break ;;
        *) PROJECT="$arg" ;;
    esac
done
if [ -z "$PROJECT" ] || [ ! -d "$PROJECT" ]; then
    echo "usage: chores-facts.sh [--fresh] <project-folder>" >&2
    exit 2
fi
cd "$PROJECT" || exit 2

TMPD=$(mktemp -d "${TMPDIR:-/tmp}/chores-facts.XXXXXX") || exit 2
trap 'rm -rf "$TMPD"' EXIT

if [ -n "$XDG_CACHE_HOME" ]; then CACHE_DIR="$XDG_CACHE_HOME/repo-chores"
elif [ "$(uname)" = Darwin ]; then CACHE_DIR="$HOME/Library/Caches/repo-chores"
else CACHE_DIR="$HOME/.cache/repo-chores"
fi
mkdir -p "$CACHE_DIR" 2>/dev/null || CACHE_DIR=""
WEEK=10080; DAY=1440; HALF_DAY=720

FAILED=0
FAILED_LIST=""
# Every advisory the audits find, one per line: id (CVE or GHSA), tab, label.
VULNS="$TMPD/vulns"
: > "$VULNS"

hdr() { printf '\n== %s\n' "$*"; }
say() { printf '%s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
yn() { if [ -n "$1" ]; then echo yes; else echo no; fi; }
# committed FILE: whether git tracks it (IS_GIT is set in the git section).
committed() {
    if [ -z "$IS_GIT" ]; then echo "not a git repository"
    elif git ls-files --error-unmatch "$1" >/dev/null 2>&1; then echo yes
    else echo NO; fi
}

# Indent piped lines by two spaces, or print "none" if there are none.
indent() {
    local out
    out=$(cat)
    if [ -z "$out" ]; then say "  none"; else printf '%s\n' "$out" | sed 's/^/  /'; fi
}

# A check that could not run: say so, and count it for the summary.
cant() {
    FAILED=$((FAILED + 1))
    FAILED_LIST="${FAILED_LIST}  - $1: $2
"
    say "  COULD NOT CHECK ($1): $2"
}

# capture CMD...: stdout in $OUT, the first non-blank stderr line in $ERR,
# the exit status in $STATUS. Many tools exit non-zero when they find
# something (composer audit, npm audit, npm outdated, govulncheck), so callers
# judge success by the output, not only by the status.
capture() {
    OUT=$("$@" 2>"$TMPD/err" </dev/null)
    STATUS=$?
    ERR=$(grep -v '^[[:space:]]*$' "$TMPD/err" | head -1)
    [ -z "$ERR" ] && ERR=$(grep -iE 'error|exception|fatal|not found|no such' <<< "$OUT" | head -1)
    [ -z "$ERR" ] && ERR="exit status $STATUS, no message"
    return $STATUS
}

# cached MINUTES NONE_MINUTES KEY CMD...: CMD's output, from the cache if the
# saved answer is young enough (an answer of "none" for NONE_MINUTES). An
# empty answer or a failed command counts as a failure: it returns 1 and
# nothing is saved, so a failed lookup never turns into a cached "none".
cached() {
    local ttl=$1 none_ttl=$2 f out young
    f="$CACHE_DIR/$(printf '%s' "$3" | tr -c 'A-Za-z0-9._-' '_')"
    shift 3
    if [ -z "$FRESH" ] && [ -n "$CACHE_DIR" ] && [ -s "$f" ]; then
        if [ "$(head -c 5 "$f")" = none ] && [ "$(wc -l < "$f" | tr -d ' ')" = 1 ]; then ttl=$none_ttl; fi
        young=$(find "$f" -mmin -"$ttl" 2>/dev/null)
        if [ -n "$young" ]; then cat "$f"; return 0; fi
    fi
    out=$("$@" </dev/null 2>/dev/null) || return 1
    [ -n "$out" ] || return 1
    if [ -n "$CACHE_DIR" ]; then printf '%s\n' "$out" > "$f.$$" && mv "$f.$$" "$f"; fi
    printf '%s\n' "$out"
}

# The lookups cached() runs. Each prints "none" for a real empty answer.
ghsa_cve() {
    local out
    if out=$(gh api "/advisories/$1" --jq '.cve_id // "none"' 2>"$TMPD/gherr"); then echo "$out"
    elif grep -q 'HTTP 404' "$TMPD/gherr"; then echo none   # a repository-level advisory: not in the global database
    else return 1
    fi
}
ghsa_severity() {
    local out
    if out=$(gh api "/advisories/$1" --jq '.severity // "unknown"' 2>"$TMPD/gherr"); then echo "$out"
    elif grep -q 'HTTP 404' "$TMPD/gherr"; then echo none
    else return 1
    fi
}
cve_advisory() { local out; out=$(gh api "/advisories?cve_id=$1" --jq '.[0] // empty | "\(.ghsa_id) \(.severity)"') || return 1; echo "${out:-none}"; }
go_aliases() { local out; out=$(curl -sf "https://vuln.go.dev/ID/$1.json") || return 1; printf '%s' "$out" | jq -r '.aliases // [] | if length == 0 then "none" else join(" ") end'; }
action_advisories() { local out; out=$(gh api "/advisories?ecosystem=actions&affects=$1" --jq '[.[].ghsa_id] | join(" ")') || return 1; echo "${out:-none}"; }
hub_date() { curl -sf "https://hub.docker.com/v2/repositories/$1/tags/$2" | jq -r '.last_updated // empty'; }
current_digest() { docker buildx imagetools inspect "$1" | awk '/^Digest:/ {print $2}'; }
latest_go() { curl -sf 'https://go.dev/dl/?mode=json' | jq -r '.[0].version // empty'; }
latest_xvuln() { go list -m -f '{{.Version}}' golang.org/x/vuln@latest; }
# go_major_at PROXY PATH: the newest version of module PATH, as "path version
# (date)". The path is the one the module's own go.mod declares, which is the
# one to import: a project that has moved (charm.land/...) still answers at its
# old address. Only the first proxy is asked, so a path that doesn't exist
# fails fast instead of falling back to cloning the repository.
go_major_at() {
    local out declared
    if out=$(GOPROXY="$1" go list -m -f '{{.Version}} ({{.Time.Format "2006-01-02"}})|{{.GoMod}}' "$2@latest" 2>"$TMPD/gomajor"); then
        declared=$(awk '$1 == "module" {gsub(/"/, "", $2); print $2; exit}' "${out#*|}" 2>/dev/null)
        echo "${declared:-$2} ${out%%|*}"
    elif grep -qE 'no matching versions|404 Not Found|410 Gone|not found' "$TMPD/gomajor"; then echo none
    else return 1
    fi
}
# The packages a Go advisory affects, or "none" when it covers whole modules.
go_vuln_pkgs() { local out; out=$(curl -sf "https://vuln.go.dev/ID/$1.json") || return 1; printf '%s' "$out" | jq -r '[.affected[].ecosystem_specific.imports[]?.path] | unique | if length == 0 then "none" else join(" ") end'; }
# Every tag of a Docker Hub image.
hub_tags() {
    local token
    token=$(curl -sf "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$1:pull" | jq -er .token) || return 1
    curl -sf -H "Authorization: Bearer $token" "https://registry-1.docker.io/v2/$1/tags/list" | jq -r '.tags[]'
}
# newer_tags TAG: from the tags on stdin, those above TAG with the same shape
# (v prefix, number of parts, suffix such as -alpine): the newest in the same
# minor, in the same major, and of all. "none" if there are none, "?" if TAG
# isn't a version.
newer_tags() {
    jq -Rrs --arg t "$1" '
        def parts: capture("^(?<p>v?)(?<n>[0-9]+([.][0-9]+)*)(?<s>([^0-9.].*)?)$");
        def nums: .n | split(".") | map(tonumber);
        ([$t | parts] | first) as $c
        | if $c == null then "?" else
            ($c | nums) as $cur
            | [split("\n")[] | . as $tag | parts | select(.p == $c.p and .s == $c.s) | {tag: $tag, v: nums}
               | select((.v | length) == ($cur | length) and .v > $cur and .v[0] < $cur[0] + 1000)] | sort_by(.v)
            | [(select(($cur | length) > 2) | map(select(.v[0:2] == $cur[0:2])) | last),
               (select(($cur | length) > 1) | map(select(.v[0] == $cur[0])) | last),
               last]
            | map(select(. != null) | .tag) | unique | if length == 0 then "none" else join(" ") end
          end'
}

# PyPI: the newest final, non-yanked release starting with PREFIX, and the
# newest of all, each uploaded at least DAYS days ago (uv's exclude-newer).
PYPI_NEWEST_JQ='
def newest($p): map(select(startswith($p))) | sort_by(split(".") | map(tonumber)) | last // "none";
(now - ($days | tonumber) * 86400) as $cutoff
| [.releases | to_entries[]
   | select(.key | test("^[0-9]+(\\.[0-9]+)*$"))
   | select(.value | length > 0)
   | select(all(.value[]; .yanked) | not)
   | select(($days | tonumber) == 0 or ([.value[].upload_time_iso_8601 | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601] | min) <= $cutoff)
   | .key]
| "\(newest($prefix)) \(newest(""))"'
pypi_newest() { local out; out=$(curl -sf "https://pypi.org/pypi/$1/json") || return 1; printf '%s' "$out" | jq -r --arg prefix "$2" --arg days "$3" "$PYPI_NEWEST_JQ"; }
# gh_severities ECOSYSTEM PACKAGE VERSION: GitHub's severities for that version, counted.
gh_severities() { local out; out=$(gh api "/advisories?ecosystem=$1&affects=$2@$3&per_page=100" --jq '[.[].severity] | group_by(.) | map("\(.[0]) \(length)") | join(", ")') || return 1; echo "${out:-not in the GitHub database}"; }
uv_latest() { gh api repos/astral-sh/uv/releases/latest --jq .tag_name; }
python_eol() { curl -sf https://endoflife.date/api/python.json | jq -r '.[] | select(.eol > (now | todate)) | "\(.cycle) end=\(.eol)"'; }
# The part of a version that a routine bump keeps: "3." for 3.13.3, "0.75." for 0.75.0.
major_prefix() { case "$1" in 0.*) printf '%s.' "$(printf '%s' "$1" | cut -d. -f1-2)" ;; *) printf '%s.' "${1%%.*}" ;; esac; }
# ver_le A B: is version A at or below version B? (numeric parts only)
ver_le() { jq -en --arg a "$1" --arg b "$2" 'def v: [scan("[0-9]+") | tonumber]; ($a | v) <= ($b | v)' >/dev/null 2>&1; }

# Swift: SwiftPM resolves versions from a package's git tags, so read those.
swift_tags() {
    local out
    out=$(git ls-remote --tags --refs "https://github.com/$1.git") || return 1
    out=$(printf '%s\n' "$out" | sed 's|.*refs/tags/||' | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$')
    printf '%s\n' "${out:-none}"
}
# newest_tag PREFIX: the newest of the tags on stdin starting with PREFIX ("" for any).
newest_tag() { jq -Rrs --arg p "$1" 'split("\n") | map(select(test("^v?[0-9]")) | ltrimstr("v")) | map(select(startswith($p))) | sort_by(split(".") | map(tonumber)) | last // "none"'; }
swift_advisories() { local out; out=$(gh api "/advisories?ecosystem=swift&affects=github.com/$1@$2&per_page=100" --jq '[.[] | "\(.ghsa_id) \(.severity)"] | join(", ")') || return 1; echo "${out:-none}"; }
# brew_how FORMULA LATEST: how to update a tool Homebrew installed, comparing the
# version Homebrew has published with what this Mac's Homebrew knows about
# (a stale list means brew upgrade installs an old version) and the latest release.
brew_published() { curl -sf "https://formulae.brew.sh/api/formula/$1.json" | jq -er .versions.stable; }
brew_how() {
    local pub known
    pub=$(cached $HALF_DAY $HALF_DAY "brew-published-$1" brew_published "$1") || pub=""
    known=$(brew info --json=v2 "$1" 2>/dev/null | jq -r '.formulae[0].versions.stable // empty')
    if [ -z "$pub" ]; then printf 'Homebrew: brew upgrade %s (what Homebrew has published COULD NOT CHECK)' "$1"
    elif [ -n "$known" ] && [ "$known" != "$pub" ]; then printf 'Homebrew has published %s, but this Mac'"'"'s Homebrew only knows %s: brew update, then brew upgrade %s' "$pub" "$known" "$1"
    else printf 'Homebrew: brew upgrade %s (Homebrew has published %s)' "$1" "$pub"
    fi
    if [ -n "$pub" ] && [ -n "$2" ] && ! ver_le "$2" "$pub"; then printf '; Homebrew has not packaged %s yet' "$2"; fi
}
latest_release() { gh api "repos/$1/releases/latest" --jq '"\(.tag_name) (\(.published_at[0:10]))"'; }

# Rust. crates.io asks automated clients to name themselves.
CRATES_UA="repo-chores (chores-facts.sh)"
rust_stable() { curl -sf https://static.rust-lang.org/dist/channel-rust-stable.toml | awk '/^\[pkg\.rust\]/ {p=1} p && /^version/ {print $3; exit}' | tr -d '"'; }
crate_max() { curl -sf -A "$CRATES_UA" "https://crates.io/api/v1/crates/$1" | jq -er '.crate.max_stable_version'; }
# crate_newest NAME PREFIX DAYS: from the sparse index, the newest release that
# isn't yanked or a pre-release, starting with PREFIX, then the newest of all,
# each published at least DAYS days ago (Cargo's min-publish-age).
crate_newest() {
    local n p out
    n=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
    case ${#n} in
        1) p="1/$n" ;; 2) p="2/$n" ;; 3) p="3/$(printf '%s' "$n" | cut -c1)/$n" ;;
        *) p="$(printf '%s' "$n" | cut -c1-2)/$(printf '%s' "$n" | cut -c3-4)/$n" ;;
    esac
    out=$(curl -sf -A "$CRATES_UA" "https://index.crates.io/$p") || return 1
    printf '%s\n' "$out" | jq -rs --arg prefix "$2" --arg days "$3" '
        def v: [scan("[0-9]+") | tonumber];
        (now - ($days | tonumber) * 86400) as $cut
        | map(select(.yanked | not) | select(.vers | test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))
              | select((.pubtime // "1970-01-01T00:00:00Z") | fromdateiso8601 <= $cut) | .vers)
        | sort_by(v) as $all
        | "\(($all | map(select(startswith($prefix))) | last) // "none") \($all | last // "none")"'
}

# fix_sentence NEEDS NOFIX PREFIX INMAJOR NEWEST REGISTRY: where the fix for a
# package's advisories lies, compared with the newest release in its major.
fix_sentence() {
    local needs=$1 nofix=$2 prefix=$3 inm=$4 newest=$5 registry=$6 fix
    if [ "$needs" = none ]; then fix="no fix released"
    elif [ "$inm" != "?" ] && [ "$inm" != none ] && ver_le "$needs" "$inm"; then fix="fixes need $needs; newest in ${prefix}x is $inm: within the major"
    elif [ "$newest" != "?" ] && ! ver_le "$needs" "$newest"; then fix="fixes need $needs, but no release on $registry has them (newest $newest)"
    elif [ "$inm" = "?" ]; then fix="fixes need $needs; newest versions COULD NOT CHECK"
    else fix="fixes need $needs; newest in ${prefix}x is $inm: NEEDS A MAJOR (newest $newest)"
    fi
    [ "$nofix" != 0 ] && [ "$needs" != none ] && fix="$fix; $nofix with no fix released"
    printf '%s' "$fix"
}

# Packagist: the newest stable release starting with PREFIX, and the newest
# of all, each published at least DAYS days ago (Composer's cooldown).
packagist_newest() {
    local out
    out=$(curl -sf "https://repo.packagist.org/p2/$1.json") || return 1
    printf '%s' "$out" | jq -r --arg p "$1" --arg prefix "$2" --arg days "$3" '
        def newest($q): map(select(startswith($q))) | sort_by(split(".") | map(tonumber)) | last // "none";
        (now - ($days | tonumber) * 86400) as $cutoff
        | [.packages[$p][]
           | select(.version_normalized | test("^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$"))
           | select(($days | tonumber) == 0 or ((.time // "") | sub("\\+00:00$"; "Z") | fromdateiso8601? // 0) <= $cutoff)
           | .version | ltrimstr("v")]
        | "\(newest($prefix)) \(newest(""))"'
}

# For each package composer audit flags: name, locked version, advisories,
# the fix for them all (the upper bound of the affected range the locked
# version is in), how many have no fix, and the severities.
COMPOSER_FIXES_JQ='
def v: [scan("[0-9]+") | tonumber];
def within($cur): all(.[];
    if startswith(">=") then ($cur | v) >= (.[2:] | v)
    elif startswith("<=") then ($cur | v) <= (.[2:] | v)
    elif startswith(">") then ($cur | v) > (.[1:] | v)
    elif startswith("<") then ($cur | v) < (.[1:] | v)
    elif startswith("!=") then true
    else ($cur | v) == (ltrimstr("=") | v) end);
(($lock[0].packages // []) + ($lock[0]["packages-dev"] // []) | map({key: .name, value: (.version | ltrimstr("v"))}) | from_entries) as $locked
| .advisories | to_entries[] | .key as $pkg | ($locked[$pkg] // "?") as $cur
| [.value[] | .affectedVersions | [splits("\\|+")] | map(select(length > 0) | [splits("[, ]+")] | map(select(length > 0)))
   | (map(select(within($cur))) | first) as $r
   | if $r == null then "unknown"
     else ([$r[] | select(startswith("<") and (startswith("<=") | not)) | .[1:]] | first)
          // ([$r[] | select(startswith("<=")) | "le:" + .[2:]] | first) // "none" end] as $fixes
| [$pkg, $cur, (.value | length | tostring),
   ([$fixes[] | select(test("^[0-9]"))] | sort_by(v) | last // "none"),
   ($fixes | map(select(. == "none" or startswith("le:"))) | length | tostring),
   ([$fixes[] | select(startswith("le:")) | .[3:]] | sort_by(v) | last // "-"),
   (.value | map(.severity // "unknown") | group_by(.) | map("\(.[0]) \(length)") | join(", "))] | @tsv'

# Does $OUT parse as JSON and satisfy the jq test?
json_ok() { printf '%s' "$OUT" | jq -e "$1" >/dev/null 2>&1; }

for tool in git gh jq curl; do
    have "$tool" || { echo "missing tool: $tool" >&2; exit 2; }
done

# Files outside vendor/, node_modules/ and .git/, matching a find -name pattern.
project_files() {
    find . \( -path ./vendor -o -path ./node_modules -o -path ./.git \) -prune -o -type f -name "$1" -print 2>/dev/null | sed 's|^\./||' | sort
}

# hub_repo NAME: the image's Docker Hub repository, or nothing if it lives on
# another registry (a first part with a dot or a port, such as ghcr.io/).
hub_repo() {
    case "$1" in
        */*/*) ;;
        *.*/*|*:*/*|localhost/*) ;;
        */*) echo "$1" ;;
        *) echo "library/$1" ;;
    esac
}

# Docker Hub "last updated" date for name:tag, or "date unknown".
hub_updated() {
    local tag="$2" repo when
    repo=$(hub_repo "$1")
    [ -z "$repo" ] && { echo "unknown, not on Docker Hub"; return; }
    when=$(cached $DAY $DAY "hub-$repo-$tag" hub_date "$repo" "$tag")
    if [ -n "$when" ]; then echo "${when%%T*}"; else echo "date unknown"; fi
}

NODE_SCHEDULE=""
node_schedule() {
    [ -z "$NODE_SCHEDULE" ] && NODE_SCHEDULE=$(cached $DAY $DAY node-schedule curl -sf https://raw.githubusercontent.com/nodejs/Release/main/schedule.json)
    printf '%s' "$NODE_SCHEDULE"
}

# ---------------------------------------------------------------- git
hdr "git"
IS_GIT=""
git rev-parse --is-inside-work-tree >/dev/null 2>&1 && IS_GIT=1
DEFAULT_BRANCH=""
ORIGIN_HOST=""
if [ -z "$IS_GIT" ]; then
    say "not a git repository, so the git and GitHub checks are skipped"
else
say "branch:         $(git branch --show-current)"
# Only the host is printed: a remote URL can carry a token.
ORIGIN_HOST=$(git remote get-url origin 2>/dev/null | sed -E 's#^[a-z+]+://##; s#^[^@/]*@##; s#[:/].*##')
ON_GITHUB=""
[ "$ORIGIN_HOST" = github.com ] && ON_GITHUB=1
if [ -z "$ORIGIN_HOST" ]; then
    say "remote:         none, so the GitHub checks (Dependabot, PRs, releases) are skipped"
elif [ -z "$ON_GITHUB" ]; then
    say "remote:         $ORIGIN_HOST, not GitHub, so the GitHub checks (Dependabot, PRs, releases) are skipped"
fi
if [ -z "$ON_GITHUB" ]; then
    :
elif capture gh repo view --json defaultBranchRef,visibility; then
    DEFAULT_BRANCH=$(printf '%s' "$OUT" | jq -r .defaultBranchRef.name)
    say "default branch: $DEFAULT_BRANCH"
    say "visibility:     $(printf '%s' "$OUT" | jq -r .visibility)"
else
    cant "default branch" "$ERR"
fi
if [ -z "$ORIGIN_HOST" ]; then
    :
elif git fetch origin -q 2>/dev/null; then
    say "fetched:        just now"
else
    say "fetched:        FAILED; last fetch $(stat -c %y .git/FETCH_HEAD 2>/dev/null || stat -f %Sm .git/FETCH_HEAD 2>/dev/null || echo never)"
fi
if [ -n "$DEFAULT_BRANCH" ]; then
    say "behind/ahead of origin/$DEFAULT_BRANCH: $(git rev-list --left-right --count "origin/$DEFAULT_BRANCH...HEAD" 2>/dev/null | tr '\t' '/')"
fi
CHANGES=$(git status --short)
if [ -z "$CHANGES" ]; then
    say "working tree:   clean"
else
    say "working tree:   $(printf '%s\n' "$CHANGES" | wc -l | tr -d ' ') changed or untracked:"
    printf '%s\n' "$CHANGES" | head -20 | indent
fi
fi

# ---------------------------------------------------------------- what the project has
HAS_COMPOSER=""; HAS_NPM=""; HAS_GO=""
[ -f composer.json ] && HAS_COMPOSER=1
[ -f package.json ] && HAS_NPM=1
[ -f go.mod ] && HAS_GO=1
HAS_PY=""
{ [ -f pyproject.toml ] || [ -n "$(ls requirements*.txt setup.py Pipfile 2>/dev/null)" ]; } && HAS_PY=1
HAS_SWIFT=""
{ [ -f Package.swift ] || [ -n "$(ls -d ./*.xcodeproj ./*.xcworkspace 2>/dev/null)" ]; } && HAS_SWIFT=1
HAS_RUST=""
[ -f Cargo.toml ] && HAS_RUST=1
DOCKERFILES=$( (project_files 'Dockerfile*'; project_files '*.Dockerfile') | sort -u)
WORKFLOWS=$(ls .github/workflows/*.yml .github/workflows/*.yaml 2>/dev/null)

hdr "manifests"
say "composer.json: $(yn "$HAS_COMPOSER")"
say "package.json:  $(yn "$HAS_NPM")"
say "go.mod:        $(yn "$HAS_GO")"
say "python:        $(yn "$HAS_PY")"
say "swift:         $(yn "$HAS_SWIFT")"
say "Cargo.toml:    $(yn "$HAS_RUST")"
DF_LIST=$(printf '%s' "$DOCKERFILES" | tr '\n' ' ')
WF_LIST=$(printf '%s' "$WORKFLOWS" | tr '\n' ' ')
say "Dockerfiles:   ${DF_LIST:-none}"
say "workflows:     ${WF_LIST:-none}"
say "gitlab ci:     $([ -f .gitlab-ci.yml ] && echo yes || echo no)"

# ---------------------------------------------------------------- dependabot
if [ -n "$ON_GITHUB" ] || [ -f .github/dependabot.yml ]; then
hdr "dependabot"
ALERTS_STATUS=""
[ -n "$ON_GITHUB" ] && ALERTS_STATUS=$(gh api -i 'repos/{owner}/{repo}/vulnerability-alerts' 2>/dev/null | head -1 | awk '{print $2}')
if [ -n "$ALERTS_STATUS" ]; then
    say "alerts switched on: $ALERTS_STATUS (204 on, 404 off)"
elif [ -n "$ON_GITHUB" ]; then
    cant "dependabot alerts setting" "no answer from gh api"
fi
if [ -f .github/dependabot.yml ]; then
    say "dependabot.yml entries (ecosystem, directory, cooldown, registries):"
    awk '
        function flush() { if (eco != "") printf "  %-16s %-20s cooldown=%s registries=%s\n", eco, dir, cd, reg }
        /package-ecosystem:/ { flush(); eco=$0; sub(/.*package-ecosystem:[ ]*/, "", eco); gsub(/"/, "", eco); dir="?"; cd="no"; reg="no"; next }
        eco != "" && /^[ ]+directory:/ { dir=$0; sub(/.*directory:[ ]*/, "", dir); gsub(/"/, "", dir) }
        eco != "" && /^[ ]+directories:/ { dir="(several)" }
        eco != "" && /^[ ]+cooldown:/ { cd="yes" }
        eco != "" && /^[ ]+registries:/ { reg="yes" }
        END { flush() }
    ' .github/dependabot.yml
    say "top-level registry urls: $(grep -E '^[ ]+url:' .github/dependabot.yml | sed 's/.*url:[ ]*//' | tr '\n' ' ')"
else
    say "dependabot.yml: none"
fi
if [ -n "$ON_GITHUB" ]; then
PRS_ON=$(gh api 'repos/{owner}/{repo}' --jq '.has_pull_requests' 2>/dev/null)
if [ "$PRS_ON" = false ]; then
    say "pull requests: SWITCHED OFF in the repo's settings (the owner's choice). Dependabot still runs, but its PRs are hidden."
    say "Dependabot branches on GitHub (what it has proposed; older ones may be out of date):"
    if capture git ls-remote --heads origin 'refs/heads/dependabot/*'; then
        printf '%s\n' "$OUT" | sed 's|.*refs/heads/dependabot/||' | grep -v '^$' | indent
    else
        cant "Dependabot branches" "$ERR"
    fi
else
[ -z "$PRS_ON" ] && cant "pull requests setting" "no answer from gh api"
say "PRs ever opened, by ecosystem (count, ecosystem, newest):"
if capture gh pr list --author 'app/dependabot' --state all --limit 300 --json headRefName,createdAt; then
    printf '%s' "$OUT" | jq -r 'map({eco: (.headRefName | split("/")[1]), at: .createdAt[0:10]}) | group_by(.eco)[] | "\(length) \(.[0].eco) newest \(map(.at) | max)"' | indent
else
    cant "dependabot PR history" "$ERR"
fi
say "open PRs:"
if capture gh pr list --author 'app/dependabot' --state open --limit 300 --json number,title,headRefName,createdAt; then
    printf '%s' "$OUT" | jq -r '.[] | "#\(.number) \(.title) (\(.createdAt[0:10]))"' | indent
    # Dependabot stops opening version PRs once an ecosystem has this many open.
    PR_LIMITS=$(grep -E '^[ ]+open-pull-requests-limit:' .github/dependabot.yml 2>/dev/null | sed 's/.*limit:[ ]*//' | tr '\n' ' ')
    if [ -n "$PR_LIMITS" ]; then say "open-pull-requests-limit set in dependabot.yml: $PR_LIMITS"; fi
    printf '%s' "$OUT" | jq -r 'group_by(.headRefName | split("/")[1])[] | "\(length) \(.[0].headRefName | split("/")[1])"' > "$TMPD/openprs"
    while read -r n eco; do
        if [ -z "$PR_LIMITS" ] && [ "$n" -ge 5 ]; then
            say "AT THE LIMIT: $n $eco PRs are open and Dependabot's default limit is 5, so it won't open more until some close"
        fi
    done < "$TMPD/openprs"
else
    cant "open dependabot PRs" "$ERR"
fi
fi
say "open alerts (ecosystem, severity, count):"
if [ "$ALERTS_STATUS" = 204 ]; then
    if capture gh api 'repos/{owner}/{repo}/dependabot/alerts?state=open&per_page=100' --jq '.[] | "\(.dependency.package.ecosystem) \(.security_advisory.severity)"'; then
        printf '%s\n' "$OUT" | grep -v '^$' | sort | uniq -c | indent
    else
        cant "dependabot alerts" "$ERR"
    fi
elif [ "$ALERTS_STATUS" = 404 ]; then
    say "  skipped: alerts are switched off"
else
    say "  skipped: the alerts setting couldn't be read"
fi
fi
fi

# ---------------------------------------------------------------- github actions
if [ -n "$WORKFLOWS" ]; then
    hdr "github actions"
    # shellcheck disable=SC2086
    NO_PERMS=$(grep -L '^permissions:' $WORKFLOWS 2>/dev/null | tr '\n' ' ')
    say "no permissions block: ${NO_PERMS:-none}"
    # shellcheck disable=SC2086
    grep -hE '^[ -]*uses:' $WORKFLOWS | sed -E 's/^[ -]*uses:[ ]*//; s/["'\'']//g' | sort -u > "$TMPD/uses"
    while read -r ref comment; do
        action=${ref%%@*}; pin=${ref#*@}
        case "$action" in ./*|docker://*) continue ;; esac
        repo=$(printf '%s' "$action" | cut -d/ -f1-2)
        version=$(printf '%s' "$comment" | sed -E 's/^#[ ]*//')
        if printf '%s' "$pin" | grep -qE '^[0-9a-f]{40}$'; then pinned="sha, comment says ${version:-nothing}"; else pinned="NOT PINNED ($pin)"; version="$pin"; fi
        # Some actions are released by branch, not tag (dtolnay/rust-toolchain@stable):
        # compare the pin with where that branch is now.
        if [ -n "$version" ] && ! printf '%s' "$version" | grep -qE '^v?[0-9]'; then
            head=$(cached $DAY $DAY "branch-$repo-$version" gh api "repos/$repo/commits/$version" --jq '"\(.sha) \(.commit.committer.date[0:10])"') || head=""
            if [ -z "$head" ]; then branch_state="where $version is now COULD NOT CHECK"
            elif [ "${head%% *}" = "$pin" ]; then branch_state="follows the branch $version, and is at its newest commit (${head#* })"
            else branch_state="follows the branch $version, whose newest commit is ${head%% *} (${head#* })"
            fi
            say "  $action: $pinned; $branch_state"
            continue
        fi
        major=$(printf '%s' "$version" | sed -E 's/^(v?[0-9]+)\..*/\1./')
        if OUT=$(cached $DAY $DAY "releases-$repo" gh api "repos/$repo/releases?per_page=100"); then
            latest=$(printf '%s' "$OUT" | jq -r '[.[] | select(.draft | not) | select(.prerelease | not)][0] // {} | "\(.tag_name // "no releases") (\(.published_at[0:10] // "?"))"')
            inmajor=$(printf '%s' "$OUT" | jq -r --arg p "$major" '[.[] | select(.draft | not) | select(.prerelease | not) | select(.tag_name | startswith($p))][0] // {} | "\(.tag_name // "?") (\(.published_at[0:10] // "?"))"')
            advisories=$(cached $DAY $DAY "action-advisories-$repo" action_advisories "$repo") || advisories="COULD NOT CHECK"
            say "  $action: $pinned; newest in ${major}x: $inmajor; newest: $latest; advisories for any version: $advisories"
        else
            say "  $action: $pinned"
            cant "releases of $repo" "the GitHub lookup failed"
        fi
    done < "$TMPD/uses"
fi

# ---------------------------------------------------------------- images
YAML_FILES=$( ( [ -f .gitlab-ci.yml ] && echo .gitlab-ci.yml; project_files '*stack*.yml'; project_files '*compose*.yml'; project_files '*compose*.yaml') | sort -u)
: > "$TMPD/images"
for f in $DOCKERFILES; do
    # Stage names (FROM x AS name) are not images.
    stages=$(grep -iE '^[ ]*FROM[ ].*[ ][Aa][Ss][ ]+' "$f" | sed -E 's/.*[ ][Aa][Ss][ ]+([^ ]+).*/\1/')
    grep -nE '^[ ]*FROM[ ]' "$f" | while IFS= read -r line; do
        ref=$(printf '%s' "${line#*:}" | sed -E 's/^[ ]*FROM[ ]+(--[^ ]+[ ]+)*//; s/[ ]+[Aa][Ss][ ].*//; s/[ ]+$//')
        printf '%s\n' "$stages" | grep -qx "$ref" && continue
        printf '%s:%s\t%s\n' "$f" "${line%%:*}" "$ref"
    done >> "$TMPD/images"
done
for f in $YAML_FILES; do
    # image: and name: keys, and bare "- image:tag" list items (GitLab services).
    grep -nE '^[ ]*(-[ ]+)?(image|name):[ ]*[^ ]|^[ ]*-[ ]+["'\'']?[a-z$][a-z0-9./_${}-]*:[A-Za-z0-9._${}-]+(@sha256:[0-9a-f]+)?["'\'']?[ ]*$' "$f" | while IFS= read -r line; do
        text=${line#*:}
        ref=$(printf '%s' "$text" | sed -E 's/^[ ]*(-[ ]+)?((image|name):)?[ ]*//; s/[ ]*#.*//; s/["'\'']//g; s/[ ]+$//')
        # name: keys that aren't images (job names and the like) have no tag, digest or slash.
        if printf '%s' "$text" | grep -qE 'name:' && ! printf '%s' "$ref" | grep -qE '[:/@]'; then continue; fi
        [ -n "$ref" ] && printf '%s:%s\t%s\n' "$f" "${line%%:*}" "$ref"
    done >> "$TMPD/images"
done
if [ -s "$TMPD/images" ]; then
    hdr "images (where, image, pin, Docker Hub date, digest still current?, newer versions)"
    NODE_IMAGE=""
    while IFS="$(printf '\t')" read -r where ref; do
        case "$ref" in *'$'*) say "  $where  $ref  (named by a variable)"; continue ;; esac
        name=${ref%%@*}; digest=""
        printf '%s' "$ref" | grep -q '@sha256:' && digest=${ref#*@}
        tag=""
        case "$name" in *:*) tag=${name##*:}; name=${name%:*} ;; esac
        case "$name" in node|library/node) NODE_IMAGE=1 ;; esac
        if [ -z "$tag" ] && [ -n "$digest" ]; then
            say "  $where  $name  (pinned by digest only: no tag, so the version isn't visible)"
            continue
        fi
        [ -z "$tag" ] && tag=latest && name="$name (no tag, so latest)"
        when=$(hub_updated "${name%% *}" "$tag")
        # A pin can match its tag perfectly and still be versions behind.
        newer=""
        if printf '%s' "$tag" | grep -qE '^v?[0-9]'; then
            repo=$(hub_repo "${name%% *}")
            if [ -z "$repo" ]; then
                newer="; newer versions NOT CHECKED: not on Docker Hub"
            elif tags=$(cached $DAY $DAY "hub-tags-$repo" hub_tags "$repo"); then
                found=$(printf '%s\n' "$tags" | newer_tags "$tag")
                case "$found" in
                    none) newer="; no newer version" ;;
                    '?'|'') newer="; newer versions NOT CHECKED: the tag isn't a plain version" ;;
                    *)
                        newer="; NEWER:"
                        for t in $found; do newer="$newer $t ($(hub_updated "${name%% *}" "$t"))"; done ;;
                esac
            else
                newer="; newer versions COULD NOT CHECK"
                FAILED=$((FAILED + 1)); FAILED_LIST="${FAILED_LIST}  - newer versions of $repo: no tag list from Docker Hub
"
            fi
        fi
        if [ -z "$digest" ]; then
            say "  $where  ${name}:$tag  (no digest; tag updated $when$newer)"
        else
            current=""
            if have docker; then
                current=$(cached $DAY $DAY "digest-${name%% *}-$tag" current_digest "${name%% *}:$tag")
            fi
            if [ -z "$current" ]; then state="couldn't compare"
            elif [ "$current" = "$digest" ]; then state="digest is the tag's current one"
            else state="digest is OLD: the tag now points at $current"
            fi
            say "  $where  ${name}:$tag  (digest; tag updated $when; $state$newer)"
        fi
    done < "$TMPD/images"
    if [ -n "$NODE_IMAGE" ]; then
        say "node majors still in support (lts date, or null for never LTS; end of life):"
        node_schedule | jq -r 'to_entries[] | select(.value.end > (now | todate)) | "\(.key) lts=\(.value.lts) end=\(.value.end)"' | indent
    fi
fi

# ---------------------------------------------------------------- dockerfile build steps
for f in $DOCKERFILES; do
    hdr "dockerfile $f"
    if grep -qE '^[ ]*COPY[ ]+(--[^ ]+[ ]+)*\.[ ]' "$f"; then
        say "copies the whole folder (COPY . ...): yes"
        if [ -f .dockerignore ] && [ -z "$IS_GIT" ]; then
            say "git-ignored files .dockerignore misses: not a git repository, so there is no ignore list to compare"
        elif [ -f .dockerignore ]; then
            say "git-ignored top-level files and folders that no .dockerignore line matches (names only, never opened):"
            git ls-files --others --ignored --exclude-standard --directory 2>/dev/null | sed 's|/$||' | grep -v / > "$TMPD/ignored"
            while read -r ignored; do
                matched=""
                while read -r pat; do
                    pat=${pat#/}; pat=${pat%/}
                    case "$pat" in ''|'#'*|'!'*) continue ;; esac
                    # shellcheck disable=SC2254
                    case "$ignored" in $pat) matched=1; break ;; esac
                done < .dockerignore
                [ -z "$matched" ] && say "$ignored"
            done < "$TMPD/ignored" | indent
        else
            say "  .dockerignore: none"
        fi
    else
        say "copies the whole folder (COPY . ...): no"
    fi
    awk '
        /^[ ]*FROM[ ]/ { innode = ($0 ~ /node:/); if (innode) { seen=1; print "node stage: " $0 }; next }
        innode && /^[ ]*COPY/ && /package/ { print "  copies package files: " $0; if ($0 ~ /\.npmrc/) npmrc=1 }
        innode && /npm (ci|install)/ { print "  installs with: " ($0 ~ /npm ci/ ? "npm ci" : "npm install") }
        END { if (seen && npmrc != 1) print "  .npmrc copied into the node stage: NO" }
    ' "$f"
    grep -nE 'uv (sync|pip install)|pip3? install' "$f" | sed 's/^/  python install: /'
    grep -nE -- '--build-arg|ARG .*(KEY|TOKEN|PASSWORD|SECRET)|--mount=type=secret' "$f" | sed 's/^/  credentials line: /'
done
if [ -f .gitlab-ci.yml ] && grep -qE -- '--build-arg [A-Z_]*(KEY|TOKEN|PASSWORD|SECRET|USERNAME)|--secret' .gitlab-ci.yml; then
    hdr "gitlab ci build credentials"
    grep -nE -- '--build-arg [A-Z_]*(KEY|TOKEN|PASSWORD|SECRET|USERNAME)|--secret' .gitlab-ci.yml | indent
fi

# ---------------------------------------------------------------- the app's stack (Laravel)
RUNNER=""; STACK_UP=""; HAS_VENDOR=""; HAS_NODE_MODULES=""
[ -f vendor/autoload.php ] && HAS_VENDOR=1
[ -d node_modules ] && [ -n "$(ls node_modules 2>/dev/null)" ] && HAS_NODE_MODULES=1
if [ -n "$HAS_COMPOSER" ]; then
    hdr "how the app runs"
    if [ -f compose.dev.yml ]; then RUNNER=bothy
    elif [ -f .lando.yml ]; then RUNNER=lando
    fi
    say "runner: ${RUNNER:-neither bothy nor lando}"
    BOTHY_LS=""; LANDO_APPS=""
    have bothy && BOTHY_LS=$(bothy ls 2>/dev/null)
    if have lando; then
        # lando can create a .ssh folder wherever it runs. A lando app has its
        # own already; for anything else, run it in the scratch folder.
        if [ "$RUNNER" = lando ]; then
            LANDO_APPS=$(lando list --format json 2>/dev/null | jq -r '[.[] | select(.running) | .app] | unique | join(" ")' 2>/dev/null)
        else
            LANDO_APPS=$(cd "$TMPD" && lando list --format json 2>/dev/null | jq -r '[.[] | select(.running) | .app] | unique | join(" ")' 2>/dev/null)
        fi
    fi
    say "bothy ls: $(printf '%s' "$BOTHY_LS" | tr '\n' ' ')"
    say "lando running apps: ${LANDO_APPS:-none}"
    case "$RUNNER" in
        bothy) printf '%s' "$BOTHY_LS" | grep -q "$(basename "$PWD")" && STACK_UP=1 ;;
        lando)
            LANDO_NAME=$(grep -E '^name:' .lando.yml | head -1 | sed 's/^name:[ ]*//')
            printf ' %s ' "$LANDO_APPS" | grep -q " $LANDO_NAME " && STACK_UP=1 ;;
    esac
    say "this app's stack up: $(yn "$STACK_UP")"
    if [ "$RUNNER" = bothy ] && [ -n "$LANDO_APPS" ]; then say "PORT CLASH: lando is running while this app uses bothy"; fi
    if [ "$RUNNER" = lando ] && [ -n "$BOTHY_LS" ] && ! printf '%s' "$BOTHY_LS" | grep -q 'No bothy projects running'; then say "PORT CLASH: bothy is running while this app uses lando"; fi
    say "vendor/ installed: $(yn "$HAS_VENDOR")"
    [ -n "$HAS_NPM" ] && say "node_modules on the Mac: $(yn "$HAS_NODE_MODULES")"
fi

app() { "$RUNNER" "$@"; }

# ---------------------------------------------------------------- composer
if [ -n "$HAS_COMPOSER" ]; then
    hdr "composer"
    say "composer.lock committed: $(committed composer.lock)"
    say "allow-plugins: $(jq -c '.config["allow-plugins"] // "not set"' composer.json)"
    say "cooldown in composer.json: $(jq -c '.config.policy.cooldown // "none"' composer.json)"
    say "repositories: $(jq -c '[.repositories // [] | .[] | .url // .type]' composer.json)"
    say "laravel/boost required (composer update rewrites Boost's files): $(jq -r '(.require + (."require-dev" // {})) | has("laravel/boost")' composer.json)"
    say "php constraint: $(jq -r '.require.php // "none"' composer.json); platform pin: $(jq -r '.config.platform.php // "none"' composer.json)"
    if [ -f .github/dependabot.yml ]; then
        for url in $(jq -r '.repositories // [] | .[] | select(.type == "composer") | .url' composer.json); do
            if grep -qF "$url" .github/dependabot.yml; then say "dependabot registry for $url: yes"; else say "dependabot registry for $url: NO"; fi
        done
    fi
    if [ -z "$RUNNER" ]; then
        cant "composer checks" "no bothy or lando setup, so no container to run Composer in"
    elif [ -z "$STACK_UP" ]; then
        cant "composer checks" "the $RUNNER stack is not running"
    else
        if capture app composer --version; then
            say "in the container: $(printf '%s\n' "$OUT" | grep -E '^(Composer|PHP) version' | tr '\n' ' ')"
        else
            cant "composer version" "$ERR"
        fi
        # --locked: audit and compare what is committed, whether or not vendor/ is installed.
        capture app composer audit --locked --format=json
        if json_ok '.advisories'; then
            say "audit of composer.lock (severity, package, count):"
            printf '%s' "$OUT" | jq -r '.advisories[][] | "\(.severity) \(.packageName)"' | sort | uniq -c | indent
            say "abandoned: $(printf '%s' "$OUT" | jq -c '.abandoned')"
            if printf '%s' "$OUT" | jq -e '.advisories | length > 0' >/dev/null 2>&1; then
                CD_DAYS=$(jq -r '.config.policy.cooldown.period // ""' composer.json | sed -nE 's/^([0-9]+) days?$/\1/p')
                CD_DAYS=${CD_DAYS:-0}
                if [ "$CD_DAYS" = 0 ]; then CD_NOTE="no cooldown set"; else CD_NOTE="older than the ${CD_DAYS}-day cooldown"; fi
                say "vulnerable packages (advisories and severities; the version that fixes them all; newest in its major, $CD_NOTE):"
                printf '%s' "$OUT" | jq -r --slurpfile lock composer.lock "$COMPOSER_FIXES_JQ" > "$TMPD/cvulns" 2>/dev/null
                while IFS="$(printf '\t')" read -r pkg ver count needs nofix upto sev; do
                    prefix=$(major_prefix "$ver")
                    inm=$(cached $DAY $DAY "packagist-$pkg-$prefix-$CD_DAYS" packagist_newest "$pkg" "$prefix" "$CD_DAYS") || inm="? ?"
                    newest=${inm#* }; inm=${inm% *}
                    # An advisory whose range ends "<=X" names no fixed version: say so, rather than "no fix".
                    if [ "$upto" != - ] && [ "$needs" = none ]; then
                        fix="affected up to and including $upto, no fixed version named; newest in ${prefix}x is $inm, newest $newest"
                    elif [ "$upto" != - ]; then
                        fix="$(fix_sentence "$needs" 0 "$prefix" "$inm" "$newest" Packagist); $nofix affected up to and including $upto, no fixed version named"
                    else
                        fix=$(fix_sentence "$needs" "$nofix" "$prefix" "$inm" "$newest" Packagist)
                    fi
                    say "$pkg $ver: $count ($sev); $fix"
                done < "$TMPD/cvulns" | indent
            fi
            printf '%s' "$OUT" | jq -r '.advisories[][] | [(.cve // ([.sources[]?.remoteId | select(startswith("GHSA-"))][0]) // ((.link // "") | capture("(?<g>GHSA-[a-z0-9-]+)")? | .g) // empty), "composer \(.packageName) \(.severity)"] | select(.[0] != null) | @tsv' >> "$VULNS" 2>/dev/null
        else
            cant "composer audit" "$ERR"
        fi
        capture app composer outdated --locked --cooldown-period=0 --format=json
        if json_ok '.locked'; then
            say "outdated in composer.lock (cooldown ignored; direct marked *):"
            jq -r '(.require + (."require-dev" // {})) | keys[]' composer.json > "$TMPD/direct"
            printf '%s' "$OUT" | jq -r '.locked[] | "\(.name) \(.version) -> \(.latest) \(."latest-status")"' | while read -r pkg rest; do
                if grep -qx "$pkg" "$TMPD/direct"; then say "* $pkg $rest"; else say "  $pkg $rest"; fi
            done | indent
        else
            cant "composer outdated" "$ERR"
        fi
        if [ -z "$HAS_VENDOR" ]; then
            cant "database" "vendor/ is not installed, so artisan can't run"
            cant "GET routes" "vendor/ is not installed, so artisan can't run"
        else
            capture app artisan migrate:status
            if printf '%s' "$OUT" | grep -q 'Migration table not found'; then
                say "database: EMPTY (migration table not found)"
            elif [ "$STATUS" = 0 ]; then
                say "database: $(printf '%s\n' "$OUT" | grep -c ' Ran') migrations ran, $(printf '%s\n' "$OUT" | grep -c ' Pending') pending"
            else
                cant "database" "$ERR"
            fi
            capture app artisan route:list --method=GET --json
            if json_ok 'type == "array"'; then
                say "parameterless GET routes:"
                printf '%s' "$OUT" | jq -r '.[] | select(.uri | test("\\{") | not) | "/\(.uri | ltrimstr("/"))"' | grep -vE '^/(_|livewire|flux|horizon|up$|storage|sanctum|oauth|\.well-known|api/)' | indent
            else
                cant "GET routes" "$ERR"
            fi
        fi
        if [ "$RUNNER" = lando ] && grep -qE '^  node:' .lando.yml; then
            node_v=$(app ssh -s node -c 'node --version' 2>/dev/null | tail -1)
            npm_v=$(app ssh -s node -c 'npm --version' 2>/dev/null | tail -1)
            vite_needs=$(app ssh -s node -c 'cat /app/node_modules/vite/package.json' 2>/dev/null | jq -r '.engines.node // empty' 2>/dev/null)
            say "lando node service: node ${node_v:-?}, npm ${npm_v:-?}; vite needs node ${vite_needs:-? (vite not installed in the container)}"
        fi
    fi
fi

# ---------------------------------------------------------------- npm
if [ -n "$HAS_NPM" ]; then
    hdr "npm"
    say "on the Mac: npm $(npm --version 2>/dev/null), node $(node --version 2>/dev/null)"
    for setting in min-release-age ignore-scripts allow-git; do
        say ".npmrc $setting: $(grep -E "^$setting=" .npmrc 2>/dev/null || echo MISSING)"
    done
    say "package-lock.json committed: $(committed package-lock.json); lockfileVersion $(jq -r '.lockfileVersion' package-lock.json 2>/dev/null)"
    # npm audit reads the lock file, so it works without node_modules.
    capture npm audit --json
    if json_ok '.metadata.vulnerabilities'; then
        say "audit of package-lock.json: $(printf '%s' "$OUT" | jq -c '.metadata.vulnerabilities')"
        if printf '%s' "$OUT" | jq -e '.vulnerabilities | length > 0' >/dev/null 2>&1; then
            say "vulnerable packages (severity, direct or not, affected range; npm's own fix):"
            printf '%s' "$OUT" | jq -r '.vulnerabilities[] | "\(.name) \(.severity), \(if .isDirect then "direct" else "indirect" end), affected \(.range); " + (.fixAvailable
                | if . == true then "fix within the package.json ranges"
                  elif . == false then "no fix released"
                  else "fix needs \(.name) \(.version)" + (if .isSemVerMajor then ": NEEDS A MAJOR" else "" end) end)' | indent
        fi
        printf '%s' "$OUT" | jq -r '[.vulnerabilities[] | .via[] | objects | [(.url | split("/") | last), "npm \(.name) \(.severity)"]] | unique[] | @tsv' >> "$VULNS" 2>/dev/null
    else
        cant "npm audit" "$ERR"
    fi
    if [ -z "$HAS_NODE_MODULES" ]; then
        if [ "$RUNNER" = lando ]; then
            cant "npm outdated" "node_modules isn't installed on the Mac (under lando it lives in the container)"
        else
            cant "npm outdated" "node_modules isn't installed on the Mac"
        fi
    else
        capture npm outdated --json
        if json_ok 'type == "object"'; then
            say "outdated (current, wanted, latest):"
            printf '%s' "$OUT" | jq -r 'to_entries[] | "\(.key) \(.value.current) \(.value.wanted) \(.value.latest)"' | indent
        else
            cant "npm outdated" "$ERR"
        fi
    fi
fi

# ---------------------------------------------------------------- python
if [ -n "$HAS_PY" ]; then
    hdr "python"
    if have uv; then
        UV_PATH=$(command -v uv)
        case "$UV_PATH" in
            /opt/homebrew/*|/usr/local/Cellar/*|/home/linuxbrew/*) UV_HOW="brew" ;;
            "$HOME"/.local/bin/*|"$HOME"/.cargo/bin/*) UV_HOW="Astral's installer: uv self update" ;;
            *) UV_HOW="installed some other way, at $UV_PATH" ;;
        esac
        UV_LATEST=$(cached $DAY $DAY uv-latest uv_latest) || UV_LATEST=""
        [ "$UV_HOW" = brew ] && UV_HOW=$(brew_how uv "$UV_LATEST")
        say "machine uv: $(uv --version | awk '{print $2}'); latest release: ${UV_LATEST:-COULD NOT CHECK} ($UV_HOW)"
    else
        cant "uv" "uv is not installed"
    fi
    UV_GLOBAL="${XDG_CONFIG_HOME:-$HOME/.config}/uv/uv.toml"
    UV_GLOBAL_EXCL=$(grep -E '^exclude-newer' "$UV_GLOBAL" 2>/dev/null | sed 's/^exclude-newer[ ]*=[ ]*//')
    say "exclude-newer, global ($UV_GLOBAL): ${UV_GLOBAL_EXCL:-none}"
    PY_EXCL=$( (awk '/^\[/ {inuv = ($0 == "[tool.uv]")} inuv && /^exclude-newer/' pyproject.toml 2>/dev/null; grep -E '^exclude-newer' uv.toml 2>/dev/null) | head -1 | sed 's/^exclude-newer[ ]*=[ ]*//')
    say "exclude-newer, in the project (so it applies in Docker and CI too): ${PY_EXCL:-none}"
    # The window to respect when finding the newest versions: the project's, else the global one.
    EXCL_DAYS=$(printf '%s' "${PY_EXCL:-$UV_GLOBAL_EXCL}" | sed -nE 's/.*"([0-9]+) days?".*/\1/p')
    EXCL_DAYS=${EXCL_DAYS:-0}
    REQ_PY=$(grep -E '^requires-python' pyproject.toml 2>/dev/null | sed -E 's/^requires-python[ ]*=[ ]*//')
    say ".python-version: $(cat .python-version 2>/dev/null || echo none); requires-python: ${REQ_PY:-none}"
    say "python versions still in support (cycle, end of life):"
    cached $DAY $DAY python-eol python_eol | indent
    for r in $(ls requirements*.txt 2>/dev/null); do
        say "$r: $(grep -cvE '^[[:space:]]*(#|$|-)' "$r") requirements, $(grep -cE '==' "$r") pinned with =="
    done
    if [ -f uv.lock ]; then
        say "uv.lock committed: $(committed uv.lock)"
        say "sources other than PyPI (from uv.lock):"
        awk '/^\[\[package\]\]/ {name=""} /^name = / {name=$3; gsub(/"/, "", name)} /^source = \{ (git|url) =/ {split($0, a, "\""); print name ": " $4 " " a[2]}' uv.lock | sed 's/=$//' | indent
        PROJ_NAME=$(grep -E '^name[ ]*=' pyproject.toml | head -1 | sed -E 's/.*=[ ]*"([^"]+)".*/\1/' | tr 'A-Z_.' 'a-z--')
        # Direct dependencies with their locked versions, from uv export's "# via" notes.
        if capture uv export --frozen --no-hashes --all-extras --all-groups --format requirements-txt --no-python-downloads; then
            printf '%s\n' "$OUT" | awk -v proj="$PROJ_NAME" '
                /^[A-Za-z0-9]/ { split($1, a, "=="); pkg=a[1]; ver=a[2]; next }
                /^[ ]+#/ { line=$0; sub(/^[ ]+#[ ]+(via[ ]+)?/, "", line); if (line == proj && pkg != "" && ver != "") print pkg "\t" ver }
            ' | sort -u > "$TMPD/pydirect"
            say "outdated direct dependencies (locked -> newest in its major; newest overall; both older than exclude-newer's $EXCL_DAYS days):"
            : > "$TMPD/pyout"; PYPI_FAILED=0
            while IFS="$(printf '\t')" read -r pkg ver; do
                prefix=$(major_prefix "$ver")
                if found=$(cached $DAY $DAY "pypi-$pkg-$prefix-$EXCL_DAYS" pypi_newest "$pkg" "$prefix" "$EXCL_DAYS"); then
                    inm=${found% *}; newest=${found#* }
                    [ "$inm" = none ] && inm=$ver
                    [ "$inm" = "$ver" ] && [ "$newest" = "$ver" ] && continue
                    major=""; ver_le "$newest" "$inm" || major="  MAJOR available"
                    say "$pkg $ver -> $inm; newest $newest$major" >> "$TMPD/pyout"
                else
                    PYPI_FAILED=$((PYPI_FAILED + 1))
                fi
            done < "$TMPD/pydirect"
            indent < "$TMPD/pyout"
            [ "$PYPI_FAILED" != 0 ] && cant "PyPI versions" "$PYPI_FAILED direct dependencies got no answer from pypi.org"
        else
            cant "direct dependencies" "$ERR"
        fi
        capture uv audit --frozen --output-format json --preview-features audit-command,json-output --no-python-downloads
        if json_ok '.summary'; then
            say "audit of uv.lock: $(printf '%s' "$OUT" | jq -r '.summary | "\(.audited_packages) packages, \(.vulnerabilities) advisories"')"
            say "vulnerable packages (advisories and GitHub's severities; the version that fixes them all; newest in its major):"
            printf '%s' "$OUT" | jq -r '
                def v: [scan("[0-9]+") | tonumber];
                .vulnerabilities | group_by(.dependency.name + " " + .dependency.version)[]
                | (map(.fix_versions | map(select(test("^[0-9]"))) | sort_by(v) | first)) as $mins
                | [.[0].dependency.name, .[0].dependency.version, (length | tostring),
                   ($mins | map(select(. != null)) | sort_by(v) | last // "none"),
                   ($mins | map(select(. == null)) | length | tostring)] | @tsv' > "$TMPD/pyvulns"
            while IFS="$(printf '\t')" read -r pkg ver count needs nofix; do
                prefix=$(major_prefix "$ver")
                inm=$(cached $DAY $DAY "pypi-$pkg-$prefix-$EXCL_DAYS" pypi_newest "$pkg" "$prefix" "$EXCL_DAYS") || inm="? ?"
                newest=${inm#* }; inm=${inm% *}
                sev=$(cached $DAY $DAY "pip-severities-$pkg-$ver" gh_severities pip "$pkg" "$ver") || sev="severities COULD NOT CHECK"
                say "$pkg $ver: $count ($sev); $(fix_sentence "$needs" "$nofix" "$prefix" "$inm" "$newest" PyPI)"
            done < "$TMPD/pyvulns" | indent
            printf '%s' "$OUT" | jq -r '.vulnerabilities[] | [(((.aliases // []) + [.id]) | map(select(startswith("CVE-"))) | first) // (((.aliases // []) + [.id]) | map(select(startswith("GHSA-"))) | first) // .id, "python \(.dependency.name)"] | @tsv' >> "$VULNS"
        else
            cant "uv audit" "$ERR"
        fi
    elif [ -f poetry.lock ]; then
        cant "python dependencies" "poetry.lock: this script doesn't cover Poetry yet"
    else
        cant "python dependencies" "no lock file, so nothing pins what gets installed and there is nothing to audit"
    fi
fi

# ---------------------------------------------------------------- swift
if [ -n "$HAS_SWIFT" ]; then
    hdr "swift"
    if have xcodebuild; then
        say "machine: $(xcodebuild -version 2>/dev/null | tr '\n' ' '); $(swift --version 2>/dev/null | grep -oE 'Swift version [0-9.]+' | head -1)"
    else
        cant "xcode" "xcodebuild is not installed"
    fi
    if [ -f project.yml ]; then
        say "project.yml (XcodeGen): deployment targets, Swift language version, packages:"
        grep -nE '^[ ]+(macOS|iOS|tvOS|watchOS|visionOS):|SWIFT_VERSION|MACOSX_DEPLOYMENT_TARGET|^[ ]+(url|path|from|exactVersion|minorVersion|majorVersion|branch|revision):' project.yml | indent
    fi
    SWIFT_MANIFESTS=$(project_files Package.swift | grep -vE '(^|/)(build|\.build)/')
    for m in $SWIFT_MANIFESTS; do
        say "$m: $(head -1 "$m")"
    done
    say "Package.resolved files (the lock files):"
    find . \( -path ./build -o -path ./.build -o -path ./.git -o -path '*/DerivedData' \) -prune -o -name Package.resolved -print 2>/dev/null | sed 's|^\./||' > "$TMPD/resolved"
    while read -r r; do
        if [ -z "$IS_GIT" ]; then say "$r: not a git repository"
        elif git ls-files --error-unmatch "$r" >/dev/null 2>&1; then say "$r: committed"
        elif git check-ignore -q "$r"; then say "$r: NOT committed (git-ignored)"
        else say "$r: NOT committed (untracked)"
        fi
    done < "$TMPD/resolved" | indent
    say "pinned packages (locked version; newest in its major; newest; swift advisories for the locked version):"
    : > "$TMPD/pins"
    while read -r r; do
        jq -r '(.pins // .object.pins // [])[] | [(.location // .repositoryURL), (.state.version // "-"), (.state.branch // "-"), (.state.revision // "-")] | map(if . == "" then "-" else . end) | @tsv' "$r" >> "$TMPD/pins" 2>/dev/null
    done < "$TMPD/resolved"
    sort -u "$TMPD/pins" | while IFS="$(printf '\t')" read -r loc ver branch rev; do
        [ "$ver" = - ] && ver=""; [ "$branch" = - ] && branch=""
        repo=$(printf '%s' "$loc" | sed -nE 's#^(https://|git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' | sed 's/\.git$//')
        if [ -z "$repo" ]; then say "$loc ${ver:-$branch}: not on GitHub, so not checked"; continue; fi
        if [ -z "$ver" ] && [ -n "$branch" ]; then say "$repo: pinned to branch $branch, not a version"; continue; fi
        if [ -z "$ver" ]; then say "$repo: pinned to revision $(printf '%s' "$rev" | cut -c1-12), not a version"; continue; fi
        prefix=$(major_prefix "${ver#v}")
        if tags=$(cached $DAY $DAY "swift-tags-$repo" swift_tags "$repo"); then
            inm=$(printf '%s\n' "$tags" | newest_tag "$prefix"); newest=$(printf '%s\n' "$tags" | newest_tag "")
        else
            inm="COULD NOT CHECK"; newest="COULD NOT CHECK"
        fi
        adv=$(cached $DAY $DAY "swift-advisories-$repo-$ver" swift_advisories "$repo" "$ver") || adv="COULD NOT CHECK"
        major=""; [ "$newest" != "COULD NOT CHECK" ] && ! ver_le "$newest" "$inm" && major="  MAJOR available"
        say "$repo $ver: newest in ${prefix}x $inm; newest $newest$major; advisories: $adv"
        [ "$adv" != none ] && [ "$adv" != "COULD NOT CHECK" ] && printf '%s\n' "$adv" | tr ',' '\n' | awk -v r="$repo" '{print $1 "\tswift " r " " $2}' >> "$VULNS"
    done | indent
    [ -s "$TMPD/resolved" ] || say "  (no Package.resolved, so nothing is pinned)"
    say "binary targets (prebuilt downloads; their bundled code is invisible to every advisory database):"
    for m in $SWIFT_MANIFESTS; do
        grep -nE 'url:[ ]*"https://github\.com/[^/]+/[^/]+/releases/download/' "$m" | while IFS= read -r line; do
            url=$(printf '%s' "$line" | sed -E 's/.*url:[ ]*"([^"]+)".*/\1/')
            repo=$(printf '%s' "$url" | sed -E 's#https://github\.com/([^/]+/[^/]+)/releases/download/.*#\1#')
            tag=$(printf '%s' "$url" | sed -E 's#.*/releases/download/([^/]+)/.*#\1#')
            n=${line%%:*}
            sum=$(sed -n "$n,$((n + 3))p" "$m" | grep -q 'checksum:' && echo "has a checksum" || echo "NO checksum")
            latest=$(cached $DAY $DAY "latest-release-$repo" latest_release "$repo") || latest="COULD NOT CHECK"
            say "$m:$n $repo $tag ($sum); latest release $latest"
        done
    done | indent
    if [ -n "$WORKFLOWS" ]; then
        say "workflow runners and Xcode selection:"
        # shellcheck disable=SC2086
        grep -HnE 'runs-on:[ ]*macos|xcode-select|xcode-version|DEVELOPER_DIR|setup-xcode' $WORKFLOWS | indent
    fi
fi

# ---------------------------------------------------------------- rust
if [ -n "$HAS_RUST" ]; then
    hdr "rust"
    if ! have cargo; then
        cant "rust checks" "cargo is not installed"
    elif ! capture cargo --version; then
        cant "rust checks" "cargo is installed but doesn't run: $ERR"
    else
        case "$(command -v rustc)" in
            */.cargo/bin/*) RUST_HOW="rustup: rustup update" ;;
            /opt/homebrew/*|/usr/local/*|/home/linuxbrew/*) RUST_HOW="brew" ;;
            *) RUST_HOW="installed at $(command -v rustc)" ;;
        esac
        RUST_LATEST=$(cached $DAY $DAY rust-stable rust_stable) || RUST_LATEST=""
        [ "$RUST_HOW" = brew ] && RUST_HOW=$(brew_how rust "$RUST_LATEST")
        say "machine rustc: $(rustc --version | awk '{print $2}'); latest stable: ${RUST_LATEST:-COULD NOT CHECK} ($RUST_HOW)"
        if AUDIT_VER=$(cargo audit --version 2>/dev/null); then
            say "cargo-audit: $(printf '%s' "$AUDIT_VER" | awk '{print $2}'); latest: $(cached $DAY $DAY crate-max-cargo-audit crate_max cargo-audit || echo COULD NOT CHECK)"
        else
            cant "cargo-audit" "cargo-audit is not installed"
        fi
        # Cargo's cooldown (min-publish-age), from Rust 1.100. Config files are read
        # from the project upwards, then from CARGO_HOME.
        CARGO_CFG_HOME="${CARGO_HOME:-$HOME/.cargo}"
        RUST_AGE_GLOBAL=$(grep -hE '^[[:space:]]*global-min-publish-age' "$CARGO_CFG_HOME/config.toml" "$CARGO_CFG_HOME/config" 2>/dev/null | head -1 | sed -E 's/.*=[ ]*//')
        RUST_AGE_PROJ=$(grep -hE '^[[:space:]]*global-min-publish-age' .cargo/config.toml .cargo/config 2>/dev/null | head -1 | sed -E 's/.*=[ ]*//')
        say "min-publish-age (needs Rust 1.100+): global ($CARGO_CFG_HOME/config.toml) ${RUST_AGE_GLOBAL:-none}; in the project (.cargo/config.toml, so CI gets it too) ${RUST_AGE_PROJ:-none}; CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE ${CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE:+set}${CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE:-not set}"
        # The window to respect when finding the newest versions, in days.
        RUST_AGE_DAYS=$(printf '%s' "${RUST_AGE_PROJ:-$RUST_AGE_GLOBAL}" | tr -d '"' | awk '{n=$1+0} $2 ~ /^week/ {n*=7} $2 ~ /^month/ {n*=30} $2 ~ /^(hour|minute|second)/ {n=0} {print n+0}')
        RUST_AGE_DAYS=${RUST_AGE_DAYS:-0}
        say "Cargo.toml: edition $(grep -E '^edition' Cargo.toml | head -1 | sed -E 's/.*=[ ]*//' | tr -d '"'); rust-version $(grep -E '^rust-version' Cargo.toml | head -1 | sed -E 's/.*=[ ]*//' | tr -d '"' | grep . || echo none)"
        TOOLCHAIN_FILE=$(ls rust-toolchain.toml rust-toolchain 2>/dev/null | head -1)
        if [ -n "$TOOLCHAIN_FILE" ]; then
            say "$TOOLCHAIN_FILE: $(grep -E 'channel|^[0-9a-z]' "$TOOLCHAIN_FILE" | head -1)"
        else
            say "rust-toolchain file: none"
        fi
        if [ -f Cargo.lock ]; then
            say "Cargo.lock committed: $(committed Cargo.lock)"
            say "crates from somewhere other than crates.io (from Cargo.lock):"
            awk '/^\[\[package\]\]/ {name=""; ver=""} /^name = / {name=$3} /^version = / {ver=$3} /^source = / && $3 !~ /crates\.io-index/ {print name " " ver " " $3}' Cargo.lock | tr -d '"' | indent
        else
            say "Cargo.lock: none"
        fi
        if [ -n "$WORKFLOWS" ]; then
            say "workflow Rust toolchain lines:"
            # shellcheck disable=SC2086
            grep -HnE 'rust-toolchain|toolchain:|rustup |setup-rust|rust-version|cargo (install|binstall)' $WORKFLOWS | indent
            for w in $WORKFLOWS; do
                grep -qE 'rust-toolchain|rustup |setup-rust' "$w" && continue
                # cargo in the workflow itself, or in a script of the repo's that it runs
                via=""
                grep -qE '(^|[^-])cargo ' "$w" && via="directly"
                for sc in $(grep -oE '(\./)?[A-Za-z0-9_./-]+\.sh' "$w" | sed 's|^\./||' | sort -u); do
                    [ -f "$sc" ] && grep -qE '(^|[^-])cargo ' "$sc" && via="${via:+$via and }via $sc"
                done
                [ -n "$via" ] && say "  $w runs cargo ($via) with no Rust setup step, so it builds with whatever Rust its runner image has"
            done
        fi
        # Direct dependencies, so the update lists can leave the transitive ones out.
        cargo metadata --no-deps --format-version 1 2>/dev/null | jq -r '.packages[].dependencies[].name' | sort -u > "$TMPD/rustdirect"
        if capture cargo update --dry-run --verbose; then
            ULOG="$TMPD/rustupdate"
            cat "$TMPD/err" > "$ULOG"
            say "cargo update --dry-run (routine: what Cargo.toml's ranges allow; nothing is written):"
            say "  $(grep -E '^[ ]*Locking' "$ULOG" | sed 's/^ *//')"
            say "  $(grep -cE '^[ ]*Updating [^ ]+ v' "$ULOG") to update, $(grep -cE '^[ ]*Adding ' "$ULOG") to add, $(grep -cE '^[ ]*Removing ' "$ULOG") to remove, $(grep -cE '^[ ]*Downgrading ' "$ULOG") to downgrade"
            # A short cooldown lets releases through that a careful project would still
            # wait for, so also count what is left when cargo waits a week.
            WAIT_CFG='registry.global-min-publish-age="7 days"'
            if [ "$RUST_AGE_DAYS" -lt 7 ] && grep -qE '^[ ]*Updating [^ ]+ v' "$ULOG" && ver_le 1.100.0 "$(rustc --version | awk '{print $2}')"; then
                if capture cargo update --dry-run --verbose --config "$WAIT_CFG"; then
                    WLOG="$TMPD/err"
                    say "  the same, if cargo waited a week: $(grep -cE '^[ ]*Updating [^ ]+ v' "$WLOG") to update, $(grep -cE '^[ ]*Adding ' "$WLOG") to add, $(grep -cE '^[ ]*Downgrading ' "$WLOG") to downgrade"
                else
                    cant "cargo update --dry-run with a week's wait" "$ERR"
                fi
            fi
            say "  new crates it would bring in:"
            grep -E '^[ ]*Adding ' "$ULOG" | sed 's/^ *Adding //' | indent | indent
            say "  direct dependencies it would update:"
            grep -E '^[ ]*(Updating [^ ]+ v|Downgrading )' "$ULOG" | sed -E 's/^ *(Updating|Downgrading) //' | awk 'NR == FNR {d[$1]; next} $1 in d' "$TMPD/rustdirect" - | indent | indent
            say "  direct dependencies with a newer release outside their range (a major):"
            grep -E '^[ ]*Unchanged .*available' "$ULOG" | sed -E 's/^ *Unchanged //' | awk 'NR == FNR {d[$1]; next} $1 in d' "$TMPD/rustdirect" - | indent | indent
        else
            cant "cargo update --dry-run" "$ERR"
        fi
        if [ -z "$AUDIT_VER" ]; then
            :
        elif [ ! -f Cargo.lock ]; then
            cant "cargo audit" "no Cargo.lock to audit"
        else
            capture cargo audit --json
            if json_ok '.vulnerabilities'; then
                say "audit of Cargo.lock: $(printf '%s' "$OUT" | jq -r '"\(.lockfile."dependency-count") crates, \(.vulnerabilities.count) advisories"')"
                say "vulnerable crates (advisories and GitHub's severities; the version that fixes them all; newest in its major):"
                printf '%s' "$OUT" | jq -r '
                    def v: [scan("[0-9]+") | tonumber];
                    .vulnerabilities.list | group_by(.package.name + " " + .package.version)[]
                    | .[0].package.version as $cur
                    | (map([.versions.patched[] | scan("[0-9]+\\.[0-9]+\\.[0-9]+")] | map(select(v > ($cur | v))) | sort_by(v) | first)) as $mins
                    | [.[0].package.name, $cur, (length | tostring),
                       ($mins | map(select(. != null)) | sort_by(v) | last // "none"),
                       ($mins | map(select(. == null)) | length | tostring)] | @tsv' > "$TMPD/rustvulns"
                while IFS="$(printf '\t')" read -r pkg ver count needs nofix; do
                    prefix=$(major_prefix "$ver")
                    inm=$(cached $DAY $DAY "crate-newest-$pkg-$prefix-$RUST_AGE_DAYS" crate_newest "$pkg" "$prefix" "$RUST_AGE_DAYS") || inm="? ?"
                    newest=${inm#* }; inm=${inm% *}
                    sev=$(cached $DAY $DAY "rust-severities-$pkg-$ver" gh_severities rust "$pkg" "$ver") || sev="severities COULD NOT CHECK"
                    say "$pkg $ver: $count ($sev); $(fix_sentence "$needs" "$nofix" "$prefix" "$inm" "$newest" crates.io)"
                done < "$TMPD/rustvulns" | indent
                printf '%s' "$OUT" | jq -r '.vulnerabilities.list[] | [((.advisory.aliases // []) | map(select(startswith("CVE-"))) | first) // ((.advisory.aliases // []) | map(select(startswith("GHSA-"))) | first) // .advisory.id, "rust \(.package.name) (\(.advisory.id))"] | @tsv' >> "$VULNS"
                say "warnings (no fix to apply: yanked versions in the lock, unmaintained or unsound crates):"
                printf '%s' "$OUT" | jq -r '.warnings | to_entries[] | .value[] | "\(.kind) \(.package.name) \(.package.version)\(if .advisory then " (\(.advisory.id))" else "" end)"' | sort | indent
            else
                cant "cargo audit" "$ERR"
            fi
        fi
    fi
fi

# ---------------------------------------------------------------- go
if [ -n "$HAS_GO" ]; then
    hdr "go"
    if ! have go; then
        cant "go checks" "go is not installed"
    else
        LATEST_GO=$(cached $DAY $DAY go-latest latest_go)
        say "machine go: $(go version | awk '{print $3}'); latest release: ${LATEST_GO:-?}"
        if have govulncheck; then
            say "govulncheck x/vuln: $(go version -m "$(command -v govulncheck)" | awk '$1 == "mod" && $2 == "golang.org/x/vuln" {print $3}'); latest: $(cached $DAY $DAY xvuln-latest latest_xvuln || echo COULD NOT CHECK)"
        else
            cant "govulncheck" "govulncheck is not installed"
        fi
        GO_LINE=$(awk '$1 == "go" {print $2}' go.mod)
        TOOLCHAIN_LINE=$(awk '$1 == "toolchain" {print $2}' go.mod)
        say "go.mod: go ${GO_LINE:-?}; toolchain ${TOOLCHAIN_LINE:-none}"
        REQUIRES=$(go list -m all 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')
        say "modules required: $REQUIRES; replace/exclude lines: $(grep -cE '^(replace|exclude)[ (]' go.mod)"
        if [ "$REQUIRES" = 0 ]; then
            say "go.sum: not needed (no requirements)"
        else
            say "go.sum committed: $(committed go.sum)"
        fi
        say "go env: $(go env -json GOFLAGS GOSUMDB GONOSUMDB GOINSECURE GOPROXY GOPRIVATE | jq -r 'to_entries | map("\(.key)=\(.value)") | join(" ")')"
        if [ -n "$WORKFLOWS" ]; then
            say "workflow go-version lines:"
            # shellcheck disable=SC2086
            grep -HnE 'go-version' $WORKFLOWS | indent
            # shellcheck disable=SC2086
            if grep -qE 'go-version-file:[ ]*["'\'']?go\.mod' $WORKFLOWS; then
                say "  so CI builds with go.mod's ${TOOLCHAIN_LINE:-go$GO_LINE} (latest is ${LATEST_GO:-?})"
            fi
            say "workflow pinned go tools:"
            # shellcheck disable=SC2086
            grep -HnE 'go (run|install) [^ ]+@' $WORKFLOWS | indent
            # shellcheck disable=SC2086
            VERIFY=$(grep -l 'go mod verify' $WORKFLOWS 2>/dev/null | tr '\n' ' ')
            say "workflows that run go mod verify: ${VERIFY:-none}"
        fi
        say "outdated direct modules:"
        go list -u -m -f '{{if and .Update (not .Indirect)}}{{.Path}} {{.Version}} -> {{.Update.Version}}{{end}}' all 2>/dev/null | grep -v '^$' | indent
        # go list -u never crosses a major version: a new major is a new module
        # path, either the same one with /vN or somewhere else entirely.
        say "newer majors at a new module path (go list -u can't see these):"
        GO_PROXY=$(go env GOPROXY | sed 's/[,|].*//')
        : > "$TMPD/gomajors"
        case "$GO_PROXY" in
            http*)
                go list -m -f '{{if not (or .Indirect .Main)}}{{.Path}} {{.Version}}{{end}}' all 2>/dev/null | grep -v '^$' > "$TMPD/godirect"
                while read -r path version; do
                    case "$path" in golang.org/x/*|gopkg.in/*) continue ;; esac
                    case "$version" in *+incompatible) continue ;; esac
                    n=$(printf '%s' "$path" | sed -nE 's#.*/v([0-9]+)$#\1#p')
                    base=$path; [ -n "$n" ] && base=${path%/v*}
                    n=${n:-1}; best=""
                    while :; do
                        n=$((n + 1))
                        found=$(cached $DAY $DAY "go-newest-$base/v$n" go_major_at "$GO_PROXY" "$base/v$n") || { cant "newer majors of $path" "no usable answer for $base/v$n"; break; }
                        [ "$found" = none ] && break
                        case "$found" in *" v"*-*" ("*) found="$found, a pre-release" ;; esac
                        best=$found
                    done
                    [ -n "$best" ] && printf '%s %s -> %s\n' "$path" "$version" "$best" >> "$TMPD/gomajors"
                done < "$TMPD/godirect"
                indent < "$TMPD/gomajors" ;;
            *) say "  NOT CHECKED: GOPROXY is $GO_PROXY, so there is no proxy to ask" ;;
        esac
        say "direct modules their authors call deprecated:"
        go list -m -u -f '{{if and .Deprecated (not .Indirect)}}{{.Path}} {{.Version}}: {{.Deprecated}}{{end}}' all 2>/dev/null | grep -v '^$' | indent
        say "retracted versions in use:"
        go list -m -u -retracted all 2>/dev/null | grep '(retracted)' | indent
        if capture go vet ./...; then say "go vet: clean"; else say "go vet:"; printf '%s\n' "$OUT" "$(cat "$TMPD/err")" | grep -v '^$' | head -20 | indent; fi
        : > "$TMPD/goids"
        if have govulncheck; then
            capture govulncheck ./...
            if printf '%s' "$OUT" | grep -qE 'Symbol Results|No vulnerabilities found'; then
                say "govulncheck (source, with the machine's go):"
                printf '%s\n' "$OUT" | indent
                printf '%s\n' "$OUT" | grep -oE 'GO-[0-9]{4}-[0-9]+' >> "$TMPD/goids"
            else
                cant "govulncheck" "$ERR"
            fi
            # What actually ships: scan the latest release's binary, built with CI's Go.
            if [ -z "$ON_GITHUB" ]; then
                :
            elif capture gh release view --json tagName,assets; then
                REL_TAG=$(printf '%s' "$OUT" | jq -r .tagName)
                ASSET=$(printf '%s' "$OUT" | jq -r '.assets[].name' | grep -iE '(linux|darwin).*(amd64|arm64|x86_64)' | grep -viE '\.(sha256|sha512|txt|sig|pem|sbom|json|deb|rpm)$|checksums' | head -1)
                if [ -z "$ASSET" ]; then
                    say "latest release $REL_TAG: no binary asset to scan"
                elif gh release download "$REL_TAG" --pattern "$ASSET" -D "$TMPD/rel" >/dev/null 2>&1; then
                    BIN="$TMPD/rel/$ASSET"
                    case "$ASSET" in
                        *.tar.gz|*.tgz) mkdir -p "$TMPD/rel/x" && tar -xzf "$BIN" -C "$TMPD/rel/x" 2>/dev/null && BIN=$(find "$TMPD/rel/x" -type f -perm -u+x | head -1) ;;
                        *.zip) mkdir -p "$TMPD/rel/x" && unzip -q "$BIN" -d "$TMPD/rel/x" 2>/dev/null && BIN=$(find "$TMPD/rel/x" -type f -perm -u+x | head -1) ;;
                    esac
                    say "latest release $REL_TAG ($ASSET) was built with: $(go version -m "$BIN" 2>/dev/null | head -1 | awk '{print $2}')"
                    capture govulncheck -mode binary "$BIN"
                    if printf '%s' "$OUT" | grep -qE 'Symbol Results|No vulnerabilities found|affected by'; then
                        printf '%s\n' "$OUT" | grep -oE 'GO-[0-9]{4}-[0-9]+' | sort -u > "$TMPD/binids"
                        STRIPPED=""
                        go version -m "$BIN" 2>/dev/null | grep -qE -- '-ldflags=.*(^|[" =])-s([" ]|$)' && STRIPPED=1
                        BIN_OS=$(go version -m "$BIN" 2>/dev/null | sed -nE 's/^[[:space:]]*build[[:space:]]+GOOS=//p')
                        BIN_ARCH=$(go version -m "$BIN" 2>/dev/null | sed -nE 's/^[[:space:]]*build[[:space:]]+GOARCH=//p')
                        if [ -n "$STRIPPED" ] && [ -s "$TMPD/binids" ] && GOOS="$BIN_OS" GOARCH="$BIN_ARCH" go list -deps ./... > "$TMPD/godeps" 2>/dev/null; then
                            # Without symbols govulncheck lists everything wrong with that Go
                            # version, so keep only what is in packages the code includes.
                            : > "$TMPD/binkeep"
                            while read -r id; do
                                pkgs=$(cached $WEEK $DAY "go-vuln-pkgs-$id" go_vuln_pkgs "$id") || pkgs=none
                                if [ "$pkgs" = none ] || printf '%s\n' $pkgs | grep -qxFf "$TMPD/godeps"; then echo "$id" >> "$TMPD/binkeep"; fi
                            done < "$TMPD/binids"
                            say "govulncheck of that binary: UNRELIABLE COUNT. It was built with -s, which removes the names govulncheck matches on, so it lists every advisory for that Go version ($(wc -l < "$TMPD/binids" | tr -d ' '))."
                            say "of those, in packages the current source includes (included is not the same as called): $(wc -l < "$TMPD/binkeep" | tr -d ' ')"
                            while read -r id; do
                                pkgs=$(cached $WEEK $DAY "go-vuln-pkgs-$id" go_vuln_pkgs "$id") || pkgs=""
                                printf '%s in %s\n' "$id" "$(printf '%s\n' $pkgs | grep -xFf "$TMPD/godeps" | tr '\n' ' ')"
                            done < "$TMPD/binkeep" | indent
                            cat "$TMPD/binkeep" >> "$TMPD/goids"
                        else
                            say "govulncheck of that binary:"
                            [ -n "$STRIPPED" ] && [ -s "$TMPD/binids" ] && say "  UNRELIABLE COUNT: built with -s, so this lists every advisory for that Go version, used or not"
                            printf '%s\n' "$OUT" | grep -E '^Vulnerability #|^Your code|No vulnerabilities found|Fixed in|Found in' | indent
                            cat "$TMPD/binids" >> "$TMPD/goids"
                        fi
                    else
                        cant "govulncheck of the release binary" "$ERR"
                    fi
                else
                    cant "release binary" "couldn't download $ASSET from $REL_TAG"
                fi
            else
                say "latest release: none (or: $ERR)"
            fi
        fi
        if [ -s "$TMPD/goids" ]; then
            say "severity of each GO id (GO id, GHSA, severity):"
            sort -u "$TMPD/goids" > "$TMPD/goids.u"
            while read -r id; do
                aliases=$(cached $WEEK $DAY "go-aliases-$id" go_aliases "$id") || { cant "aliases of $id" "no answer from vuln.go.dev"; continue; }
                ghsa=$(printf '%s\n' $aliases | grep '^GHSA-' | head -1)
                cve=$(printf '%s\n' $aliases | grep '^CVE-' | head -1)
                sev=""
                if [ -n "$ghsa" ]; then
                    sev=$(cached $DAY $DAY "ghsa-severity-$ghsa" ghsa_severity "$ghsa") || sev=""
                    [ "$sev" = none ] && sev=""
                fi
                if [ -z "$sev" ] && [ -n "$cve" ]; then
                    found=$(cached $DAY $DAY "cve-advisory-$cve" cve_advisory "$cve") || found=""
                    [ "$found" = none ] && found=""
                    [ -n "$found" ] && ghsa=${found% *} && sev=${found#* }
                fi
                say "  $id ${ghsa:-no GHSA} ${sev:-not in the GitHub advisory database}"
                kevid=${cve:-$ghsa}
                [ -n "$kevid" ] && printf '%s\tgo %s %s\n' "$kevid" "$id" "${sev:-unknown}" >> "$VULNS"
            done < "$TMPD/goids.u"
        fi
    fi
fi

# ---------------------------------------------------------------- exploitation
# CISA's KEV catalogue lists vulnerabilities known to be exploited in the
# wild; FIRST's EPSS gives the chance of exploitation in the next 30 days.
# Both are keyed by CVE, so GHSA ids are resolved to CVEs first.
if [ -s "$VULNS" ]; then
    hdr "exploitation (CISA KEV: exploited in the wild; FIRST EPSS: chance of exploitation in 30 days)"
    sort -u "$VULNS" > "$TMPD/v.u"
    : > "$TMPD/v.cve"; : > "$TMPD/v.nocve"
    while IFS="$(printf '\t')" read -r vid label; do
        case "$vid" in
            CVE-*) printf '%s\t%s\n' "$vid" "$label" >> "$TMPD/v.cve" ;;
            GHSA-*)
                # Repository-level advisories aren't in the global database (404): no CVE to find.
                c=$(cached $WEEK $DAY "ghsa-cve-$vid" ghsa_cve "$vid") || c=""
                case "$c" in CVE-*) ;; *) c="" ;; esac
                if [ -n "$c" ]; then printf '%s\t%s (%s)\n' "$c" "$label" "$vid" >> "$TMPD/v.cve"
                else printf '%s %s\n' "$vid" "$label" >> "$TMPD/v.nocve"; fi ;;
            *) printf '%s %s\n' "$vid" "$label" >> "$TMPD/v.nocve" ;;
        esac
    done < "$TMPD/v.u"
    # The KEV catalogue is one 2 MB file: cache the file itself, for half a day.
    KEV="${CACHE_DIR:-$TMPD}/kev.json"
    if [ -n "$FRESH" ] || [ -z "$(find "$KEV" -mmin -$HALF_DAY 2>/dev/null)" ]; then
        if curl -sf https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json -o "$TMPD/kev.json" && jq -e .vulnerabilities "$TMPD/kev.json" >/dev/null 2>&1; then
            mv "$TMPD/kev.json" "$KEV"
        else
            cant "CISA KEV catalogue" "couldn't download it"
            KEV="$TMPD/kev-empty.json"
            echo '{"vulnerabilities":[]}' > "$KEV"
        fi
    fi
    # EPSS scores are cached per CVE for half a day; the rest are asked for
    # together, up to 100 CVEs a call.
    cut -f1 "$TMPD/v.cve" | sort -u > "$TMPD/cves"
    : > "$TMPD/epss"; : > "$TMPD/cves.miss"
    while read -r cve; do
        f="$CACHE_DIR/epss-$cve"
        if [ -z "$FRESH" ] && [ -n "$CACHE_DIR" ] && [ -n "$(find "$f" -mmin -$HALF_DAY 2>/dev/null)" ]; then
            cat "$f" >> "$TMPD/epss"
        else
            echo "$cve" >> "$TMPD/cves.miss"
        fi
    done < "$TMPD/cves"
    split -l 100 "$TMPD/cves.miss" "$TMPD/cvechunk."
    for chunk in "$TMPD"/cvechunk.*; do
        [ -s "$chunk" ] || continue
        if curl -sf "https://api.first.org/data/v1/epss?cve=$(paste -sd, "$chunk")" -o "$TMPD/epss.json" && jq -e '.status == "OK"' "$TMPD/epss.json" >/dev/null 2>&1; then
            jq -r '.data[] | "\(.cve)\t\(.epss)\t\(.percentile)"' "$TMPD/epss.json" > "$TMPD/epss.new"
            cat "$TMPD/epss.new" >> "$TMPD/epss"
            if [ -n "$CACHE_DIR" ]; then
                while IFS= read -r line; do printf '%s\n' "$line" > "$CACHE_DIR/epss-${line%%	*}"; done < "$TMPD/epss.new"
            fi
        else
            cant "EPSS scores" "no usable answer from api.first.org for $(wc -l < "$chunk" | tr -d ' ') CVEs"
        fi
    done
    # One line per CVE: epss, cve, kev note, labels; known-exploited first, then by EPSS.
    while read -r cve; do
        epss=$(awk -F'\t' -v c="$cve" '$1 == c {printf "%.3f", $2}' "$TMPD/epss")
        kev=$(jq -r --arg c "$cve" '.vulnerabilities[] | select(.cveID == $c) | "KNOWN EXPLOITED (added \(.dateAdded), ransomware: \(.knownRansomwareCampaignUse))"' "$KEV")
        labels=$(awk -F'\t' -v c="$cve" '$1 == c {print $2}' "$TMPD/v.cve" | paste -sd ';' - | sed 's/;/; /g')
        printf '%s\t%s\t%s\t%s\n' "$([ -n "$kev" ] && echo 1 || echo 0)" "${epss:-0.000}" "$cve" "${kev:+$kev; }EPSS ${epss:-not scored}: $labels"
    done < "$TMPD/cves" | sort -t "$(printf '\t')" -k1,1r -k2,2gr > "$TMPD/ranked"
    KEV_HITS=$(awk -F'\t' '$1 == 1' "$TMPD/ranked" | wc -l | tr -d ' ')
    say "CVEs: $(wc -l < "$TMPD/cves" | tr -d ' '); in the KEV catalogue: $KEV_HITS"
    say "known exploited, then the 10 highest EPSS:"
    awk -F'\t' '$1 == 1 || n++ < 10 {print $3 "  " $4}' "$TMPD/ranked" | indent
    REST=$(awk -F'\t' '$1 == 0' "$TMPD/ranked" | tail -n +11 | wc -l | tr -d ' ')
    [ "$REST" != 0 ] && say "  ...and $REST more, each with EPSS at or below $(awk -F'\t' '$1 == 0' "$TMPD/ranked" | sed -n 11p | cut -f2)"
    if [ -s "$TMPD/v.nocve" ]; then
        say "no CVE, so no KEV or EPSS lookup:"
        indent < "$TMPD/v.nocve"
    fi
fi

# ---------------------------------------------------------------- tags and changelog
hdr "tags and changelog"
TAGS=""
[ -n "$IS_GIT" ] && TAGS=$(git tag --sort=-v:refname | head -5)
if [ -z "$IS_GIT" ]; then
    say "tags: not a git repository"
elif [ -n "$TAGS" ]; then
    say "newest tags: $(printf '%s' "$TAGS" | tr '\n' ' ')"
    say "commits since $(printf '%s\n' "$TAGS" | head -1): $(git rev-list --count "$(printf '%s\n' "$TAGS" | head -1)..HEAD" 2>/dev/null)"
else
    say "newest tags: none"
fi
if [ -f CHANGELOG.md ]; then
    for t in $TAGS; do
        if grep -qF "${t#v}" CHANGELOG.md; then say "  $t in CHANGELOG: yes"; else say "  $t in CHANGELOG: NO"; fi
    done
else
    say "CHANGELOG.md: none"
fi

# ---------------------------------------------------------------- summary
hdr "summary"
if [ -z "$CACHE_DIR" ]; then say "lookup cache: none (couldn't create the folder)"
elif [ -n "$FRESH" ]; then say "lookup cache: $CACHE_DIR (ignored this run: --fresh)"
else say "lookup cache: $CACHE_DIR (--fresh ignores it)"
fi
if [ "$FAILED" = 0 ]; then
    say "every check ran"
else
    say "$FAILED check(s) COULD NOT RUN. None of these is a clean result: each is a finding of its own."
    printf '%s' "$FAILED_LIST"
fi
