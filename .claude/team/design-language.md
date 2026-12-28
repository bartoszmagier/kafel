# Kafel design language

Owned by the **ux-designer** agent. Every UX spec and design review cites the rules here by their ID (e.g. `V3`).
A new pattern is added here as a rule first, then used. One-off styling is a defect.

Kafel has four surfaces, and all of them are design:
**windows and panels** (settings window, command bar, HUDs, menu bar), **the CLI** (`kafel` commands, flags, output, errors), **the config** (TOML keys and values), and **docs** (`docs/aerospace-*.adoc`, README).

## Foundations

- **F1 Apple first.** Follow the newest macOS Human Interface Guidelines (macOS 27). Read the live pages as JSON: `https://developer.apple.com/tutorials/data/design/human-interface-guidelines/<page>.json`. When Kafel and the HIG disagree, the HIG wins unless a rule here says otherwise.
- **F2 System components over custom ones.** Grouped `Form`, `Section`, `Toggle`, menu `Picker`, `TextField`, toolbar items, `NavigationSplitView`, `List`, `Label` with SF Symbols. Custom views only when no system component fits, and then they copy the system's metrics.
- **F3 No invented numbers.** No custom corner radii, font sizes, control sizes or colours where the system has one. Custom shapes are concentric: inner radius = outer radius − padding.
- **F4 Liquid Glass only through native API.** Custom panels use `NSGlassEffectView` (macOS 26+) with a plain fallback below 26. No SwiftUI materials faking glass.
- **F5 Supports macOS 13+.** New API is gated with `#available` and has a fallback that still looks native on older systems.

## Visual

- **V1 Accent sparingly.** Kafel's rust accent (`AccentColor` asset) marks brand moments only. Selection, switches and focus rings follow the user's system accent.
- **V2 Semantic colours only.** `.primary`, `.secondary`, `NSColor.selectedContentBackgroundColor`, `alternateSelectedControlTextColor`, `controlBackgroundColor`. No hex values in views.
- **V3 Default control sizes.** No `.controlSize` overrides. Switches stay at the grouped Form default (the owner tried small and regular and chose the default).
- **V4 Typography is system text styles.** `.body`, `.headline`, `.caption` etc. No fixed point sizes, except the command bar's search field, which copies Spotlight's metrics.
- **V5 SF Symbols for icons**, in the default weight. One symbol per concept across all surfaces (e.g. gaps = `square.split.2x2`, the Apps pane = `macwindow.on.rectangle`, apply rules to open windows = `arrow.clockwise`).
- **V6 Both appearances.** Every view is checked in light and dark.
- **V7 App icons.** An app is shown by the icon its bundle id resolves to (`NSWorkspace.icon(forFile:)` on the app's URL): 32×32 pt next to a title and description (settings rows, command bar), 16×16 pt in menu items. Without an icon (app not installed, or a row that isn't one app) use `app.dashed` at `.title2` in the same frame. The name is the app's display name as Finder shows it; if the app isn't installed, the bundle id.
- **V8 Attention symbol.** `exclamationmark.triangle.fill` with multicolor rendering marks anything that needs attention: error rows (I6) and warnings. Nothing else uses it.

## Layout and interaction

- **I1 Nothing critical at the bottom of a window.** Primary actions go in the toolbar or inline. Sheets and confirmation dialogs put their buttons where the system does (Cancel and the default button at the bottom trailing edge).
- **I2 Targets at least 20×20 pt**, 28 pt preferred.
- **I3 Everything works from the keyboard.** Every window and panel action has a key: Return accepts, Escape dismisses, arrows move the selection, Tab completes. ⌘, opens settings.
- **I4 Panels don't steal focus.** Transient panels (command bar) are non-activating, appear on the monitor of the focused workspace, close when they lose key status, and leave focus where it was.
- **I5 Settings mirror the config.** Each setting row shows a title, a one-sentence description, and maps to exactly one config key. Settings are searchable by key, title and description.
- **I6 Errors in place.** Errors show inline at the top of the affected view (settings: an error `Section`), never as a modal alert, and can be dismissed. Errors in a sheet show at the sheet's top; errors about a field show right under the field. A warning that belongs to one row shows inside that row, under its description, with V8; it stays while it's true and can't be dismissed.
- **I7 Respect Reduce Motion.** Any animation has a no-motion path.
- **I8 Accessibility labels.** Icon-only controls carry a label and `.help` tooltip.
- **I9 List rows mirror entries.** When a setting is a list of config entries (`[[on-window-detected]]` …), every entry shows exactly once, never hidden or simplified. Entries about the same thing (window rules with the same `if.app-id`) form one row: the main entry, which the row's control writes, then the others as sub-rows under "Exceptions" (I13), in file order. Rows are sorted by the line of their first entry; entries that aren't about one thing get their own Section, in file order. Each entry shows a title, a one-sentence description and its TOML in the I5 line's font: comment lines (above and inside the entry) and sub-table headers in `.secondary`, key lines as written in `.primary`, no `[[…]]` header line. A control writes one key of one entry; add appends an entry; delete removes one entry with its comments. The window never reorders entries: where position decides behaviour, it only edits in place or appends, and warns about entries whose position means they never apply. A read-only entry's description ends "Edit it in your config file, line N." (1-based line of the entry's header). Rows are searchable by title, description and every key, value and comment; a match in a sub-row shows its whole row. Search works on words (runs of letters and digits; an apostrophe between two letters stays inside the word), ignoring case and diacritics: every query term under 3 characters must equal a whole word, every longer term must start one. A query that is a workspace name also matches rows whose action is that workspace. A query of 3+ characters that starts one of the pane's own terms ("apps", "rules") shows the whole pane.
- **I11 Confirm only losses the user didn't pick.** Deleting what the user chose needs no confirmation. When an action also removes something they didn't pick (comment lines of a rule), a `.confirmationDialog` lists exactly what goes, with a specific destructive button title, Cancel (Escape) and no default button.
- **I12 Pane intro.** Explanations go in a Section footer. When a Section can be longer than the window and the explanation affects every row, it goes in an intro Section above instead: one `.secondary` Text, at most three short sentences, not shown in search results.
- **I13 Sub-rows.** Sub-rows inside a row align with the row's title column (icon width plus the row's HStack spacing), under a `.subheadline.weight(.semibold)` `.secondary` heading, without dividers.
- **I14 Results in place.** The result of an action that changes things outside the window (such as moving windows) shows as one `.secondary` `.subheadline` line in the row that started it, until the next write or until the owner switches pane (not on refresh: the window refreshes when it becomes key again). No toasts and no alerts. Errors go to I6.

## CLI

- **C1 Command names are kebab-case, verb first**: `focus-app`, `move-node-to-workspace`, `apply-preset`. A new command reads like the existing ones next to it in `docs/commands.adoc`.
- **C2 Flags are long and kebab-case** (`--window-id`, `--size`). A short flag only for `-h`. Reuse existing flag names and meanings (`--window-id`, `--workspace`, `--monitor`) before inventing new ones.
- **C3 Values read like the config.** Region names `left-half`, `right-third`; sizes `<width>x<height>`; percentages `25%` or fractions `0.25`.
- **C4 Errors say what was wrong and what's allowed.** Pattern: what failed, then the valid options (`Possible values: …`) or the constraint (`doesn't fit on the monitor`). No stack traces, no internal names.
- **C5 Every command has a man page** in `docs/aerospace-<cmd>.adoc` with a synopsis, a one-line purpose, a description in plain sentences, and examples. Help text is generated from the synopsis.
- **C6 Quiet on success.** Commands that change state print nothing on success; `list-*` commands print data and support the same `--format` and `--json` as their siblings.

## Config

- **K1 Keys are kebab-case**, tables group a feature (`[layout-presets.<name>]`, `[workspace-presets]`). New keys sit next to related existing ones.
- **K2 Defaults need no config.** A new option's default keeps current behaviour. Nobody's config breaks on upgrade.
- **K3 Errors name the key and the line**, and say what value was expected.
- **K4 Shortcuts follow the shortcut constraints** in `product.md` (no `alt-`/`alt-shift-` with Polish letters, no `alt-space`).

## Copy

- **W1 Plain, short sentences.** Sentence case for titles, labels, descriptions and section headers ("Reload config automatically"), no exclamation marks. Title case only for buttons, menu items, toolbar items and dialog buttons ("Open Config File…", "Add Column"), as the HIG's `menus` and `buttons` pages ask.
- **W2 Talk about the user's things.** "your config file", "the focused window". Not "the AX element" or "the node".
- **W3 Ellipsis (…) only on actions that open something more** ("Open Config File…", "Settings…").
- **W4 Use the product name through `aeroSpaceAppName`**, never a hard-coded "Kafel" or "AeroSpace" in UI strings.
- **W5 Curly quotes** in UI text (“query”), straight quotes in CLI and config.
- **W6 Workspaces are “Workspace X”** in UI text and menus, as in the command bar.
- **W7 “No Rule”** is what an app's pop-up shows when the app has no main rule.

## Change log

- 2026-12-08 Seeded from the shipped settings window, command bar (KAF-6, KAF-14, KAF-17) and the CLI conventions.
- 2026-12-08 KAF-19 Settings > Apps: added V7, V8, I9, I11, I12, I13, W6, W7; V5 symbol for the Apps pane; I1 sheet buttons; I6 sheet, field and row warnings; W1 title case for buttons and menu items. I9 search matches words, not substrings.
- 2026-12-26 KAF-20 Apply to Open Windows: added I14; V5 symbol `arrow.clockwise` for applying rules to open windows. I14 clears on write or pane switch, not on refresh.
