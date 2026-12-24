# Kanban

A small native kanban board for macOS and iOS that syncs through iCloud Drive.

## Features

- **Your own columns**: add, rename, reorder and delete them. A new board starts with To Do, Doing and Done.
- **Cards** with an optional link and a to-do list. The board shows how many to-dos are done, and the link
  is one click away. Drag cards between columns, or use their context menu.
- **Archive**: take cards (or a whole column of them) off the board without losing them. Search the
  archive and put cards back at any time. Deleting a column archives its cards.
- **iCloud sync** without an account or a server: pick a folder in iCloud Drive and pick the same one on
  your other devices.
- **Your data stays yours**: a board is a folder of small JSON files.

On a Mac, ⌘N adds a card, ⇧⌘N a column and ⇧⌘A opens the archive.

## Install

Kanban needs macOS 14 or iOS 17, or later. Downloads are in the
[latest release](https://github.com/jansim/kanban/releases/latest).

**Mac**: unzip `Kanban-macOS.zip` and move Kanban to Applications. It is signed ad hoc and not notarized,
as that takes a paid Apple developer membership, so macOS refuses to open it the first time. Go to
**System Settings → Privacy & Security** and click **Open Anyway**, or run
`xattr -dr com.apple.quarantine /Applications/Kanban.app`.

**iPhone and iPad**: either open `Kanban.xcodeproj` in Xcode, choose your team under *Signing &
Capabilities* and run it on your device, or install `Kanban-iOS-unsigned.ipa` with a tool that signs it for
you, such as AltStore or Sideloadly. With a free Apple Account, apps installed either way stop working after 7
days and have to be installed again; your board stays.

## iCloud sync

Click the cloud in the toolbar and choose a folder in iCloud Drive, then choose the same folder on your
other devices. If the folder has other things in it, the board goes into a folder named "Kanban" inside.
Cards you made before connecting are moved to the shared board.

The app doesn't use CloudKit, Apple's database for syncing apps, because that takes a paid developer
membership to build with. Syncing through a folder works in every build, including free ones.

- Every card and column is a file of its own, so changing different cards on two devices at once works.
  If the *same* card is changed on two devices before they sync, the later change wins.
- Changes show up while the app is open; how fast is up to iCloud Drive.
- Any other folder works too, for example one synced by another service.

## Build

Requires Xcode 26 or later. Open `Kanban.xcodeproj`, or:

```sh
scripts/build-app.sh && open build/Kanban.app   # Mac
scripts/build-app.sh ios                        # unsigned build/Kanban.ipa
swift test --package-path KanbanCore            # tests of the core, also on Linux
```

Every push runs the core's tests and a UI test on macOS and in the iOS simulator. Pushing a tag such as
`v1.2` builds that version and publishes it in a GitHub release. A release published in the GitHub UI gets
the binaries uploaded in place. GitHub starts no workflow for drafts, so to fill a draft, run the Release
workflow by hand with its tag.

| Path | Contents |
| --- | --- |
| `KanbanCore` | The board, its files and syncing (no UI) |
| `App` | SwiftUI app for both platforms |
| `UITests` | A walk through the app |
| `scripts/` | Release builds, icon generation |
