# Composer playbook (PHP, Laravel)

Loaded for a project with a `composer.json`. A Laravel app usually has a `package.json` too, so load the npm playbook alongside this one.

This playbook is about Composer itself, the packages and the framework. The PHP version is the developer's choice: never push for a PHP upgrade. If the app's PHP is out of security support (`curl -s 'https://www.php.net/releases/active.php' | jq -c '[.[] | keys[]]'` lists the supported branches), one plain line in the report is enough.

**Never read `auth.json`** (in the project, or in `~/.composer/`). It holds credentials for paid packages such as Flux. Composer uses it by itself; you never need to open, print or grep it.

## How the app runs

Composer, artisan and the tests run wherever the app runs, never with the Mac's own PHP: Composer resolves versions against the PHP it runs under, so a Mac with a different PHP picks the wrong ones.

- **`compose.dev.yml` present: bothy** (https://github.com/ohnotnow/bothy). Use `bothy composer ...`, `bothy test --compact`, `bothy assets`. A project with both `compose.dev.yml` and `.lando.yml` is mid-migration: use bothy.
- **Only `.lando.yml`: lando.** Ask first: "This project looks like it's on lando rather than bothy. Is that right?" If it is, recommend moving it to bothy as its own job, after the chores (the `bothy-lando-migrate` skill does it, if installed): lando's recipe defaults (Node, database) are usually old, and several findings, such as an old `node` service or a PHP mismatch with the image, are better fixed by the move than patched. If it stays on lando, use `lando composer ...` and `lando artisan test`.
- **Neither:** stop and ask how the app runs (Herd, Sail, PHP on the Mac...).

The commands below are written for bothy. Under lando use `lando composer ...` and `lando artisan ...`; the test and database-reset commands are whatever the `tooling:` section of `.lando.yml` defines (often `lando test` and `lando mfs`).

**Never start or stop a stack yourself.** Check it is up: `bothy ls` or `lando list` (`lando info` prints the app's config even when it is stopped, so it doesn't tell you). If it is down, ask the user to start it in their own terminal, not with `!`: starting takes minutes and may ask for a password. Never wipe or reseed the database (`bothy mfs`, `lando mfs`, `migrate:fresh` and friends).

**bothy and lando fight over ports 80 and 443.** Both run a proxy that needs them. Before asking for a start, check whether the other kind is running (`bothy ls`, `lando list`). If it is, ask the user to stop that one first: `bothy poweroff` before `lando start`, or `lando poweroff` before `bothy start`. bothy fails fast and says the ports are taken; lando tries to work round it, which gets confusing.

## Machine check

None for this playbook: Composer and PHP come from the app's container. If the user also runs Composer on the Mac, `composer --version` should be 2.11.2 or later (the version that brought the cooldown policy).

## Checks

- Composer in the container: `bothy composer --version 2>&1 | rg '^Composer'` (PHP's own version lines come first). Below 2.11.2 the cooldown setting does nothing. That version comes from the app's base image, not the app, so it is one line in the report, not something to fix here.
- **The cooldown.** `bothy composer config --list | rg cooldown` should show `[policy.cooldown.period]`. If it is missing, make "add the cooldown" a finding. It goes in the project's own `composer.json`, so it also applies in the container and in CI, which never see the user's Mac settings:

  ```json
  "config": {
      "policy": {
          "cooldown": { "period": "1 day" }
      }
  }
  ```

  When offering it, explain the escape hatch for an urgent fix that can't wait a day: add `--no-cooldown` to that one require or update run, for example `bothy composer update vendor/package --no-cooldown`. It skips only the cooldown, and advisory and malware blocking still apply. (`--no-blocking` turns all of those off: don't suggest it.)

  The Flux Pro repository (composer.fluxui.dev) publishes no release times, so with the cooldown on, any Composer command that resolves the whole package set fails on `livewire/flux-pro` ("has no published-time"). That is why the outdated check below passes `--cooldown-period=0`, and why routine bumps name their packages.
- vulnerabilities: `bothy composer audit --locked --format=json`. `--locked` audits what `composer.lock` commits, whether or not `vendor/` is installed; without it, a stack with no `vendor/` answers "No installed packages found". The fact sheet turns this into one line per vulnerable package: the version that fixes all its advisories (the top of the affected range the locked version is in) against the newest release in its major on Packagist. "within the major" is a routine bump; "NEEDS A MAJOR" goes to "Raise, don't bump". An advisory whose range ends `<=X` names no fixed version: if a newer release than X exists, check its changelog before calling it fixed. Packages from a private repository (Flux) aren't on Packagist, so their newest versions show as COULD NOT CHECK.
- outdated packages, the ones the app pulls in included: `bothy composer outdated --locked --cooldown-period=0 --format=json` (the JSON key is `locked`). Add `--direct` for only the app's own requirements, `--major-only` for the ones with a new major version.
- `composer.lock` is committed: `git ls-files composer.lock`
- If there is a Dockerfile that copies the project folder, `.dockerignore` excludes `auth.json` (`rg -n 'auth.json' .dockerignore`, without opening `auth.json` itself). If not, it is a finding: a build from the developer's folder would put the Flux credentials in the image.
- **Under lando: the `node` service.** Lando's Laravel recipe can run a very old Node. Compare `lando ssh -s node -c "node --version"` with what Vite needs (`jq .engines node_modules/vite/package.json`). Too old is a finding: lando can't build the frontend, and an old npm ignores `.npmrc` settings such as `min-release-age`. How the frontend should build under lando isn't settled yet, so raise it as a question.
- `config.allow-plugins` in `composer.json` lists each plugin by name, set to true or false. A bare `"allow-plugins": true` lets any package run plugin code: raise it.
- **Dependabot and private repositories.** Every private repository in `composer.json`'s `repositories` (such as Flux's, `https://composer.fluxui.dev`) needs a matching entry in `.github/dependabot.yml`. Without one, every Dependabot Composer run fails with "Dependabot can't authenticate to a private package registry". No PR and no alert says so; the only sign is that Dependabot has never opened a Composer PR (see the main skill's Dependabot section). The fix, with the credentials stored as Dependabot secrets (Settings → Secrets and variables → Dependabot, at repository or organisation level; Actions secrets don't count). Ask the user what their secrets are called:

  ```yaml
  registries:
    flux:
      type: composer-repository
      url: https://composer.fluxui.dev
      username: ${{secrets.FLUX_USERNAME}}
      password: ${{secrets.FLUX_LICENSE_KEY}}

  updates:
    - package-ecosystem: "composer"
      registries:
        - flux
  ```

  GitHub's docs only show a secret for the password. A secret for the username too seemed to work on the first run (December 2026), but check the next update job in the Dependabot log after the change ships.

## Raise, don't bump (Composer additions)

On top of the main skill's list:

- **A new major of `laravel/framework`.** Hand over to the `laravel-upgrade` skill if it is installed; otherwise do the main skill's major-version homework.
- **A new major of `livewire/livewire` or `livewire/flux`.**
- **A version constraint that blocks an update** (a pin like `"1.2.3"` or `"~1.2.0"` where the rest of the file uses `^`).
- **A `repositories` entry** pointing anywhere other than Packagist and the Flux repository.

## Applying routine bumps

On the chores branch:

1. Update the packages. These commands change the lock files, so list them and ask "Is it OK if I run these?" before running any of them:
   - `bothy composer update <package> <package>...`, naming each outdated package. This stays within the constraints in `composer.json`, so no majors. Never a bare `bothy composer update`: under the cooldown it fails on flux-pro.
   - Only when Flux has an update: `bothy composer update livewire/flux livewire/flux-pro --no-cooldown`.
   - The frontend: `npm update <package> <package>...`, naming each package `npm outdated` lists.

   If the user says yes but a hook or permission rule blocks a command, don't look for another way to run it: hand the commands over, each starting with `cd <project> &&`, and wait. Then check the lock file diff for what actually moved. A package that didn't move is one line in the report, not a question, when the reason is the cooldown (released less than a day ago) or another package's pin (`bothy composer why-not <package> <version>` says which).

   If the app uses Laravel Boost, `composer.json`'s `post-update-cmd` runs `boost:update`, which rewrites Boost's own parts of `CLAUDE.md` and `AGENTS.md` and its skills under `.claude/` and `.agents/`. That is expected: commit them with the dependency bumps.
2. Rebuild the frontend before the tests: `bothy assets` (see the npm playbook). Laravel's tests fail, or pass for the wrong reason, when Vite's build is missing or stale.
3. `bothy test --compact`. The tests must pass.
4. `bothy composer audit` again, to confirm it comes back clean.
5. The browser check below, second pass.

## Browser check

A quick look that the app still works, not a full UI test (that's the developer's job). Load the `playwright-cli` and `playwright-cli-quirks` skills first.

- Pages: every GET route without a parameter, from `bothy artisan route:list --method=GET --json`. Skip routes with `{...}` in the URI unless the seeded data makes one easy to fill in.
- Log in with the seeded admin account (look in `database/seeders/`, usually `TestDataSeeder`). Use whatever data is there: never reseed.
- Before the first pass, check `vendor/` is installed (the fact sheet's `vendor/ installed` line). Without it artisan can't run, and neither can the tests or any bump's verification: ask the developer whether they'd like to run `composer install` themselves (through bothy or lando) or skip verification this run.
- Then check there is data to log in with: `bothy artisan migrate:status` (it says "Migration table not found" on an empty database), then that the admin exists, e.g. `bothy artisan tinker --execute 'echo App\Models\User::where("username", "<admin username from the seeder>")->exists() ? "yes" : "no";'`. If either is missing (a wiped Docker volume is the usual reason), say so and ask the developer whether they'd like to run `bothy mfs` themselves or skip the browser check this run. Never migrate or seed it yourself.
- For each page, note the HTTP status, whether it shows a Laravel error page, and any browser console errors.
- Run it twice: once during the read-only checks, before any change, and again after the bumps. Report only the difference ("same as before", or "these two pages broke"), so a problem that was already there isn't blamed on the bumps.
