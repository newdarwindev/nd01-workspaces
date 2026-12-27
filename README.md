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

The menu shows the emoji, number and name together. If the menu bar is hidden on ordinary desktops, move the pointer to the top edge or choose to hide the menu bar only in full screen in System Settings. Its accessibility label spells out the position and role. The helper announces confirmed changes, leaves native desktop titles and animation settings alone, and never starts an app or a remote connection on entry. Existing windows stay on their desktops.

## Before installing

This is an experimental, session-only helper for a single built-in display and an Apple internal SPI keyboard with the Mission Control key in the F3 position. Use the default build for media keys or the optional build for standard function keys. Disconnect external displays and start from an ordinary desktop. Record your current settings first.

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

The tests simulate mapping changes and restoration in memory. They send no keys and never run hidutil. The full build tests again, generates the icon, signs the local app ad hoc and verifies its signature. Move an older build out of the build directory before rebuilding.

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

## How a switch is checked

In ordinary use the helper registers two hotkeys and posts a Control-number shortcut only for a deliberate press. It checks the original order and direct shortcuts, then samples the current desktop twice. A Space-change notification alone does not identify a desktop. The saved current desktop preference can lag. The optional, undocumented read in [LiveSpace.swift](Source/LiveSpace.swift) checks the display’s ordered IDs and current ID. The app never writes to the Spaces database.

A missed jump drops queued presses and asks you to confirm the current role before resuming. When the location cannot be identified the menu shows **Workspace unknown**. Choose the role already open to confirm the label without moving. A new live reading must agree with the selection. If macOS cannot supply a live position, each change can require confirmation and the status command cannot independently verify a match. Check the layout and shortcuts before continuing if the app pauses. Never infer success from an attempted shortcut alone.

The helper has no network client, event tap, screen capture, clipboard access, wallpaper markers or login service. Only the optional setup stages inspect the named controls in System Settings and the system Mission Control host (WindowManager or the Dock). The setup uses window layer numbers to detect the overview and requires a named Add Desktop button owned by the system. It never clicks a screen coordinate. The setup file contains device-local desktop IDs. A local status file contains the current role, readiness, process ID and request count. Keep both files on that Mac.

## Check and restore

Try F3 once, Shift-F3 once, then reverse from 1 to 6 and advance back to 1. Check the menu after a direct jump or swipe. A held key should produce one move. An empty desktop should stay empty. Check **Control-Up** separately. Stop if the label disagrees with the visible desktop.

Choose **Pause and restore original F3** or **Quit and restore original F3** in the menu. If the helper crashed and the temporary mapping remains, first verify it has exited, then run the recovery command.

~~~sh
"$HOME/Applications/ND01 Workspaces.app/Contents/MacOS/ND01Workspaces" --restore-f3
~~~

Recovery accepts only the saved mapping or the exact temporary mapping. Keep the baseline until the original behavior is verified. To undo the rest of setup, restore your recorded preferences, revoke the helper permission and remove only desktops you added after checking for work on them.
