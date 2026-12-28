# Pairing an Apple Watch with Listenify

## Two different pairings

| | Owner | What it does |
|---|---|---|
| System pairing | Apple's Watch app and watchOS | Pairs the hardware with the iPhone. Listenify cannot do this and does not try. |
| Listenify pairing | Listenify | Authorizes the Listenify watch app for the signed-in account, registers it, and sets its sync and playback preferences. |

The **Pair Apple Watch** button in Listenify Connect starts the Listenify
pairing only. No Bluetooth scanner exists, no watch is "discovered" arbitrarily,
and no app is installed silently.

## Where it lives

Listenify Connect is `OpenTune/OpenTune/Sync/DeviceSyncView.swift`
(`LocalSyncManager` handles the existing Bonjour device sync). The Apple Watch
section is `LCWAppleWatchSection` in
`OpenTune/OpenTune/WatchConnect/LCWComponents.swift`:

- No watch registered: a prominent **Pair Apple Watch** button with the subtitle
  "Take your music with you, right from your wrist." and the `applewatch` symbol.
  It opens `LCWPairingSetupView` as a full-screen cover.
- Watch registered: a device card with name, watchOS version, Listenify version,
  pairing status, connection status, last sync, music sync status, playback mode
  and the storage the watch reported. Actions: Manage Apple Watch, Sync Music,
  Open Device Settings, Set Up Again, Remove Apple Watch.

A disconnected watch keeps its card and its registration. Only an explicit
remove revokes the pairing.

## Setup screens (iPhone)

`LCWPairingSetupView` hosts one `NavigationStack` and shows the current step from
the state machine:

1. `LCWWelcomeView` — "Listenify on Apple Watch" / "Your music. Your wrist.
   Wherever you go.", the benefits, Get Started / Not Now.
2. `LCWDeviceDiscoveryView` — real `WCSession` facts: supported, activated, watch
   paired, watch app installed, reachable. `LCWInstallationView` explains how to
   install Listenify through Apple's Watch app when it is missing.
3. `LCWDeviceConfirmationView` — verified device identity, then **Connect Apple
   Watch**; a 6-digit code is shown on both devices.
4. `LCWAccountAuthorizationView` — the account the watch will use.
5. `LCWPlaybackModeSelectionView` — companion, independent (disabled with the
   reason when unsupported) or automatic.
6. `LCWMusicSelectionView` — real library, search, select/deselect, estimated
   storage, eligibility labels, Skip for Now.
7. `LCWAutomaticSyncView` — what to keep in sync, and best-effort network and
   charging preferences.
8. `LCWStorageConfigurationView` — measured usage from the watch, estimated
   selection, limit, eviction.
9. `LCWSyncPreparationView` — validation and manifest generation, indeterminate
   where the work cannot be measured.
10. `LCWSyncProgressView` — real stages, counts and bytes, retry, cancel,
    continue later.
11. `LCWSetupFinishedView` — "You're Ready to Listen", the registered watch, the
    counts, and pending transfers called out separately.
12. `LCWSetupErrorView` and `LCWDeviceManagementView` for recovery and later
    management.

## Setup screens (watch)

`LWPairingConfirmationView` asks "Connect to Listenify on your iPhone?" with
Accept and Cancel, and shows the same 6-digit code. `LWWaitingForiPhoneView`,
`LWAccountSetupView`, `LWSyncProgressView`, `LWSetupFinishedView` and
`LWSetupRecoveryView` cover the rest. `LWRootView` picks them from the persisted
state.

## State machine

`LCWPairingState` / `LCWPairingEvent` / `LCWPairingStateMachine` in
`WatchIntegration/Sources/WatchIntegration/LCWPairingStateMachine.swift` are
pure and tested. States:

```
notConfigured, checkingSystemPairing, watchNotPaired, watchAppNotInstalled,
waitingForWatch, handshakeStarted, awaitingConfirmation, authorizingAccount,
registeringDevice, configuringPlayback, selectingMusic, configuringAutomaticSync,
configuringStorage, preparingSync, syncing, verifying, paired,
pairedWithPendingSync, disconnected, authorizationExpired, recoverableFailure,
revoked
```

- Every transition is checked; an unknown pair is refused
  (`LCWPairingError.invalidTransition`) and shown as "This step is not available
  right now."
- `paired` is only reached after authorization **and** registration succeed.
- `pairedWithPendingSync` means paired while transfers continue. It is never
  shown as fully synced.
- `disconnected` is an unreachable watch that is still paired. It is not removed.
- Progress is persisted (`Application Support/OpenTune/WatchConnect/pairing.json`
  on the iPhone, `UserDefaults` plus Keychain on the watch), so a restart, a
  disconnection or a process kill resumes instead of restarting the flow.

## Security

- Random session ids, nonces and 6-digit codes from the system CSPRNG
  (`LCWSecurity`). Sessions expire after 120 s.
- The 6-digit code alone never authorizes an account: it confirms the physical
  device pair, and the account step is separate.
- An HMAC-SHA256 proof over the nonce and installation id proves the peer holds
  the shared secret without sending it (`LCWSecurity.sessionProof`).
- Replay protection (`LCWReplayGuard`), duplicate request rejection, idempotent
  completion, account-mismatch rejection and cancellation are enforced on both
  sides.
- The account reference is stored as a SHA-256 scope, not the raw Listenify user
  id. The watch and the iPhone cannot read each other's Keychain; the grant
  travels in a validated envelope and each side stores it in its own Keychain.
- Removing the watch revokes the relationship; the watch clears its grant and
  its account folder at next contact.

## What the backend must still add

The existing account infrastructure (Auth0 tenant, Firebase project, Vercel
exchange endpoint) cannot mint credentials scoped to a watch installation. The
implemented flow is therefore companion-assisted: the iPhone mints a short-lived,
account-scoped grant, and the watch re-validates it at launch and asks for a new
one when it expires. Nothing in the existing authorization rules was weakened,
no new public endpoint was added, and no watch credential is long-lived. A proper
token exchange for watches is the next backend step.

## Code pairing without the installation flag (2026-12-27)

Pairing no longer waits for `WCSession.isWatchAppInstalled`. That flag can stay
false for hours after a watch app is installed, and it made setup look broken.

The flow is now local and code based:

1. The iPhone makes a six-digit code (`LCWSecurity.confirmationCode()`) when the
   setup sheet opens. The code lives only in memory for 120 seconds.
2. The iPhone sends `pairingRequest` with `LCWPairingRequest` (shared shape).
3. The watch shows the same code. The person taps **Accept**.
4. The watch answers with `pairingResponse` and `LCWPairingConfirmation`.
5. The iPhone compares the code with a constant-time check, then sends
   `pairingApproved` with `LCWPairingApproval` — the shared secret — plus the
   account grant. The watch stores the secret in its Keychain and becomes paired.

The watch can also start: it sends `pairingRequest` with an empty session id,
the iPhone answers with `pairingChallenge` and its code, and the steps above run
in the same order.

Both payload shapes live in `WatchIntegration/LCWModels.swift`, so the two apps
cannot drift apart. Earlier builds wrote an `LCWPairingSession` where the watch
read a different struct, and the watch read the authorization grant as if it
were an approval; both bugs stopped pairing after the code screen.

`isWatchAppInstalled` is still shown in diagnostics and guidance, but it never
blocks setup.

## Code entry on the watch (simplest flow)

The watch now types the code; the iPhone only shows it.

1. On the iPhone: Listenify Connect → **Generate Pairing Code**. A six-digit
   code appears. Nothing checks whether the watch app is installed.
2. On the watch: open Listenify → **Enter Pairing Code** → type the six digits →
   **Connect**. The code travels to the iPhone as a queued `pairingResponse`
   (`LCWPairingConfirmation`), so it arrives even when the iPhone app is in the
   background.
3. The iPhone compares the code with a constant-time check. A wrong code is
   answered with `pairingRejected`, and the watch shows the reason.
4. A right code completes pairing: the iPhone sends `pairingApproved` (shared
   secret) and the account grant, then sends settings, the library snapshot, the
   transfer manifest and the audio files, and asks the watch for its own state.
   The watch asks for its content after it becomes paired, so a manifest that
   arrives early is not lost.

**Revoke Watch Access** (Manage Apple Watch, or the card's menu) sends
`deviceRevocation` and `deviceRemoval`, clears the watch record on the iPhone and
removes the stored code. The watch clears its pairing key, grant and state, and
returns to **Enter Pairing Code**. Apple's own watch pairing is never changed.

The code is kept in the coordinator's own store (optional field, additive decode)
so a code typed after the sheet was closed still works. `New Code` replaces it.
