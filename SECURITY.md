# Security and privacy

Reprise is an early development project. There is no supported binary release. Treat the current source as a prototype. Use synthetic data and a separate test account for desktop experiments.

## Report privately

[Open a private security advisory](https://github.com/Ninjasenap/reprise/security/advisories/new). Give the commit or version, OS version, expected result and minimal steps using disposable workspaces. Omit real titles, documents, conversations, browser data, screenshots of personal apps, credentials and signing files. Keep sensitive details out of public issues.

## Permission boundary

The dial and local project catalogue can run without window control. Moving, closing, hiding or minimizing windows uses macOS Accessibility APIs. macOS can describe this as full control, including access to all data. Review the exact build before granting it. Revoke access in System Settings under Privacy & Security. Use the Dock to show hidden apps or restore minimized windows. An app-wide hide requires an exact match between the eligible members, the app’s window list and the visible window geometry. Unrelated or ambiguous windows disqualify that optimization. These checks are snapshots. A window that opens immediately after a check can still be affected.

The app currently requires global trust for cross-app features. A restricted grant can leave these features unavailable. It never requests Full Disk Access, screen recording or a second agent to bypass a denied operation. It observes left mouse events while window control is enabled, checks modifier state and samples Escape for drag cancellation. Global commands use registered shortcuts. Reprise compares window server metadata with linked frames before app-wide hiding. It does not record titles, screenshots or a keystroke history. A close request targets the selected window’s own close button. The target application remains responsible for any save dialogue.

## What stays on disk

- Project names, IDs, symbols, display identifiers, layouts, preferences, optional document paths, URLs, ChatGPT conversation links and active selection are in `~/Library/Application Support/Reprise/reprise.sqlite`. This is a private local SQLite database. Its contents are not encrypted by the app. A successful migration leaves the old `projects.json` intact. The old file is a historical copy and receives no new changes. Avoid secrets in project names. Names are visible on screen. Live window bindings and undo history are in memory.
- Layout learning starts off. If enabled manually, it stores bounded records of percentages and opaque identifiers per project. Turning it off deletes these records from the active catalogue. Undo cannot re-enable it. SQLite pages, backups and storage snapshots can retain older bytes.
- Word requests verify the installation, live process and local file. Creating a blank document writes a new file via an exclusive operation at the user's chosen destination. A folder on a local volume may still synchronize through a cloud provider. The file remains if opening fails or the workspace changes.
- An explicit, confirmed Edge launch can create a persistent browser profile under `~/Library/Application Support/Reprise/Browser/<UUID>/`. This includes browser-controlled data and can contain sensitive sessions. Removing the project never deletes these files. Edge may access the network, sync or sign in according to browser settings and management policy. Separate directories cannot guarantee separate identities. After local confirmation, Reprise can request HTTPS tabs and a ChatGPT web link via Apple Events in the verified project instance. An access denial, ambiguous window or unknown delivery result stops the operation. The browser controls navigation, redirects, accounts, cookies and subsequent network activity. Never store secrets in a URL, even in the path.
- **Konfigurera med AI** can copy a previewed list of all project IDs, names, base layouts, preferences, flags and counts to the system clipboard after confirmation. Clipboard managers and nearby devices may retain it. Review all fields before sharing anything with an assistant. The export omits document paths, saved URLs, display identifiers, custom template names and learning history. A local change preview may display those details. Approving an edit to a saved link does not authorize opening it. Paste a proposal into the plain text field yourself. Reprise validates a bounded set of operations locally, shows the net effect and rechecks the revision before saving. A proposal cannot run code, grant access, send data or switch workspaces.
- Reprise has no telemetry, updater, network command listener, AI service or arbitrary script interface in the app target. Disposable development probes are separate executables. Read the [probe limits](docs/delivery/phase-zero.md) before running them.

A workspace is an organization aid. Other apps, other processes under the same account, backups and users with access to the unlocked desktop are outside its isolation guarantees. File permissions do not defend against an already compromised account.

## Review and release

See the [final review](docs/delivery/release-review.md). Reported checks cover only the paths and builds actually tested. A passing build is insufficient to distribute the application.
