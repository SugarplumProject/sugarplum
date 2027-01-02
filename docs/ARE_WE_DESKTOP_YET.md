# Are We Desktop Yet?

# No.

**But** on our Linux development VM, you can log in to Finder and the Dock, launch Calculator and switch between apps.

_Last updated: January 2, 2027._

## What is this?

Sugarplum is an attempt to run the macOS UI on Linux using [Darling](https://www.darlinghq.org/). The apps are Apple's, unmodified, from macOS Big Sur 11.7.11 for Intel Macs. Darling lets Linux run Mac programs, and Sugarplum adds the missing pieces needed to put their windows on screen and send them your mouse and keyboard.

"Desktop" means you could log in to it and get your everyday work done.

## Where we are

| Question | Answer |
| --- | --- |
| Can it run Mac apps? | **Yes**, a few, on our development VM. |
| Can it run a whole desktop session? | **A basic session on the VM.** Finder and the Dock start together at login. |
| Can you try it? | **Not yet.** There is an installer, but no download. |
| Can you use it every day? | **No.** |

## What works today

All of this has been checked on virtual machines running Debian 13.

- **Installing it** takes a package and one command, `sugarplum setup`. It asks for your macOS Big Sur installer and your decryption key, and a few minutes later Sugarplum is on the login screen. We checked it on a freshly installed Debian. The same command repairs damaged files, and others update it, go back to the version before and remove it. Your own files stay.
- **Calculator** opens and does sums.
- **TextEdit** opens, accepts typing, resizes and closes. Closing an edited document asks whether to keep it, and “Delete” discards it. You can save a file, open it again from the open panel, and save your changes.
- **Finder** opens a folder, shows what's in it, and lets you select and move around.
- **Dock** shows up, launches Calculator, and brings it back after you switch to Finder.
- **Wallpaper**: the desktop shows Big Sur's default picture, behind the Dock and the icons.
- **Hiding an app** with Command-H works: the next app comes forward, and a click on the hidden one in the Dock brings it back. We checked it with Calculator. “Hide Others” and “Show All” do nothing yet.
- **Minimizing a window** works with Command-M and the yellow button. A click on the app in the Dock, or on the window's own place there, brings it back. We checked it with Calculator. There is no animation, and the window's place in the Dock has no picture yet.
- **Menu bar** follows the app you're using, and menu commands work in Finder, TextEdit and Calculator. With a menu open, moving along the bar opens the others. Clicking through menus quickly in Finder still falls more than a second behind.
- **Scrolling** works with a mouse wheel and with two fingers on a touchpad. It scrolls what is under the pointer, even in a window behind the one you're using. Turning the wheel faster scrolls further, as on a Mac. We checked it in TextEdit.
- **High-resolution screens** can show the desktop at 2×. Windows and the menu bar keep their size while text looks sharper. In a window on a Linux desktop set to 1.5×, it also has the right size and sharp text.
- **Eject and Time Machine** appear together in a test session. You can open and close either menu while Finder stays active. The VM shows “No Drives” and “Time Machine Not Configured”. Ejecting a disk and using Time Machine are untested.
- **Control Center**, **Wi-Fi** and the **clock** are in the menu bar after you log in. Click the icon of Control Center or Wi-Fi to open its panel, and again to close it. Finder keeps its menus and the clock shows the VM’s local time. If Control Center crashes, all three come back by themselves. Changing Linux settings from these panels is untested.

## What doesn't work yet

- **Moving and arranging windows.** You can't drag a window, put two side by side or make one full screen yet. If you try to put a window on one half of the screen, that half stays highlighted.
- **Desktop polish.** Finder shows an iCloud warning at login, and so does the first save or open panel in each app. The open panel can’t preview files.
- **Older versions of a document.** They are kept only while the document is open. TextEdit warns you when you close it.
- **Getting it.** The package isn't published, so for now you have to build it yourself, on a Mac.
- **Other login screens.** We only checked SDDM, not those of GNOME and others ([#266](https://github.com/SugarplumProject/sugarplum/issues/266)).
- **Real computers.** The desktop hasn't been tested outside the virtual machine.
- **Display settings.** You can't yet choose a scale in the Displays pane, and the full-screen session only uses whole-number scales, not 1.5×.
- **Scrolling settings.** The direction is always the Mac's “natural” one, and you can't change it yet. After a flick on a touchpad, the page doesn't keep gliding as it does on a Mac.
- **Other wallpapers.** You can't choose one yet, and there is no dark version of the default one. Most of Apple's pictures are in a format, HEIC, that apps here show as black ([#305](https://github.com/SugarplumProject/sugarplum/issues/305)).
- **Finder icons.** Text files have no visible icon in Finder, and it lists iCloud Drive twice.
- **Most other apps and system features.** If it isn't listed under "What works today", assume it doesn't.

## When does the answer change?

| Stage | What it means for you |
| --- | --- |
| **Now: prototype** | Only the developers use it. |
| **Alpha** | You can install it and try it. Expect things to break. |
| **Beta** | The features for version 1.0 are all there, and we're fixing bugs. |
| **1.0** | You can use it as your desktop. The answer becomes **yes**. |

There are no dates. The [roadmap](../ROADMAP.md) lists what each stage requires.

## Will I need a Mac?

No, but you need a macOS Big Sur 11.7.11 installer. Sugarplum doesn't ship Apple's files. The setup [takes what it needs](https://github.com/SugarplumProject/sugarplum/issues/17) from the installer that you give it: `InstallAssistant.pkg`, or a USB stick or disk image made with it.
