# Laravel for Rust playbook

Loaded for a project whose `Cargo.toml` depends on `laravel-rust`, together with `rust.md` and `npm.md`. Where this one and `rust.md` differ on how to run something, this one wins. Written from one app in December 2026, on laravel-rust 0.4, before 1.0.

If the `laravel-rust-quirks` and `bothy` skills are installed, load them too.

## How the app runs

- **With a `compose.dev.yml`: through bothy.** Use `bothy cargo ...`, never bare `cargo`: it runs dependency code in a sandbox. `cargo test` and `cargo run` aren't available that way: use `bothy test`.
- **`bothy test` needs the stack up**, and so do the app's own commands. `bothy ls` shows whether it is. Starting it is the user's to do or agree to. The tests use a database of their own, not the user's development one.
- **The running site stays on the old build** until the user runs `bothy start` again (or has `bothy watch` running). Say so when you finish, or they will test the old code.
- **Without a `compose.dev.yml`,** ask how the app runs.

The fact sheet runs `cargo update --dry-run` and `cargo audit` itself. Both only read.

## The framework

Until 1.0, `laravel-rust` has been releasing about once a week, and each 0.x release is a major one with breaking changes.

- **Homework:** `docs/upgrade.md` in https://github.com/laravel/rust-framework. Read every section between the app's version and the target, oldest first. Each has a "What to search for" line: search `src/`, `database/` and `tests/` for all of them, and report what you found. The "Behavioral changes" lists matter too, because nothing in the code shows you those.
- **Don't chase every release.** If a bigger one is close (1.0 was announced for 4 January 2027), going straight to it saves doing the job twice. Let any new release get past the cooldown first.
- **A framework bump can bring in a lot.** 0.4 swapped its date library and added a C encryption library that is compiled during the build. List the new crates as `rust.md` says.

## Follow the skeleton

New apps are generated from https://github.com/laravel/rust, and some versions in it are held on purpose. Before raising one of these as outdated, look at the skeleton at the newest tag (`gh api -H 'Accept: application/vnd.github.raw' 'repos/laravel/rust/contents/package.json?ref=<tag>'`, and the same for `Cargo.toml`):

- `vite` (really `@voidzero-dev/vite-plus-core`), `vite-plus` and `nodemon` are exact versions
- `typescript` 5 and `@types/node` 22
- `mimalloc` 0.1

If the skeleton hasn't moved, the app needn't either: one line in the report. Dependabot will keep proposing them.

The skeleton also ships the skills in the app's `.agents/skills/`. They change with most releases, so compare them after a framework upgrade.

## Checks after a bump

What the skeleton's own CI runs, in bothy's form:

1. `bothy cargo fmt --check`
2. `bothy cargo clippy --all-targets -- -D warnings` (clippy is Rust's code checker, and here any warning is a failure)
3. `bothy test`
4. `npm run types:check`
5. `npm run check` (formatting and lint). It covers YAML files as well, so a `compose.dev.yml` added by hand can fail it. `npm run check:fix` puts that right.
6. `bothy assets` (the frontend build)
7. `bothy audit`

CI may only run on the default branch and on pull requests. Work on another branch can be failing without anyone knowing, so run all of them even when CI looks green.
