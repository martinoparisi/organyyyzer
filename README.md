# organyyyzer

A personal iPhone app for planning the week: time blocking, to-dos, weekly goals and a Sunday review, built on top of Apple Calendar.

Events live in Apple Calendar (EventKit), so they sync through iCloud, Google or any other account for free. The app's own database (SwiftData) only stores what a calendar can't: to-dos, goals, notes and week templates. The UI is in Italian.

## Features

- **Week view**: a 7-column hourly grid like Calendar. Drag blocks between days, stretch them with a handle in 15-minute steps, pinch to zoom.
- **Day view**: a timeline with a to-do tray. Drag a to-do onto the timeline to block time for it.
- **To-dos**: unfinished to-dos from past days move to today automatically. There's a "someday" list for undated ones. Swipe for Done / Tomorrow, long-press to reschedule or find the first free slot.
- **Quick add**: a natural-language parser for Italian (`QuickAdd.parse`). If the text has a time it becomes an event; otherwise it becomes a to-do.
  ```
  dentista giovedì 15:30          → event
  riunione domani dalle 9 alle 11 → event, 2 h
  palestra ogni lun e gio 18      → recurring event
  corsa domani 7 #sport           → event in the "sport" calendar
  latte domani                    → to-do
  leggere Dune prima o poi        → someday to-do
  obiettivo correre 3 volte       → weekly goal
  nota domani portare la tessera  → day note
  ```
- **Categories are calendars**: colours and per-category hours come from your calendars.
- **Week templates**: save a typical week and apply it, or have it repeat every week.
- **Review**: weekly goals, hours by category (Swift Charts) compared with last week, finished to-dos, a rating and notes.
- **Widgets**: "Today" (small, medium, large, Lock Screen) and "Week" (medium, large). You can check off to-dos right in the widget.
- **Live Activities**: scheduled with the iOS 26 API so they start on their own when a block begins, showing what's next and a "Done" button.
- **Siri & Shortcuts**: "Aggiungi a organyyyzer" (add, using the quick-add syntax) and "Cosa ho oggi" (what's on today). Also a Control Center button.
- **Reminders**: a Sunday review notification and an evening "plan tomorrow" nudge. Event alerts are regular `EKAlarm`s.
- **Backup**: export and import a JSON file, plus an optional automatic upload to a self-hosted server when the app goes to the background.
- **Deep links**: `organyyyzer://day/<unix-timestamp>`, `organyyyzer://tomorrow`, `organyyyzer://review`.

## Stack

SwiftUI, SwiftData, EventKit / EventKitUI, WidgetKit, ActivityKit, App Intents, Swift Charts. No third-party dependencies. iOS 26+, iPhone only.

## Project layout

```
App/        app target: views, EventKit layer (Agenda), backup, reminders, Siri intents
Shared/     code shared by app and widgets: pure logic, models, shared store, theme
Widgets/    widget extension: Today and Week widgets, Live Activity, Control Center button
Tests/      unit tests for Logic, QuickAdd, migration and backup round-trip
server/     backup server (Node, single file, no dependencies) + Docker setup
tools/      app icon generator
project.yml XcodeGen spec
```

The app and the widget extension share their SwiftData store and settings through the App Group `group.<BUNDLE_PREFIX>.organyyyzer`.

## Building

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cp Secrets.example.xcconfig Secrets.xcconfig   # then edit it, see below
xcodegen generate
open organyyyzer.xcodeproj
```

Your own values go in `Secrets.xcconfig`, which git ignores:

- `BUNDLE_PREFIX`: any unique reverse-domain prefix. The bundle IDs and the App Group are built from it, so changing it later installs a separate app with an empty database.
- `DEVELOPMENT_TEAM`: your Apple Team ID, needed only to install on a real iPhone. A free team works, App Group included; the signature expires after 7 days.
- `BACKUP_HOST`, `BACKUP_TOKEN`: leave them empty to turn the server backup off.

There is no prebuilt app to download: iOS apps have to be signed with your own Apple ID, so you build it from source.

Run the tests on a simulator with:

```sh
xcodebuild test -scheme organyyyzer -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

If you build the tests and install on a device from the same machine, use a separate `-derivedDataPath`. Otherwise `organyyyzerTests.xctest` ends up inside the app bundle.

To regenerate the app icon:

```sh
swift tools/make-icon.swift App/Assets.xcassets/AppIcon.appiconset/icon.png
```

## Backup server

`server/server.js` stores one JSON snapshot (to-dos, goals, notes, templates; events are not included because Calendar already syncs them) and keeps one copy per day for the last 30 days.

- `PUT /backup`: upload a snapshot (max 20 MB, checked for basic structure)
- `GET /backup`: download the latest snapshot
- Auth: `Authorization: Bearer <BACKUP_TOKEN>`, compared in constant time. The token must be at least 32 characters.

```sh
cd server
echo "BACKUP_TOKEN=$(openssl rand -hex 32)" > .env
mkdir data            # must be owned by uid 1000 (the node user)
docker compose up -d --build
```

The compose file joins an external `proxy-net` network and publishes no ports: put a reverse proxy with TLS in front of it. Then set the same values in `Secrets.xcconfig`:

```
BACKUP_HOST = backup.example.com
BACKUP_TOKEN = <same token as server/.env>
```

Write `BACKUP_HOST` without `https://`: in an xcconfig file, `//` starts a comment. Plain HTTP is used only for `localhost`, for local testing.

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md): you can use, change and share the code for any noncommercial purpose. Commercial use is not allowed. If you share it, keep the license and the [`NOTICE`](NOTICE) line.

This is a source-available license, not an OSI-approved open source one.
