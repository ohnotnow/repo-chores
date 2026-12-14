# npm playbook (frontend builds)

Loaded for a project with a `package.json`. In a Laravel app these are usually build-only packages (`devDependencies`: Vite, Tailwind and friends), loaded alongside the composer playbook.

## Where npm runs

- **bothy:** npm runs on the Mac, in the project folder (`npm ...`); `bothy assets` runs the build.
- **lando:** not settled yet. See the composer playbook's check on lando's `node` service.
- **Anything else:** on the Mac, in the project folder.

## Machine check

- `npm --version` is 11.10.0 or later. Older npm ignores `min-release-age`. If it is behind, stop and ask the user to update it.
- `node --version`. Note the major version for the Dockerfile check below.

## Checks

- **`.npmrc` hardening.** The project's own `.npmrc` should have all three of these. Each missing line is a finding:

  ```
  # Don't resolve to any version published less than a day ago. A poisoned release
  # is usually detected and yanked within hours. Value is in days. Needs npm >= 11.10.0.
  min-release-age=1

  # Don't run dependency lifecycle (postinstall) scripts, the hook most npm worms fire from.
  ignore-scripts=true

  # Don't pull in dependencies that use git URLs
  allow-git=none
  ```
- `package-lock.json` is committed: `git ls-files package-lock.json`
- vulnerabilities: `npm audit --json | jq .metadata.vulnerabilities`. The fact sheet lists each vulnerable package with npm's own fix: "fix within the package.json ranges" is routine (`npm update` of the direct package that pulls it in); "fix needs <package> <version>: NEEDS A MAJOR" goes to "Raise, don't bump"; "no fix released" means no bump helps.
- outdated: `npm outdated`. "Wanted" is the newest version inside the `package.json` range (routine); a "Latest" with a higher major than "Wanted" is a major bump (raise it, see the main skill).
- **Node in the Dockerfile.** If a Dockerfile builds the frontend (`FROM node:<major>...`), that major should be a Node LTS still in support. Check it against Node's schedule:

  ```
  curl -s https://raw.githubusercontent.com/nodejs/Release/main/schedule.json | jq -c 'to_entries[] | select(.value.end > (now | todate)) | {v: .key, lts: .value.lts, end: .value.end}'
  ```

  Go by the `lts` field, not by odd or even: a major with `lts: null` never becomes LTS and reaches end of life within months (until Node 25, that meant every odd major). Dependabot still proposes such majors, so check before trusting its PR. An out-of-support major is a finding; suggest the newest active LTS, pinned by digest.
- **The Dockerfile's npm step uses the project's hardening.** The frontend stage should copy `.npmrc` in along with `package*.json`, and install with `npm ci` (exactly what the lock file says, never rewriting it), not `npm install`. Without `.npmrc`, `ignore-scripts` and the other settings don't apply to the image build.
- **The Mac's Node against the Dockerfile's.** Use the Mac's Node, where the builds run (also for a lando app, whose `node` service is checked separately in the composer playbook). If the major from `node --version` differs from the Dockerfile's `FROM node:<major>`, say so with both versions: local builds use a different Node from the one that ships.

## Applying routine bumps

`npm update <package> <package>...`, naming each package `npm outdated` lists. It changes `package-lock.json`, so ask first, together with any other lock-file commands (in a Laravel app, the composer playbook's "Applying routine bumps" lists them all). Then:

- **New packages in the lock file.** `git diff package-lock.json | rg '^\+\s+"node_modules/'` lists anything the update added. Look at each before going on: who requires it (`jq` over `package-lock.json`), who publishes it and whether it has provenance and install scripts (`npm view <package>@<version> --json`). Report it in a line if it checks out; raise it if anything looks off.
- Build: `bothy assets` under bothy, otherwise `npm run build`. The build must pass.
- `npm audit` again, to confirm it comes back clean.
