# Python playbook

Loaded for a project with a `pyproject.toml`, `requirements*.txt`, `setup.py` or `Pipfile`. Written for projects managed with [uv](https://docs.astral.sh/uv/). Anything else (a bare `requirements.txt`, Poetry, Pipenv) gets a report, not chores: see "No lock file" below.

uv runs on the Mac, in the project folder. The fact sheet's "python" section covers the checks below; run the commands by hand only to dig deeper.

## Machine check

- uv: the fact sheet's `machine uv` line gives the version on the Mac, the latest release, and how it was installed. Duration values for `exclude-newer` (`"7 days"`) need uv 0.9.17 or later. If uv is behind, say so and give the update command the fact sheet names for the developer to run (`uv self update` for Astral's installer; for Homebrew, see "Before the projects" in the main skill). `uv audit` asks an online database (OSV), so an older uv still audits correctly: this is a nudge, not a stop.

## Checks

- **Lock file committed.** `uv.lock` in git. Without one, see "No lock file".
- **exclude-newer.** uv's cooldown: it ignores releases newer than the given age. The developer's global setting (`~/.config/uv/uv.toml`) only applies on their own machine. For it to apply in Docker builds and CI too, the project needs its own in `pyproject.toml`:

  ```toml
  [tool.uv]
  exclude-newer = "7 days"
  ```

  Offer it when it's missing. After adding it, run `uv lock --check` to confirm the lock still satisfies it; if it doesn't, a package was locked inside the window, which is worth knowing rather than forcing.
- **Docker builds use the lock.** A `python install:` line from the fact sheet should be `uv sync --locked` (fails if `uv.lock` is out of date) or `uv sync --frozen` (installs exactly the lock). A plain `uv sync` can re-resolve during the build. `pip install -r requirements.txt` without `--require-hashes` installs whatever the index serves that day.
- **The uv image in the Dockerfile.** `COPY --from=ghcr.io/astral-sh/uv:<version>@sha256:...` is pinned like any other image; compare its version with the latest release.
- **Sources other than PyPI.** The fact sheet lists packages that come from a URL or a git repository (`[tool.uv.sources]`). uv records their hashes in the lock, so the risk is lower than npm's git dependencies, but they skip PyPI's own checks and never show up as outdated. Mention each one; don't change it.
- **Python version.** `.python-version`, `requires-python`, the Dockerfile's `FROM python:` and any workflow `python-version` should agree, and the version should still be in support (the fact sheet lists the supported cycles and their end dates). Raising `requires-python` is a decision, not routine.
- **Dependabot.** The ecosystem for a uv project is `uv` (it reads `uv.lock`). Give it a `cooldown` like the others.

## What counts as routine

Python constraints are usually a bare lower bound (`openai>=1.68.2`), so to uv every newer version is in range, majors included, and a plain `uv lock --upgrade` takes them all at once. Judge by the locked version instead:

- **Routine:** a newer version within the locked major (for a 0.x package, within the locked minor: `0.75.x`, since below 1.0 a minor can break). The fact sheet's outdated lines show it: `openai 2.14.0 -> 2.54.0; newest 3.66.0  MAJOR available` means 2.54.0 is routine and 3.66.0 is not.
- **A major:** goes to "Raise, don't bump", with the usual homework.

Python projects are often fragile: be conservative, and bump only what the developer agrees to.

## Vulnerabilities

The fact sheet's "vulnerable packages" lines put three facts side by side: the advisories and GitHub's severities, the lowest version that fixes all of them, and the newest version within the locked major. So:

- **"within the major":** the fix is a routine bump of that package, even if it's an indirect one (`aiohttp` pulled in by `discord.py`).
- **"NEEDS A MAJOR":** a "Raise, don't bump" item. Do the homework on the API the code uses; the developer may want a separate session for the code changes.
- **"no fix released", or "no release on PyPI has them":** no bump helps. The second often means the package was abandoned or renamed (PyPDF2 moved to `pypdf`). Raise it, with whatever the advisory says about workarounds.
- One package can appear twice at different versions: uv locks separate versions for different Python versions (`resolution-markers` in `uv.lock`). Both need the fix.

The severity counts come from GitHub's advisory database and can be lower than the advisory count, because OSV lists the same problem under several ids (GHSA, PYSEC, CVE). "not in the GitHub database" means GitHub has no pip advisory under that package name: judge from the advisory's own summary.

For reachability, grep the code for `import <module>` and `from <module>` (the module name can differ from the package name: `discord.py` is `discord`, `beautifulsoup4` is `bs4`). An indirect package is reached when a direct one the app uses calls it on a path the app takes.

## Applying routine bumps

Bump by name, capped at the locked major, so nothing else moves:

```
uv lock --upgrade-package 'openai<3' --upgrade-package 'aiohttp<4'
```

Preview it first with `--dry-run` added: it writes nothing and prints each `Update <package> vX -> vY` it would make, which is the list to show the developer. The real command changes `uv.lock`, so ask "Is it OK if I run these?" first, together with any other lock-file commands. Then:

1. `git diff --stat uv.lock`, and check that only the named packages and their own new dependencies moved.
2. `uv sync`, then the project's tests (`uv run pytest`, or whatever the README or CLAUDE.md says).
3. The fact sheet again (or `uv audit --frozen`), to confirm the advisories have gone.

## No lock file

A project with only a `requirements.txt` (or `setup.py`, or a Pipfile with no lock) pins nothing reliably: each install can get different versions, and there is nothing to audit. The fact sheet reports it as COULD NOT CHECK. That is a finding in its own right; the remedy, moving the project to uv (`uv init`, `uv add -r requirements.txt`), is a conversation with the developer, not a chore to do in passing.

Poetry projects (`poetry.lock`) aren't covered yet: report what the fact sheet shows and say so.
