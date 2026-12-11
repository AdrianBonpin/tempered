# Demo Mode

Tempered's first screen offers real keyboards **and** Demo Mode.

Demo Mode is the complete editor — canvas, picker, combos, behaviours,
export/import — running against an in-process **Synthetic Device** that models a
Temper, with the bundled Temper layout and realistic defaults.

## Why it exists

It makes the app useful on the first launch, before any hardware exists: you can
explore every section, take screenshots, and evaluate the editor on a Mac with
nothing plugged in and nothing paired.

The Synthetic Device is also the fixture the test suite drives, and it can be
scripted into **personas** — a stock upstream keyboard that answers
`RPC_NOT_FOUND` to fork-only requests, or a locked keyboard — so degradation is
exercised rather than assumed.

## It is always marked

A Demo Mode session is always marked by a visible banner. No one should ever
mistake the synthetic device for their own keyboard.

## What it cannot do

A Synthetic Device has no HID device and no radio, which is why:

- the [Keyboard Test](keyboard-test.md) is **absent**, not disabled;
- there is no battery row — Demo Mode does not pretend to have a battery
  ([Battery](battery.md));
- nothing is ever written to a keyboard, because there is no keyboard.

The screenshots on the front page are all captured in Demo Mode against this
Synthetic Temper. [The screenshot notes](screenshots/README.md) say which launch
mode produced each image, and how to re-shoot them.
