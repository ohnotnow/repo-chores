# Swift playbook

Loaded for a project with a `Package.swift`, an `.xcodeproj` or an `.xcworkspace`. Written from two macOS apps generated with XcodeGen (`project.yml`), each with one or two packages. A workspace with many packages, CocoaPods or Carthage hasn't been met yet: if you find one, say so in the report and do the general steps only.

## Machine check

The fact sheet's `machine:` line gives the Mac's Xcode and Swift. There is no tidy feed of Apple's latest Xcode, so don't try to judge "behind". If a project's CI runner (`runs-on: macos-NN`) is newer than the Mac's macOS, mention it: the tests the developer runs locally then use an older SDK than CI.

## Where the versions live

- **Requirements:** in an XcodeGen project, in `project.yml` under `packages:` (`from:`, `exactVersion:`, `branch:`...). The `.xcodeproj` is generated from it, so never edit the project file by hand. In a plain package, in `Package.swift`.
- **The lock file:** `Package.resolved`. In an Xcode project it lives inside the project, at `<App>.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`.
- **Local packages** (`path:` in `project.yml`) are part of the repo, not dependencies. Their own `Package.swift` may still pull in something remote, such as a binary target.

## Checks

- **Is the lock file committed?** For an app it should be: without it, every clone and every CI run resolves afresh within the `from:` range. XcodeGen projects often git-ignore the whole `.xcodeproj`, which takes `Package.resolved` with it. The fix is a `.gitignore` negation that keeps just that one file, but the project folder is regenerated, so check that `xcodegen generate` leaves the file alone before suggesting it. Raise it, don't just do it.
- **Pinned packages.** The fact sheet compares each locked version with the package's git tags (SwiftPM resolves versions from tags, not GitHub releases) and lists swift advisories for the locked version. A package pinned to a branch or a bare revision gets no version or advisory check at all: raise it.
- **Binary targets.** A `.binaryTarget(url:..., checksum:...)` downloads a prebuilt framework. The checksum is what stops a swapped download, so a binary target without one is a finding. The native code inside the framework is invisible to every advisory database, so how far behind upstream it is ("v0.2.3, latest v0.6.0") is the only signal there is. Below 1.0, each minor release can break the API: treat the gap like a major upgrade (see "Raise, don't bump" in the main skill), and read the upstream changelog for security fixes before deciding how urgent it is.
- **Vendored sources.** A local package that copies upstream source (often with a comment saying which tag) is a dependency in disguise: compare that tag with upstream's latest the same way.
- **Swift language version and deployment target** (`SWIFT_VERSION`, `deploymentTarget`). Report them, don't change them: raising either is a decision, as it drops older Macs or changes compiler checks.

## What counts as routine

A newer version within the major of a package with a version requirement, where the build and tests still pass. Everything else (a major, a binary target, a vendored copy, anything pinned to a branch) is raised.

## Applying bumps

Not yet tried on a real bump, so check each step works before relying on it, and tell the developer it is the first time.

- **XcodeGen project:** change the requirement in `project.yml` if the new version is outside it, run `xcodegen generate`, then `xcodebuild -resolvePackageDependencies -project <App>.xcodeproj` and diff `Package.resolved`. If the lock file isn't committed, there is nothing to diff: say so.
- **Plain package:** `swift package update <package>`, then diff `Package.resolved`.
- **Verify** with the project's own build and test commands (a `Makefile`, `build.sh`, or the `xcodebuild ... test` line in its workflow), with `CODE_SIGNING_ALLOWED=NO` if signing isn't set up for the command line.

## Dependabot

Dependabot supports Swift (`package-ecosystem: swift`) for version and security updates, and GitHub's dependency graph reads `Package.resolved`. GitHub's docs don't say whether a `Package.resolved` nested inside an `.xcodeproj` counts, or whether Dependabot needs a `Package.swift` at the top of the repo. Until that has been seen working on a real repo, don't promise the developer it will: if they add a `swift` entry, check the repo's dependency graph afterwards to see whether the packages show up.
