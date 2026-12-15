# AGENTS.md

Desktop dotfiles: a Quickshell (QML) Hyprland shell plus Hyprland, matugen and the apps around them. Every directory under `src/` is a stow package. This is a config repo, not a software project.

## Working agreement

- **Never drive the user's input.** No synthetic keyboard/mouse (`/dev/uinput`), no screenshots to verify interaction. Clicks and keys are the user's to test.
- **Verify in a separate step**, not interleaved with edits.
- **Use subagents for independent work.** Brief them fully (this file, traps, verification rules, do not commit) and verify their output. Keep dependent work in the main session.
- All config lives here. `~/hypr-dotfiles` is a read-only archive: never edit it.
- Single branch `main`, no remote. One commit per module/phase; the user approves each message first. Ask before inventing branch/PR/release conventions.

## Verification

- No build, tests, linter, formatter or CI. Don't look for them.
- Smoke test: `qs -p ~/.config/quickshell` (plain `qs` once deployed). QML errors surface on load. A failed hot reload silently keeps the previous generation.
- Quickshell **0.3.2** is installed. The scaffold targeted 1.x and the Arch `*.qmltypes` are stale: trust runtime probes.
- Probes live under `/tmp/opencode/`; drive them with timers and functions, never input.
- No reload command: SUPER+R runs `pkill -x qs; sleep 1; qs`. The watcher ignores mtime-only changes.

## Deploying

```bash
./install.sh                  # all packages
./install.sh hypr quickshell  # named ones
```

- Packages: `quickshell hypr rofi kitty cava btop fastfetch matugen bash zsh OpenTabletDriver opencode`, all under `src/`.
- Real-file conflicts move to `~/.dotfiles-backup-<timestamp>/`. Existing **symlinks** aren't backed up; remove them by hand.
- Undo: `stow --dir=src --target="$HOME" -D <pkg>`.
- **Never `stow .`** — the packages live under `src/`; the repo root's docs, design board and `.opencode/` must never land in `$HOME`.
- Dependency pre-flight only warns. Fonts are hand-installed in `~/.local/share/fonts`. The font check reads `fc-list` into a variable: piping to `grep -q` causes flaky SIGPIPE failures under `pipefail`.

## Layout

- `src/quickshell/.config/quickshell/shell.qml` is the only entrypoint. One `PanelWindow` per screen via `Variants`; full-width, transparent, with `Bar.qml` drawing a centered pill. `exclusiveZone = bar.barHeight + bar.topMargin` (leave `exclusionMode` default).
- Live modules: `Bar`, `Launcher`, `Lock`, `Notifications`. `OSD`, `Session` are `visible: false` stubs (see their TODOs). `Corners` is on disk but not instantiated (it would appear in grim screenshots).
- `Services/`: data singletons. `Theme/`: palette singletons.
- `src/hypr/.config/hypr/hyprland.lua` is pure Lua (`animations`, `effects`, `keybinds`). Autostart is in `keybinds.lua`.
- `src/matugen/.config/matugen/config.toml` generates palettes. rofi drun is replaced by the launcher; rofi wallpaper/power menus are still used.

## Theme

- `Theme/qmldir` needs `singleton Theme 1.0 Theme.qml` **and** `Colors 1.0 Colors.qml`.
- `Colors.qml` is matugen output; hand edits are lost.
- The bar palette is in `Theme.qml` (`fixed*`, `barUseMatugen`, derived `bar*` / `card*`), not `Colors.qml`. UI references only derived properties; raw ones (`surface`, `text`, `accent`...) ignore dark mode.
- `themeMode` (auto/light/dark) drives readonly `darkMode`. Auto follows matugen brightness if `barUseMatugen`, else dark.
- Surfaces: pill, card (a step lighter than the pill), `cardPill` (control tracks). Keep text contrast on the white light pill.
- Fonts: UI `barFontFamily` (Montserrat); `fontFamily` is only the monospace fallback; `iconFont` for glyphs.
- `Notifications`, `OSD`, `Session` may still hardcode `#1e1e2e`; use Theme properties.

## QML and Quickshell traps

### Modules and imports
- From `Modules/<Name>/`, import `"../../Theme"` (`../Theme` silently resolves wrong).
- Each module dir needs its own import in `shell.qml`. A dir with `qmldir` doesn't expose unlisted siblings.
- Singletons need both `pragma Singleton` and root type `Singleton`. One broken file takes down the whole module.
- `Timer` / `Component` need `import QtQml`. `WlrLayershell` needs `import Quickshell.Wayland`.
- `Launcher` is instantiated once in `ShellRoot`, not inside `Variants`.

### Services and processes
- **Services are lazy.** `Mpris`, `UPower`, `Hyprland.workspaces`, `Pipewire`, `DesktopEntries` read empty until observed (keep the `Connections { onValuesChanged }` in each wrapper). Singletons are created on first property access: reference them from a load-time binding.
- `Process.command` is a **string list**. A bare string fails silently.
- **`running = true` on a running Process is a silent no-op.** Queue writes and drain on exit. For fire-and-forget app launches use `Quickshell.execDetached`.
- `StdioCollector` + `onStreamFinished` for one-shot output. **Streams need `SplitParser`** (`onRead`, set `splitMarker` before start); `StdioCollector` grows without bound.
- `DesktopEntry.command` is a list (field codes stripped). `DesktopEntries.applications.values`, populated after `applicationsChanged`.
- `Quickshell.screens` uses `.length`; `Quickshell.env()` is a method.
- `Mpris`: `trackTitle` / `trackArtist` / `trackArtUrl`. Listen to **`postTrackChanged`**, not `trackChanged` (stale data).
- `NotificationServer` and `PamContext` are **not** singletons: instantiate them.
- `PersistentProperties` doesn't survive restarts. Use `FileView` in `~/.local/state/quickshell/` (never `~/.config`, which is this repo): `blockLoading: true`, `printErrors: false`, plain assignment in `Component.onCompleted`, write only on changed content, create in `onLoadFailed`. See `Theme.themeMode`.

### Layout and delegates
- `Column` gives no width, `Row` no height alignment: set `width: parent.width` on Items in a Column. No anchors on direct Column/Row children.
- `Row` has no `horizontalAlignment`; wrap it in a full-width Item. Different fonts need a shared height plus `verticalAlignment`.
- Delegates: give the view an `id` (`myList.width`; `ListView.width` is silently 0).
- A `ListView` whose height binds to its own `contentHeight` renders nothing.
- A delegate can outlive its model row: guard `modelData`. For exit animations capture it in `Component.onCompleted` and hold a `RetainableLock`.
- A `PanelWindow`'s children don't auto-fill; use `anchors.fill: parent`.
- Child `visible` reports *effective* visibility. A page forced visible at load never fires `onVisibleChanged` (matters for probes).
- A component can't instantiate itself; recurse via `Loader { source: }` that is inactive by default.

### Hover, windows, masks
- Keep card MouseAreas **click-only** unless needed: a hover area steals `containsMouse` from the one below and collapses the island. Areas that must hover are OR'd into `Bar.qml`'s `hovered`. A whole-plate hover area conflicts with row hover: track a per-row hover index.
- A full-screen layer surface eats all input unless `mask` (a `Region`) restricts it. The mask also clips rendering. Regions ignore transforms: bind geometry explicitly for scaled items. Recovery: `pkill -f 'qs -p'`.
- Set `WlrLayershell.layer:` with **property syntax only** (a `WlrLayershell {}` block spawns a stray surface).
- Keyboard needs `WlrLayershell.keyboardFocus` (`WlrKeyboardFocus.None/Exclusive`); `focusable` isn't enough and OnDemand was never granted. Only take Exclusive on explicit user action.
- `PanelWindow` uses `implicitHeight`. One `IpcHandler` per target. IPC functions with parameters failed with "Function not found".

### Canvas and animation
- `clip: true` doesn't clip to `radius`, and OpacityMask didn't work: clip circular art with a Canvas arc.
- Canvas repaints only on `requestPaint()` (include theme color changes). If its height can pass through 0, repaint from its own `onHeightChanged`.
- `loadImage()` doesn't re-emit `imageLoaded` for cached URLs: also repaint on source change.
- `ctx.filter` blur is a no-op; `drawImage` ignores `sourceSize`. Start each `arc` where the path already is.
- `getImageData` (on the context) reads DPR-scaled pixels (real scale 1.6).
- Two animations on one property both run: always `stop()` the other before `start()`. In hover handlers, write dwell/grace state **before** clearing the flag holding `expanded`.
- `paused` keeps position; `running: false` restarts from `from`.
- `Easing` exists only as a grouped property; bezier is `easing.bezierCurve: [c1x,c1y,c2x,c2y,1,1]`.
- Item 3D rotation is perspective-projected.

## Hyprland traps (Lua config)

- `hyprctl keyword` is dead: use `hyprctl eval 'hl.config({...})'` / `hl.monitor({...})`, which **merge**. Pass as `["hyprctl","eval",snippet]`; use compact `{a=1,b=2}`. Errors aren't reliably non-zero (syntax errors can exit 0): check output too.
- Dispatch takes a Lua dispatcher: `Hyprland.dispatch("hl.dsp.focus({workspace = 3})")`. Legacy strings (also via `hyprctl dispatch`) are syntax errors.
- `Hyprland.workspaces` is unordered and includes special `-98`: filter `id > 0` and sort. Its `valuesChanged` doesn't fire on active change.
- Fullscreen hides all non-Overlay layers (alpha 0, maybe up to a minute after exit). Not a bug: check `hyprctl -j clients` first.
- A GPU-saturating game can break EGL for new `qs` instances (`eglError 0x3003`): run `QT_QUICK_BACKEND=software setsid qs`. The dead instance may be named `quickshell`, not `qs`.

## Bar and island (`Modules/Bar`)

The pill holds media, usage, session, workspaces + clock, network/volume/memory/battery. Hovering pops a 600×400 card from the top center; the pill never moves.

**Opening logic**
- Opens after `hoverOpenDelay` (150ms) of resting hover; closes after `collapseGrace` (350ms), restarted only if the card was actually open (else a flick opens it).
- `expanded` = settled hover (unless `keyboardDismissed`) / grace / `sessionPinned`, suppressed while the workspace switcher shows. If already open when the cursor arrives, skip the dwell.
- SUPER+L → `qs ipc call island session` (pinned until the cursor arrives). Rofi powermenu is SUPER+SHIFT+L. No ESC: the bar never takes focus except the Wi-Fi password and SUPER+L's session page.
- `islandPage` survives the collapse and resets to `media` when fully closed.

**Animation and geometry**
- One `pop` value drives clip height, horizontal scale and mask. `popIn` 300ms bezier (slight overshoot, needs `popOvershoot` 1.12 and window headroom); `popOut` 200ms OutCubic.
- Pill and card are Canvases: the pill paints tangent fillets at the card junction tracking the visible overhang; the card's bottom radius tracks visible height. The pill's input mask stays 40px tall.
- Left tab strip (56px, expands to 150px with labels on hover; overlays content). Page content margins: 80 left, 28 right, 16 bottom. Switch pages by hovering tabs; selected = accent fill + black left edge block.

**Pages** (8 tabs in this order, plus Wi-Fi with no tab)

| Page | File | Notes |
|---|---|---|
| media | in Bar | Spinning art, transport pill, cava bars, blurred art wash, persisted small/big disc switch (`media-size`) |
| usage | `UsageCard` | CPU, memory, GPU, disk, battery `StatCell`s; `n/a` when unavailable |
| theme | `ThemeCard` | auto/light/dark, brightness, wallpaper grid; "Select path" is an unwired placeholder |
| volume | `VolumeCard` | master + per-app sliders; no mute button (deliberate) |
| capture | `../Capture/Capture` | screenshots + clipboard history |
| notifications | `NotificationsCard` | Wi-Fi/BT/DND/Battery tiles + history |
| displays | `MonitorCard` | monitor settings |
| session | `SessionCard` | avatar (`avatar.png`), user@host, lock/logout/reboot/shutdown |
| network | `NetworkCard` | from the Wi-Fi tile's ">" or right-click; own back chevron |

**Page behavior**
- Page services are `active`-gated: flip and `refresh()` in `onVisibleChanged`; nothing forks while closed.
- List style: `cardHighlight` plate r10, faint 2px `cardDim` (0.1) dividers, none on the last row, no scrollbar (partial row hints scroll).
- Sliders: local value while dragging, writes throttled to 100ms.
- **Session power cells are hold-to-activate (800ms).** Release/leave cancels, and hiding the card **must** `cancelHold()` every cell, or a hidden animation can still shut the machine down. Light cells from `containsMouse`, clear hover on hide.
- **Session keyboard route:** SUPER+L's pin selects the first cell and takes `keyboardFocus` Exclusive (`SessionCard.keyboardActive` → `Bar.keyboardActive` → `shell.qml`). Left/Up and Right/Down walk the row (wrapped), holding Space/Return runs the same 800ms ring on the selected cell; releasing early (or moving the selection) cancels. A mouse press takes the hold over from a key that is still down. Losing `activeFocus` cancels the hold. The pin releasing on cursor arrival ends the keyboard mode, so a hover-opened session page never holds the keyboard.
- **Network:** keyboard goes Exclusive only while the credential panel is open (`keyboardActive` → `shell.qml`, also holds the island open). Block connects while one is in flight.
- **Enterprise (802.1X):** the panel adds a Username field plus header pills for PEAP/MSCHAPv2 ↔ TTLS/PAP and a `Verify CA` toggle (off by default; on = `802-1x.system-ca-certs yes`). `Network.connectEnterprise` runs two steps — `connection add`/`modify` then `connection up` — because `device wifi connect` cannot carry 802.1X settings; the action queue is a list of argv steps, not one command. Saved enterprise rows still use `connectSaved`; the trash glyph forgets the profile so the panel can rewrite it.
- **Displays:** read `hyprctl monitors all -j` (includes disabled/mirrored outputs); write via `hl.monitor`, only changed fields; offer only listed modes (unsupported ones fall back silently); rotations 0–3 only; validate output names; **never disable the last active display**; `mirrorOf` is the source's ID as a string; `mirror=""` unmirrors. Keep dropdown data stable across the 2s poll. Put open-dropdown `z` on the row.
- **Capture:** `hyprshot` (`-z` for region only) into `~/Pictures/Screenshots/`, `-f` name with `-2` suffixes; ignore exit code; dismiss the island first. `animations.lua` disables `layers`, `fadeLayersIn`, `fadeLayersOut` so the freeze doesn't animate. OBS record/stream was removed (use its tray menu).
- **Clipboard:** autostart is `wl-paste --watch cliphist store > /dev/null`; **the redirect is required** or images are dropped. `cliphist delete` takes IDs on **stdin** (argv silently does nothing). Validate IDs `/^\d+$/` before shell use. Pins live in `clipboard-pins`; Clear deletes only unpinned (never `wipe`); deleting a pinned row removes the pin first.
- **Media art:** pause the spin with `paused`. The wash uses a separate static `artBuffer` canvas (additive multi-tap blur over opaque black, cover-fit, clipped to the card); it must call `card.requestPaint()` at the **end** of its own paint or art lags one track. Tune with `artBackdropAlpha`, `blurSize/Step/Passes`.

**Bar details**
- Media marquee: seamless one-period loop; fixed 180px with a player, text width without one. Measure overflow against the fixed width (avoids a binding loop).
- Clock `x` is clamped between the workspace pill and right group (centered when possible); its hover zone is bounded too.
- Battery percentage reveals on hover, driven by `onEntered/onExited` (binding width to `containsMouse` loops).

## Workspace switcher (`WorkspaceSwitcher.qml`)

- A 700×187 plate (padding 24 all sides) below the bar, opened by resting on the workspace pill (150ms in, 200ms grace). It suppresses the island; SUPER+L dismisses it until the cursor leaves; a tray menu takes priority.
- Tiles are live thumbnails with no container; active = 2px accent ring, hover = fixed white veil (visible on captures in both themes). Uses `Bar.qml`'s `workspaces` model. Wheel must drive `contentX` manually.
- **Geometry comes from `hyprctl clients -j`** (polled 400ms + on model changes); `HyprlandToplevel.lastIpcObject` stays empty for new windows. The toplevel model only supplies the `wayland` capture handle.
- `ScreencopyView`: set `constraintSize` (`sourceSize` is read-only), gate on `hasContent`, `live` only while open. No grim polling (too costly).
- Coordinates are logical, monitor size physical: divide by `scale`, swap axes for odd `transform`. Reassign `blocks` only when content changes.

## Tray (`TrayMenu.qml`, icons in Bar)

- QML menus via `QsMenuOpener`, not `display()`. `//@ pragma UseQApplication` remains for the session `FileDialog` (needs full restart).
- Recursion via `Loader { source: "TrayMenu.qml" }` with `openEntry: null` default; `menuHandle` uses `Qt.binding`. A `QsMenuEntry` is itself the child handle.
- No `entry.visible` property. Height sums rows (28) and separators (9), capped at 420; width fixed 240. Submenu `y` via `mapToItem`; opens leftward.
- Latch `liveHandle` and mask on `trayMenuShowing` so the close animation has content. Only the root level pops. Position with `trayRight - width` (can't anchor to a non-sibling).
- Retracts on hover-out (200ms grace; the anchoring icon counts as inside). **Don't use `HyprlandFocusGrab`.** Full-surface click catcher while open. Items without a menu just dismiss.
- Icons keep brand colors in an always-dark pill. Left = `activate()` (menu if `onlyMenu`), right = menu.
- Mock SNI for tests (`/tmp/opencode/traymock/sni.py`, if present) must start **after** the shell.

## Notifications

- Quickshell replaces swaync (masked via `systemctl --user mask swaync.service`; package removal needs sudo).
- **Set `notification.tracked = true`** or it is deleted silently. `keepOnReload: true`; advertise body/actions/image support.
- DND: record to history first, then `tracked = !dnd`; turning it on dismisses visible popups.
- `expireTimeout`: `>0` ms, `0` sticky, `<0` default (5000ms). Discord sends `-1`.
- Prefer `notification.image` (avatar) over `appIcon`. Guard `iconPath("")`.
- Popup stack: newest on top via an identity-diffed `ListModel` mirror. The view has **constant geometry** (584px) or the slide-out transition dies; only the wrapper tracks `contentHeight`. `displaced` animates `x` only.
- Card: content-sized height, 14px margin all sides, 38px image, summary + time, two-line dim body.
- History (`NotificationHistory`, JSON `notification-history`): 100 entries, plus DND flag. Copy avatars to `notification-images/` on receipt (one throwaway `Image` each); unlink on every delete path; sweep orphans at boot.

## Launcher

- `qs ipc call launcher toggle|open|close`. Arrows wrap, Enter launches, Esc/outside click closes. Hover moves selection.
- **Must be `WlrLayershell.Overlay`** (else dead over fullscreen) with `keyboardFocus` Exclusive while open.
- **Always mapped** (toggling `visible` drops frames); the mask collapses when closed. Reset filter after pop-out finishes.
- Filter via `onTextEdited` (a `text:` binding breaks). Launch with `execDetached`.
- Fuzzy subsequence score divided by `1 + length * 0.02` (divisive on purpose; keep "dc" → Discord, "vs" → VS Code, stable alphabetical ties).
- 500px card popping from the bottom edge, fixed 7×40 list, fillet tabs. Selection is a translucent `cardForeground` veil (not yellow), square.

## Lock

- `qs ipc call lock lock` (also the session Lock cell). **No unlock IPC, by design.**
- ext-session-lock (`WlSessionLock`): one surface per screen, shared state. Only `locked = true` keybinds work.
- PAM via `pam.d/lock` (`pam_unix` only; `configDirectory`). Read `pam.message` / `responseRequired` (signal args are undefined). A failed conversation is dead: re-arm with `active = false; active = true`, stashing typed input.
- **No attempt cap and no faillock, by choice.** Don't show attempt counts. Don't reuse `system-auth` (15-minute lockout).
- hyprlock is only the `PamError.StartFailed` fallback. Caps lock is polled from `hyprctl -j devices` while locked.
- Test with `pamConfig` overrides (`test-permit`, `test-unix`) and `lock()` / `submit()` only.
- **Hang recovery:** TTY (Ctrl+Alt+F3), `WAYLAND_DISPLAY=wayland-1 XDG_RUNTIME_DIR=/run/user/1000 qs`, then `qs ipc call lock lock`. Killing the shell alone leaves the session locked.

## Services (why they shell out)

| Service | Source and gotchas |
|---|---|
| `Audio` | `wpctl` (Pipewire sink never becomes ready) |
| `AppAudio` | `pactl`, 2s poll, queued writes |
| `Network` | `nmcli` (`Networking` is empty). `radioActive` (tile) / `pageActive` (picker). Unescape `\:` `\\`; force rescan only on open/Rescan; `--wait 30`; queued actions |
| `Bluetooth` | `bluetoothctl`; `rfkill unblock bluetooth` before power on; `Powered:` line is tab-indented |
| `PowerProfiles` | `powerprofilesctl` (saver ↔ balanced). Also syncs blur/opacity with the profile; restore values mirror `effects.lua`; mark applied only on success |
| `Battery` | prefer the `isLaptopBattery` UPower device over `displayDevice` |
| `Memory` | `/proc/meminfo`, `MemAvailable` |
| `Cpu` / `Gpu` / `Disk` | `/proc/stat` deltas / `nvidia-smi` / `df -B1 /` (used/size, not df's %) |
| `Brightness` | `brightnessctl -m`, write with `-d` |
| `Monitors` | `hyprctl`, see Displays |
| `Wallpapers` | `~/.config/rofi/wallpapers` (not in repo): `awww img` then `matugen image --prefer saturation`, separate argv; queue newest pick. WebP needs `qt6-imageformats` |
| `Cava` | headless cava with `cava-raw.conf`, 32 bars, 0–1000, `SplitParser`. **Always on** (~375ms cold start); gate painting only |

Also: `Media`, `ClipboardPins`, `NotificationHistory`, `Matugen`.

## Icons

- Status icons are Nerd Font glyphs (`Theme.iconFont` = `JetBrainsMonoNL Nerd Font`), set explicitly. **No SVG status icons** (no `currentColor`). App icons use `iconPath` + `Image`.
- Coverage is per codepoint: FA `f000–f381`, MDI `f0001–f1af0` (e.g. `F538` is tofu). Verify with `fc-query` / fontTools. Above U+FFFF use surrogate pairs.
- Glyph `Text` width follows ink, not advance: put it in a fixed-width box and center it.
- Two-tone marks are drawn in QML (`HeaderIcon.qml`, fixed black/white).

## Cross-package coupling and Git

- matugen templates (`src/matugen/.config/matugen/templates/`) output to hypr, rofi, kitty, cava, quickshell, with optional `post_hook`.
- Hypr's generated `config/colors.lua` is currently **unused** (`require` commented out; hyprlock uses `colors.conf`). Re-enable or remove: undecided.
- The five matugen outputs are `skip-worktree` (repo holds seeds): `Theme/Colors.qml`, `src/hypr/.config/hypr/config/colors.lua`, `src/kitty/.config/kitty/custom.conf`, `src/cava/.config/cava/themes/custom`, `src/rofi/.config/rofi/colors.rasi` (full paths in `config.toml`). `install.sh` re-marks them. To commit a change: `git update-index --no-skip-worktree`, commit, re-mark. Don't use `assume-unchanged`.

## Don't retry

- 3D tilt on the media disc (reads as an oval without a real side wall).
- ESC-to-close on the island; `HyprlandFocusGrab` for tray menus.
- `Screen Corners` while clean screenshots matter.

## graphify

Knowledge graph in `graphify-out/`.

- On `/graphify`, use the installed graphify skill first.
- If `graph.json` exists, query it before grep or reading source, and tell subagents the same: `graphify def|callers|callees NAME` (`--depth 3`), `chain FROM TO`, `importers FILE`, `tests NAME`, `outline FILE`, `query "<question>"`, `path "<A>" "<B>"`, `explain "<concept>"`, `section "<heading>"`. Read raw files only for the lines indicated; `callers` already cross-checks with rg.
- Use `graphify-out/wiki/index.md` for navigation; `GRAPH_REPORT.md` only for broad architecture review.
- After code changes run `graphify update .`.
- Dirty or large `graphify-out/` diffs are expected; don't flag them or skip hooks. Skip graphify only for stale-graph tasks or on request.