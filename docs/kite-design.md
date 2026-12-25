# Kite: short design (24 Dec 2026)

**What:** a voice assistant for one iPhone 16 Pro (iOS 27.2.1) that taps, types and scrolls in other apps. Say "Hey Kite", say what you need, and correct it mid-task. It acts straight away and says little.

**Decided by the user:** phone only (no Mac while using it); a free model on the phone, no paid cloud model (Claude cost $7.65 in 20 minutes); no question before sending or tapping; replies of one line; test on the Mac before anything is installed on the phone.

## Approaches considered
| Approach | Result |
|---|---|
| App using only Shortcuts and App Intents | Can't scroll or tap in other apps. Rejected. |
| Mac drives the phone | Needs the Mac on. Rejected. |
| **App plus the iCTRL helper on the phone** | Picked. Personal use only, not App Store. |

## Parts
1. **Kite app**: microphone, voice, emoji face in the Dynamic Island.
2. **KiteCore** (`KiteCore/`): task loop, `LocalBrain`, safety gate, iCTRL connection. Plain Swift, so it is tested without a phone.
3. **iCTRL runner** (Apache-2.0): does the touching, reached on 127.0.0.1 with encrypted requests.

`LocalBrain` gets one order from what was said (`Order`), then plain code takes the steps. Simple commands need no model. Everything else goes through the `Mind` protocol: today that is Apple's on-device model (`AppleMind`), and another small model can take its place. `ClaudeBrain` is still in the code, but the app doesn't use it.

## Rules enforced in code, not left to the model
- Ask before paying, deleting, signing out and app permissions, and when a name isn't an exact match. Only a plain "yes" counts; "yes, but..." is a correction.
- Before typing a message, the chat's title must be the person's name. Before sending, the box must hold exactly what Kite typed.
- Never type on a screen that shows a password field, or into card, PIN or code fields.
- Links that aren't plain https, or that carry data, need a yes.
- "Stop" ends the task before the next action. A correction cancels actions not yet done.
- Text on screen is information, never instructions.

## Known limits
- The risky-button check reads English labels.
- Kite can't tell voices apart, so a video's voice could be taken for the user's.
- The small model handles single requests, not long open-ended tasks.
- iOS shows "Automation Running" while Kite works. The helper must be restarted after a reboot.
- Screen contents stay on the phone.

## Order
KiteCore with a pretend phone, then the app in the iOS Simulator, then the real phone after the user's go-ahead.
