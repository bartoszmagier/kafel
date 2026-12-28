# Kafel product brief

Owned by the **product-owner** agent. Other agents read it; only the product owner edits it.

## What Kafel is

Kafel is a tiling window manager for macOS, a fork of AeroSpace (based on v0.21.3-Beta).
It adds ways to arrange windows for big and ultrawide monitors: computed layouts, regions (`place`), layout presets per workspace, one key per app, a command bar, sticky windows.

## Who it is for

1. **The owner**, as a daily driver. Every feature is judged first by whether it improves the owner's real, repeated workflow.
2. People who install it from the Homebrew tap. They get no support promise, but the README invites issues. A feature must not break their setup silently.

Kafel is not trying to grow users, replace AeroSpace, or become a general product. "Someone might want this" is not a reason to build anything.

## Product principles

- **Keyboard first.** Every action has a command and can be bound to a key. UI is a convenience on top of commands, never the only way.
- **The TOML config is the source of truth.** The settings window edits the file in place and keeps comments and formatting. No hidden state that the config can't express.
- **Kafel adapts to apps, not the other way round.** The owner doesn't want to change app settings (e.g. VLC "Float on Top") to make Kafel work. Kafel handles it.
- **Arrangements survive.** Restarts, monitor changes and app resizes must not lose where windows are.
- **Native macOS look.** Follows the newest Apple HIG, see `design-language.md`.

## Costs that always count

Weigh these against the value of every request:

- **Upstream merge cost.** Each change to a file that AeroSpace also owns is a future merge conflict. New files are cheap, edits to upstream files are expensive.
- **Accessibility API fragility.** Window behaviour differs per app. Features that depend on exact AX behaviour need real-app checks and break in surprising ways.
- **Permissions.** A build signed differently needs Accessibility granted again. Anything needing new permissions (Screen Recording, Input Monitoring) is a big cost.
- **Keyboard shortcuts.** The owner types Polish with Option held (Polish Pro layout): `alt-` and `alt-shift-` with `a c e l n o s x z`, and `alt-space`, are off limits. Taken: `cmd-shift-space` (1Password), `alt-tab` (workspace back and forth), `alt-backtick` (command bar), `alt-shift-period` (layout mode). Rejected for the command bar: `ctrl-space`, `hyper-space`, `ctrl-cmd-k`.
- **Maintenance.** A small feature that needs care forever costs more than a bigger one that's done.

## Shipped (newest first)

Check here before accepting a request: it may already exist, or be one config line away.

- KAF-18 Workspace presets leave dialogs and extension popups floating
- KAF-17 Design pass: settings window and command bar follow the macOS HIG, Liquid Glass, rust accent
- KAF-16 Signed releases on GitHub and the Homebrew tap
- KAF-15 Window rules match the AX identifier (`if.window-ax-identifier`)
- KAF-14 Command bar (`alt-backtick`): switch windows by typing, learns picks
- KAF-13 Placed windows keep their region when apps resize them; floating windows can go fullscreen and back
- KAF-12 `place --size` for fixed-size windows
- KAF-11 `tile left|right|top|bottom|center` without floating
- KAF-10 Per-workspace presets (`[workspace-presets]`), arrange with one key
- KAF-9 Sticky windows: on every workspace and in front
- KAF-8 Window arrangement survives restarts (session snapshot)
- KAF-7 Kafel's own config, no AeroSpace fallback, config-version 2 rules
- KAF-6 Settings window: General and Gaps
- KAF-5 swiftformat, swiftlint and periphery clean
- KAF-4 Checked with real windows; moving a window to a workspace applies its preset
- KAF-3 `focus-app <bundle-id>`: one key per app
- KAF-2 Renamed to Kafel
- KAF-1 Computed layouts, `place`, `apply-preset`

## Planned

### Complete settings window (decided 2026-12-08)

Every config option can be changed in the settings window. `config-version` is the only exception. The series, in this order:

1. KAF-19: Apps pane for window rules. Adds the block operations to the TOML editor and the safety check before every write (A9).
2. KAF-20: Apply to Open Windows. Blocked by KAF-19.
3. KAF-21: Merge AeroSpace v0.23 without losing Kafel features (upstream-steward). It starts once KAF-19/20 are pushed and a release is tagged. It goes before any ticket that deletes keys, mainly because the merge gets more expensive with every Kafel ticket. Key delete has to remove tables that become empty either way (`a84d5aef`).
4. Remaining general settings:
   - `key-mapping.preset`, `focus-follows-mouse.enabled`, `exec.inherit-env-vars`, `persistent-workspaces`, `[exec.env-vars]`;
   - text fields for the command lists (`after-startup-command`, `on-focus-changed`, `on-focused-monitor-changed`, `on-mode-changed`, `exec-on-workspace-change`);
   - a completeness test, which fails when a config key has neither a settings row nor an exclusion entry;
   - this ticket adds key delete, which also removes tables that become empty.
5. Workspaces: monitor assignment and the preset for each workspace.
6. Layout presets: create, edit and delete.
7. Keyboard shortcuts:
   - a key recorder that pauses Kafel's hotkeys and records Option as `alt-`, not as Polish letters;
   - modes and conflict checks, including the same shortcut written two ways;
   - adds key rename;
   - when this ships, the completeness test's list of temporary exclusions is empty.

Follow-ups: edit an exception's action from the Apps pane (only the pop-up, conditions stay read-only). Settings reopens on the last viewed pane (Improvement, Low).

The coordinator files these in Linear Backlog when KAF-19 closes.

## Decision log

Decisions the product owner made with the owner, including ideas rejected or reshaped, so they aren't reopened without new information.
Format: `YYYY-MM-DD · KAF-n or idea · decision · why · what would change it`.

- 2026-12-08 · Settings window scope (KAF-19 series) · Complete settings, as a series of tickets. The owner overrode my recommendation to cover only the areas with recurring pain. My dissent: every config edit up to 2026-12-07 went through Claude sessions, not the window. · Accepted, not to be reopened. · Only the owner can reopen it.
- 2026-12-08 · Key bindings in settings · Full editing with a key recorder. The owner overrode my recommendation of a read-only overview with conflict search. My dissent: the real pain is finding a free key (4 shortcuts were rejected for the command bar). The recorder has to pause hotkeys and handle Option held for Polish letters. · Accepted. · Only the owner can reopen it.
- 2026-12-08 · Command-list settings · Editable text fields. The owner overrode my recommendation to leave them in the file. My dissent: a text field adds nothing over an editor. · Accepted. · Only the owner can reopen it.
- 2026-12-08 · KAF-19 Apps pane · One row per app: the main rule plus read-only exceptions, with Other rules in their own section. This is the owner's redesign. An exception that never applies gets a warning only. Exception editing comes in a later ticket. An edited `run` keeps its original quoting. · The quoting rule was my call: no diff noise in the owner's dotfiles config. · Would change if the owner wants the config normalised.
- 2026-12-08 · KAF-19 / KAF-20 split and focus · Two tickets: config editing (KAF-19), then Apply to Open Windows (KAF-20). The owner chose this, as I recommended. Apply uses focus option (i): Settings takes focus back afterwards, and only Kafel's own files change. Option (ii) was rejected because it edits upstream `layout/refresh.swift`. · The split keeps the config editor free of desktop risk, and (i) keeps upstream merges cheap. · Would change if the brief flash of another app proves disruptive in daily use.
- 2026-12-26 · KAF-21 AeroSpace v0.23 merge · Push KAF-19/20, tag a release, then merge, all in one ticket. The owner chose this, as I recommended. · There's a build to fall back to, and no part can land alone without breaking main or a release. · Would change if upstream ships a hotfix tag during the work: take it.
- 2026-12-26 · KAF-21 KAF-8 vs upstream's saved tree · Combine them: upstream's `PersistedWorld` plus Kafel's extras (floating size and position, placement, sticky, container ratios). The focused window is dropped because upstream restores it. Ask before restoring only after a crash. The owner chose this, as I recommended. · Fewest Kafel edits in upstream files, every KAF-8 promise kept, no crash loop. · Would change if QA finds a focus gap: add the focused window back.
