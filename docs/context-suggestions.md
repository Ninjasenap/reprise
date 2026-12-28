# Context suggestions

An optional local feature that suggests a workspace when the user activates an app saved on a different one. It is off by default and never switches workspace without a click.

## When a suggestion appears

All of the following must hold:

- The setting is on.
- A regular app has stayed frontmost for 1.2 seconds without a drag, display or Space change, manual window command or other change in Reprise.
- Exactly one saved rule matches the bundle identifier. It belongs to an existing workspace other than the active one and is not shared with the active one. A rule left by a removed workspace counts as a competing claim.
- One copy of the app is running, from the only installed copy directly in `/Applications`.
- `ResumeSignature` confirms both the bundle and the running process. This runs in a detached task.
- The app has exactly one window, and it is visible. If that window is already linked, its live owner agrees with the rule and it is neither pinned, shared with the active workspace nor reserved for an Edge profile.
- No menu, dialog, dial, palette, zone picker, opening or app resume is active, and the mouse button is up.

State is checked again after the signature check. An uncertain result shows nothing.

Activations within two seconds of a Reprise command or switch are ignored, as is the first activation after Reprise itself was active. A scheduled link restore extends the quiet period.

## Acting on it

The notice does not accept clicks. The submenu **Förslag på arbetsyta** offers the switch, dismissal, the on/off setting and an explanation. The click repeats the target, rule, window and catalogue checks. A stale suggestion changes nothing.

The switch uses `switchTo(_:resume: false)`. It opens no apps, and link restoration is blocked for that visit. It does not link the app's window.

A suggestion is withdrawn when another app is activated. The same app and workspace are suggested at most once every ten minutes. Dismissal lasts until Reprise restarts or the setting is turned off and on. A signature check without a resulting suggestion is not repeated for one minute.

## Privacy

Only the on/off choice is stored, under `contextSuggestionsEnabled` in the app's defaults. Cooldowns and dismissals stay in memory. The feature reads app identity, existing rules and window state. It does not read titles, document contents or keystrokes, and makes no network requests of its own.

## Integration

In `StatusMenu.swift`, inside `menuNeedsUpdate`, directly after `addRestoreMenu(to: menu, front: front)`:

```swift
addContextSuggestions(to: menu)
```

Without this line the setting cannot be reached and the feature stays off.

## Limitations

- An app whose window remains minimized after activation gives no suggestion. The same applies to apps with several windows.
- Activating an app on another Space usually gives no suggestion, because the Space change cancels the check.
- Edge, Apple apps and apps outside `/Applications` itself are never suggested, even if they have a saved rule.
- Clicking from a Reprise window directly to an app gives no suggestion for that activation.
- The click relies on the signature check made before the notice for the same running process. It does not repeat it.
- The assistant cannot propose a switch through this feature. That belongs to the local MCP route in P3.

## Verification

Unit tests cover rule selection, live link agreement, quiet periods, cooldown, dismissal, the stored setting, cancellation and the menu. They use synthetic rules and isolated defaults. The activation observer, signature check, window checks and the completed switch need a live check on a Mac with two disposable workspaces.
