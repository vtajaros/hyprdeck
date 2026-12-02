# HyprDeck — Handoff Diagnosis (UI width / layout)

Date: 2026-11-27 · Repo: `/home/delata/Shared/Projects/hyprdeck` · Branch `main`, clean, in sync with origin · HEAD `3258788`
Read first: `HANDOFF.md` (backend and architecture; dated Nov 8, so it is stale for the UI), `README.md`, `docs/RUNBOOK.md`.

## 1. Goal for the next session
Redesign the Settings UI (`settings/`) so it looks sleek and modern at **two target sizes**, instead of stretching to fill the window width:
- **Maximized**: about 1880x1100 physical px. The monitor is 1920x1200 at **scale 1.25**, so the logical size is about 1500x880.
- **Half-tiled** in Hyprland (dwindle): about 940x1100 physical, or about 750x880 logical.

Today the design fills the width at the maximized size. Screenshots from the user are in the conversation. They show the Keyboard Shortcuts, System Info, Desktop Behavior, Bluetooth and Themes pages, all maximized.

## 2. System state
- Stack: Arch, Hyprland 0.57.2 (Lua config), Quickshell 0.3.2 (QML), Python 3.14 stdlib-only backend (`backend/cli.py` is 3.4k lines).
- Hyprland binding: SUPER+S runs `scripts/hyprdeck-settings --open`.
- Backend: mature. Keybind parse, edit, backup and rollback are done. Settings pages exist for Appearance (Options), Display, Input, Audio, Bluetooth, Network, Themes, Power, Default Apps, Keyboard (embeds `settings/keybind_studio`), Backups and System Info.
- Recent commits: S17 (responsive audit: sidebar modes, `ResponsiveLogic`, `LayoutAudit.js`), S18 (Backups), and `3258788` (Default Apps, big page rewrites).
- Test and verification tooling: backend `unittest`, `qmltestrunner` (`settings/tests`, `frontend/tests`), `qmllint`, and a multi-size layout audit and brand guard. The README section "Run the full verification suite" has the command. **I did not re-run any of these.**
- Known non-UI issues visible in screenshots:
  - Themes page reports a GTK theme mismatch (gsettings and GTK3 say Adwaita, GTK4 says Breeze).
  - Themes page reports a Qt6ct icon theme mismatch (`breeze-dark` vs `Papirus-Dynamic`).
  - Uncertain: the "Screenshot Copied" toast overlaps and gets clipped at the right edge. That may be the OS notification rather than HyprDeck.
- Caveat: `~/.local/share/hyprdeck` and `~/.config/hyprdeck` exist, but `HANDOFF.md` still references `~/.local/share/hks/backups/`. S16 renamed these, so the docs are outdated.

## 2b. Layout code duplication
There are **two parallel QML trees**: `frontend/` (PopupShell HUD plus the original WindowShell) and `settings/` (the Settings app).
- `frontend/theme/Deck.qml` and `settings/theme/Deck.qml` are separate files, so check whether the tokens drift between them.
- `settings/keybind_studio` is a symlink, added in the last commit.
- `PageViewport` and `ResponsiveLogic` live in `frontend/components`. `settings/shared_components` probably links to them (unverified).
- Any width change must be made once in the shared source and then confirmed in both trees.

## 3. Diagnosis: why the UI "fills the whole width"
Evidence from the code:

1. **The content cap is too high.** `Deck.contentMaxWidth = 1100` (`frontend/theme/Deck.qml:68`, mirrored in `settings/theme/Deck.qml`). At scale 1.25 that is about 1375 physical px, which matches the screenshots (content spans x=416 to 1790). The cap only trims a few percent of a maximized window, so in practice it never constrains the layout.
2. **Two-column card grids are opt-in per page and activate early.** `PageViewport.allowTwoColumns` is true for Keyboard, Options (Desktop Behavior), Bluetooth and Network. `twoColumns = allowTwoColumns && width >= Deck.twoColumnThreshold`. At maximized width the pages become two very wide columns of about 680px each, with a lot of dead space inside each card. Examples: the keybind cards (key chips on the left, title floating mid-card), and the Desktop Behavior rows (label far from toggle).
3. **Some pages ignore the cap's intent.** The Themes and System Info cards are full-width single cards of about 1375px. Long rows have a label at the far left and a value or control far away, so the eye has to travel too far. The wide single-column pages need their own narrower reading width (about 720–880 logical px) or a master-detail split.
4. **`PageViewport` sizing logic.** `innerWidth = clamp(width - 2*outerMargin, minContentScrollWidth, maxContentWidth)`. The stage is centered with `x = max(outerMargin, (contentWidth - width)/2)`. A single global cap means every page gets the same width regardless of content type: forms, lists, tables and card grids all need different widths.
5. **Breakpoints assume physical-ish px but Quickshell works in logical px.** `ResponsiveLogic.computeLayoutClass` uses 440/680/1000 with ±24 hysteresis, and sidebar modes switch at 1100 (full) and 760 (narrow). At scale 1.25 the maximized window is about 1500 logical px, so the "expanded" class (>= 1000) covers *everything* from half-tile (about 750, which lands in "wide") up to the maximized size. There is no class between 1000 and 1500, so maximized behaves like "expanded, uncapped". Half-tile lands near the 760 sidebar boundary, so check which sidebar mode it gets (narrow vs rail).
6. **Why refactors keep regressing to full width.** The S17 audit (`LayoutAudit.js`) tests for overflow and clipping, not for "too wide". Nothing fails when content is oversized and stretched. Every new page (the latest commit added about 3k lines) reimplemented its own rows and cards, so there is no shared "readable column" contract.

## 4. Suggested design direction (for Claude to validate and refine)
- Replace the single `contentMaxWidth` with **per-page width profiles** in `PageViewport`, for example `form` (about 720–800 logical), `list` (about 880), `grid` (up to about 1100, 2 columns only above about 900 inner width) and `dense` (keybinds).
- Add an `xl` layout class (>= about 1300 logical) so maximized has deliberate rules. Don't let it simply scale up.
- Ensure each setting row is bounded: label and control grouped, with the control right-aligned inside a card no wider than the profile allows. Consider inline descriptions under the label to avoid long gaps.
- Keep the sidebar at about 230 logical px at maximized size. In half-tile, use the narrow or rail mode deliberately (check the 760 threshold against the real half-tile width of about 750).
- Option for maximized: a centered column with generous side space, plus an optional right-hand "details / preview" pane for pages that benefit (Keyboard, Themes, Backups). Do not just widen cards.
- Add **audit assertions** to `LayoutAudit.js`: content width must not exceed the profile max, no card wider than X, and a "stretch" check that flags a label and control separated by more than a threshold. Run the audit at the two real target sizes (about 1500x880 and about 750x880 logical, scale 1.25) plus the existing sizes.
- Verify with real screenshots (`grim`) at both sizes, not just offscreen tests. The user's screenshots are the baseline.

## 5. Files to start with
| Area | File |
|---|---|
| Width cap and thresholds | `frontend/theme/Deck.qml` (L50–77), `settings/theme/Deck.qml` |
| Content stage, two-column logic | `frontend/components/PageViewport.qml` |
| Breakpoints, sidebar mode | `frontend/components/ResponsiveLogic.qml` |
| Window and sidebar shell | `settings/WindowShell.qml` (1011 lines; `implicitWidth: 1040`, sidebar modes) |
| Pages using `allowTwoColumns` | `settings/pages/{KeyboardPage,OptionsPage,BluetoothPage,NetworkPage}.qml` |
| Biggest pages (most refactor risk) | `DefaultAppsPage` (1004), `DisplayPage` (885), `InputPage` (875), `PowerPage` (719), `BackupsPage` (699) |
| Audit and tests | `frontend/components/LayoutAudit.js`, `settings/tests/tst_settings_controls.qml`, `frontend/tests/` |

## 6. Verification checklist for the next session
1. Run the full verification suite from the README and record the baseline. I did not re-run it.
2. Screenshot every page at about 1500x880 logical (maximized) and about 750x880 logical (half-tile).
3. Make the changes in the shared components first, then fix pages.
4. Re-run the audit with the new assertions, then take before and after screenshots.
5. Update `HANDOFF.md` (it is stale: it says Nov 8 and uses the old `hks` paths).

## 7. Open questions for the user
- Preferred maximized look: a centered column with generous margins, or a column plus a side pane?
- Is a narrow rail acceptable for half-tile, or do you want the full labeled sidebar there?
- Should the Keyboard Shortcuts grid stay at two columns when maximized (it feels dense), or become one column of compact rows?
