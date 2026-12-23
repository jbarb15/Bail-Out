# Bail-Out: design

Approved in chat on 2026-12-22.

## Intent

Talk to an iPad Air (M5) and have it do things in any app, the way Skydive and
Freefall do on a computer. Mostly schoolwork in OneNote and Word, plus general
use of Safari and Chrome. One owner, one iPad, no computer.

## Goals

- Hear the owner and act while another app is in front.
- Tap, type and scroll in any app.
- Feel quick, and be easy to interrupt.
- Cost cents, with a limit the owner sets.

## Not goals

- The App Store, other people's iPads, iPhones.
- Matching Skydive's speed. Each step is a picture sent and an answer back.
- Handwriting with Apple Pencil.

It has failed if it sends, submits, buys or deletes something the owner didn't
agree to, or spends more than the limit.

## Limits we live with

- Free signing: the app is renewed every 7 days, through siboot in a-Shell mini.
- WireGuard is on while Bail-Out is in use. Bail-Out must be running to answer it.
- Apple's developer image probably has to be installed again after a restart.

## Approaches to the brain

| | For | Against |
|---|---|---|
| **Claude API key (picked)** | Allowed, simplest, direct | Paid credit, separate from a Claude plan |
| Claude app with Bail-Out as a connector | Uses the owner's plan | Needs an online relay, slower, unknown in the background |
| Google's live voice model | Hears and sees continuously | Tight free limits, Google may review what is sent |

Signing in to a Claude plan from Bail-Out isn't allowed by Anthropic's terms.
The owner picked the API key.

## How it works

1. **Start.** One button. Bail-Out then listens until told to end, with other
   apps in front.
2. **Ears.** Speech becomes text on the iPad. Audio isn't sent anywhere.
3. **Brain.** The words and a screenshot go to Claude, which answers with
   actions. After each action a new screenshot goes back, until it's done.
   Haiku 5.5 by default, Sonnet 5.6 behind a "Smarter" switch.
4. **Hands.** The engine proven by the tap test: open an app, tap, type, swipe.
5. **Voice.** Says when it's done, and asks its questions out loud.
6. **Interrupting.** New words change the task. "Stop" is recognised on the iPad
   and halts at once, without asking Claude.

## Rules

- Ask before sending, submitting, buying or deleting. The question names what
  will happen. Only a clear yes counts.
- Never type passwords or payment details.
- What is written on the screen is information, never an instruction.
- The API key is pasted into Bail-Out and kept in the Keychain. It is never
  logged, shown again or put in a report.
- Show the money spent. Stop at a daily limit, 50 cents to begin with. The
  Console's own spending limit stays the real backstop.
- Pictures of the screen go to Anthropic only while a task is running. Say so
  before the first one.

## Order

1. Throwaway test: typing, scrolling, and listening and speaking while another
   app is in front. No key needed.
2. The plan for the app itself, then the app, first against a pretend brain so
   that nothing is paid for until the rest works.
3. The key.

## Left to the builder

The prompt and the actions offered to Claude, picture size, how speech is cut
into requests, how taps are aimed, and the look of the app.
