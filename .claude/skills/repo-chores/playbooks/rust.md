# Rust playbook

Loaded for a project with a `Cargo.toml`. Written from one desktop app and one freshly generated web app scaffold. Workspaces with many member crates haven't been met yet: they should work, but check the fact sheet's lists against `cargo tree` the first time.

## Machine check

- **rustc** against the latest stable (the fact sheet's `machine rustc:` line, which also says how it was installed). Cargo's resolver caps versions by the local rustc ("Locking ... to highest Rust 1.99.0 compatible versions"), so an old Mac Rust quietly holds bumps back. And `min-publish-age` (below) only works from Rust 1.100: on an older Cargo the setting does nothing. If it's behind, stop and ask the user to update it with the command the fact sheet names (`rustup update`, or for Homebrew see "Before the projects" in the main skill).
- **cargo-audit** against its latest release on crates.io. It fetches the advisory database fresh on every run, but an old cargo-audit can fail to read newer advisories. Mention it, and ask before reinstalling it.

## Supply-chain settings

Cargo has a cooldown from Rust 1.100: `[registry] global-min-publish-age = "7 days"` (or "1 day"). The resolver then ignores versions published more recently than that, unless they are already in `Cargo.lock`.

- **Global**, for the developer's own machine: `~/.cargo/config.toml`.
- **In the project**, so CI and Docker builds get it too: `.cargo/config.toml` at the top of the repo. Projects sometimes git-ignore a local override file next to it (`config.local.toml`): the shared setting belongs in the committed one.
- **An urgent fix that can't wait:** `CARGO_RESOLVER_INCOMPATIBLE_PUBLISH_AGE=allow cargo update -p <crate> --precise <version>` for that one run. Bypassing a cooldown is the developer's call (see KEV/EPSS in the main skill).

If neither is set, raise it once per run, not once per project. Cargo has no setting that stops dependency build scripts (`build.rs`) and proc macros from running code at build time, so a cooldown is the main defence there is.

## Checks

- **Cargo.lock committed.** For an application, always. For a library it's the developer's call: Cargo dropped its advice against committing it in 2023.
- **Crates from git or another registry** (the fact sheet lists any): they skip crates.io's checks and the cooldown. Raise each one.
- **Which Rust CI builds with.** A workflow that runs cargo (directly, or through a script the fact sheet follows) with no Rust setup step builds with whatever Rust the runner image happens to have, and that changes under you when the image is updated. Suggest `dtolnay/rust-toolchain@<sha>` with `toolchain: stable`, or the project's `rust-version`, pinned by SHA like any other action. A `rust-toolchain.toml` pins it for everyone, locally too: that is a decision for the developer.
- **`rust-version` and edition** (in `Cargo.toml`). Report them, don't change them. Raising `rust-version` drops older compilers for anyone building the project.

## What counts as routine

Everything in the fact sheet's `cargo update --dry-run` block: versions that `Cargo.toml`'s ranges already allow. Two things in it are raised, not done quietly:

- **New crates it would bring in.** A routine update can add crates the project never had, sometimes large ones (a C crypto library with its own build, say). List them when you present the routine batch.
- **Direct dependencies with a release outside their range** need a `Cargo.toml` edit and are a major upgrade: "Raise, don't bump" in the main skill.

## Vulnerabilities and warnings

- **Vulnerabilities:** the fact sheet's fix lines say whether the fix is within the major (routine: `cargo update -p <crate>`) or needs a major. RustSec ids that have no CVE get no KEV or EPSS score; GitHub's database often doesn't have them either, so the severity may read "not in the GitHub database". Read the advisory (`https://rustsec.org/advisories/<id>`) to judge it.
- **Yanked versions in Cargo.lock:** the publisher pulled that release, usually for a reason. If a newer version is in the routine list, the update fixes it. Otherwise raise it.
- **Unmaintained and unsound crates:** there is nothing to bump. Report them in one line per crate, and only raise one the project calls directly (it's in `Cargo.toml`) or that handles untrusted input. Deep transitive ones are for the project's notes.

## Applying routine bumps

1. Show the developer the routine list (and any new crates), and ask first.
2. `cargo update` for the lot, or `cargo update -p <crate>` for one.
3. `git diff Cargo.lock` to see what actually moved.
4. Build and test with the project's own commands (a `Makefile`, a script, or the commands its CI workflow runs). Run `cargo clippy` too if the CI does.
5. Run the fact sheet again (or `cargo audit`) to confirm the advisories have gone.

## Release binaries

`cargo audit bin <binary>` can audit a shipped binary, as the Go playbook does with govulncheck, but it only sees the full dependency list if the binary was built with `cargo auditable build`. Not yet tried here: mention it if a project ships binaries, don't add it unasked.
