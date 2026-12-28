# Kafel architecture

Owned by the **architect** agent. The engineer follows it, QA and the product owner read it to judge cost and risk.
When the code and this file disagree, the architect fixes one of them in the same ticket.

## Shape of the system

Swift package `AeroSpacePackage` (`Package.swift`), Apple silicon, macOS 13+:

| Target | Path | Role |
|---|---|---|
| `Common` | `Sources/Common` | Shared by app and CLI: command argument parsing (`cmdArgs/`), identity strings (`appMetadata.swift`), generated help and version files |
| `Cli` | `Sources/Cli` | The `kafel` binary. Parses arguments and sends them over the IPC socket to the running app |
| `AppBundle` | `Sources/AppBundle` | The window manager itself (library, so tests can link it) |
| `AeroSpaceApp` | `Sources/AeroSpaceApp` | Thin `@main` entry point for the app bundle |
| `PrivateApi` | `Sources/PrivateApi` | C headers for private macOS APIs |
| `AppBundleTests` | `Sources/AppBundleTests` | XCTest suite (~480 tests) |

Inside `AppBundle`:

- `tree/`: the model. `TreeNode` tree of `Workspace` → `TilingContainer` / floating containers → `Window` (`MacWindow` in production, `TestWindow` in tests). `frozen/` holds the session snapshot that survives restarts (KAF-8).
- `layout/`: turns the tree into frames. `refresh.swift` is the refresh cycle, `layoutRecursive.swift` the i3-style layout, `computedLayout.swift` Kafel's master-stack / centered-master / dwindle / grid.
- `command/`: `Command` protocol, `cmdManifest.swift` (maps parsed args to commands), `impl/*Command.swift` (one file per command).
- `config/`: `Config` model, `parse*.swift` per config section, `ConfigFileWatcher`, `TomlTextEditor` (edits the TOML in place for the settings window, keeping comments: sets keys, and rewrites, appends and deletes `[[array-table]]` blocks), `TomlEditCheck` (the A9 parsed-equality check).
- `ui/`: menu bar, `settings/` (SwiftUI settings window; `SettingsModel` and `WindowRules` are its UI-free models, `AppCatalog` its thin AppKit adapter for app names, icons and running apps), `commandBar/` (the `NSPanel`), HUDs. `commandBar/` at the top level holds the command bar's model and ranking, kept free of UI so it's testable.
- `mouse/`, `shell/`, `focus*.swift`, `GlobalObserver.swift`, `server.swift` (IPC).

## Rules

- **A1 Upstream merges stay cheap.** Kafel merges AeroSpace releases (`upstream` remote, fetch-only; `upstream-main` tracks it). So:
  - put Kafel features in **new files** (`PlaceCommand.swift`, `computedLayout.swift`), and keep edits to upstream files small, local, and easy to re-apply;
  - **don't rename** internal Swift names, `aerospace-*.adoc` file names or `AEROSPACE_*` env vars. Identity strings (bundle id, `kafel` CLI name, config path) live only in `Sources/Common/appMetadata.swift`;
  - no drive-by refactors of upstream code. A ticket that needs a broad upstream change says so up front, because it's a product cost (see `product.md`).
- **A2 Main actor for the model.** Tree, config and commands run on `@MainActor`. AX calls are async and go through the existing window abstractions, never straight to AX from a command.
- **A3 Commands are the only way to change state.** UI (settings, command bar, menu bar) and keybindings call commands or the same functions commands call. No UI-only behaviour.
- **A4 Config is parsed, validated, then applied.** New config goes in its own `parse<Thing>.swift` with errors naming the key (design rule K3). Defaults keep today's behaviour.
- **A5 Testable without a desktop.** Logic goes where `TestWindow` and `setUpWorkspacesForTests()` reach it. UI-free models (`CommandBarModel`, `CommandBarRanking`, `SettingsModel`, `WindowRules`) are tested directly. Settings copy (titles, descriptions, warnings) is produced by the model, so tests can assert the exact strings. AppKit lookups (app names, icons, running apps) are thin adapters around pure functions that take plain values. Code that only works with real AX windows is kept thin and listed for a manual check.
- **A6 Generated files are regenerated, never hand-edited**: `Sources/Common/cmdHelpGenerated.swift`, `Sources/Cli/subcommandDescriptionsGenerated.swift`, `versionGenerated.swift`, `gitHashGenerated.swift`.
- **A7 Lint clean.** swiftformat, swiftlint and periphery report nothing. Periphery finds dead code, so remove unused code instead of silencing it. Periphery counts calls from tests as uses, so a production declaration that only tests call is dead code it won't report. Grep new declarations for a production caller by hand (KAF-19).
- **A8 Comments explain only what the code can't**: workarounds, AX quirks, why a number is what it is.
- **A9 Settings writes are checked against the parsed file, and list entries are found in the raw TOML.** (KAF-19)
  - Every write from the settings window goes through `SettingsModel`. It edits the text with `TomlTextEditor`, then refuses to write unless both hold:
    1. the new text adds no parser errors, with errors compared as a multiset and array indices ignored (`on-window-detected[n]` is compared as `on-window-detected[]`, because a delete shifts the indices);
    2. `TomlEditCheck`: old and new text decoded with TOMLDecoder are equal, except for exactly the intended change.
  - Entries of a TOML array (`[[on-window-detected]]`) are read from the raw TOML: TOMLDecoder for values, and `TomlTextEditor`'s block positions for lines, comments and edits. Never use an index into `Config`, because the parser drops entries that have errors (`filterNotNil()` in `parseOnWindowDetectedArray`), so `Config` index k is not block k.
  - An edit to an existing entry carries that entry's text as the window showed it. If the file changed since then, the edit is refused (stale edit).
  - Parser errors are mapped to entries through the backtrace's description (`on-window-detected[k]…`) in Kafel code. Don't add accessors to `ConfigBacktrace` in the upstream `parseConfig.swift`.
- **A10 Settings actions that run commands on windows.** (KAF-20)
  - First await `SettingsModel`'s pending config reload. If that reload was refused (Kafel disabled, or errors that block a reload), stop and show the error. Nothing runs.
  - Then run the commands through normal command parsing (A3), all in one `runLightSession`. Take the window list live inside that session.
  - Window sets come from `ui/settings/AppWindows.swift`. The list of parent cases exists only there, in `isRuleManagedWindow`, which mirrors upstream `tryOnWindowDetected`. Don't copy that list anywhere else.
    - **Windows Kafel manages** (`isRuleManagedWindow`, `ruleManagedBundleIds`) include minimized windows. Running Apps in `AppCatalog` uses this set.
    - **Apply targets** (`isApplyTarget`, `openWindowCounts`, `openWindows`) are that set minus minimized windows. A minimized window has no monitor, so `run-callback --window-id` refuses it ("doesn't belong to any monitor"). Apply therefore skips those windows and leaves them where they are.
    - A narrower set builds on `isRuleManagedWindow`. It never re-lists the parent cases.
  - Afterwards, make the settings window key again from Kafel code, if it was key before.
    - `runLightSession` gives native focus to the new focused window when focus changed.
    - `nativeFocus` activates the other app asynchronously, on an AX thread, so the window is also made key once more if another app activates within 1 s.
    - Never skip or change upstream's focus restore in `layout/refresh.swift`.
  - The session, the window source and the reload sit behind closures injected into `SettingsModel`. Tests replace them, so commands run on `TestWindow`s without a session, an AX focus change or a real reload. The production versions live in one thin AppKit file and are checked manually.
  - Report a run as failed only when its exit code isn't 0 **and** it wrote to stderr, and show that stderr. Both conditions are needed:
    - Upstream's `Int32ExitCode.succ` has rawValue 2, the same as `.fail` (`Sources/Common/cmdArgs/ExitCode.swift`, added in upstream `59b181c9`, still the same on upstream/main on 2026-12-26). So `run-callback` exits 2, with no message, for a window that no rule matches.
    - `move-node-to-workspace` writes a notice to stderr even when it succeeds without changing anything (exit 0).
    - Failures that write no message (`--fail-if-noop`) go unreported. That is accepted, because they aren't actionable.
    - Kafel doesn't patch `ExitCode.swift` (A1): the change would alter the CLI exit codes of `run-callback` and of callbacks. The rule above keeps working if upstream changes `succ` to 0. The upstream-steward checks this at each merge.
  - A refused reload is retried when its cause is gone. If it was refused only because Kafel was disabled, and Kafel is enabled again, Apply reloads first instead of failing with "is disabled". `enable on` doesn't reload the config by itself.

## Recipes

### A new command `foo-bar`

1. `Sources/Common/cmdArgs/impl/FooBarCmdArgs.swift`: args and parsing. Register the case in `Sources/Common/cmdArgs/cmdArgsManifest.swift`.
2. `Sources/AppBundle/command/impl/FooBarCommand.swift`: behaviour. Register it in `Sources/AppBundle/command/cmdManifest.swift`.
3. `docs/aerospace-foo-bar.adoc`: man page (copy `aerospace-place.adoc`'s structure), and list it in `docs/commands.adoc`.
4. Regenerate help: `cmdHelpGenerated.swift` and `subcommandDescriptionsGenerated.swift` (see Tooling).
5. `Sources/AppBundleTests/command/FooBarCommandTest.swift`: parse tests (success and every error message) and behaviour tests with `TestWindow`.

### A new config option

`config/Config.swift` (field + default) → `config/parse<Section>.swift` → `docs/config-examples/default-config.toml` if it belongs in the default config → tests in `AppBundleTests/config/`. If the settings window shows it, add a `GeneralSetting` entry (`ui/settings/SettingsView.swift`), which writes through `TomlTextEditor`.

## Tooling

This Mac has no bash 5, so the `script/*.sh` wrappers that source `script/setup.sh` fail ("Your bash version is too old"). Use:

- Build: `swift build` (app + CLI), `swift build --target AppBundleTests`. Products land in `.build/out/Products/Debug`.
- Tests: `swift test`, or `swift test --filter <TestClass>` while iterating.
- Lint (tools pinned in `.deps/`, installed through `script/install-dep.sh`):
  `.deps/swiftformat/swiftformat --lint .` · `.deps/swiftlint/swiftlint lint --quiet` ·
  `.deps/periphery/periphery scan --quiet --strict --disable-redundant-public-analysis --no-superfluous-ignore-comments -- --build-system native`
- Regenerate help: run `script/generate-cmd-help.sh` with `/bin/bash` after removing its `source ./script/setup.sh` and `cd` lines (in a scratch copy). `subcommandDescriptionsGenerated.swift` comes from the `entries()` part of `script/generate.sh`, the same way.
- Runnable app: `script/build-kafel-app.sh` → `.release/Kafel.app` and `.release/kafel`. Running it is a manual test (see the QA agent): it needs the installed Kafel quit and Accessibility granted again.

## Upstream

The **upstream-steward** agent owns merges from AeroSpace.

- `upstream` = nikitabobko/AeroSpace, fetch only (push URL deliberately invalid). Local `upstream-main` tracks `upstream/main`.
- Fork point: `d56e1637` (just after v0.21.3-Beta). Compute the current merge base with `git merge-base main upstream/main`.
- Merges happen on a branch `upstream-merge/<target>` in the worktree `../kafel-upstream-merge`, as a `--no-ff` merge (history is public, so no rebases). They land in `main` after QA, like any ticket.
- On 2026-12-08: 201 upstream commits since the fork point, and 61 files changed on both sides. The biggest hot spots are `layout/layoutRecursive.swift`, `layout/refresh.swift`, `tree/*`, `config/Config.swift` and `config/parseConfig.swift`.

## Release

A `v*` tag runs `.github/workflows/release.yml`: signs, publishes the zip and bumps the Homebrew cask. A push to `main` runs a dev build. Tags and releases happen only when the owner asks.

## Known debt

- Every command test file declares its own private `runCmd` helper. A shared helper in `testUtil.swift` would remove the copies. Do it only together with a ticket that touches those tests.
