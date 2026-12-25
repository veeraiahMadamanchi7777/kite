# Kite: problem statement

25 December 2026

## Goal

Kite is a personal voice assistant for one iPhone 16 Pro (iOS 27.2.1). You talk, and it opens apps, taps, types, scrolls, reads and sends for you in other apps. It must run on the phone alone, without a Mac, and cost nothing to use.

## What happened in the first real test

Kite opened WhatsApp, found the right chat, read it, and opened Instagram. These problems came up:

1. **It cost too much.** About $7.65 of Claude API use in 20 minutes. Kite sent the screen to a large cloud model at every step, along with everything that came before.
2. **It asked too much.** It wanted a "yes" for sending and for ordinary taps, often several times.
3. **It talked too much.** It answered in many lines. One word or one line is enough, unless it's asked to read or explain something.
4. **It stopped hearing during videos.** When a Reel played, Kite stopped taking instructions.
5. **The "Automation Running" banner stays on the screen.** It comes with the helper that does the tapping.

## What the solution must do

- **Free and private:** thinking, listening and speaking all happen on the phone. No cloud model.
- **Act straight away:** no question before sending or tapping. Ask only when the person's name is unclear, or before paying, deleting, signing out or giving an app permission.
- **Say little:** "Done.", "Sent." or one short line.
- **Hear the user while a video plays,** and not mistake the video's voice for the user's.
- **Never send to the wrong person.**
- **Feel quick:** simple commands such as "next reel" should start at once.

## Where each problem stands

| Problem | State |
|---|---|
| Cost | Being replaced: Apple's free on-phone model works out the request, and Kite's own code takes the steps. |
| Too many questions | Changed in the code. |
| Too much talking | Changed in the code. |
| Not hearing during videos | A fix is built. Only a real Reel on the phone can prove it. |
| Banner | Open. See below. |
| Knowing the user's voice from a video's | Open. Kite hears words, not who says them. |

None of these changes are on the phone until the next install.

## Limits to design around

- iPhone lets one app tap in another only through its test automation, and iOS shows the banner while that runs. Without it, Kite can only do what apps offer through Shortcuts, which doesn't include tapping or scrolling inside them.
- The helper has to be started again after the phone restarts. With a free Apple account, the apps stop opening after 7 days until they're installed again from the Mac.
- Kite works in the background, behind the app it controls. iOS restricts heavy graphics-chip work there, so a model has to be tested in the background, not just on screen.
- A small model understands single requests well, but gets lost in long tasks with many steps.

## Side project: train a small model for Kite

You want to learn to train your own small action model, such as Needle 3, for this phone. What was said about Needle 3 on the call (its size, that it only handles text, and that it picks actions rather than writing sentences) hasn't been checked for this document.

Its job would be small and clear: **one spoken sentence in, one order out.**

| You say | Order |
|---|---|
| "Next reel" | `next` |
| "Tell Amma I'm home" | `sendMessage`, person: Amma, words: I'm home |
| "What did Arjun say on WhatsApp?" | `readMessages`, app: WhatsApp, person: Arjun |

Steps:

1. **Fix the list of orders.** Start from the one Kite uses, in `KiteCore/Sources/KiteCore/Order.swift`.
2. **Write test sentences first:** about 100 of your own, with the right order for each. Never train on these.
3. **Measure Apple's model on them.** That's the score to beat.
4. **Make training sentences:** a few hundred to start, in your own way of speaking, including misheard words and names.
5. **Train on the Mac,** then measure with the same test sentences.
6. **Put it in Kite only if it wins.** It plugs in behind `Mind`, in the same file, so nothing else has to change.

## How we'll know it works

- A 20-minute session costs $0.
- At least 95 of the 100 test sentences give the right order.
- No message goes to the wrong person in 50 tries.
- Kite takes "next reel" 9 times out of 10 with a Reel playing at normal volume.
- Kite says more than one line only when asked to.

## Open questions

- Is the banner acceptable if it can't be hidden, or should Kite do less and work without it?
- Should Kite learn your voice, so that it ignores videos and other people?
