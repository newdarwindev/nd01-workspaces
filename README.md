# ND01 Workspaces

A native macOS menu-bar helper for six ordinary Spaces on a MacBook’s built-in display. One press of **F3** advances a desktop, including an empty one. **Shift-F3** goes back. Both directions wrap. Existing Mission Control shortcuts are left alone.

| Desktop | Menu label | Direct shortcut |
| --- | --- | --- |
| 1 | 📬 1 Mail | Control-1 |
| 2 | 🔧 2 Build | Control-2 |
| 3 | 🔎 3 Review | Control-3 |
| 4 | 📊 4 Monitor | Control-4 |
| 5 | 💼 5 Career Ops | Control-5 |
| 6 | 🖥️ 6 Remote | Control-6 |

The menu shows the emoji, number and name together. If the menu bar is hidden on ordinary desktops, move the pointer to the top edge or choose to hide the menu bar only in full screen in System Settings. Its accessibility label spells out the position and role. The helper announces confirmed changes, leaves native desktop titles and animation settings alone, and never starts an app or a remote connection on entry. Switching itself leaves windows where they are. [Window placement and sign-in restoration](#optional-window-layout) are opt-in.

## Before installing

This is an experimental helper for a single built-in display and an Apple internal SPI keyboard with the Mission Control key in the F3 position. Use the default build for media keys or the optional build for standard function keys. Disconnect external displays and start from an ordinary desktop. Record your current settings first.

1. Open Mission Control and verify that you have exactly six ordinary desktops in the order you want. To add a desktop, use the plus button. Preserve existing desktops and their windows.
2. In System Settings → Desktop & Dock → Mission Control, turn off automatic rearranging by recent use.
3. In Keyboard → Keyboard Shortcuts → Mission Control, enable Switch to Desktop 1 through 6 with Control and the corresponding number. Keep Control-Up for the overview. Check for conflicting shortcuts.
4. Try a direct shortcut and return to the original desktop. If the destination immediately changes again, investigate that behavior before relying on F3.

Choose the build that matches the existing keyboard configuration. Keep your original mode. In either build, start on an ordinary desktop. A full-screen app has its own Space outside the loop. Switching into it pauses the route. Return to an ordinary desktop to resume. You can leave the app in full screen.

| Build | Built-in F3 input | Supported original mapping | Full-screen apps |
| --- | --- | --- | --- |
| Default | Mission Control media key | Stock or a single mapping to F18 | Existing full-screen Spaces can remain separate |
| Standard F3 | Standard function key | Stock or a single mapping to F16 | Existing full-screen Spaces can remain separate |

Other maps and multiple matching devices cause setup to stop. The active trial uses F19 and Shift-F19 exclusively. Do not try the helper if another tool needs either shortcut.

## Build and inspect

Use a recent Apple Swift toolchain with the macOS SDK, iconutil and codesign. The deployment target is macOS 14. Runtime support depends on undocumented system interfaces that may differ between releases. The build has no third-party dependencies.

~~~sh
./scripts/build.sh --test
./scripts/build.sh
"build/ND01 Workspaces.app/Contents/MacOS/ND01Workspaces" --preflight
~~~

For the standard function-key build use the following commands instead. The setup check requires standard function keys to be enabled already. The six numbered destinations refer only to ordinary desktops. The helper never moves a full-screen window.

In the standard F3 build, a confirmed key press also shows the emoji, number and name for 1.4 seconds near the top of the screen. This makes adjacent empty desktops distinguishable. The label never takes focus or mouse clicks and has no animation. Turn off **Show a brief switch label** in the menu to hide it for this session. The label is ordinary on-screen feedback and may be visible in a screen share.

~~~sh
./scripts/build.sh --standard-f3 --test
./scripts/build.sh --standard-f3
"build/ND01 Workspaces.app/Contents/MacOS/ND01Workspaces" --preflight
~~~

The tests simulate keyboard mapping, login, placement, cancellation, timeouts and undo. The plan round trip uses a temporary directory. They send no keys and never run hidutil. The full build tests again, generates the icon, signs the local app ad hoc and verifies its signature. Move an older build out of the build directory before rebuilding.

## Optional one-time setup

Manual setup above is the default. The separately compiled setup variant is for a **single built-in display with one ordinary desktop and a single standard F3 to F16 mapping**. Full-screen apps may stay open. Use it only with the owner’s permission on an unlocked Mac. Inspect [the setup code](Setup/GuidedSetup.swift) first. macOS grants broad control of the Mac to an app with Accessibility permission.

~~~sh
./scripts/build.sh --standard-f3 --with-setup
./scripts/install.sh --stage-setup
~~~

Staging copies this build without activating it. Run the following commands **one at a time** from the same ordinary desktop. Check the corresponding report under `~/Library/Application Support/ND01 Workspaces/Guided/` after each step. Stop on a missing or failed check. The setup uses English and Russian system labels. If a control is unavailable, check it manually in System Settings before continuing.

~~~sh
app="$HOME/Applications/ND01 Workspaces.app"
open -W -g "$app" --args --guide-access
open -W -g "$app" --args --guide-order
open -W -g "$app" --args --guide-spaces
open -W -g "$app" --args --guide-shortcuts
"$app/Contents/MacOS/ND01Workspaces" --preflight
"$app/Contents/MacOS/ND01Workspaces" --prepare
~~~

The first stage records the original desktop, full-screen IDs, mapping, reordering and numbered shortcut state locally and requests approval. The next stages turn off automatic ordering, press the Mission Control add button up to five times and enable the six numbered shortcuts. The app checks for changes to the original desktop and full-screen IDs between actions. It cannot authorize itself or close a full-screen app. After the final baseline exists, only the permission check can be repeated, from the original first desktop and with the saved map. Skip the ordinary installer below after staging.

An optional live diagnostic sends eight trial hotkeys from desktop 1, passes through all six desktops, checks both wraps and returns to 1. Leave the keyboard idle while it runs. It returns control to the app between each press and two readings of the destination, menu and request counter. It then quits to restore F16. Check `Guided/cycle.txt` and repeat preflight to verify restoration. After success, open the installed app normally.

~~~sh
open -W -g "$app" --args --check-cycle
"$app/Contents/MacOS/ND01Workspaces" --preflight
~~~

## First launch

~~~sh
./scripts/install.sh
~~~

The installer checks the current six desktops and their shortcuts, saves the local order and original mapping in the user’s Application Support folder, and copies the app into the user’s Applications folder. It refuses to overwrite an existing app or a mismatched baseline. It never adds desktops or edits System Settings.

Open **ND01 Workspaces** in your Applications folder. Sending the numbered shortcuts requires macOS keyboard control permission. Check the app identity before granting that broad permission in Privacy & Security. Depending on macOS, the pane may be called Device Control and Data Access or Accessibility. If the switch is on and the menu still says **Allow F3**, quit and reopen the installed app. While permission is missing, the previous key assignment remains in effect.

Check the label before the first tap. The following command compares the running helper with the live desktop, the built-in keyboard map and the stored baseline.

~~~sh
"$HOME/Applications/ND01 Workspaces.app/Contents/MacOS/ND01Workspaces" --status
~~~

## Optional window layout

The installed 0.3.0 app starts with an empty plan. Layout controls are independent of the F3 and numbered shortcuts. You can use the switcher without creating a plan.

1. Choose **Layout Settings…** from the menu bar. Choose **Add app…**, select the installed copy in an Applications folder, then choose a desktop and pane. **Save** records the choices on this Mac. Keep a desktop empty by leaving it without rules.
2. Open a single ordinary window of an app you chose. Pick **Restore Layout** to arrange the open windows. **Undo Last Layout** becomes available for verified changes. It works in this session only, and skips windows that have moved, closed or been replaced. Undo also remembers a confirmed intermediate size when macOS refuses the following movement. An unconfirmed change may need manual recovery.
3. To arrange a particular app’s new windows, check **On open**. ND01 waits for a stable, unique window, tries once and leaves later moves alone. **Pause new window placement** suspends this behavior. Some apps never report new windows to Accessibility.
4. Enable **Drag** only for apps you want ND01 to move between desktops. A move can change keyboard focus, move the pointer and show desktop transitions. Leave this option off for any sensitive or mixed-use app. The checkbox is unavailable for Remote and known terminal or viewer apps.
5. To run at sign-in, turn on **Start ND01 and restore at login**. Verify the login item in System Settings if prompted. **Reopen** is a separate permission for each supported app. Leaving every box unchecked starts only ND01 and arranges matching open windows. The signed Thunderbird and ChatGPT app identifiers are eligible. An app can restore its own previous session. ND01 passes no documents, URLs or commands.

A rule identifies the app by its exact path and bundle identifier. It cannot distinguish profiles, tabs or documents. Leave mixed-use apps out of the plan. An app may have one rule. Panes on a desktop must be disjoint. Full-screen, minimized, hidden, ambiguous and unsupported windows stay in place. Chrome and Finder are excluded. The Remote desktop only accepts rules for existing windows with **On open** and **Reopen** off. ND01 never opens a remote connection.

### What to expect

Sign-in restoration needs a recognized login launch, an enabled login item and the current account’s local console login time. Startup counts toward the single **15-second** budget. Missing timing or a late start leaves the work for **Restore Layout**. Opening the app yourself cannot trigger sign-in launches. For a manual restore, the countdown starts when you choose the menu item.

The floating panel shows the six roles, time left and the reason for any wait. Use **Cancel**, Escape with the panel focused or **Cancel restore** in the menu. At timeout, read the unresolved rows and choose **Done**. Cancelling or timing out stops further requests and suspends automatic placement until you resume it in the menu. macOS can still finish a move or app launch it already accepted. ND01 never quits an app to undo a launch.

Placement requires the original six desktops, an unlocked ordinary desktop, the built-in display and Accessibility access. ND01 checks a window’s current Space and frame again after each request. Window identification and Space membership use optional, undocumented macOS reads in [LayoutAccess.swift](Source/LayoutAccess.swift). A cross-desktop transfer requires the Drag checkbox. ND01 checks for idle controls, identifies a neutral part of that exact window’s title bar and verifies a small drag before sending Control and the destination number. It checks the window again after release. A sign-in or menu restore aims to return to the original desktop. On open follows the new window. Manual input interrupts the sequence. A matching mouse release can still be necessary. macOS may decline the move even with permission. If the panel asks for Mission Control, drag the window to its assigned desktop there, then choose **Restore Layout** to finish sizing. An app with a minimum window size may need a wider pane.

### Local checks and removal

Run the read-only status check on the installed copy. It prints login state and counts by role. A matching login state alone does not prove a successful restore.

~~~sh
helper="$HOME/Applications/ND01 Workspaces.app/Contents/MacOS/ND01Workspaces"
"$helper" --layout-status
~~~

To remove sign-in behavior, turn off **Start ND01 and restore at login** and save. Clear **On open** and **Drag** or remove individual rules to stop future placement. If ND01 has already quit, the installed executable also accepts **--disable-login** or **--enable-login** for its own login item and the saved plan. Neither command opens the selected apps.

Settings live in ~/Library/Application Support/ND01 Workspaces/Layout/plan-v1.json. Keep that file private. It contains app paths, identifiers, target panes and choices. Live window numbers and undo history stay in memory. ND01 does not use window titles to match rules. To test the editor and progress states without showing windows, run the following command from a graphical session.

~~~sh
ND01_CHECK_VIEWS=1 ./scripts/build.sh --test
~~~

## How a switch is checked

The switcher registers two hotkeys. Each deliberate press requests a Control-number shortcut. An explicitly enabled layout drag can also use the numbered shortcuts during a transfer. It checks the original order and direct shortcuts, then samples the current desktop twice. A Space-change notification alone does not identify a desktop. The saved current desktop preference can lag. The optional, undocumented read in [LiveSpace.swift](Source/LiveSpace.swift) checks the display’s ordered IDs and current ID. The app never writes to the Spaces database.

A missed jump drops queued presses and asks you to confirm the current role before resuming. When the location cannot be identified the menu shows **Workspace unknown**. Choose the role already open to confirm the label without moving. A new live reading must agree with the selection. If macOS cannot supply a live position, each change can require confirmation and the status command cannot independently verify a match. Check the layout and shortcuts before continuing if the app pauses. Never infer success from an attempted shortcut alone.

The helper has no network client, event tap, screen capture, clipboard access or wallpaper markers. Only the optional setup stages inspect the named controls in System Settings and the system Mission Control host (WindowManager or the Dock). The setup uses window layer numbers to detect the overview and requires a named Add Desktop button owned by the system. The one-time setup never clicks a screen coordinate. The optional layout drag uses a title-bar point verified with Accessibility. The setup file contains device-local desktop IDs. A local status file contains the current role, readiness, process ID and request count. Keep both files on that Mac.

## Check and restore

Try F3 once, Shift-F3 once, then reverse from 1 to 6 and advance back to 1. Check the menu after a direct jump or swipe. A held key should produce one move. An empty desktop should stay empty. Check **Control-Up** separately. Stop if the label disagrees with the visible desktop.

Choose **Pause and restore original F3** or **Quit and restore original F3** in the menu. If the helper crashed and the temporary mapping remains, first verify it has exited, then run the recovery command.

~~~sh
"$HOME/Applications/ND01 Workspaces.app/Contents/MacOS/ND01Workspaces" --restore-f3
~~~

Recovery accepts only the saved mapping or the exact temporary mapping. Keep the baseline until the original behavior is verified. To undo the rest of setup, restore your recorded preferences, revoke the helper permission and remove only desktops you added after checking for work on them.
