# Known limitations

## Not tested

Nothing here should be assumed to work until checked.

- **Real sound hardware, beyond one echo call.** An outgoing call to the PBX echo extension was confirmed by ear on one Mac, including the microphone permission prompt, mute, hold and resume, and switching audio devices during the call. Echo cancellation on open speakers, ringtone output, and the Settings microphone and speaker tests have not been checked.
- **Ringtone and remote hangup on a real device.** One incoming call was answered and hung up in the app with its window closed, with audio confirmed both ways. Whether the ringtone was audible, and the panel closing when the far end hangs up, still need confirming.
- **Bluetooth, AirPods, USB switching, and unplugging a device during a call.**
- **Wi-Fi loss, VPN changes and sleep/wake.** Recovery was tested with a PBX restart only.
- **DNS SRV, DNS failure, outbound proxies on a live server, STUN, ICE, TURN and IPv6.** Code paths exist; none ran against a server.
- **A TLS certificate that chains to a trusted CA.** TLS calls were tested with verification off, and refusal of an untrusted certificate with it on.
- **The visual design.** The UI was exercised by XCUITest, but no person or screenshot has reviewed layout, Dark Mode, Liquid Glass, or VoiceOver. Contacts, Recents, Settings and CSV import have unit tests below the views only.
- **Launch at Login, notifications, and other PBXs than Asterisk 20.**
- **Mac Contacts lookup in the running app.** Matching, the number index and the setting's handling of a refusal have unit tests with a fake address book. The real permission prompt, reading a real address book, and refreshing when it changes have not been checked.
- **Make Openline the Default for Calls.** The button uses `NSWorkspace.setDefaultApplication(at:toOpenURLsWithScheme:)`, which macOS allows for sandboxed apps, but it hasn't been pressed on a test Mac. Opening links was checked with `open -a`, with the app not running, running, and with its window closed, but not during a live call.
- **Call waiting in the app.** Hold and answer, end and answer, decline and swap ran against Asterisk through `openline-agent`, with audio checked. The call panel, main window and menu bar controls for a second call, and the notification actions for a waiting call, have not been exercised.
- **Typing letters in UI tests.** XCUITest drops letters on the non-Latin layout used for testing, so UI test accounts use digits.

## Behaviour

- At most two calls at a time: one active and one waiting or on hold. A third incoming call gets 486 Busy Here.
- A call can wait only behind a connected call. An incoming call while another is ringing, dialling or transferring gets 486 Busy Here.
- No outgoing call can be placed while any call exists, so a second call can only be an incoming one.
- When the active call ends, the call on hold stays on hold until resumed.
- The call waiting tone is the ringtone at reduced volume, played through the system output rather than the call's audio device.
- Do Not Disturb also refuses a call that would wait behind the current one.
- A REFER from the far end is declined with 603, because it would start a second call. Transfers run by a PBX are unaffected.
- Host names resolve through DNS servers only. `/etc/hosts` entries and `.local` names don't resolve; use an IP address in Registrar.
- Codec order applies to all accounts, because PJSIP keeps it per endpoint.
- Device selection uses device names, so two devices with one name can't be told apart.
- DTLS-SRTP is not available, because it needs OpenSSL. SRTP uses SDES.
- Digest SHA-256 authentication has not been checked with this TLS backend.
- Detailed logging applies after relaunch.
- The English string catalog is complete; no Ukrainian translation exists yet.
- Blind transfer gives up waiting after 32 s and restores the call if no final NOTIFY arrives.
- Mac Contacts lookup matches phone numbers only, not SIP addresses or email addresses saved in Contacts. A number shared by two people there shows no name.

## Distribution

- Builds are ad-hoc signed and not notarized. No signing certificate was available.
- A downloaded release has not been tested on a Mac other than the one that built it.
- An ad-hoc rebuild has a new code signature, so Keychain may ask again for stored passwords.

## Test rig

Docker Desktop's UDP proxy can change a client's source port and hides unregistration from Asterisk, so `run_app.py` restarts the PBX and may redial. This is rig behaviour; a client behind an aggressive NAT can see the same missed INVITE until its next keepalive or re-registration.
