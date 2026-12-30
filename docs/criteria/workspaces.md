# Project workspaces

The user can leave project A open, work in B with the same apps, and return to A exactly where they stopped. These are acceptance targets. Each app and macOS version needs a live test.

## Window ownership and switching

**WS-01** Each managed window belongs to one workspace unless explicitly pinned across workspaces. Identify windows individually even when titles and app identifiers match. Leave unrelated windows unmanaged.

**WS-02** Switching to B takes A's unpinned windows out of view. Returning restores display, position, size, stacking order, minimized state and focus without duplicates. Local app and window switchers show only current and pinned items.

After one successful workspace change, press Hyper + B or choose **Tillbaka till** and the previous workspace name. Repeating the shortcut on a new press alternates the last two workspaces. Holding B must produce just one switch. An empty session history, removed destination, stale menu or external catalogue edit cannot redirect the command. History starts empty after relaunch. Check the named outcome and preserve any focus warning.

After committing a switch, skip only windows known to be minimized. An empty list or a list of confirmed minimized windows needs no focus. Stop on an inconclusive read or a new left click. Require an unchanged owner and ordinary visible state immediately before raising the first eligible window and again before activating its process. Confirm the original handle and the foreground state together through that process. An accepted activation alone is insufficient. Report uncertainty without another activation, a different target or rollback of the completed switch.

After committing, use a single role, minimized, subrole and full-screen sample to select and authorize raising the first visible candidate. Skip a minimized window only on a valid role and minimized flag. Recheck input and owner around the call, read fresh visibility before activation and confirm the exact foreground handle independently. Only a bufferless unimplemented batch allows the previous separate reads. Test all-minimized and last-visible groups of 1, 4 and 16, interruption, a late minimization and an incomplete reply.

**WS-02a** A normal switch should feel immediate. Avoid Dock animation when the verified, complete set of ordinary windows of an application belongs exclusively to the outgoing project. Keep pinned, unlinked, previously minimized and other projects' windows untouched. A shared application needs individual handling. Measure the actual switch and the native operation separately, including failures and recovery. No system animation setting may change.

Remembering focus must not query an unrelated app or perform an expensive lookup when the only matching window is already first. Compare the entire ordering with the ordinary verified touch, including pinned and inactive windows. If a candidate could move up, require the same process, active workspace, ownership and verified canonical handle. Reject a result after a reentrant membership change.

Opening the keyboard dial may resolve one foreground candidate. Read its frame and verify the same handle, process and visit before using its screen and remembering its order. Never promote an unowned or foreign window, or a stale result after a change of membership. Fall back to the main or first screen on failed verification. Leave the ordering untouched if no display is available. The held dial uses the pointer. The actual switch must check focus independently.

The initial foreground lookup reads role, subrole, full-screen state and minimization in a single batch. Keep owner, trust and process checks before and after the request. Repeat this sample for every subsequent focus check, then verify the exact focused handle separately. A cancelled operation or malformed slot must fail. Only a bufferless unimplemented batch permits individual reads. The same rules apply at drag acquisition.

For a group of eligible windows in the same process, perform one complete eligibility check with a single WindowServer scan. Query the exact AX window set and verify the individual windows before and after the scan. A known, stable mismatch may use individual Dock operations. A late state change, manual hide or lost identity must abort the attempted whole-app switch before the setter. Never fall back after an uncertain write. Verify rollback of earlier apps, including when a previously eligible app gains another window.

On each pass, read role, subrole, full-screen state and minimization together once per member. Check trust, process lifetime and ownership before and after each read. A failed operation, missing or malformed slot or embedded AX error must stop the attempt before any write. Test the read count for 1, 4 and 16 members and change the last member between passes. Count bounds do not establish end-to-end speed.

Before scanning the app’s window surfaces, read each member’s role, position and size in one fresh batch. Keep owner and permission checks around each request. When batching is unimplemented and returns no data, read all three attributes individually. An uncertain frame stops the scan without dropping a member or authorizing a fallback. Retain the independent visibility checks on both sides. Test 1, 4 and 16 members and a changed last member.

For a shared application, preflight each individual Dock write with a single batched role, minimized, subrole and full-screen read. Check writability and read the minimized state again immediately before writing. A manual change must prevent the write. Use one fresh batched read per confirmation sample, keeping the two consecutive matches, owner checks, deadlines and final independent read. An unavailable batch operation with no result may fall back to individual reads. Test malformed values, transient answers, delayed standard subrole on restore and interruption at every preflight owner check. This does not disable Dock animation.

For the window group, independently observe role and minimized state in one fresh batch per handle before each operation and after confirmation, including rollback. Never reuse preflight or confirmation results for these reads. Check trust, process lifetime and owner PID on both sides of each request, including individual reads after a bufferless unimplemented response. Refuse an inconclusive observation. Compare synthetic request counts for 1, 4 and 16 windows per workspace and an interrupted commit. Keep normal reads outside switching unchanged.

Count each closure check once even when the switch follows removal of the active workspace. A surviving owned link, including a pin, must prevent removal. If the visit or revision changes during the scan, stop before altering visibility or writing the new catalogue.

Offer the latest switch result locally under **Fönsterlägen**. Start the ordinary switch clock before taking the input snapshot. Under **Förberedelser**, include remembering source focus and checking linked handles for closure once each. Separate that time from application visibility, individual window operations, saving, destination focus and other elapsed time. Count only forward Dock operations with a confirmation ticket. Keep no history, identifiers, window titles, URLs or project data. A failed operation must keep its elapsed time. Test persistence failure, an empty switch, time between issuing and confirming overlapping requests, and relaunch with no report. A report does not establish when the last visible animation ended.

For a committed switch, show how many whole applications were hidden and revealed. Count outgoing groups with pinned or cross-workspace links separately from whole-application attempts rejected as ineligible. Count each group once, regardless of window count. Exclude rollback, reconciliation and unconfirmed writes. Keep the four values local and anonymous. A group count cannot establish Dock requests or animation duration. A failed switch must not present these counts as completed changes.

**WS-03** Opening an app through Reprise focuses its local window. If the running app has windows only in A, opening it in B requests one new window for B. A new window does not imply a new process or login. Repeating Open focuses that window. Explicit New asks for another. Test Dock clicks and external links separately. If routing fails, disclose the limitation and offer a direct Reprise shortcut. Never silently take another project's window.

Bind a delayed window only to its original request and never pull focus back after a switch. When the user cancels from the menu, skip future steps, keep any already launched process reservation and never replay uncertain sends. A delayed cancel from the old request must leave a new one running. Delay B's launch by five seconds, switch to A and manually open an identical window there. If authorship is ambiguous, claim neither. Offer a choice instead.

**WS-04** Switch both displays together or each independently. In independent mode, switching the external display leaves laptop windows in place. Keep active windows reachable after disconnection. Restore the saved arrangement on reconnection.

For a manual, session-only checkpoint, save positions on the ultrawide and laptop. Reconnect with the displays on opposite sides. Restore each role to the same usable display and local coordinates. Require a preview and approval before overwriting or restoring a checkpoint. Recheck the same active project, visit, saved checkpoint, unpinned visible roles, display map and frames. No substitution by title or application. Refuse missing screens, changed usable sizes, hidden participants and unreachable undo frames. Skip unchanged positions and retain the prior undo on a no-op. Test undo, manual changes after preview and forgetting one workspace's checkpoint. This check is separate from independent switching and automatic recovery after disconnection.

## Local windows and app sessions

**WS-05** Edge opens a dedicated window with the project's ordered tabs. Revisiting preserves the selected tab and manual changes. Project links open in the matching window.

**WS-06** Word opens a specified document or creates a blank one on request. Returning retains unsaved edits. If another workspace owns that document, offer to visit it. Never overwrite, duplicate or move it implicitly.

To reuse a linked document, verify the installed and running Word binaries, sole process, original handle and local file. Require a unique verified URL, then recheck the same active link and catalogue before focusing. Another editor reporting the URL, an ambiguous or changed link, a stale visit or a failed check must not fall through to opening Word or delivering links to Edge. Retain the original pin. This applies to explicit recall, independently of restoring ordinary linked windows during the switch.

Try to save a document reference already saved under another workspace, or choose that URL for a new file. Offer an explicit switch before saving or creating anything. Staying in the editor must keep all draft resources. Explain which edits are discarded by switching. Recheck the originating workspace, owner, saved reference, display generation and catalogue revision. On approval, perform only an ordinary workspace switch. A matching filename in another folder is insufficient.

For a new document, offer **Kom ihåg dokumentet i arbetsytan** with a fresh unchecked box every time. Before replacing a saved reference show the old and new paths and require an explicit choice. Cancellation creates nothing. Refuse uncertain duplicates, including case or Unicode spelling variants of a saved path. Create exclusively, hold the file descriptor through launch and binding and recheck the selected file after blocking calls. Reject a renamed or replaced file, link, stale visit, changed display, lost permission or changed catalogue. Before opening a newly created file, reject any window already reporting its path. Reject an old window that only begins reporting it after the request. Preserve ordinary recall of existing documents. Test cancellation at each stage. Do not retry an uncertain save. The created file remains on disk even when the later steps fail.

**WS-07** ChatGPT opens a distinct window for each project and resumes its chosen conversation when supported. Verify both operations independently. If either fails, offer a dedicated browser window with a user-selected conversation link or manual selection. Leave existing chats untouched. Never send a message to establish a session.

## Closing and recovery

**WS-08** A local close affects only this workspace's unpinned windows. Honor save prompts and cancellation. Never quit a shared process during switching or local close. Label app-wide quit separately and disclose its scope.

**WS-09** On normal exit, release managed windows. After a crash, all content must remain reachable without a working Reprise process. Offer recovery on relaunch. Reattach only unambiguous matches. For an already open saved Word document, require consent before lookup and again before linking. Reject changed or ambiguous documents, executables, processes, windows and visibility. An explicit recovery must never open, raise or move the window. Any pin needs new approval. Fail the second of three moves. Restore the previous placement where safe or report a partial result with each window reachable. Test missing documents, revoked permissions and unsupported windows separately. Recovery on relaunch is described in [recovery](../recovery.md).

Treat every POSIX slash as a directory separator, even before a combining mark. Preserve legitimate Swedish filenames. Test both composed and decomposed Word addresses with a real synthetic file identity, unsafe ancestor permissions, nonlocal mount boundaries and ambiguous relative components. Refuse ambiguous paths before reading or writing a document or catalogue. Recheck the opened file and volume independently.

For a running dedicated Edge process after Reprise restarts, select its window in the original workspace. Require consent before looking up that profile and again before linking. Verify the signed installation and running instance, private directory, project, process lifetime, unchanged launch and lock evidence, exactly one visible standard window and the same handle and frame at both approvals. A failed, cancelled or stale review creates no binding and sends no event. A successful review cannot launch, focus, pin or send links. Recovering a process after a window replacement cannot establish the previous window, its tabs or the signed-in account. Make those limits visible.

Test a second project with an identical window title. Refuse a copied mark, lost permissions, stale lock, ambiguous surface, changed display, delayed catalogue conflict or linked sibling. Ordinary binding of an Edge window checks first, without a dialog, whether a Reprise profile lock names its process. A window whose process holds such a lock must not be assigned or pinned through that route. Verify no links are sent to a recovered session even when the saved resources change. A later fresh launch requires its own normal opening decision.

## Session evidence and workspace lifecycle

**WS-10** Verify independent sessions per app separately from window ownership. If a required profile or account cannot be verified, stop before opening project data. In two Edge profiles at the same local origin, store distinct synthetic values under one local storage key. Reload both, change B and verify A stays unchanged. This establishes local storage separation only. Accounts, history and cloud data may still be shared.

**WS-11** Create and name a workspace. Renaming preserves its stable ID and assignments. Move transfers just the chosen window and keeps the source workspace active by default. Switch transfers nothing. Pinning requires an explicit scope. Restart Reprise and verify names, membership and pins for uniquely identifiable windows. Report any that cannot be restored. Unpinning, detaching or retiring a workspace leaves affected documents open and reachable.

## Two-project acceptance test

1. Give A and B three local HTML tabs each, a disposable Word document and distinct test conversations. Use identical Edge window titles and a shared app identifier with different page markers.
2. Leave A's Word edit unsaved. Give B different tab selection, focus and sizes. Alternate five times. Check content, focus, geometry and window counts after every switch.
3. In B, edit a new Word document. Cancel local close at its save prompt. Verify both edits. Save B, complete local close and reopen B with a delayed window. Switch to A before it arrives. Verify A retains focus, tabs, conversation and unsaved edit while the new window belongs to B.
4. Repeat after disconnecting and reconnecting the external display. Force quit only Reprise and verify recovery. Repeat recall with a wrong profile and check that no project data opens.
5. Record OS and app versions and results per path, including direct launch and Dock routing. Distinguish native success, fallback, failure and untested. Browser success leaves native ChatGPT support unproven.
