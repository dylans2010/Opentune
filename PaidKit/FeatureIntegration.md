# Feature integration

PaidKit exposes one centralized access check:

```swift
if PKManager.shared.hasAccess(to: .advancedStyleKit) {
    // Show or unlock the paid feature.
}
```

## Adding a feature

1. Add the feature row in Admin Console → Plans → Features (for example
   `stylekit`, `audio_experience`, `ax_dj`, `sing`, `rewind`, `smart_shuffle`,
   `song_to_note`, `player_transitions`).
2. Attach it to one or more plans in the Plans page.
3. Add a `PKFeature` value in the native app with the same identifier.
4. Gate the feature UI with `hasAccess(to:)`. Keep existing feature flags
   separate: `com.Listenify.PaidPlans.isEnabled` turns PaidKit on or off as a
   whole, while per-feature flags continue to control release of that feature.

## Behavior

- When PaidKit is disabled, `hasAccess(to:)` returns false and cached
  entitlements are preserved without revocation.
- When the membership is free, expired, revoked or offline-snapshot-invalid,
  `hasAccess(to:)` returns false.
- When offline, a valid signed snapshot keeps features available until its
  offline validity time.
- Server checks remain authoritative. Never rely on a client flag alone to
  protect paid server resources.
