# Rust playbook

Loaded for a project with a `Cargo.toml`. Written from two Mac desktop apps and a Laravel for Rust web app. For an app that depends on `laravel-rust`, load `laravel-rust.md` too: it changes which commands you may run. Workspaces with many member crates haven't been met yet: they should work, but check the fact sheet's lists against `cargo tree` the first time.

## Machine check

- **rustc** against the latest stable (the fact sheet's `machine rustc:` line, which also says how it was installed). Cargo's resolver caps versions by the local rustc ("Locking ... to highest Rust 1.99.0 compatible versions"), so an old Mac Rust quietly holds bumps back. And `min-publish-age` (below) only works from Rust 1.100: on an older Cargo the setting does nothing. If it's behind, stop and ask the user to update it with the command the fact sheet names (`rustup update`, or for Homebrew see "Before the projects" in the main skill).
- **cargo-audit** against its latest release on crates.io. It fetches the advisory database fresh on every run, but an old cargo-audit can fail to read newer advisories. Mention it, and ask before reinstalling it.

## Supply-chain settings

Cargo has a cooldown from Rust 1.100: `[registry] global-min-publish-age = "7 days"` (or "1 day"). The resolver then ignores versions published more recently than that. An ordinary build uses `Cargo.lock` as it is, whatever the setting says.

**A plain `cargo update` chooses every version again, so it can also move crates backwards:** anything in the lock that is newer than the cooldown allows gets a `Downgrading` line. If the update offers little else, don't take it. Put `Cargo.lock` back (`git show HEAD:Cargo.lock > Cargo.lock`) and say when the newer versions will be old enough. This is likely in a project that was updated within the last week.

**Choose the length to match what the project already does:** its Dependabot `cooldown`, its `.npmrc`, or a check of its own (one app has a script that refuses to package any crate under a week old). If the project has its own check, run it after every `cargo update`. It may count days differently from cargo, and it prints the `cargo update --precise` lines that satisfy it.

- **Global**, for the developer's own machine: `~/.cargo/config.toml`.
- **In the project**, so CI and Docker builds get it too: `.cargo/config.toml` at the top of the repo. Projects sometimes git-ignore a local override file next to it (`config.local.toml`): the shared setting belongs in the committed one.
- **An urgent fix that can't wait:** `CARGO_RESOLVER_INCOMPATIBLE_PUBLISH_AGE=allow cargo update -p <crate> --precise <version>` for that one run. Bypassing a cooldown is the developer's call (see KEV/EPSS in the main skill).

If neither is set, raise it once per run, not once per project. Cargo has no setting that stops dependency build scripts (`build.rs`) and proc macros from running code at build time, so a cooldown is the main defence there is.

## Checks

- **Cargo.lock committed.** For an application, always. For a library it's the developer's call: Cargo dropped its advice against committing it in 2023.
- **Crates from git or another registry** (the fact sheet lists any): they skip crates.io's checks and the cooldown. Raise each one.
- **Which Rust CI builds with.** A workflow that runs cargo (directly, or through a script the fact sheet follows) with no Rust setup step builds with whatever Rust the runner image happens to have, and that changes under you when the image is updated. Suggest `dtolnay/rust-toolchain@<sha>` with `toolchain: stable`, or the project's `rust-version`, pinned by SHA like any other action. A `rust-toolchain.toml` pins it for everyone, locally too: that is a decision for the developer.
- **CI runs the tests before a release.** A release workflow that only builds and packages is a finding if the project has tests.
- **The version is in the code too.** Tags may have no `v` (`0.3.4`), and some workflows refuse a tag that doesn't match `version` in `Cargo.toml`. Look at the last few tags and the workflow before suggesting one. Changing `version` changes `Cargo.lock` as well: `cargo update --workspace` updates only that.
- **`rust-version` and edition** (in `Cargo.toml`). Report them, don't change them. Raising `rust-version` drops older compilers for anyone building the project.

## What counts as routine

Everything in the fact sheet's `cargo update --dry-run` block: versions that `Cargo.toml`'s ranges already allow. If the project has no cooldown of a week, the sheet also counts what would be left if cargo waited one. **Quote that number, not the bigger one,** when you plan to add a cooldown: in one project 46 updates became none. Two things in it are raised, not done quietly:

- **New crates it would bring in.** A routine update can add crates the project never had, sometimes large ones (a C crypto library with its own build, say). List them when you present the routine batch.
- **Direct dependencies with a release outside their range** need a `Cargo.toml` edit and are a major upgrade: "Raise, don't bump" in the main skill. Below 1.0 the middle number is the major one, so 0.40 to 0.41 counts. Read the changelog before deciding how much that matters: it is often small, and sometimes holds the security fixes.

## A crate that looks odd

Look up any crate you don't recognise, or whose version makes a strange jump, before it goes in:

- `https://crates.io/api/v1/crates/<name>` (send a User-Agent that names the tool, never the user) gives its age, repository, downloads, and who published each version. `/owners` lists who can publish.
- **A jump such as 0.1.52 to 3.7.3** can be a hijack or a genuine handover. Check that the new publisher is an owner, that the repository is the real project, and that the project's own release notes mention it. Either way, leave a release that new until it is past the cooldown.
- **A young crate with several releases a week** isn't suspicious in itself, but give it the longest cooldown the project uses, and mention it if it handles network data.
- **Is it even built here?** Cargo.lock lists crates for every platform. `cargo tree -i <name>` prints nothing if the crate isn't used on this one. Many warnings in a Mac app are for Linux-only crates.

## Vulnerabilities and warnings

- **Vulnerabilities:** the fact sheet's fix lines say whether the fix is within the major (routine: `cargo update -p <crate>`) or needs a major. RustSec ids that have no CVE get no KEV or EPSS score; GitHub's database often doesn't have them either, so the severity may read "not in the GitHub database". Read the advisory (`https://rustsec.org/advisories/<id>`) to judge it.
- **Yanked versions in Cargo.lock:** the publisher pulled that release, usually for a reason. If a newer version is in the routine list, the update fixes it. Otherwise raise it.
- **Unmaintained and unsound crates:** there is nothing to bump. Report them in one line per crate, and only raise one the project calls directly (it's in `Cargo.toml`) or that handles untrusted input. Deep transitive ones are for the project's notes.

## Applying routine bumps

1. Show the developer the routine list (and any new crates), and ask first.
2. `cargo update` for the lot, or `cargo update -p <crate>` for one.
3. `git diff Cargo.lock` to see what actually moved.
4. Build and test with the project's own commands (a `Makefile`, a script, or the commands its CI workflow runs). Run `cargo clippy` too if the CI does. A build that fails before reaching the project's own code is often a missing tool, not the update: look in the README first (an app using gpui needs Apple's Metal toolchain, or a feature flag that avoids it).
5. Run the fact sheet again (or `cargo audit`) to confirm the advisories have gone.
6. **Desktop apps: ask the user to open it.** Tests don't show whether a window draws properly or a button works. Give the command to run it and a short list of what to try, and hold the merge until they have. If no crate or code changed, there is nothing to try.

## Release binaries

`cargo audit bin <binary>` can audit a shipped binary, as the Go playbook does with govulncheck, but it only sees the full dependency list if the binary was built with `cargo auditable build`. Not yet tried here: mention it if a project ships binaries, don't add it unasked.
