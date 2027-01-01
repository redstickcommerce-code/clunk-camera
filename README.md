# Clunk

A tactile film-look camera for iPhone. Needs iOS 17.2 or later.

## Get the app without a Mac

1. Make a new GitHub repository and upload everything in this folder, including the hidden `.github` folder.
2. Open the **Actions** tab and wait for **Build Clunk** to finish.
3. Open the finished run, download **Clunk** under Artifacts, and unzip it to get `Clunk.ipa`.
4. On a Windows PC, install the IPA with Sideloadly over USB, signed with your own Apple Account.
5. On the iPhone, turn on Settings > Privacy & Security > Developer Mode, and trust your account under
   Settings > General > VPN & Device Management.

With a free Apple Account the app stops opening after 7 days, until you install the same IPA again.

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
