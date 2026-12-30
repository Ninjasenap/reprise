# Microsoft Edge

Edge is an ordinary app in Reprise. Its windows are [linked](restore-links.md), saved, shared, placed in zones, hidden, minimized and [opened again](resume-apps.md) by the same rules as any other app's. Reprise does not distinguish profiles and never reads Edge's own folder under Application Support, so macOS has no reason to ask about it. When Reprise opens Edge, Edge decides which profile to show.

A saved link names Edge, not a profile. With two profiles open, each window is linked where the user brings it forward, like two windows of any app.

Preview versions of Edge have identifiers of their own and are separate apps. They follow the same signature and location rules. Web apps installed from Edge have their own identifiers too. Edge signs such an app ad hoc when it creates it, so its link is saved with a [local identity](restore-links.md#strict-and-local-identity), which is the bundle identifier alone. On 2026-12-30 the signature checks passed for three installed web apps, and the check of the running process for the one that was open. Linking, restarting and opening a real web app in the installed Reprise has not been tested.

## The project's own Edge window

Whether other apps can get a session of their own in the same way is answered in [a workspace's own session of an app](app-sessions.md).

**Öppna arbetsytans eget Edge-fönster** is a separate feature. It starts a second Edge process with a private profile in Reprise's folder. This is the only exception:

- Its windows belong to their project. They cannot be linked elsewhere, shared, pinned, saved or included in an assistant plan.
- Its process never counts as the ordinary Edge. The ordinary Edge is still restored, and opened if it is closed. If only a project's process is running, Reprise asks macOS for a new instance, since the request would otherwise go to that process. No arguments are passed.
- After a restart of Reprise, the process is recognized by the lock in the project's profile. Its windows then follow that project, but have to be [reconnected](delivery/native.md#reconnect-a-running-edge-window) before links can be sent to them.

An Edge window is ordinary unless that lock names its running process. A lock that cannot be read, or that is older than the process, says nothing. Neither does one that belongs to a workspace that has been removed.

## Earlier versions

Earlier development builds could assign an existing Edge profile to a workspace. That is gone, together with its menus, its reading of Edge's folder and its two choices for opening Edge at a switch. The choices may remain in `Reprise/ProfileLinks/profiles.sqlite` under Application Support. The file is unused. Reprise does not read, change or delete it.

Builds that did not save preview versions or web apps refuse a list that contains one. They leave the file unchanged, but link nothing from it.
