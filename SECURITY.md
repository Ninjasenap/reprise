# Security and privacy

Reprise is an early development project. There is no supported binary release. Treat the current source as a prototype. Use synthetic data and a separate test account for desktop experiments.

## Report privately

[Open a private security advisory](https://github.com/Ninjasenap/reprise/security/advisories/new). Give the commit or version, OS version, expected result and minimal steps using disposable workspaces. Omit real titles, documents, conversations, browser data, screenshots of personal apps, credentials and signing files. Keep sensitive details out of public issues.

## Permission boundary

The dial and local project catalogue can run without window control. Moving or minimizing another app's window uses macOS Accessibility APIs. macOS can describe this as full control, including access to all data. Review the exact build before granting it. Revoke access in System Settings under Privacy & Security. Restore minimized windows using the Dock if needed.

The app currently requires global trust for cross-app features. A restricted grant can leave these features unavailable. It never requests Full Disk Access, screen recording or a second agent to bypass a denied operation. It observes left mouse events while window control is enabled, checks modifier state and samples Escape for drag cancellation. Global commands use registered shortcuts. No keystroke history, document titles or screenshots are saved by the app.

## What stays on disk

- Project names, IDs, symbols, preferred layouts and active selection are in `~/Library/Application Support/Reprise/projects.json`. This is local plaintext. Avoid secrets in project names. Names are visible on screen. Live window bindings and undo history are in memory.
- An explicit, confirmed Edge launch can create a persistent browser profile under `~/Library/Application Support/Reprise/Browser/<UUID>/`. This includes browser-controlled data and can contain sensitive sessions. Removing the project never deletes these files. Edge may access the network, sync or sign in according to browser settings and management policy. Separate directories cannot guarantee separate identities.
- Reprise has no telemetry, updater, network command listener, AI service or arbitrary script interface in the app target. Disposable development probes are separate executables. Read the [probe limits](docs/delivery/phase-zero.md) before running them.

A workspace is an organization aid. Other apps, other processes under the same account, backups and users with access to the unlocked desktop are outside its isolation guarantees. File permissions do not defend against an already compromised account.

## Review and release

See the [final review](docs/delivery/release-review.md). Reported checks cover only the paths and builds actually tested. A passing build is insufficient to distribute the application.
