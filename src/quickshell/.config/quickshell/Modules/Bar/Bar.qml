// Bar.qml — floating pill top bar with a dynamic island.
//   left:   "//" + now playing (circular art, scrolling "Artist - Song") + workspaces
//   center: clock — hover it and a media card pops open from the top center
//   right:  tray, network, volume, battery
//
// SUPER+L opens the island straight on the session page (hyprland runs
// `qs ipc call island session`); SUPER+L again, or leaving the active
// area, closes it. The rofi powermenu that used to live on SUPER+L
// moved to SUPER+SHIFT+L.
//
// The window reserves the pill's band via exclusiveZone in shell.qml, so
// windows are pushed down while the pill still floats centered inside it.
// The card pops open past that band, which is why the window is taller
// than the reservation and carries an input mask tracking both the pill
// and the card: without the mask the transparent area around them would
// swallow every click meant for the windows underneath.
import QtQml
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.SystemTray
import "../../Theme"
import "../../Services"
// Capture lives in its own directory (Modules/Capture), so it needs an
// import of its own — QML imports do not propagate between files, and
// a sibling type like SessionCard resolves only because it sits in
// this same directory.
import "../Capture"

Item {
    id: root

    // load-bearing: as a child of the PanelWindow, this Item does not get
    // resized to fill the window's content item on its own. Without this the
    // root is 0x0 and the pill's horizontalCenter anchor centers against
    // nothing, parking half the pill off the left edge.
    anchors.fill: parent

    readonly property int barHeight: 40
    readonly property int topMargin: 8
    readonly property int barWidth: 1000
    // the card is 3:2 at half the bar's width — 600x400
    readonly property int cardWidth: 600
    readonly property int cardHeight: 400
    readonly property int cardRadius: 24
    // the menu column's strip down the card's left edge — the tab
    // buttons' own region (40 wide, flush at the card's edge), painted
    // in the bar's color against the darker card body (see the card
    // canvas). The page content clears it with its left margins.
    readonly property int cardColumnWidth: 56
    // the media page's playback progress line, at the very bottom of the
    // card — painted in the card canvas, where the rounded silhouette is
    // already clipped, so it runs from the menu column strip to the
    // card's right edge without carrying any margins.
    readonly property int mediaProgressHeight: 10
    // the media page's cava visualizer: each bar is a stack of squares
    // this wide (the square is as wide as the bar, which is what makes
    // the column read as blocks), gap this far apart, at this alpha.
    //
    // The alpha is the one to reach for if the field reads too heavy or
    // too faint. It came down from the 0.7 the 2px stems wore: a full
    // stack of 10px squares carries several times the ink a 2px stem
    // did, so the same alpha would have multiplied the backdrop's
    // weight by about four.
    readonly property int visualizerSquare: 10
    readonly property int visualizerSquareGap: 4
    readonly property real visualizerAlpha: 0.3
    // the column's width while expanded — wide enough for a glyph plus
    // each menu's label. The card never resizes to accommodate it; the
    // expanded column simply overlays the page content underneath.
    readonly property int columnExpandedWidth: 150
    readonly property int workspacePillHeight: 30
    readonly property int workspaceCircleSize: 22
    // the workspace pill's right edge in bar coordinates — the left
    // boundary the clock and its hover zone must clear. The pill is
    // the last item in the left row, so its right edge is where the
    // row's content ends; it grows ~26px per workspace past the four
    // placeholders, reaching ~x530 at ten workspaces — well past
    // where a clock centered in the 1000px pill would start (~x430).
    readonly property real workspaceRight: leftRow.x + workspacePill.x + workspacePill.width
    // The tray pill's right edge, in root coordinates — what the tray menu
    // hangs off. Computed, not anchored: QML refuses an anchor to an item
    // that is not a parent or sibling ("Cannot anchor to an item that isn't
    // a parent or sibling"), and trayPill is a grandchild of the pill canvas,
    // so `anchors.right: trayPill.right` is silently dropped and leaves the
    // menu at x=0. This is the same chain workspaceRight walks from the other
    // side: the pill is centered, and everything inside it is laid out from
    // the pill's own origin.
    readonly property real trayRight: (width - barWidth) / 2
        + rightRow.x + trayPill.x + trayPill.width
    // the pop's overshoot headroom. The pop-in bezier peaks at ~1.02x, so
    // the clip runs wider than the card and the window runs taller than
    // the card's resting bottom — without both, the overshoot gets shaved
    // off by the clip's side edges and the window's bounds respectively.
    readonly property real popOvershoot: 1.12

    // window geometry for shell.qml — the card's resting bottom plus
    // slack for the pop's overshoot (the 8 is the original clearance)
    readonly property int windowHeight: topMargin + barHeight + cardHeight + 8 + (cardHeight + cardRadius) * (popOvershoot - 1)

    // the pill and the card, so shell.qml can point its input mask at both
    readonly property Item pillItem: pill
    readonly property Item cardItem: cardClip

    // The wifi page's password panel holds the keyboard while it is
    // open, and the session page holds it for as long as SUPER+L's pin
    // does. A layer surface cannot receive keys at keyboardFocus None,
    // so shell.qml reads this and flips the bar window to Exclusive —
    // the launcher's proven flip on an already-mapped surface. Both are
    // tied to an explicit keyboard action, never to hover: a hover-opened
    // island must never take the keyboard away from the desktop, but a
    // field the user just clicked into, or a menu the user just summoned
    // with a key, must.
    readonly property bool keyboardActive: networkPage.keyboardActive
        || sessionPage.keyboardActive

    // ---- the tray menu ----------------------------------------------------
    // The SystemTrayItem whose dbusmenu is showing, or null. The menu itself
    // is TrayMenu.qml, a child of this file rather than a platform menu:
    // SystemTrayItem.display() opens Qt's native menu at the cursor, which
    // renders outside the bar's palette entirely.
    //
    // Only one menu is ever open, and it is identified by its tray item so a
    // second right-click on the same icon toggles it shut instead of
    // reopening the same tree.
    property var trayMenuTarget: null
    readonly property bool trayMenuOpen: trayMenuTarget !== null
    // Open OR still on screen. Closing is animated (TrayMenu's pop-out), and
    // the window mask and the click-outside catcher have to outlive the
    // target by those 200ms — the mask clips rendering as well as input, so a
    // mask that collapsed on trayMenuOpen would cut the plate off mid-shrink.
    readonly property bool trayMenuShowing: trayMenuOpen || trayMenu.pop > 0

    function closeTrayMenu() {
        root.trayMenuTarget = null
    }

    // ---- the menu's hover-out ---------------------------------------------
    // Which tray item the cursor is on, or null — written by the icons' own
    // MouseAreas. Only the icon that owns the open menu reads it: the plate
    // hangs from that icon, so the cursor sitting there after a right-click
    // must not count as having left. Right-clicking an icon and watching the
    // plate retract under a still cursor would be the obvious failure.
    property var trayHoveredItem: null
    readonly property bool trayMenuAnchorHovered:
        trayHoveredItem !== null && trayHoveredItem === trayMenuTarget
    // "Inside" the menu: its plate, any submenu hanging off it, or the icon it
    // belongs to. Everything else starts the grace below.
    readonly property bool trayMenuInside: trayMenu.pointerInside || trayMenuAnchorHovered
    // The menu retracts when the cursor leaves it, the way a native menu does.
    // The grace is for the two gaps that are not a dismissal: the 4px between
    // a row and its submenu, and the frame or two between leaving the icon and
    // landing on the plate (the two are flush, so that one is only ever a
    // frame). 200ms is long enough for both and short enough that a menu never
    // outlives the cursor's departure.
    Timer {
        id: trayMenuLeaveGrace
        interval: 200
        onTriggered: if (!root.trayMenuInside) root.closeTrayMenu()
    }
    onTrayMenuInsideChanged: {
        if (trayMenuInside)
            trayMenuLeaveGrace.stop()
        else if (trayMenuOpen)
            trayMenuLeaveGrace.restart()
    }
    // The menu is only ever opened by a right-click on its own icon, so this
    // is normally already inside — but a menu opened with the cursor anywhere
    // else (an IPC route, a future bind) must not sit there forever.
    onTrayMenuOpenChanged: {
        if (trayMenuOpen) {
            if (!trayMenuInside)
                trayMenuLeaveGrace.restart()
            // one menu at a time: the tray menu has the window while it shows
            root.switcherOpen = false
        } else {
            trayMenuLeaveGrace.stop()
        }
    }

    function toggleTrayMenu(item) {
        // an SNI with no dbusmenu has nothing to show. Opening on one would
        // put the full-surface mask up over an empty plate, so a right-click
        // there just dismisses whatever was open.
        if (!item || !item.hasMenu) {
            root.closeTrayMenu()
            return
        }
        root.trayMenuTarget = root.trayMenuTarget === item ? null : item
    }

    // ---- the workspace switcher -------------------------------------------
    // A separate pop-out menu (WorkspaceSwitcher.qml) hanging off the bar's
    // bottom edge at the top centre, opened by resting the cursor on the
    // workspace pill. It occupies the island's own footprint, so the island
    // is suppressed while it is showing — see `expanded` below.
    //
    // The open is dwell-gated like the island's, and the close is a
    // hover-out with a grace, the tray menu's mechanism. The plate's top edge
    // is flush with the pill's foot (both sit on the bar's bottom edge), so
    // the grace only ever covers the frame or two of a move between the two,
    // or across the 12px gaps between tiles.
    property bool switcherHovered: false
    property bool switcherOpen: false
    // Set when something outranks the hover — SUPER+L, which must put the
    // session page up. Without it the dwell would simply reopen the plate
    // 150ms later under a cursor that never moved, and the keybind would
    // lose. Cleared when the cursor actually leaves, so the next rest on the
    // pill opens normally.
    property bool switcherDismissed: false
    // open OR still on screen: the mask and the island's suppression have to
    // outlive the flag by the 200ms shrink, or the plate gets clipped
    // mid-animation and the island pops up through it.
    readonly property bool switcherShowing: switcherOpen || switcher.pop > 0
    readonly property bool switcherInside: switcher.pointerInside || switcherHovered
    Timer {
        id: switcherOpenDelay
        interval: root.hoverOpenDelay
        // two menus at once would fight for the same window: a tray menu
        // already up owns it (it is the only one with a full-surface catcher)
        onTriggered: if (!root.trayMenuShowing) root.switcherOpen = true
    }
    Timer {
        id: switcherLeaveGrace
        interval: 200
        onTriggered: if (!root.switcherInside) root.switcherOpen = false
    }
    onSwitcherInsideChanged: {
        if (switcherInside) {
            switcherLeaveGrace.stop()
            // an island that is already up shares this footprint: let it
            // retreat now rather than after its own 350ms linger, so the two
            // do not animate through each other during the dwell
            collapseGrace.stop()
            if (!switcherOpen && !switcherDismissed)
                switcherOpenDelay.restart()
        } else {
            switcherOpenDelay.stop()
            // the cursor is off the bar and the plate: the keyboard's claim
            // is spent, and the next hover may open again
            switcherDismissed = false
            if (switcherOpen)
                switcherLeaveGrace.restart()
        }
    }
    onSwitcherOpenChanged: {
        if (switcherOpen) {
            // the two menus share one footprint: drop the island's linger so
            // it retreats instead of sitting under the plate
            collapseGrace.stop()
        } else if (root.switcherInside && !root.switcherDismissed) {
            // still on the pill: the dwell re-arms, so a cursor that dips off
            // the plate and back gets it again. The island is not a worry
            // here — the workspace pill sits in the bar's own band, outside
            // cardZone and clockZone, so `hovered` is false and nothing else
            // opens in the plate's place.
            switcherOpenDelay.restart()
        }
    }
    // the switcher's geometry, so shell.qml's input mask can track its pop
    readonly property int switcherWidth: switcher.menuWidth
    readonly property int switcherHeight: switcher.menuHeight
    readonly property real switcherPop: switcher.pop
    // dynamic island state. Derived from the two hover zones below rather
    // than stored, so there is no signal ordering to get wrong.
    //
    // The grace timer matters more than it looks: the card lives outside
    // the window's input mask until it has finished swiping down, so a
    // cursor moving quickly from the clock toward the card can outrun the
    // growing container, slip out of the mask, and close the island on
    // its way in. Holding `expanded` for a moment after the cursor leaves
    // gives the container time to finish and the cursor time to land.
    // Which menu the card shows: "media" (clock hover), "volume"
    // (volume-icon hover), "session" (SUPER+L), or one of the tab
    // column's pages. Resets to media whenever the island collapses,
    // so the clock always opens the media page fresh.
    property string islandPage: "media"

    // The tab column expands on hover: 56px of icon-only strip at rest,
    // widening to columnExpandedWidth to reveal each menu's label.
    // columnWidth is what everything binds to; columnExpand is the
    // animated 0 -> 1 progress driving it. The card never resizes to
    // accommodate the expansion — the column overlays the page content
    // underneath, and only while the cursor is on it, so nothing stays
    // covered.
    property real columnExpand: 0
    readonly property real columnWidth: cardColumnWidth
        + (columnExpandedWidth - cardColumnWidth) * columnExpand

    Behavior on columnExpand {
        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
    }

    // hovering anywhere on the column — the strip itself or any of the
    // eight buttons — holds the island open and the column expanded
    property bool columnHovered: columnZone.containsMouse
        || mediaTab.containsMouse
        || usageTab.containsMouse
        || themeTab.containsMouse
        || volumeTab.containsMouse
        || captureTab.containsMouse
        || sessionTab.containsMouse
        || notificationsTab.containsMouse
        || displayTab.containsMouse

    onColumnHoveredChanged: columnExpand = columnHovered ? 1 : 0

    // Derived hover keeps the card open while the cursor is over it
    // regardless of page. The tab buttons take hover events of their
    // own (they switch pages on enter), so they arrive here through
    // columnHovered rather than relying on hover falling through to
    // cardZone — the same OR-in that keeps a resting cursor on a
    // button from reading as a mouse-exit. The session page's power
    // cells are the third case: they take hover so a hold cancels when
    // the cursor walks off, which would otherwise steal cardZone's
    // hover and collapse the island under a resting cursor, so they
    // report up through SessionCard.hovered.
    property bool hovered: cardZone.containsMouse
        || columnHovered
        || (islandPage === "media" && clockZone.containsMouse)
        || (islandPage === "session" && sessionPage.hovered)
        || (islandPage === "capture" && capturePage.hovered)
        || (islandPage === "notifications" && notificationsPage.hovered)
        // The wifi page's password panel: while a field the user
        // clicked into is holding the keyboard, the card must not
        // collapse just because the cursor wandered off it. OR-ing in
        // keeps `hovered` true through the exit, so the handoff never
        // clears hoverSettled and the island simply stays up until the
        // panel closes. (The keyboard grab itself is shell.qml's.)
        || (islandPage === "network" && networkPage.keyboardActive)

    // ---- the keyboard-opened session menu ---------------------------------
    // SUPER+L pins the island open on the session page with the cursor
    // nowhere near it. The pin is released the moment the cursor
    // reaches the island (onHoveredChanged), from which point the
    // ordinary hover rules apply — so "hover, then leave the active
    // area" closes it exactly like a hover-opened card. SUPER+L again
    // dismisses it outright.
    property bool sessionPinned: false

    // Set when the toggle closes the island while the cursor is resting
    // on it: without the latch the hover zones would reopen the card
    // under a stationary cursor. Cleared the moment the cursor actually
    // leaves, so the next hover behaves normally.
    property bool keyboardDismissed: false

    // ---- the open dwell ---------------------------------------------------
    // A slight rest before the island opens. `expanded` used to follow
    // `hovered` directly, so merely crossing the bar on the way somewhere
    // else popped the card open on the first hover event (LO's call —
    // "make the topbar less sensitive"). The cursor now has to stay on a
    // hover zone for hoverOpenDelay before the card follows it.
    //
    // Only the OPENING is delayed. Closing is untouched: collapseGrace
    // still holds the card through the linger after the cursor leaves, and
    // sessionPinned still opens instantly from the keyboard. That matters
    // for the hover handoff — an island that is already up when the cursor
    // arrives (pinned open from SUPER+L, or still inside its close grace)
    // settles the dwell immediately instead of dropping out from under the
    // cursor on the way in, which is why `hoverSettled` is forced rather
    // than timed there.
    //
    // Tune here: 150 is "slight". Too low and a fast pass-over still
    // catches the bar; too high and a deliberate hover feels ignored.
    readonly property int hoverOpenDelay: 150
    property bool hoverSettled: false

    Timer {
        id: openDelay
        interval: root.hoverOpenDelay
        onTriggered: root.hoverSettled = true
    }

    // The switcher shares this footprint, so it wins it outright: the island
    // is suppressed for the whole time the plate is up, including its
    // shrink. `switcherShowing` is the latch — see the switcher block above.
    readonly property bool expanded: !switcherShowing
        && ((hovered && hoverSettled && !keyboardDismissed)
            || collapseGrace.running
            || sessionPinned)

    onHoveredChanged: {
        if (hovered) {
            // read before anything changes: an island that is already open
            // takes the cursor with no dwell at all
            var wasOpen = root.expanded
            // Settle the dwell BEFORE releasing the pin. Clearing the pin
            // first re-evaluates `expanded` with neither the pin nor the
            // dwell holding it — a momentary false that starts popOut, which
            // the dwell flag's assignment then undoes with popIn. Two
            // animations on one property both keep running (Qt does not stop
            // the old one), so they fight over `pop` for the rest of the
            // collapse and the card shimmers at double the frame rate. With
            // the dwell already set, clearing the pin changes nothing.
            if (wasOpen) root.hoverSettled = true
            root.sessionPinned = false
            collapseGrace.stop()
            if (!wasOpen) openDelay.restart()
        } else {
            // the dwell only ever counts toward an opening; a cursor that
            // leaves has to serve it again on the way back
            openDelay.stop()
            // read BEFORE anything changes: `expanded` is what says whether
            // there is actually a card up to linger for
            var wasUp = root.expanded
            // a capture in flight must not restart the grace timer:
            // the cursor leaves the collapsing card, and the reopen
            // that follows would put the island back under the
            // cursor — and into the shot — before slurp has grabbed
            // it. See captureDismissing below.
            if (!root.captureDismissing) {
                root.keyboardDismissed = false
                // Only a card that was genuinely open earns the linger.
                // Restarting the grace unconditionally is what let a flick
                // through the bar open it: the dwell had not finished, so
                // there was nothing to hold — yet collapseGrace.running is
                // itself part of `expanded`, so the timer opened the card
                // for its full 350ms on the way past. (LO's call — "when
                // user flicks cursor on topbar it still open".)
                //
                // The restart comes BEFORE the dwell flag is cleared, for
                // the reason spelled out in the hovered branch above:
                // clearing the flag first drops `expanded` for one
                // evaluation (neither dwell nor grace holding it), and the
                // popOut that starts there is never stopped by the popIn the
                // grace restart starts a statement later.
                if (wasUp) collapseGrace.restart()
            }
            root.hoverSettled = false
        }
    }

    onSessionPinnedChanged: {
        if (sessionPinned) {
            // the keyboard route outranks a hover-opened switcher: SUPER+L
            // must put the session page up, so the plate gets out of its way
            // — and stays out of it until the cursor leaves
            root.switcherDismissed = true
            root.switcherOpen = false
            root.islandPage = "session"
        }
    }

    Timer {
        id: collapseGrace
        interval: 350
        // Holds the card open through the linger after the cursor leaves.
        // The page is deliberately not touched here — it survives the
        // collapse and resets once the card is fully gone (popOut below),
        // so the shrink animates the menu the user was last looking at
        // instead of flashing the default mid-animation.
    }

    // ---- the capture dismissal ------------------------------------------
    // The capture page dismisses the island before firing its shot:
    // slurp takes the input grab, and the card would be in the
    // frame. The dismissal latches the island shut under the resting
    // cursor the way dismissSession does, but it runs into the grace
    // timer on the way out — the cursor leaves the shrinking card,
    // hovered goes false, and collapseGrace holds `expanded` long
    // enough for the card to pop back open under a stationary
    // cursor. captureDismissing is Capture.qml's `dismissing`, held
    // from the pill click until the shot is on its way, and it gates
    // that reopen (see the guard in onHoveredChanged above).
    property bool captureDismissing: capturePage.dismissing

    onCaptureDismissingChanged: {
        if (captureDismissing) {
            // the click: latch the island shut under the resting
            // cursor
            root.keyboardDismissed = root.hovered
        } else if (!root.hovered) {
            // the shot is on its way and the cursor is off the card:
            // release the latch so the next hover opens normally. If
            // the cursor somehow made it back onto the card, the
            // latch holds until it leaves again — the same sticky
            // behaviour the keyboard toggle has.
            root.keyboardDismissed = false
        }
    }

    // ---- the session menu over IPC ----------------------------------------
    // hyprland binds SUPER+L to `qs ipc call island session`; the rofi
    // powermenu that used to live on SUPER+L moved to SUPER+SHIFT+L.
    // The toggle closes an island already showing the session page and
    // opens one otherwise. One handler per bar: with several monitors
    // the IPC registry keeps the first registration and warns about the
    // rest, so exactly one island ever answers the call.
    function openSession() {
        root.keyboardDismissed = false
        root.sessionPinned = true
    }

    function dismissSession() {
        root.sessionPinned = false
        // hold hover off while the cursor rests on the card, or the
        // hover zones reopen the island the instant it is dismissed
        root.keyboardDismissed = root.hovered
    }

    IpcHandler {
        target: "island"
        function session(): void {
            if (root.expanded && root.islandPage === "session")
                root.dismissSession()
            else
                root.openSession()
        }
        function close(): void { root.dismissSession() }
    }

    // The card pops open from the top center instead of swiping down: one
    // progress value drives the clip's height — and with it the window's
    // input mask and the pill's roll fillets — plus the card's own
    // horizontal scale, so the card grows outward from the top center,
    // height from the bar's bottom edge and width from the center line.
    // In with a slight overshoot for the pop; out faster and without one,
    // so the card never dips below zero (a negative scale would mirror it).
    // The overshoot is a tamed bezier (~1.02x), not OutBack's 1.1x spring.
    property real pop: 0

    NumberAnimation {
        id: popIn
        target: root
        property: "pop"
        to: 1
        duration: 300
        // a tamed back-ease: the bezier's first control point lifts the
        // curve to ~1.02x before it settles, so the card keeps a hint of
        // life without the spring OutBack's 10% overshoot gave it
        // (measured: 1.0204 vs 1.1000). Qt 6 exposes the curve as a
        // flat list — c1x, c1y, c2x, c2y, endX, endY — not as
        // controlPoint1/2, and Easing is not creatable standalone.
        easing.type: Easing.Bezier
        easing.bezierCurve: [0.34, 1.25, 0.64, 1.0, 1.0, 1.0]
    }

    NumberAnimation {
        id: popOut
        target: root
        property: "pop"
        to: 0
        duration: 200
        easing.type: Easing.OutCubic
        // The page outlives the collapse: it holds the last active menu
        // through the whole shrink and resets to the default only once
        // the card is fully gone, so the flip happens behind nothing and
        // the shrink animates the menu the user was last looking at
        // instead of flashing media mid-animation. The next open either
        // claims its own page (clock, volume icon, tab buttons, SUPER+L)
        // or starts from this default. onStopped rather than onFinished
        // so a degenerate no-op collapse still resets, with the !expanded
        // guard dropping the interrupted case — the cursor coming back
        // mid-shrink stops popOut with the card on its way open, and
        // that must leave the page alone.
        onStopped: if (!root.expanded) root.islandPage = "media"
    }

    // Stop the other before starting one: two animations on the same property
    // both keep running (Qt does not cancel the earlier one), and the property
    // then takes whichever ticked last — a card shimmering at double the frame
    // rate instead of collapsing. The switcher and the launcher pair theirs the
    // same way.
    onExpandedChanged: {
        if (root.expanded) {
            popOut.stop()
            popIn.start()
        } else {
            popIn.stop()
            popOut.start()
        }
    }

    SystemClock {
        id: clock
        precision: SystemClock.Seconds
    }

    function launch(cmd) {
        proc.command = cmd
        proc.running = true
    }

    Process { id: proc }

    // ---- workspaces -----------------------------------------------------
    // Hyprland.workspaces carries the special workspace (-98), is unordered,
    // and only lists workspaces that actually exist. Workspaces 1-4 are
    // persistent — always shown, with plain placeholder entries when empty —
    // and any real workspace above 4 is appended after them, sorted.
    property var workspaces: []

    function reloadWorkspaces() {
        var all = Hyprland.workspaces.values
        var real = {}
        var extra = []
        for (var i = 0; i < all.length; i++) {
            if (all[i].id <= 0)
                continue
            if (all[i].id <= 4)
                real[all[i].id] = all[i]
            else
                extra.push(all[i])
        }
        extra.sort(function (a, b) { return a.id - b.id })

        var out = []
        for (var id = 1; id <= 4; id++) {
            if (real[id])
                out.push(real[id])
            else
                out.push({ id: id, active: false })
        }
        root.workspaces = out.concat(extra)
    }

    // Quickshell 0.3.2 interpolates the request raw into a Lua call
    // (hl.dispatch(<request>)). With this Hyprland's Lua config the legacy
    // string form ("workspace N") is a syntax error and the quoted form is
    // rejected as "expected a dispatcher" — the working request is a real
    // dispatcher object: hl.dsp.focus({workspace = N}). This also creates
    // the workspace on demand, which is what makes the 1-4 placeholders
    // clickable. Native workspace.activate() works too, but only for
    // workspaces that already exist.
    function activateWorkspace(id) {
        Hyprland.dispatch("hl.dsp.focus({workspace = " + id + "})")
    }

    // load-bearing: forces the lazy Hyprland service to populate
    Connections {
        target: Hyprland.workspaces
        function onValuesChanged() { root.reloadWorkspaces() }
    }

    Component.onCompleted: root.reloadWorkspaces()

    // ---- hover: the card column ----------------------------------------
    // Keeps the island open while the cursor is anywhere over the card,
    // including on the transport buttons — those don't take hover events
    // themselves (a MouseArea only accepts hover when hoverEnabled is
    // true), so hover falls through to this zone underneath. The tab
    // buttons DO take hover (they switch pages on enter), so they are
    // OR'd into `hovered` directly instead of relying on fall-through.
    //
    // Declared before the card so the card's buttons keep their clicks;
    // the window's input mask clips this zone to the card's real area.
    MouseArea {
        id: cardZone
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: root.topMargin + root.barHeight
        width: root.cardWidth
        height: root.cardHeight
        hoverEnabled: true
    }

    // ---- the card: its own element, flush under the bar -----------------
    // Declared before the pill so the pill paints over the card's top
    // strip: the card tucks up behind the bar by its corner radius, which
    // hides its rounded top corners and makes the junction seamless — no
    // gap between the two shapes. The clipped container's height tracks
    // the pop progress (0 -> cardHeight + cardRadius) while the card
    // scales outward from the top center, so the card grows out from
    // behind the bar's bottom edge instead of fading in over it.
    Item {
        id: cardClip
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: root.topMargin + root.barHeight - root.cardRadius
        // wider than the card by the overshoot headroom: the card scales
        // past its resting width on the way in, and a clip at exactly
        // cardWidth would shave the overshoot off and flash the card's
        // side edges square against the boundary
        width: root.cardWidth * root.popOvershoot
        height: root.pop * (root.cardHeight + root.cardRadius)
        clip: true

        // no fade — the clip does all the work: the card pops out
        // from behind the bar fully opaque, and retracts back into it
        // on collapse

        // ---- the media backdrop's blur, rendered once ----------------
        // The blurred wash cannot be recomputed per frame: 13 full-card
        // taps is ~3M pixels of blending, and the card canvas repaints on
        // every frame of the pop (its bottom corner radius tracks the
        // visible height). So the blur lives here, and the card composites
        // it with a single drawImage.
        //
        // This canvas is the card's exact geometry — same size, same
        // center, same top-center scale — and is declared before it, so the
        // card paints over it and it is never visible on its own. Its
        // paint is deliberately static: the art at the card's resting
        // size, so the canvas's own bounds do the revealing as the clip
        // shrinks and the pop needs no repaint here.
        //
        // "Never visible on its own" needs the clip in the paint to be
        // true: the card's paint is TRANSPARENT outside its rounded
        // outline, so a full-square buffer shows through in exactly those
        // four corner regions and the card reads as having square corners
        // (verified by composite readback — see the paint). The card's own
        // drawImage clips the wash to the card's LIVE silhouette; this
        // clips the buffer itself to the same silhouette at rest, which is
        // what the card shows at pop 1. The one divergence is the bottom
        // corners' radius while the card is shorter than 2*cardRadius —
        // the first ~40ms of the pop, when it is under 100px wide.
        //
        // The taps average additively ('lighter', one Nth of each copy):
        // source-over cannot reach an exact average, and measuring it
        // showed why — the last copy drawn survives at (1 - a/N)^(N-1) and
        // takes ~37% of the result, while the per-step 8-bit truncation
        // costs another ~20% of the intended opacity. Adding avoids both.
        // The opaque black fill before them is the other load-bearing part
        // — see the paint.
        Canvas {
            id: artBuffer
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: root.cardWidth
            transform: Scale { origin.x: artBuffer.width / 2; origin.y: 0; xScale: root.pop }

            // The blur's tune-here lines, HyprlablurSizend-style — edit either
            // and the file watcher reloads the shell:
            //   blurSize   — the disc's radius in logical px (Hyprland's
            //                blur `size`). The wash spreads this far
            //                from every art pixel; bigger = stronger.
            //                0 = no blur: the generator degenerates to a
            //                single tap at (0,0), so the wash shows the
            //                raw art at full strength (measured SD 127.3
            //                against the unblurred 127.5) — the wash
            //                itself only goes away at artBackdropAlpha 0.
            //   blurStep   — tap spacing inside the disc. Smaller = more
            //                taps = a smoother average at proportionally
            //                more draws (13 at 10/5, 16 at 10/4, 29 at
            //                12/4).
            //   blurPasses — how many times the disc is applied. Each
            //                pass blurs the previous result, so the
            //                effective radius grows as size*sqrt(passes)
            //                and the tap count grows with it — 13 at
            //                passes 1, 22 at 2, 49 at 4 — the same order
            //                of draws as running the 13-tap disc that
            //                many times. 1 is the shipped look. More taps
            //                also dims the wash slightly ('lighter' loses
            //                energy as N grows); raise artBackdropAlpha on
            //                the card below to compensate.
            readonly property real blurSize: 0
            readonly property real blurStep: 1
            readonly property int blurPasses: 1

            // the tap set: a disc of offsets at blurStep spacing inside
            // blurSize*sqrt(blurPasses). Averaging one full-card copy of
            // the art per offset is a box blur — cheap, isotropic, and
            // smooth enough behind the page's content. Computed once;
            // the paint reads it per artwork.
            property var artTaps: []
            Component.onCompleted: {
                var r = blurSize * Math.sqrt(blurPasses), s = blurStep, t = []
                for (var dy = -r; dy <= r; dy += s)
                    for (var dx = -r; dx <= r; dx += s)
                        if (dx * dx + dy * dy <= r * r + 0.001)
                            t.push([dx, dy])
                artTaps = t
            }

            // The art source for the wash. An Image element rather than the
            // canvas's own loadImage because it loads asynchronously and
            // repaints on arrival. Children of a Canvas render above its
            // paint, so this one stays invisible and is only ever a pixmap
            // source. (sourceSize would be the usual way to cap a big
            // cover's decode, but canvas drawImage ignores it — a 1px line
            // survived an 8x downscale request — so it is not set here.)
            Image {
                id: mediaArtBackdrop
                visible: false
                asynchronous: true
                source: Media.artUrl
                onStatusChanged: { artBuffer.requestPaint() }
            }

            onPaint: {
                var ctx = getContext("2d")
                // the resting size, not the canvas's: the canvas's height is
                // the pop height, and the paint has to outrun it so the
                // bounds do the revealing
                var w = root.cardWidth
                var h = root.cardHeight + root.cardRadius
                ctx.clearRect(0, 0, w, h)
                // transparent when there is no art, so the card's composite
                // is a no-op rather than a black wash
                if (mediaArtBackdrop.status !== Image.Ready)
                    return

                // Opaque black before the taps is load-bearing: with a
                // transparent destination the accumulated alpha only reaches
                // ~55% and the colour is then divided by that alpha on read,
                // which composites at the wrong strength (measured: a 1.3x
                // colour over-delivery under a 55% alpha). Filled opaque, the
                // alpha stays 1 for every tap and 'lighter' only adds colour.
                //
                // Everything from here is clipped to the card's own rounded
                // silhouette — the same outline the card paints, at the
                // resting size this canvas paints at. Without it the buffer
                // is a full square, and because it sits BELOW the card (whose
                // paint is transparent outside its outline) its square
                // corners show through and the card reads as square-cornered.
                // Probed by composite readback: unclipped, the corner outside
                // the card's arc samples the buffer's art; clipped, it is
                // transparent and falls through to the wallpaper.
                var r = root.cardRadius
                ctx.beginPath()
                ctx.moveTo(r, 0)
                ctx.lineTo(w - r, 0)
                ctx.arc(w - r, r, r, -Math.PI / 2, 0, false)          // top-right
                ctx.lineTo(w, h - r)
                ctx.arc(w - r, h - r, r, 0, Math.PI / 2, false)       // bottom-right
                ctx.lineTo(r, h)
                ctx.arc(r, h - r, r, Math.PI / 2, Math.PI, false)     // bottom-left
                ctx.lineTo(0, r)
                ctx.arc(r, r, r, Math.PI, 3 * Math.PI / 2, false)     // top-left
                ctx.closePath()
                ctx.save()
                ctx.clip()

                ctx.fillStyle = "#000000"
                ctx.fillRect(0, 0, w, h)

                // Cover-fit, not stretch: the art is scaled until it
                // fills the card in BOTH axes and the overflow is
                // cropped, so a square cover keeps its aspect ratio on
                // the 600x424 card instead of being squashed to fit.
                // The crop is centred, which also keeps every blur tap
                // inside the drawn copy — the copy is at least as large
                // as the card on both axes, so a tap shifted off one
                // edge still has the copy's own margin behind it (the
                // stretch version had no margin at all, so its edge
                // pixels relied on the taps shifted toward them).
                var iw = mediaArtBackdrop.implicitWidth
                var ih = mediaArtBackdrop.implicitHeight
                var scale = (iw > 0 && ih > 0) ? Math.max(w / iw, h / ih) : 1
                var dw = iw * scale
                var dh = ih * scale
                var dx = (w - dw) / 2
                var dy = (h - dh) / 2

                var n = artTaps.length
                ctx.globalCompositeOperation = "lighter"
                ctx.globalAlpha = 1 / n
                for (var i = 0; i < n; i++)
                    ctx.drawImage(mediaArtBackdrop, dx + artTaps[i][0], dy + artTaps[i][1], dw, dh)
                ctx.globalCompositeOperation = "source-over"
                ctx.globalAlpha = 1
                ctx.restore()

                // The card composites this canvas, so it must repaint
                // AFTER this paint lands, not merely alongside it. The
                // art's onStatusChanged used to request both canvases in
                // the same pass, and a same-pass pair paints the card
                // before the buffer's new texture is committed, so the
                // card's drawImage read the buffer's PREVIOUS texture:
                // the wash sat a full track behind on every prev/next.
                // Requesting the card from the end of this paint defers
                // it one pass, by which time the texture is committed.
                // No loop: the card's paint never requests this one.
                card.requestPaint()
            }
        }

        // A Canvas, not a Rectangle: the bottom corners stay rounded
        // through the whole pop. A Rectangle's radius is fixed, so an
        // 18px corner on a card the clip hasn't finished revealing reads
        // as a clipped square — the rounding only "appears" once the
        // card is fully open. Here the bottom radius tracks the card's
        // visible height: full cardRadius once there's room for one, a
        // semicircular cap while the card is shorter than that, and zero
        // before the card clears the bar's bottom edge. The top corners
        // keep the full radius — they're tucked behind the bar anyway.
        // The canvas fills the clip's height, so it repaints every frame
        // of the pop (same per-frame repaint the pill's roll uses).
        Canvas {
            id: card
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: root.cardWidth

            // the pop: the whole card — painted background and content
            // alike — scales outward from the top center. The height
            // comes from the clip (pop-bound); this handles the width.
            transform: Scale { origin.x: card.width / 2; origin.y: 0; xScale: root.pop }

            // How much of the media page's surface is the artwork wash.
            // THE tune-here line: 0 is the plain card, 1 is the art at
            // full strength (with the card's ink and the visualizer
            // lines fighting it for legibility). The buffer is opaque, so
            // this is the wash's exact fraction of the blurred art —
            // modulo the blur's own 8-bit rounding, which measures within
            // a few percent of the art's channels on a real cover
            // (verified end to end: the card lands 2-4% under the
            // intent).
            readonly property real artBackdropAlpha: 0.1

            Connections {
                target: cardClip
                function onHeightChanged() { card.requestPaint() }
            }

            // the column's hover expansion repaints the strip's width
            // every frame of the animation. A page switch repaints the
            // media backdrop in or out — it is the media page's material,
            // and the other pages keep the plain card surface.
            Connections {
                target: root
                function onColumnExpandChanged() { card.requestPaint() }
                function onIslandPageChanged() { card.requestPaint() }
            }

            // a matugen regeneration rewrites the palette underneath
            // the painted fill — repaint when either color changes
            Connections {
                target: Theme
                function onBarBackgroundChanged() { card.requestPaint() }
                function onCardBackgroundChanged() { card.requestPaint() }
            }

            // the progress line's width moves twice a second while
            // something plays. Guarded on the page being open: a
            // collapsed card has no line to move, and the repaint is
            // the whole card (fill, art composite, strip, line), not
            // just the line.
            Connections {
                target: Media
                function onPositionChanged() {
                    if (root.islandPage === "media" && root.expanded)
                        card.requestPaint()
                }
            }

            onPaint: {
                var ctx = getContext("2d")
                var w = width
                var h = height
                var rt = root.cardRadius
                var rb = Math.min(root.cardRadius, Math.max(0, (h - root.cardRadius) / 2))

                ctx.clearRect(0, 0, w, h)
                ctx.fillStyle = Theme.cardBackground
                ctx.beginPath()

                // one clockwise outline: top edge, top-right cap, right
                // edge, bottom-right cap, bottom edge, bottom-left cap,
                // left edge, top-left cap. Every arc starts at the point
                // the path is already standing on, or canvas silently
                // inserts a straight connector and the curve collapses.
                ctx.moveTo(rt, 0)
                ctx.lineTo(w - rt, 0)
                ctx.arc(w - rt, rt, rt, -Math.PI / 2, 0, false)          // top-right
                ctx.lineTo(w, h - rb)
                if (rb > 0.5)
                    ctx.arc(w - rb, h - rb, rb, 0, Math.PI / 2, false)   // bottom-right
                ctx.lineTo(rb, h)
                if (rb > 0.5)
                    ctx.arc(rb, h - rb, rb, Math.PI / 2, Math.PI, false) // bottom-left
                ctx.lineTo(0, rt)
                ctx.arc(rt, rt, rt, Math.PI, 3 * Math.PI / 2, false)     // top-left
                ctx.closePath()
                ctx.fill()

                // ---- media page backdrop: blurred album art --------------
                // A low-opacity wash of the current artwork behind the
                // media page's content — the art disc, the title, the
                // transport pill and the visualizer lines all paint above
                // it, since the content Item renders above this canvas.
                //
                // The blur itself is computed once, in artBuffer: 13
                // full-card taps is ~3M pixels of blending, and this canvas
                // repaints on every frame of the pop (its bottom corner
                // radius tracks the visible height). All that is left here
                // is one drawImage at the wash's alpha, which is what makes
                // the constant above exact.
                //
                // The clip is still current after the fill, so the
                // composite is masked to the card's own silhouette and
                // never reaches past the rounded corners into the desktop.
                // It is drawn at the card's resting height, not the
                // visible one, so the art does not squash as the card
                // pops — the clip reveals it instead. No art loaded means
                // the buffer painted clear, and this is a no-op.
                if (root.islandPage === "media" && h > 1) {
                    ctx.save()
                    ctx.clip()
                    ctx.globalAlpha = artBackdropAlpha
                    ctx.drawImage(artBuffer, 0, 0)
                    ctx.restore()
                }

                // the menu column strip down the left edge takes the
                // bar's color — the bar's material extends down into
                // the card, and the card body is the darker surface
                // around it. The path is still current after the
                // fill, so clipping to it hands the strip the card's
                // own rounded left corners for free. It scales with
                // the pop like everything else here. (A drop shadow
                // to the strip's right lived here once and was cut —
                // at any opacity that still read as a shadow it read
                // as a smudge against the card.)
                ctx.save()
                ctx.clip()
                ctx.fillStyle = Theme.barBackground
                ctx.fillRect(0, 0, root.columnWidth, h)
                ctx.restore()

                // ---- media page: playback progress ----------------------
                // A simple yellow line at the very bottom of the card,
                // filled to the playback position — no track, the card's
                // own surface is the track.
                //
                // Painted here rather than as a child of the content item
                // because this is the one place in the card where the
                // rounded silhouette is already clipped. A content-item
                // child is clipped only to that item's rectangle — Qt's
                // clip ignores radius, and this canvas's paint does not
                // clip its children — so a line out there had to carry
                // the page's content margins (80 left, 28 right) to stay
                // inside the bottom corner arcs. Here it takes the card's
                // own corners for free.
                //
                // It starts past the menu column strip rather than under
                // it: that strip is the bar's own material, and a line
                // crossing it reads as an element of the bar. The right
                // end still runs to the card's edge, where the bottom
                // corner arc clips it.
                //
                // h is the visible height, so the line slides with the
                // pop instead of appearing only once the card is fully
                // open. It paints below the content item, so the cava
                // stems cross it — the visualizer runs flush to this
                // edge. The fraction comes from Media.qml, which polls
                // position: the player advances it without emitting
                // positionChanged, so a binding would sit still.
                if (root.islandPage === "media" && Media.hasPlayer && Media.length > 0
                    && h > root.mediaProgressHeight) {
                    ctx.save()
                    ctx.clip()
                    var f = Media.position / Media.length
                    if (f < 0) f = 0
                    if (f > 1) f = 1
                    ctx.fillStyle = Theme.cardAccent
                    ctx.fillRect(root.cardColumnWidth, h - root.mediaProgressHeight,
                                 (w - root.cardColumnWidth) * f, root.mediaProgressHeight)
                    ctx.restore()
                }
            }

            // the content lives in the visible band below the tucked strip
            Item {
                anchors.top: parent.top
                anchors.topMargin: root.cardRadius
                width: parent.width
                height: root.cardHeight
                enabled: root.expanded

                // ---- media page background: the cava visualizer ----------
                // The bottom-most child of the content item, so the field
                // paints behind the art, the title and the transport
                // pill. It starts past the menu column strip (the strip's
                // resting width, not columnWidth) and runs to the card's
                // right edge, flush to the bottom.
                //
                // One Canvas rather than a Repeater of Rectangles — a
                // single paint call per frame instead of 32 binding
                // updates, and it matches how the pill, the card and the
                // art disc are drawn. The levels come from
                // Services/Cava.qml, which runs a headless cava in raw
                // mode; see that file's header for why SplitParser and
                // not StdioCollector.
                //
                // Bars, not stems: each bar is a column of squares as wide
                // as the bar itself, stacked up from the bottom with a gap
                // between them, so the field reads as blocks rather than
                // one continuous rectangle per bar. The gap between bars
                // absorbs whatever width is left, so the row fills the
                // card at any width. The leading square is drawn at its
                // partial height, which keeps the stack moving smoothly
                // instead of stepping a whole square at a time — 21
                // squares over 300px would otherwise quantise the motion
                // visibly. Silence leaves one square standing at the foot
                // of every bar, the same job the old 2px floor did: the
                // row reads as part of the card's design instead of
                // vanishing.
                //
                // They run the full height of the page — behind the disc,
                // the title and the transport pill — which is what makes
                // them read as a backdrop rather than a widget sitting on
                // the card.
                //
                // The color is the card's own ink, not the fixed accent:
                // near-black squares on the light card, near-white on the
                // dark one, so the visualizer follows the theme switch
                // instead of sitting on top of the palette.
                Canvas {
                    id: visualizer
                    // Past the menu column strip, edge to edge on the
                    // right: the strip is the bar's own material, painted
                    // by the card canvas *below* this item, so squares
                    // reaching under it would tint the bar. The right end
                    // runs to the card's edge, where the clip in the paint
                    // takes the corner off it.
                    //
                    // The inset is the strip's RESTING width, not
                    // columnWidth: when the column expands on hover, the
                    // switcher's cover Rectangle (z:1, declared after
                    // this) hides the revealed region above the pages, so
                    // the first bars disappear under the strip instead of
                    // needing to track it.
                    anchors.left: parent.left
                    anchors.leftMargin: root.cardColumnWidth
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 300
                    visible: root.islandPage === "media"

                    Connections {
                        target: Cava
                        // cava runs for the shell's whole life now, so
                        // frames arrive while this card is closed too.
                        // Guard on visibility: an invisible canvas does
                        // not need repainting, and a collapsed island
                        // should stay idle rather than wake 60 times a
                        // second for a backdrop nobody is looking at.
                        function onFrame() {
                            if (visualizer.visible)
                                visualizer.requestPaint()
                        }
                    }

                    // the lines take the card's ink, which flips with the
                    // palette — repaint when it moves (theme switch or
                    // matugen regeneration)
                    Connections {
                        target: Theme
                        function onCardForegroundChanged() { visualizer.requestPaint() }
                    }

                    onPaint: {
                        var ctx = getContext("2d")
                        var w = width
                        var h = height
                        ctx.clearRect(0, 0, w, h)

                        var levels = Cava.levels
                        if (!levels || levels.length === 0)
                            return

                        // the square is as wide as the bar, and the gap
                        // between bars absorbs whatever width is left, so
                        // the field fills the card at any width
                        var sq = root.visualizerSquare
                        var sg = root.visualizerSquareGap
                        var n = levels.length
                        var gap = (w - sq * n) / (n - 1)
                        if (gap < 1)
                            return

                        // ---- the card's own bottom corners -----------------
                        // The field now runs to the card's right edge, so it
                        // has to clip itself: nothing in the content item
                        // is clipped to the card's silhouette (a Canvas
                        // clips only its own paint, and the clip Item is a
                        // plain rect), and a square reaching the card's
                        // right edge would paint onto the wallpaper in the
                        // corner.
                        //
                        // The path is the card canvas's own bottom-corner
                        // geometry, in CARD coordinates: the card's left
                        // edge sits one column strip to the left of this
                        // canvas, so the whole path is shifted by the
                        // inset and the bottom-left arc lands entirely
                        // off-canvas. The two canvases share the card's
                        // top-center scale, so local coordinates correspond
                        // exactly and no transform math is needed — only
                        // the vertical offset, which is the distance from
                        // this canvas's bottom to the card's. That distance
                        // is fixed at rest (the content item is anchored to
                        // the card's top) and closes as the card pops, so
                        // it comes off the clip's live height. rb is the
                        // card canvas's own formula, so the corner tracks
                        // the pop the same way the card's does.
                        var inset = root.cardColumnWidth
                        var cardBottom = h - (root.cardRadius + root.cardHeight - cardClip.height)
                        if (cardBottom <= 0)
                            return
                        var rb = Math.min(root.cardRadius,
                                          Math.max(0, (cardClip.height - root.cardRadius) / 2))
                        ctx.save()
                        ctx.beginPath()
                        ctx.moveTo(-inset, 0)
                        ctx.lineTo(w, 0)
                        ctx.lineTo(w, cardBottom - rb)
                        if (rb > 0.5)
                            ctx.arc(w - rb, cardBottom - rb, rb, 0, Math.PI / 2, false)
                        ctx.lineTo(-inset + rb, cardBottom)
                        if (rb > 0.5)
                            ctx.arc(-inset + rb, cardBottom - rb, rb, Math.PI / 2, Math.PI, false)
                        ctx.lineTo(-inset, cardBottom - rb)
                        ctx.closePath()
                        ctx.clip()

                        // how many squares fit up the height
                        var seg = Math.floor((h + sg) / (sq + sg))

                        ctx.fillStyle = Theme.cardForeground
                        ctx.globalAlpha = root.visualizerAlpha
                        for (var i = 0; i < n; i++) {
                            var x = i * (sq + gap)
                            var lit = levels[i] * seg
                            var whole = Math.floor(lit)
                            // one square stands in silence, so the row
                            // never vanishes and reads as broken
                            var full = whole < 1 ? 1 : whole
                            var frac = lit - whole
                            for (var s = 0; s < full; s++)
                                ctx.fillRect(x, h - s * (sq + sg) - sq, sq, sq)
                            // the leading square at its partial height —
                            // smooth motion without stepping a whole
                            // square at a time
                            if (frac > 0.02)
                                ctx.fillRect(x, h - full * (sq + sg) - sq * frac,
                                             sq, sq * frac)
                        }
                        // drops the corner clip and the alpha together
                        ctx.restore()
                    }
                }

                // ---- usage page: cpu / gpu / memory / disk / battery ------
                // Same card, same pop — reached by hovering the second
                // tab button in the column. Gated on the page like the
                // others, so nothing paints underneath.
                UsageCard {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "usage"
                }

                // ---- volume page: per-app sliders, pavucontrol style -------
                // Same card, same pop — the volume icon in the bar's right
                // row hovers this page open. Gated on the page so the media
                // content below never paints underneath it.
                VolumeCard {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "volume"
                }

                // ---- theme page: the auto/light/dark switch ---------------
                // Same card, same pop — reached by hovering the third
                // tab button in the column. Gated on the page like the
                // others, so nothing paints underneath.
                ThemeCard {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "theme"
                }

                // ---- capture page: screenshot / clipboard / record -------
                // Same card, same pop — reached by hovering the fifth
                // tab button in the column. Gated on the page like the
                // others, so nothing paints underneath.
                Capture {
                    id: capturePage
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "capture"
                }

                // ---- displays page: the monitor manager ----------------
                // Same card, same pop — reached by hovering the seventh
                // tab button in the column, which puts Session back at
                // the end where the way out belongs. Gated on the page
                // like the others, so nothing paints underneath.
                MonitorCard {
                    id: displayPage
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "displays"
                }

                // ---- session page: avatar, user@host, power grid --------
                // Same card, same pop — reached by hovering the eighth
                // tab button in the column. Gated on the page like the
                // others, so nothing paints underneath.
                SessionCard {
                    id: sessionPage
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "session"
                    // SUPER+L's pin is the keyboard route: while it holds,
                    // the first cell is selected and the arrow keys walk the
                    // grid. The pin releases on the cursor arriving, which is
                    // also when the keyboard hands itself back.
                    keyboardMode: root.islandPage === "session" && root.sessionPinned
                }

                // ---- notifications page: toggles + history -------------
                // Same card, same pop — reached by hovering the sixth
                // tab button in the column. Gated on the page like the
                // others, so nothing paints underneath. Its Wi-Fi tile is
                // the way into the wifi picker below — its ">" or a
                // right-click — which is why that page has no tab of its
                // own any more, and why it hands back here.
                NotificationsCard {
                    id: notificationsPage
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "notifications"
                    onPickerRequested: root.islandPage = "network"
                }

                // ---- network page: the wifi picker ----------------------
                // Same card, same pop. Reached from the notifications
                // page's Wi-Fi tile — its ">" or a right-click there
                // switches the island to this page — so it has no tab
                // button in the column, and it carries a back chevron in
                // its own title row to get out again (this handler).
                // Gated on the page like the others, so nothing paints
                // underneath. It is also the only page that can ask for
                // the keyboard, through its password panel — see
                // `keyboardActive` above.
                NetworkCard {
                    id: networkPage
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    visible: root.islandPage === "network"
                    // back to the page the picker hangs off, which is the
                    // only way in, so it is also the only way out
                    onBackRequested: root.islandPage = "notifications"
                }

                // ---- page switcher: vertical tab column --------------------
                // Eight buttons down the card's left edge, flush against
                // the card's edge and each other (no margin, no gaps) and
                // as wide as the column strip itself, so the block fills
                // the strip edge to edge with no dead space beside it.
                // Order is media, usage, theme, volume, capture,
                // notifications, displays, session — Session stays last
                // because it is the way out and belongs at the foot. The
                // selected page takes the accent fill — square
                // corners, near-black glyph, and a black block down its
                // left edge taking the full height and the left 10% of
                // the button — so it reads as one solid lime slab; the
                // unselected one stays transparent. Hovering a button
                // switches pages outright — no click needed; the bar's
                // hover triggers (clock, volume icon) still select a
                // page on the way in. The wifi picker is the one page
                // with no button: it is reached from the notifications
                // page's Wi-Fi tile — the ">" beside its SSID, or a
                // right-click — so its slot in the column is gone and
                // the block ends on session.
                //
                // The whole column expands on hover: the buttons widen
                // from the resting 56px strip to columnExpandedWidth,
                // revealing each menu's name beside its glyph, and the
                // card canvas repaints the strip to match. The card
                // itself never resizes — the expanded column overlays
                // whatever page content sits under it, and only while
                // the cursor is on the column.

                // hover zone over the whole column strip — expands the
                // column wherever the cursor lands on it, and keeps the
                // island open (OR'd into hovered via columnHovered).
                // Its width tracks the expansion so the revealed label
                // area stays live. Declared before the buttons so they
                // keep their own hover; being a MouseArea it paints
                // nothing itself — the cover Rectangle below is what
                // sits above the pages.
                MouseArea {
                    id: columnZone
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.topMargin: 28
                    width: root.columnWidth
                    height: root.cardHeight - 28
                    hoverEnabled: true
                }

                // the expansion's cover. The card canvas paints the
                // strip across the full columnWidth, but the pages
                // render above the canvas — so without this the
                // revealed 56..columnWidth region would show page
                // content through the transparent buttons. This
                // Rectangle carries z:1, which puts it above the
                // media content too (the art/title/transport are
                // declared before it, so the strip now covers them
                // properly instead of the title painting over the
                // accordion). It starts past cardColumnWidth so it
                // never touches the card's rounded left corners (the
                // canvas keeps those) and every edge it does have
                // lands on a straight card edge. Zero width at rest,
                // and a plain Rectangle takes no hover, so columnZone
                // and the buttons keep their input.
                Rectangle {
                    z: 1
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    x: root.cardColumnWidth
                    width: root.columnWidth - root.cardColumnWidth
                    color: Theme.barBackground
                }

                Column {
                    z: 2
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.topMargin: 28
                    anchors.leftMargin: 0
                    spacing: 0

                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "media" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "media"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uF001" // music note
                            color: root.islandPage === "media" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Media"
                                color: root.islandPage === "media" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: mediaTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "media"
                        }
                    }

                    // ---- usage: cpu / gpu / memory / disk / battery ---------
                    // Second in the column, between media and theme.
                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "usage" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "usage"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uF2DB" // microchip
                            color: root.islandPage === "usage" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Usage"
                                color: root.islandPage === "usage" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: usageTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "usage"
                        }
                    }

                    // ---- theme: the auto/light/dark switch -------------------
                    // Third in the column, between usage and volume.
                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "theme" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "theme"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uF185" // sun
                            color: root.islandPage === "theme" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Theme"
                                color: root.islandPage === "theme" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: themeTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "theme"
                        }
                    }

                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "volume" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "volume"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uF028" // speaker
                            color: root.islandPage === "volume" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Volume"
                                color: root.islandPage === "volume" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: volumeTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "volume"
                        }
                    }

                    // ---- capture: screenshot / clipboard / record ---------
                    // Fifth in the column, between volume and session.
                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "capture" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "capture"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uF030" // camera (body + lens)
                            color: root.islandPage === "capture" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Capture"
                                color: root.islandPage === "capture" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: captureTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "capture"
                        }
                    }

                    // ---- notifications: toggles + history -----------------
                    // The session button's twin. The glyph is the one
                    // difference: bell while popups are allowed,
                    // bell-slash while do-not-disturb holds, so the DND
                    // state reads off the bar without opening the card.
                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "notifications" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "notifications"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: NotificationHistory.dnd ? "\uF1F6" : "\uF0F3"
                            color: root.islandPage === "notifications" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Notifications"
                                color: root.islandPage === "notifications" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: notificationsTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "notifications"
                        }
                    }

                    // ---- displays ------------------------------------------------
                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "displays" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "displays"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uF108" // desktop
                            color: root.islandPage === "displays" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Displays"
                                color: root.islandPage === "displays" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: displayTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "displays"
                        }
                    }

                    // ---- session -------------------------------------------------
                    Rectangle {
                        width: root.columnWidth
                        height: 40
                        color: root.islandPage === "session" ? Theme.cardAccent : "transparent"

                        // the selected marker: a black block down the
                        // button's left edge, taking the full height
                        // and the left 10% of the resting strip — no
                        // inset, so it reads as part of the silhouette
                        Rectangle {
                            x: 0
                            width: root.cardColumnWidth * 0.1
                            height: parent.height
                            color: "black"
                            visible: root.islandPage === "session"
                        }

                        // the glyph holds the resting 56px icon zone —
                        // it does not drift right as the column opens
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.horizontalCenterOffset: -(parent.width - root.cardColumnWidth) / 2
                            text: "\uDB82\uDC1C" // door-open
                            color: root.islandPage === "session" ? Theme.cardAccentOn : Theme.barDim
                            font.family: Theme.iconFont
                            font.pixelSize: 17
                        }

                        // the menu's name, revealed by the expansion —
                        // clipped to the button so it can't spill onto
                        // the card mid-animation
                        Item {
                            anchors.left: parent.left
                            anchors.leftMargin: root.cardColumnWidth
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            clip: true
                            visible: root.columnExpand > 0.01

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                width: Math.max(0, parent.width - 20)
                                text: "Session"
                                color: root.islandPage === "session" ? Theme.cardAccentOn : Theme.barDim
                                font.family: Theme.barFontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                                opacity: root.columnExpand
                            }
                        }

                        MouseArea {
                            id: sessionTab
                            anchors.fill: parent
                            hoverEnabled: true
                            onEntered: root.islandPage = "session"
                        }
                    }
                }

                // big circular art — click toggles, wheel skips. Anchored
                // near the top of the card, centered.
                //
                // The disc is a Canvas, not a masked Image: clip:true on a
                // Rectangle only rounds the Rectangle's OWN paint — its
                // children still render square, which is why the art used
                // to show square corners, and OpacityMask against a
                // circular Rectangle did not clip either (the mask never
                // masked the source — the art stayed square). A Canvas
                // clips its own paint with an arc path, which always
                // works, and the whole disc spins clockwise while a track
                // plays — a rotating circle is rotation-invariant, so only
                // the art inside moves. Pausing freezes it mid-turn; a
                // track change keeps the angle, like a record.
                Item {
                    id: bigArt
                    anchors.horizontalCenter: parent.horizontalCenter
                    // center in the content area, not the full card —
                    // the column strip owns the left edge
                    anchors.horizontalCenterOffset: root.cardColumnWidth / 2
                    // hung from its bottom edge rather than its top: the
                    // size switch's "big" grows the disc upward from here,
                    // so the title and the transport pill below it never
                    // move and the top is the end the card's clip cuts off
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: parent.height - bottomEdge
                    visible: root.islandPage === "media"

                    // the disc's resting geometry: 28 from the top of the
                    // content area and 200 tall, so its bottom edge sits
                    // at content y228
                    readonly property real restingSize: 200
                    readonly property real bottomEdge: 28 + restingSize
                    // "big" grows the disc until a third of it sits above
                    // the bar's bottom edge (content y0), where the bar
                    // itself and the card's clip hide it: the visible band
                    // runs from there down to bottomEdge — 228px — and 228
                    // is two thirds of 342. The centre rises with the
                    // growth, which is what puts the disc's top-right arc
                    // under the size switch.
                    readonly property real discSize: mediaSizeSwitch.size === "big"
                                                   ? bottomEdge * 3 / 2
                                                   : restingSize
                    width: discSize
                    height: discSize

                    // one revolution per 10s, clockwise (rotation
                    // increases — Qt's positive direction is clockwise).
                    // The 0 → 360 loop snap is invisible: 360 ≡ 0.
                    //
                    // Pausing SUSPENDS the animation; it does not stop it.
                    // A stopped QML animation restarts from `from` on its
                    // next run, which is what snapped the disc back to 0
                    // on every unpause. A paused one freezes the target at
                    // the angle it reached and continues from exactly
                    // there (probed: 217.80 held across three samples,
                    // then 254.88 — no jump, no reset). So `running`
                    // tracks the player and `paused` tracks playback: the
                    // animation only stops when the player itself goes
                    // away, where restarting from 0 is right (a fresh
                    // record), and it survives any number of
                    // pause/unpause cycles mid-turn.
                    //
                    // Two details that keep that true: `setPaused()` is a
                    // no-op before the animation is running, so a player
                    // that appears ALREADY paused would spin anyway —
                    // onRunningChanged pauses it in that one case; and
                    // `paused` is gated on hasPlayer so the boot-time
                    // evaluation never calls setPaused() on a stopped
                    // animation (which logs a scene warning on every
                    // shell start).
                    RotationAnimation {
                        id: discSpin
                        target: bigArt
                        property: "rotation"
                        from: 0
                        to: 360
                        duration: 10000
                        loops: Animation.Infinite
                        running: Media.hasPlayer
                        paused: Media.hasPlayer && !Media.playing
                        onRunningChanged: if (running && !Media.playing) pause()
                    }

                    // placeholder disc while no art is loaded — the canvas
                    // paints the art over it once there is one
                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        color: Theme.cardHighlight
                    }

                    Canvas {
                        id: artDisc
                        anchors.fill: parent

                        // the art URL, tracked so the canvas can (re)load
                        // it; loadImage is async, so the paint waits for
                        // imageLoaded. An empty URL repaints the canvas
                        // clear so a track without art falls back to the
                        // placeholder instead of keeping the old one.
                        property url artSource: Media.artUrl
                        onArtSourceChanged: {
                            if (artSource.toString().length > 0) {
                                artDisc.loadImage(artSource)
                                // repaint on the URL change itself, not
                                // only on imageLoaded: loadImage does NOT
                                // re-emit imageLoaded for an already-seen
                                // URL (verified by probe), so pressing
                                // prev — back to art this canvas has
                                // already loaded — would never repaint and
                                // would keep showing the previous track's
                                // art. The paint draws straight from the
                                // URL through the canvas's pixmap cache,
                                // so a cached URL paints immediately and a
                                // fresh one completes when imageLoaded
                                // fires.
                                artDisc.requestPaint()
                            } else {
                                requestPaint()
                            }
                        }
                        Component.onCompleted: if (artSource.toString().length > 0) loadImage(artSource)
                        onImageLoaded: requestPaint()

                        onPaint: {
                            var ctx = getContext("2d")
                            ctx.clearRect(0, 0, width, height)
                            if (artSource.toString().length === 0)
                                return
                            ctx.save()
                            ctx.beginPath()
                            ctx.arc(width / 2, height / 2, width / 2, 0, 2 * Math.PI)
                            ctx.clip()
                            ctx.drawImage(artSource, 0, 0, width, height)
                            ctx.restore()
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Media.toggle()
                        onWheel: function (wheel) {
                            if (wheel.angleDelta.y > 0)
                                Media.next()
                            else
                                Media.previous()
                        }
                    }
                }

                // media size switch — the theme page's mode switch, scaled
                // down and parked in the media page's top right corner.
                // Same design: one pill on cardPill, two rounded segments
                // at a half each, the active one raised to the card's own
                // surface with a cardForeground label, the inactive one
                // transparent with a cardDim label. The theme pill runs 40
                // tall with a 14px label because it sits under a 120px
                // label column; this is a standalone corner control, so it
                // drops to 26 tall with an 11px label and fixed 40px
                // segments — equal halves, like the theme switch's, rather
                // than a fraction of a row that has to span the card.
                //
                // small — the disc as it has always been. big — the disc
                // grows upward from its bottom edge until a third of it is
                // behind the bar. No label: the two words say what it is,
                // and the corner has no room for a label column anyway.
                //
                // Declared after the disc, not before it: "big" grows the
                // disc's top-right arc into this corner, and the switch is
                // chrome — it has to paint over the art, not under it.
                //
                // Click-only, like every other MouseArea on the card: a
                // hover-enabled one here would steal cardZone's hover and
                // collapse the island under a resting cursor.
                Rectangle {
                    id: mediaSizeSwitch
                    anchors.top: parent.top
                    anchors.topMargin: 28
                    anchors.right: parent.right
                    anchors.rightMargin: 28
                    visible: root.islandPage === "media"
                    height: 26
                    radius: height / 2
                    color: Theme.cardPill
                    // the row's implicit width plus both margins — the
                    // transport pill's idiom, and loop-free here because
                    // the segments are a fixed width rather than a
                    // fraction of the row's
                    width: mediaSizeRow.implicitWidth + 6

                    readonly property var sizes: ["small", "big"]
                    // Persisted like the theme mode (Theme.qml's
                    // FileView): PersistentProperties only spans hot
                    // reloads in 0.3.2, so a reboot would forget the
                    // pick. The state file lives in ~/.local/state
                    // rather than ~/.config/quickshell, which is this
                    // repo through stow — a file written there would
                    // land in git as an untracked artifact.
                    readonly property string sizePath: Quickshell.env("HOME")
                        + "/.local/state/quickshell/media-size"

                    FileView {
                        id: sizeFile
                        path: mediaSizeSwitch.sizePath
                        // A four-byte local file read while the shell
                        // loads: the switch is a persistent instance
                        // behind the page's visible flag, not a
                        // Loader, so the blocking read costs
                        // microseconds and the first frame paints on
                        // the persisted size instead of flashing the
                        // default.
                        blockLoading: true
                        // A missing file is the normal first boot.
                        // Errors stay quiet so the log is not carrying
                        // a load failure on every fresh start, and the
                        // file is created on the spot holding the
                        // current size.
                        printErrors: false
                        onLoadFailed: sizeFile.setText(mediaSizeSwitch.size)
                    }

                    property string size: "small"

                    // Read once, at construction: text() blocks until
                    // the load has resolved, so the first frame paints
                    // on the persisted size. A missing, empty or
                    // unrecognised value leaves the size on small.
                    // A plain assignment rather than a binding on
                    // purpose — a binding re-evaluates when the load
                    // settles and emits a change signal even when the
                    // value is unchanged, which would rewrite the file
                    // on every boot.
                    Component.onCompleted: {
                        var t = sizeFile.text().trim()
                        if (t === "small" || t === "big")
                            mediaSizeSwitch.size = t
                    }

                    // Every change after that is written straight back.
                    // The content check keeps the boot-time assignment
                    // from rewriting the file with the value it already
                    // holds. A first boot with no file creates one from
                    // onLoadFailed above, so this only ever fires for a
                    // real change.
                    onSizeChanged: if (sizeFile.text().trim() !== mediaSizeSwitch.size)
                        sizeFile.setText(mediaSizeSwitch.size)

                    Row {
                        id: mediaSizeRow
                        anchors.fill: parent
                        anchors.margins: 3
                        spacing: 3

                        Repeater {
                            model: mediaSizeSwitch.sizes

                            Rectangle {
                                required property var modelData
                                readonly property bool active: mediaSizeSwitch.size === modelData

                                width: 40
                                height: mediaSizeRow.height
                                radius: height / 2
                                color: active ? Theme.cardBackground : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                                    color: active ? Theme.cardForeground : Theme.cardDim
                                    font.family: Theme.barFontFamily
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: mediaSizeSwitch.size = modelData
                                }
                            }
                        }
                    }
                }

                // title / artist under the art, centered — elided so a long
                // name can't push the controls off the card. The expanded
                // accordion covers the title's left end like it covers the
                // other pages: the cover Rectangle below carries z:1, so
                // the strip paints over this content (declared before it)
                // while the tab buttons stay above at z:2.
                Column {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: root.cardColumnWidth / 2
                    anchors.top: bigArt.bottom
                    anchors.topMargin: 15
                    spacing: 6
                    visible: root.islandPage === "media"

                    Text {
                        width: 520
                        horizontalAlignment: Text.AlignHCenter
                        text: Media.hasPlayer ? (Media.title || "Unknown title") : "Not playing"
                        color: Media.hasPlayer ? Theme.cardForeground : Theme.cardDim
                        font.family: Theme.barFontFamily
                        font.pixelSize: 22
                        elide: Text.ElideRight
                    }

                    Text {
                        width: 520
                        horizontalAlignment: Text.AlignHCenter
                        text: Media.hasPlayer ? (Media.artist || "Unknown artist") : "nothing playing right now"
                        color: Theme.cardDim
                        font.family: Theme.barFontFamily
                        font.pixelSize: 15
                        elide: Text.ElideRight
                    }
                }

                // transport controls — the workspace pill's design,
                // properly this time rather than translated away from
                // it. The pill takes the workspace pill's own surface:
                // cardPill is that material on the card (the same value
                // as barWorkspacePill, one step darker than the card so
                // the pill reads against it). The active circle takes
                // the surface one step lighter — cardBackground, the
                // card's own color showing through, exactly the
                // active-workspace treatment — with a cardForeground
                // glyph, and the inactive circles stay transparent with
                // cardDim glyphs like the inactive workspace numbers.
                // All three circles are the same size, as they are in
                // the workspace pill: the fill marks the active one,
                // not the scale.
                //
                // This replaces an inverted cardInk pill. A slab of the
                // card's opposite color is far heavier than the material
                // the workspace pill uses, and it forced the inactive
                // glyphs to cardOnInk just to read on it. The workspace
                // pill's own surface sits in the same family as what it
                // stands on, and that is what these buttons should do.
                //
                // Glyphs, not labels — Nerd Font is set explicitly, since
                // the bar's UI font would render them as tofu.
                Rectangle {
                    id: transportPill
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: root.cardColumnWidth / 2
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 28
                    visible: root.islandPage === "media"
                    height: 56
                    radius: height / 2
                    color: Theme.cardPill
                    width: transportRow.implicitWidth + 16

                    Row {
                        id: transportRow
                        anchors.centerIn: parent
                        spacing: 8

                        // prev — inactive circle, transparent
                        Rectangle {
                            width: 46
                            height: 46
                            radius: width / 2
                            color: "transparent"

                            Text {
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: "\uF048" // fa-step-backward
                                color: Theme.cardDim
                                font.family: Theme.iconFont
                                font.pixelSize: 20
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: Media.previous()
                            }
                        }

                        // play / pause — the active circle, the card's
                        // own surface showing through the pill
                        Rectangle {
                            width: 46
                            height: 46
                            radius: width / 2
                            color: Theme.cardBackground

                            Text {
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: Media.playing ? "\uF04C" : "\uF04B" // fa-pause / fa-play
                                color: Theme.cardForeground
                                font.family: Theme.iconFont
                                font.pixelSize: 22
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: Media.toggle()
                            }
                        }

                        // next — inactive circle, transparent
                        Rectangle {
                            width: 46
                            height: 46
                            radius: width / 2
                            color: "transparent"

                            Text {
                                anchors.fill: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: "\uF051" // fa-step-forward
                                color: Theme.cardDim
                                font.family: Theme.iconFont
                                font.pixelSize: 20
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: Media.next()
                            }
                        }
                    }
                }

                // ---- media page: the playing app's volume -----------------
                // A bare horizontal bar to the right of the transport pill
                // — no pill, no plate, nothing behind it but the card's own
                // surface. It drives the level of the app the media page
                // detected (Media.appStream, matched out of AppAudio's
                // stream list), not the master sink: the volume card's
                // fourth tab owns the master. It hides itself when the
                // detected player has no stream in the list yet, or none
                // at all, rather than quietly driving something else.
                //
                // VolumeRow's design, verbatim: 5px track on cardHighlight,
                // cardDim fill, a cardForeground handle riding the fill's
                // edge. The local visual value is what the handle reads
                // while dragging — AppAudio polls every 2s and a read-back
                // landing mid-drag would snap the handle back to the old
                // value — commits throttle to one pactl per 100ms so the
                // audio follows the drag live, and the final value is
                // always committed on release.
                //
                // The MouseArea is taller than the track so a drag that
                // drifts vertically keeps tracking, and it is click-only
                // like every other MouseArea on the card: a hover-enabled
                // one would steal cardZone's hover and collapse the island
                // under a resting cursor.
                Item {
                    id: appVolume
                    anchors.left: transportPill.right
                    anchors.leftMargin: 24
                    anchors.verticalCenter: transportPill.verticalCenter
                    width: 120
                    height: 24
                    visible: root.islandPage === "media" && Media.appStream !== null

                    readonly property var stream: Media.appStream
                    readonly property real maxValue: 1.5
                    property real visual: 0
                    property bool dragging: false
                    readonly property real shown: dragging ? visual : (stream ? stream.volume : 0)
                    readonly property real fraction: Math.max(0, Math.min(1, shown / maxValue))
                    readonly property bool muted: stream ? stream.muted : false

                    function commit(v) {
                        if (appVolume.stream)
                            AppAudio.setVolume(appVolume.stream.id, v)
                    }

                    function setFromX(x) {
                        visual = Math.max(0, Math.min(1, x / appVolume.width)) * maxValue
                        if (!writeThrottle.running) {
                            commit(visual)
                            writeThrottle.restart()
                        }
                    }

                    Timer {
                        id: writeThrottle
                        interval: 100
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 5
                        radius: 2.5
                        color: Theme.cardHighlight

                        Rectangle {
                            width: parent.width * appVolume.fraction
                            height: parent.height
                            radius: 2.5
                            color: appVolume.muted ? Theme.cardHighlight : Theme.cardDim
                        }
                    }

                    // handle rides the fill's edge, clamped to the track so
                    // its ends never overhang at 0% or max
                    Rectangle {
                        x: Math.max(0, Math.min(parent.width - width,
                            parent.width * appVolume.fraction - width / 2))
                        anchors.verticalCenter: parent.verticalCenter
                        width: 32
                        height: 8
                        radius: 3
                        color: Theme.cardForeground
                        visible: !appVolume.muted
                    }

                    MouseArea {
                        anchors.fill: parent
                        onPressed: (mouse) => {
                            appVolume.dragging = true
                            appVolume.setFromX(mouse.x)
                        }
                        onPositionChanged: (mouse) => {
                            if (appVolume.dragging)
                                appVolume.setFromX(mouse.x)
                        }
                        onReleased: {
                            appVolume.dragging = false
                            appVolume.commit(appVolume.visual)
                        }
                        onWheel: (wheel) => {
                            if (appVolume.stream)
                                AppAudio.nudge(appVolume.stream.id,
                                    wheel.angleDelta.y > 0 ? 0.05 : -0.05)
                        }
                    }
                }
            }
        }
    }

    // ---- the pill -------------------------------------------------------
    // The bar never moves: it stays 1000x40 forever. The island is the
    // card below it — its own element, flush against the bar's bottom
    // edge — so the side zones stay exactly where they are and stay live
    // the whole time.
    //
    // A Canvas, not a Rectangle: a Rectangle's outline is fixed, and the
    // bottom edge needs to roll where the card emerges. The card's side
    // edges meet the bar's bottom edge at a hard 270° corner; the roll
    // replaces it with a tangent fillet — the bar's edge curves down and
    // flows into the card's side, so the card reads as sticking out of
    // the bar rather than butting against it. The fillet is one arc per
    // side, tangent to the bottom edge (horizontal) at its start and to
    // the card's side edge (vertical) at its end, centered in the empty
    // region outside the corner. It is material-growing, not a bite: no
    // gap opens, and the card's tucked corners stay hidden behind the
    // roll — which is why the smoothing lives here and not on the card.
    // `radius` is declared (not inherited — Canvas has none) because
    // shell.qml's input mask reads pillItem.radius.
    //
    // The Canvas is taller than the bar by exactly the roll's depth: the
    // rolls hang below the bottom edge and a Canvas clips its painting to
    // its own bounds, so a 36-tall canvas would cut them off. The extra
    // strip is transparent except for the rolls themselves, and the mask
    // in shell.qml pins the pill's region to the bar's own 36px band so
    // the strip never swallows clicks.
    //
    // The roll is not tied to `expanded`: its radius tracks the card's
    // visible overhang (see onPaint), so the junction stays smooth
    // through the entire pop in both directions. Tying it to the
    // boolean instead would pop the rolls off the moment a collapse
    // starts, leaving the sharp corner bare for the full 240ms the card
    // takes to retreat — and on the way in the rolls would flash before
    // the card's edges had grown into them.
    Canvas {
        id: pill

        anchors.top: parent.top
        anchors.topMargin: root.topMargin
        anchors.horizontalCenter: parent.horizontalCenter

        width: root.barWidth
        height: root.barHeight + root.cardRadius
        readonly property real radius: root.barHeight / 2

        // the roll's radius tracks the card's height, so repaint on
        // every frame of the pop — the fillet shrinks and grows with
        // the card instead of popping with the expanded boolean
        Connections {
            target: cardClip
            function onHeightChanged() { pill.requestPaint() }
        }

        // a matugen regeneration rewrites the palette underneath the
        // painted fill — repaint when the bar color changes
        Connections {
            target: Theme
            function onBarBackgroundChanged() { pill.requestPaint() }
        }

        onPaint: {
            var ctx = getContext("2d")
            var w = width
            var bh = root.barHeight   // the bar's bottom edge — not the
                                      // canvas height, which runs past it
                                      // by the roll's depth
            var r = radius

            ctx.clearRect(0, 0, w, height)
            ctx.fillStyle = Theme.barBackground
            ctx.beginPath()

            // one clockwise outline: top edge, right cap, bottom edge
            // (with the roll detours when expanded), left cap. Every arc
            // starts at the point the path is already standing on, or
            // canvas silently inserts a straight connector and the curve
            // collapses (Corners.qml learned this the hard way).
            ctx.moveTo(r, 0)
            ctx.lineTo(w - r, 0)
            ctx.arc(w - r, r, r, -Math.PI / 2, 0, false)               // right cap, top
            ctx.arc(w - r, r, r, 0, Math.PI / 2, false)                // right cap, bottom

            // the fillet radius tracks the card's visible overhang. The
            // card's bottom edge sits cardRadius below the bar's bottom
            // edge once fully expanded (that distance is the tuck), and
            // rises toward the bar as the card collapses — so the roll's
            // depth is the card's height past its tucked strip, minus
            // whatever the card's own bottom corner is rounding off,
            // clamped to the card's corner radius. The roll's tip then
            // lands exactly where the card's corner arc begins at every
            // height, and both curves are tangent-vertical there: the
            // junction reads as one smooth S instead of a roll that
            // stops short of the corner or overshoots it. No window
            // where the corner is bare, and no tab hanging off the bar
            // with the card short of it.
            var over = cardClip.height - root.cardRadius
            var rb = Math.min(root.cardRadius, Math.max(0, over / 2))
            // the card's painted corner radius is rb scaled by the pop,
            // so the roll's tip lands where that arc begins
            var fr = Math.max(0, Math.min(root.cardRadius, over - rb * root.pop))

            if (fr > 0.5) {
                // the rolls, one fillet per card edge. Traversing the
                // bottom edge right-to-left, each detour dives down
                // around the added material and comes back up along the
                // card's edge, which the roll shares. The visible
                // boundary is smooth at both ends: each arc is tangent
                // to the bottom edge where it leaves it and tangent to
                // the card's edge where it lands, and the corner where
                // the detour rejoins the bottom edge is interior — the
                // card's material fills it. Mid-pop the fillet is just
                // a smaller version of the same curve.
                var cw = root.cardWidth * root.pop                    // card's popped width
                var nx = (w - cw) / 2                                 // card's left edge
                var cx = nx + cw                                      // card's right edge

                // right roll: bottom edge -> outer curve down -> card's edge back up
                ctx.lineTo(cx + fr, bh)                               // bottom edge, to the roll's start
                ctx.arc(cx + fr, bh + fr, fr, -Math.PI / 2, -Math.PI, true) // roll down to the card's edge
                ctx.lineTo(cx, bh)                                    // back up along the card's edge

                // left roll: mirrored — down the card's edge, then the
                // outer curve back up to the bottom edge
                ctx.lineTo(nx, bh)                                    // bottom edge, to the card's edge
                ctx.lineTo(nx, bh + fr)                               // down along the card's edge
                ctx.arc(nx - fr, bh + fr, fr, 0, -Math.PI / 2, true)  // roll back up to the bottom edge
            }

            ctx.lineTo(r, bh)                                          // rest of the bottom edge
            ctx.arc(r, r, r, Math.PI / 2, Math.PI, false)              // left cap, bottom
            ctx.arc(r, r, r, Math.PI, 3 * Math.PI / 2, false)          // left cap, top
            ctx.closePath()
            ctx.fill()
        }

        // ---- top band: the bar itself ------------------------------------
        // The bar is just this 40px strip — everything always-visible
        // lives here, and nothing about the island ever changes it.
        Item {
            id: topBand
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: root.barHeight

            // ---- left: // + now playing + workspaces ------------------------
            Row {
                id: leftRow
                anchors.left: parent.left
                anchors.leftMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                // decorative prefix — visual only. This used to be the
                // TEMPORARY dark-mode toggle: a click flipped the fixed
                // palette. The island's Theme page owns that now and
                // Theme.darkMode is readonly, so a click here would
                // throw; the glyph stays because the bar's left row
                // reads better with it.
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: ""
                    color: Theme.barForeground
                    font.family: Theme.barFontFamily
                    font.pixelSize: Theme.barFontSize
                }

                // ---- now playing: circular art + scrolling "Artist - Song" ---
                // Always visible — shows a dim "Not playing" when no player has a
                // track, so the left zone keeps a stable shape.
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 26
                    width: artCircle.width + 10 + mediaScroll.width

                    // same square-corner trap as the card's art: a
                    // Rectangle's clip does not round its children, and
                    // OpacityMask did not clip either — so the circular
                    // art is a Canvas with an arc clip here too
                    Item {
                        id: artCircle
                        width: 22
                        height: 22
                        anchors.verticalCenter: parent.verticalCenter

                        Rectangle {
                            anchors.fill: parent
                            radius: width / 2
                            color: Theme.barHighlight
                        }

                        Canvas {
                            id: barArtDisc
                            anchors.fill: parent

                            property url artSource: Media.artUrl
                            onArtSourceChanged: {
                                if (artSource.toString().length > 0) {
                                    barArtDisc.loadImage(artSource)
                                    // same trap as the card's disc: repaint
                                    // on the URL change, not only on
                                    // imageLoaded — loadImage never re-fires
                                    // imageLoaded for an already-loaded URL,
                                    // so prev would leave stale art on screen
                                    barArtDisc.requestPaint()
                                } else {
                                    requestPaint()
                                }
                            }
                            Component.onCompleted: if (artSource.toString().length > 0) loadImage(artSource)
                            onImageLoaded: requestPaint()

                            onPaint: {
                                var ctx = getContext("2d")
                                ctx.clearRect(0, 0, width, height)
                                if (artSource.toString().length === 0)
                                    return
                                ctx.save()
                                ctx.beginPath()
                                ctx.arc(width / 2, height / 2, width / 2, 0, 2 * Math.PI)
                                ctx.clip()
                                ctx.drawImage(artSource, 0, 0, width, height)
                                ctx.restore()
                            }
                        }
                    }

                    // marquee window: clips the text and scrolls it whenever the
                    // full "Artist - Song" string is wider than the window, so
                    // nothing is permanently cut off. The scroll is infinite:
                    // the text renders as repeated copies, which makes the
                    // content periodic, so the loop wraps with no visible
                    // reset and never runs out of string.
                    Item {
                        id: mediaScroll
                        anchors.left: artCircle.right
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        // The 180px window is what the marquee scrolls
                        // inside, and it stays fixed while a track plays
                        // so the left row — and the workspace pill after
                        // it — never dances as tracks change length. But
                        // with no player the line is a short dim "Not
                        // playing" and a full 180 would leave ~110px of
                        // dead space pushing the workspaces right, so the
                        // idle state shrink-wraps to the text instead and
                        // leftRow closes the gap on its own.
                        //
                        // Sized from the Text's own implicitWidth, not from
                        // baseMetrics: the two disagree by ~1.4px on this
                        // font ("Not playing" measures 95.44 as a Text
                        // against 93.x through TextMetrics), and with
                        // clip: true that difference is shaved off the last
                        // glyph. ceil guards the fractional case.
                        width: Media.hasPlayer ? marqueeWidth : Math.ceil(mediaText.implicitWidth)
                        height: mediaText.implicitHeight
                        clip: true

                        // the fixed window the marquee scrolls inside
                        readonly property real marqueeWidth: 180

                        // the raw string, before any repetition
                        property string baseText: {
                            if (!Media.hasPlayer)
                                return "Not playing"
                            var a = (Media.artist || "").trim()
                            var t = (Media.title || "").trim()
                            if (a && t)
                                return a + " - " + t
                            // A player IS running here, so it must not claim
                            // "Not playing" — that string is for the no-player
                            // case above. Both fields empty means the metadata
                            // has not landed yet (VLC takes a bus round-trip
                            // to hand over its file name), which reads the
                            // same way the island card reads it.
                            return a || t || "Unknown title"
                        }

                        // gap between copies while scrolling
                        property string separator: "  •  "

                        // measured from the same strings the text renders
                        // from, so the period is exact
                        property real baseWidth: baseMetrics.width
                        property real unitWidth: unitMetrics.width

                        // Measured against the fixed marquee width, never
                        // against `width`: the idle state derives `width`
                        // from the text's implicitWidth, so an overflow
                        // that read `width` would feed the text back into
                        // the window size — width → implicitWidth → text →
                        // needsScroll → overflow → width, a binding loop.
                        // While a track plays the two are the same number
                        // anyway, since width IS marqueeWidth then.
                        property real overflow: Math.max(0, baseWidth - marqueeWidth)
                        property bool needsScroll: overflow > 1

                        // scroll distance that brings the string's tail to
                        // the window's right edge — the first leg of every
                        // loop. Clamped so the animation's duration never
                        // goes negative while the string fits and the
                        // animation sits idle.
                        property real tailScroll: Math.max(0, baseWidth - width)

                        onNeedsScrollChanged: if (!needsScroll) mediaText.x = 0

                        TextMetrics {
                            id: baseMetrics
                            font: mediaText.font
                            text: mediaScroll.baseText
                        }

                        TextMetrics {
                            id: unitMetrics
                            font: mediaText.font
                            text: mediaScroll.baseText + mediaScroll.separator
                        }

                        Text {
                            id: mediaText
                            anchors.verticalCenter: parent.verticalCenter
                            // three copies separated by the gap — enough that
                            // the window never runs out of string (the loop
                            // only ever scrolls within one period), and the
                            // repetition is what makes the wrap invisible.
                            // A single static copy when it fits.
                            text: mediaScroll.needsScroll
                                ? mediaScroll.baseText + mediaScroll.separator + mediaScroll.baseText + mediaScroll.separator + mediaScroll.baseText
                                : mediaScroll.baseText
                            color: Media.hasPlayer ? Theme.barForeground : Theme.barDim
                            font.family: Theme.barFontFamily
                            font.pixelSize: Theme.barFontSize
                            width: implicitWidth

                            onTextChanged: {
                                mediaText.x = 0
                                if (mediaScroll.needsScroll)
                                    scrollAnim.restart()
                            }
                        }

                        // infinite right-to-left scroll, one hold — at the
                        // tail. Each loop is exactly one period (unitWidth):
                        //   1. scroll until the string's tail reaches the
                        //      window's right edge, so the whole "Artist -
                        //      Song" has passed through, and hold there;
                        //   2. scroll the rest of the period — the tail
                        //      exits left, the gap flows through, and the
                        //      next copy's head arrives at the left edge.
                        // The loop's `from: 0` then snaps x back to the top,
                        // invisibly: the content one period over is
                        // identical, so the snap lands on the same picture.
                        // No return leg and no hold at the top — the only
                        // stillness is at the tail.
                        SequentialAnimation {
                            id: scrollAnim
                            running: mediaScroll.needsScroll
                            loops: Animation.Infinite
                            NumberAnimation {
                                target: mediaText
                                property: "x"
                                from: 0
                                to: -mediaScroll.tailScroll
                                duration: mediaScroll.tailScroll * 30
                            }
                            PauseAnimation { duration: 1600 }
                            NumberAnimation {
                                target: mediaText
                                property: "x"
                                from: -mediaScroll.tailScroll
                                to: -mediaScroll.unitWidth
                                duration: (mediaScroll.unitWidth - mediaScroll.tailScroll) * 30
                            }
                        }
                    }

                    // click toggles playback, wheel skips — waybar's media bindings
                    MouseArea {
                        anchors.fill: parent
                        onClicked: Media.toggle()
                        onWheel: function (wheel) {
                            if (wheel.angleDelta.y > 0)
                                Media.next()
                            else
                                Media.previous()
                        }
                    }
                }

                // ---- workspaces: pill with circular buttons ------------------
                // The pill flips with the palette — near-black ink in dark
                // mode, light gray in light mode. The active circle takes
                // barBackground (a shade lighter than the ink in dark mode,
                // white in light mode) with a barForeground number, so the
                // button reads in both palettes.
                Rectangle {
                    id: workspacePill
                    anchors.verticalCenter: parent.verticalCenter
                    height: root.workspacePillHeight
                    radius: height / 2
                    color: Theme.barWorkspacePill
                    width: workspaceRow.implicitWidth + 8

                    // Resting on the pill opens the workspace switcher
                    // (hover, not click). Declared first so the circles sit
                    // above it and keep their clicks; no buttons of its own,
                    // so it is a hover reader and nothing else. The dwell and
                    // the leave-grace live in the switcher block near the top
                    // of this file.
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        onContainsMouseChanged: root.switcherHovered = containsMouse
                    }

                    Row {
                        id: workspaceRow
                        anchors.centerIn: parent
                        spacing: 4

                        Repeater {
                            model: root.workspaces
                            Rectangle {
                                required property var modelData
                                implicitWidth: root.workspaceCircleSize
                                implicitHeight: root.workspaceCircleSize
                                radius: implicitWidth / 2
                                color: modelData.active ? Theme.barBackground : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.id
                                    color: modelData.active ? Theme.barForeground : Theme.barWorkspaceDim
                                    font.family: Theme.barFontFamily
                                    font.pixelSize: Theme.barFontSizeSmall
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: root.activateWorkspace(modelData.id)
                                }
                            }
                        }
                    }
                }
            }

            // ---- center: clock ------------------------------------------------
            // Flows between the two groups rather than pinned to the
            // pill's center: centered while the left row is short,
            // sliding right once the workspace pill grows into it (at
            // ten workspaces the pill ends ~x530 and a centered clock
            // would start ~x430 — a 100px overlap), and never past the
            // right row. Up to ~7 workspaces this is the exact same
            // centered position as before.
            Text {
                id: clockText
                x: Math.min(Math.max(parent.width / 2 - width / 2,
                                     root.workspaceRight + 16),
                            rightRow.x - width - 16)
                anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatDateTime(clock.date, "ddd, MMM d  hh:mm")
                color: Theme.barForeground
                font.family: Theme.barFontFamily
                font.pixelSize: Theme.barFontSize
            }

            // ---- right: tray, network, volume, battery --------------------
            Row {
                id: rightRow
                anchors.right: parent.right
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12

                // tray — all SNI icons in ONE pill. The surface is
                // pinned dark in both palettes (Theme.trayPill): the
                // icons ride in their own brand colors, and one dark
                // plate keeps them reading the same whatever the bar
                // is wearing — the bar and the workspace pill still
                // flip, only this surface is fixed. Same height and
                // height/2 radius as the workspace pill, same 4px
                // side padding. Left-click activates, right-click
                // opens the item's menu. Hidden when nothing
                // registers, so the row stays compact on a clean
                // session.
                Rectangle {
                    id: trayPill
                    anchors.verticalCenter: parent.verticalCenter
                    height: root.workspacePillHeight
                    radius: height / 2
                    color: Theme.trayPill
                    width: trayRow.implicitWidth + 8
                    visible: trayRow.implicitWidth > 0

                    Row {
                        id: trayRow
                        anchors.centerIn: parent
                        spacing: 8

                        Repeater {
                            model: SystemTray.items
                            Image {
                                width: 20
                                height: 20
                                sourceSize: Qt.size(20, 20)
                                source: modelData.icon
                                fillMode: Image.PreserveAspectFit

                                // the MouseArea stays on the icon: the menu
                                // is anchored to this item, and right-click
                                // toggles it through the bar rather than
                                // calling display() — that opens Qt's
                                // native menu, which renders outside the
                                // bar's palette (see TrayMenu.qml).
                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    // hover is read, never acted on: it is what
                                    // tells the bar whether the cursor is still
                                    // on the icon that owns the open menu, so the
                                    // menu does not retract out from under it
                                    hoverEnabled: true
                                    onContainsMouseChanged: {
                                        if (containsMouse)
                                            root.trayHoveredItem = modelData
                                        else if (root.trayHoveredItem === modelData)
                                            root.trayHoveredItem = null
                                    }
                                    onClicked: function (mouse) {
                                        if (mouse.button === Qt.RightButton)
                                            root.toggleTrayMenu(modelData)
                                        else if (modelData.onlyMenu && modelData.hasMenu)
                                            // an SNI that declares itself
                                            // menu-only has no primary
                                            // action to run, so left-click
                                            // opens the menu instead of
                                            // doing nothing
                                            root.toggleTrayMenu(modelData)
                                        else {
                                            root.closeTrayMenu()
                                            modelData.activate()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // network — icon only, no SSID; click opens impala
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: {
                        if (!Network.connected)
                            return "\uF05E"                        // ban
                        return Network.kind === "wifi" ? "\uF1EB" : "\uF0AC" // wifi / globe
                    }
                    color: Network.connected ? Theme.barForeground : Theme.barDim
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.barFontSize

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.launch(["kitty", "-e", "impala"])
                    }
                }

                // volume — icon only; click opens pavucontrol for the full
                // mixer, wheel adjusts the master. The island's app-volume
                // page is reached from its own tab column, not from here:
                // hovering the bar icon used to pop the card open, which
                // read as the island opening for no reason on the way to
                // the clock or the tray.
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Audio.muted ? "\uF026" : (Audio.volume < 0.5 ? "\uF027" : "\uF028")
                    color: Audio.muted ? Theme.barDim : Theme.barForeground
                    font.family: Theme.iconFont
                    font.pixelSize: Theme.barFontSize

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.launch(["pavucontrol"])
                        onWheel: function (wheel) {
                            Audio.nudge(wheel.angleDelta.y > 0 ? 0.05 : -0.05)
                        }
                    }
                }

                // battery — a tiered cell at every level, charging
                // included, with the percentage revealed on hover. The
                // bolt swap is gone: the tier already reads as the level,
                // and a bolt told you nothing the tier did not.
                //
                // The readout is one Item — glyph, then the percentage to
                // its right — and its width is what the row sees. The row
                // is anchored right, so growing the readout on hover
                // pushes every element to its left (the clock's clamp
                // follows rightRow.x, so it slides with them) while the
                // glyph itself keeps its place: it is the row's last
                // child, so its x is the row's width minus its own, and
                // the two grow by the same amount. The hover zone covers
                // the revealed number too, so moving off the glyph onto
                // the percentage does not collapse it.
                //
                // reveal is event-driven (onEntered/onExited), never read
                // off containsMouse: a width binding on containsMouse
                // would feed the area's own geometry back into itself and
                // oscillate on the way out. (LO's call — hovering the
                // battery "shifts elements to left and reveals percentage
                // on the right".)
                Item {
                    id: batteryReadout
                    anchors.verticalCenter: parent.verticalCenter
                    height: batteryIcon.height
                    width: batteryIcon.width + reveal * (4 + batteryPct.width)

                    property real reveal: 0
                    Behavior on reveal {
                        NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                    }

                    Text {
                        id: batteryIcon
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: {
                            if (!Battery.present)
                                return ""
                            var p = Battery.percentage
                            if (p > 0.75) return "\uF240"
                            if (p > 0.5)  return "\uF241"
                            if (p > 0.25) return "\uF242"
                            if (p > 0.10) return "\uF243"
                            return "\uF244"
                        }
                        color: !Battery.present ? Theme.barDim : (Battery.charging || Battery.percentage > 0.15 ? Theme.barForeground : Theme.barUrgent)
                        font.family: Theme.iconFont
                        font.pixelSize: Theme.barFontSize
                    }

                    // the percentage mirrors the glyph's color logic, so a
                    // critical battery reads urgent in both places at once
                    Text {
                        id: batteryPct
                        anchors.left: batteryIcon.right
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        text: Battery.present ? Math.round(Battery.percentage * 100) + "%" : ""
                        color: !Battery.present ? Theme.barDim : (Battery.charging || Battery.percentage > 0.15 ? Theme.barForeground : Theme.barUrgent)
                        font.family: Theme.barFontFamily
                        font.pixelSize: Theme.barFontSizeSmall
                        opacity: batteryReadout.reveal
                    }

                    // hover only — the battery has no click action, and
                    // NoButton keeps the zone from eating clicks meant
                    // for whatever sits under the revealed number
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.NoButton
                        onEntered: batteryReadout.reveal = 1
                        onExited: batteryReadout.reveal = 0
                    }
                }
            }
        }

        // ---- hover: the clock ----------------------------------------------
        // Opens the island. Follows the clock text and is bounded by
        // both groups: its left edge clears the workspace pill's right
        // edge (the old fixed 320px zone centered in the pill reached
        // back over the workspace pill — at ten workspaces it covered
        // two circles' worth of dead clicks, and even at four it ate
        // the last circle's right sliver) and its right edge clears
        // the status readouts, so those stay clickable whether the
        // island is open or not. The zone shrinks toward a 160px floor
        // when the gap between the groups tightens; the clock text
        // always fits inside it.
        MouseArea {
            id: clockZone
            x: Math.min(Math.max(clockText.x + clockText.width / 2 - width / 2,
                                 root.workspaceRight + 8),
                        rightRow.x - width - 8)
            anchors.top: parent.top
            width: Math.max(160, Math.min(320, rightRow.x - root.workspaceRight - 16))
            height: root.barHeight
            hoverEnabled: true
            onContainsMouseChanged: if (containsMouse) root.islandPage = "media"
        }
    }

    // ---- the tray menu's click-outside catcher ----------------------------
    // A child of the bar's root Item, not of the pill, so `anchors.fill` is
    // the whole window — the same extent shell.qml's mask opens up while a
    // menu is showing. Inside the pill it would only cover the pill's own
    // 1000x64 box, and a click on the empty desktop either side of the bar
    // would reach the masked surface with nothing to handle it: swallowed
    // without dismissing anything.
    //
    // Declared after the pill and the card so it paints above both, and
    // before the menu itself so the menu keeps its clicks. `visible: false`
    // takes the whole area out of hit-testing, so the bar behaves normally
    // the rest of the time.
    //
    // A click on any bar control while the menu is up dismisses it and does
    // nothing else — the native menu's behaviour: the first click dismisses,
    // the second acts. Consuming the click is what makes the dismissal
    // reliable; passing it through would leave the menu up over whatever the
    // click did.
    //
    // hoverEnabled stays false on purpose: it must not take hover away from
    // the clock zone or the card zone underneath, or the island could not
    // open while a menu happened to be showing.
    MouseArea {
        id: trayMenuCatcher
        anchors.fill: parent
        // showing, not open: the catcher holds the whole window while the
        // plate shrinks away, so a click in that window is swallowed rather
        // than reaching whatever the mask has not yet given back
        visible: root.trayMenuShowing
        onClicked: root.closeTrayMenu()
    }

    // ---- the tray menu ----------------------------------------------------
    // Hangs from the bar's bottom edge, right-aligned to the tray pill so it
    // reads as belonging to that icon. Anchored off the window's top plus the
    // bar's own metrics rather than off topBand's bottom: topBand is a child
    // of the pill canvas, and the bar's bottom edge is a fixed place that does
    // not depend on that nesting.
    //
    // Flush, with no gap: the plate's top edge is the bar's bottom edge, which
    // is why its top corners are square (see TrayMenu's plate canvas) — the
    // menu reads as a panel hanging off the bar rather than a card floating
    // near it. The width is fixed (TrayMenu.menuWidth) and the right edge is
    // pinned to the tray pill, so every menu in every app lands in exactly the
    // same box; only the height follows the row count.
    //
    // The open state lives in trayMenuTarget, but the menu outlives it by its
    // own pop-out: dropping the target nulls menuHandle, and TrayMenu latches
    // the handle it was rendering so the tree survives the 200ms shrink. Its
    // pop is what trayMenuShowing (and with it the mask and the catcher) rides.
    TrayMenu {
        id: trayMenu
        menuHandle: root.trayMenuTarget ? root.trayMenuTarget.menu : null
        // right-aligned to the tray pill through root.trayRight rather than an
        // anchor — see that property for why an anchor cannot reach it
        x: root.trayRight - width
        anchors.top: root.top
        anchors.topMargin: root.topMargin + root.barHeight
        onCloseRequested: root.closeTrayMenu()
    }
    // ---- the workspace switcher -------------------------------------------
    // The island's box and the island's pop, hung under the bar's centre.
    // Flush on the bar's bottom edge like the tray menu — the plate's top
    // corners are square for that reason, and the fillets blend its side
    // edges into the bar's own surface.
    //
    // `open` is the hover chain's decision; the menu outlives it by its own
    // pop-out, which is what switcherShowing rides.
    WorkspaceSwitcher {
        id: switcher
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: root.top
        anchors.topMargin: root.topMargin + root.barHeight
        workspaces: root.workspaces
        open: root.switcherOpen
    }
}
