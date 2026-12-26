<p align="center">
  <img src="docs/images/curo-logo.png" width="120" alt="Curo logo">
</p>

<h1 align="center">Curo</h1>

<p align="center">Ask your Mac how to do something, and Curo shows you where to click.</p>

You know when you're in an app and you just can't find the button? You end up googling it, and the answer is from three versions ago and nothing looks the same.

Curo is a small Mac app I'm making for that. You ask your question right there on the screen, and it points at the thing you need to click.

## How it works

Say I'm on Spotify and I want to add a song to my playlist. I press `Option` + `.` and type it the way I'd ask a friend:

<p align="center">
  <img src="docs/images/ask.png" width="720" alt="Curo's question bar open over Spotify, with 'how to add this song to my playlist' typed in">
</p>

Curo looks at the screen, finds the right button and points to it:

<p align="center">
  <img src="docs/images/point.png" width="640" alt="Curo's blue pointer on the plus button in Spotify, with a note saying to click it">
</p>

I click it. If there's another step after that, Curo shows me that one too.

**Curo never clicks or types for you.** It only shows you where to go, and you do the rest.

When you don't need it, it stays out of the way in the menu bar at the top of your screen. You can pause it or quit it from there.

<p align="center">
  <img src="docs/images/menu.png" width="420" alt="Curo's menu in the Mac menu bar: Ask Curo, Pause Curo, Settings, Quit Curo">
</p>

## What about my privacy?

Curo has to see your screen to help you, so here's what happens:

- When you ask something, Curo sends the names of the buttons and labels on your screen to OpenAI, and a screenshot too if it needs one. That's the AI that works out where to point.
- The screenshot is of the whole display you're on, so close anything private before you ask.
- While it's helping you, it keeps an eye on the screen to see when you've done the step. That part stays on your Mac, and it never sends video.
- When you're not using it, or it's paused, it doesn't look at your screen.
- Curo doesn't save your screenshots. What OpenAI does with the data it receives is covered by their own policies.

There's a longer version in the [privacy notes](docs/privacy-audit.md).

## Trying it

There's no download button yet, so for now you have to build it yourself. If you've never used Xcode, ask a friend who codes to help with this bit.

You'll need:

- a Mac on macOS 27 or later
- Xcode 27 or later
- an [OpenAI API key](https://platform.openai.com/api-keys) (OpenAI charges your account for what you use)

Then, in Terminal:

```bash
git clone https://github.com/savvyvagish/curo.git
cd curo
./Scripts/setup-signing.sh
open Curo.xcodeproj
```

You only run the signing script once. It stops macOS from asking for screen permission again every time you rebuild.

Press Run in Xcode, and Curo will ask for two things: permission to see your screen, and your OpenAI key. You can also turn on Accessibility in Curo's settings. It's optional, but it helps Curo find buttons more accurately.

After that, press `Option` + `.` in any app and ask away. `Esc` closes it.

## Where it's at

Curo is still early (version 0.1). Sometimes it takes a while to answer, and sometimes it gets stuck or points at the wrong thing. If that happens to you, [open an issue](https://github.com/savvyvagish/curo/issues) and tell me which app you were in and what you asked.

## For developers

It's written in Swift. The [technical notes](docs/technical-notes.md) cover how it's put together, how to run the tests and how to debug it. There's also a page on [how Curo reads the screen](docs/hybrid-perception.md).
