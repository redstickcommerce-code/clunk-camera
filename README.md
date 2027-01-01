# Clunk

A tactile film-look camera for iPhone. Needs iOS 17.2 or later.

## Install it

1. Download `Clunk.ipa` from [Releases](https://github.com/redstickcommerce-code/clunk-camera/releases/latest).
2. On a computer, install [iloader](https://iloader.app) (Windows, Mac or Linux) or [Sideloadly](https://sideloadly.io)
   (Windows or Mac). Windows also needs iTunes.
3. Connect the iPhone by USB, sign in to the tool with your Apple Account, and import `Clunk.ipa`.
4. On the iPhone, turn on Settings > Privacy & Security > Developer Mode, and trust your account under
   Settings > General > VPN & Device Management.

With a free Apple Account the app stops opening after 7 days, until you install the same IPA again over the old one.
Deleting the app deletes the photos in its gallery. Copies saved to Photos stay.

Clunk's layout is inspired by (Not Boring) Camera. Clunk isn't connected to it or its makers.

## Build it yourself

Fork this repository, open the **Actions** tab and run **Build Clunk**. The finished run has **Clunk** under Artifacts.

## With a Mac

    brew install xcodegen
    xcodegen generate
    open Clunk.xcodeproj

Pick your team under Signing & Capabilities, plug in the iPhone and press Run.

## Controls

The controls stay where they are when you turn the phone. Only the symbols and text turn.

| Control | What it does |
|---|---|
| Sliders button | Opens the tray: photo or video, VHS, RAW, flash mode, timer, shape, looks, every dial and settings |
| A/M button | Auto, or manual shutter, ISO, white balance and focus |
| Top wheel | Changes the look. Settings can give it another job |
| Flash slide | Down is on, up is off |
| Lens drum | Tap or roll through selfie, .5, 1 and 2 |
| Right wheel | Changes the setting outlined on the picture. Tap another setting to switch |
| Thumbnail | Opens the gallery |

Flick a wheel to spin it, double-tap to reset.

| Dial | What it does |
|---|---|
| Exposure | Brighter or darker, in thirds of a stop |
| Shutter, ISO | Manual only. Set one and the other follows the light |
| Kelvin | Manual only. White balance from 2600 to 9000 |
| Focus | Manual only. Or slide a finger up and down the picture |
| Strength, Warmth, Tint, Grain, HDR | Change the finish, never the RAW file |

Pinch to zoom up to 8×. Tap to focus and meter. Tap with two fingers for the grid. The volume buttons take a photo.
On the selfie camera, the flash slide lights your face with the screen. Changing cameras puts the manual dials back on Auto.

In video mode, press the shutter to start and stop. **VHS** in the tray turns the tape filter on or off, and Tape wear
makes the tape cleaner or rougher.

The gallery's Lab changes any recent shot without touching the original, and brings in photos from the library.
The tick keeps your changes and the cross drops them.

Looks live in `Clunk/Looks.swift`.
