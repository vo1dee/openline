# Security

Report vulnerabilities privately through [GitHub security advisories](https://github.com/vo1dee/openline/security/advisories/new), not in a public issue.

## Design

- SIP and TURN passwords are stored only in the Keychain. `SIPAccount` has no password property, and a test asserts it never encodes one.
- TLS uses Network.framework with the system trust store and hostname verification. There is no setting to disable it. `skipTLSVerificationForTesting` exists only for the integration agent, and the app never sets it.
- A PBX with a private CA works once you trust that certificate in Keychain Access.
- SDES-SRTP keys travel in SDP, so the UI warns unless signalling uses TLS.
- The app is sandboxed with hardened runtime enabled. Its entitlements are network client and server, audio input, user-selected files and address book.
- The address book entitlement serves the opt-in Mac Contacts lookup, which is off by default. With it on, Openline reads names and phone numbers, keeps them in memory, and never writes them back, saves them to its database or sends them anywhere. Denying access leaves the app as it was.
- Exported diagnostics pass through `DiagnosticsSanitizer`, which removes authentication headers, nonces and passwords. SIP logging is off by default and held in memory.
- `tel:`, `sip:` and `sips:` links never place a call, because any web page can open one. A link only fills in the Keypad, and the call starts when you click Call. Malformed links are ignored, links during a live call don't touch it, and SIP URI parameters, headers and passwords in a link are dropped. See `CallLink`.
- No telemetry, analytics or network traffic other than what your accounts configure.
