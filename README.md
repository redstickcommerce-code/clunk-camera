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

Roll a wheel up or down, like the wheel on a mouse. The left wheel changes the look; the right wheel changes
whichever dial is highlighted. Flick to spin, double-tap to reset.

| Dial | What it does |
|---|---|
| Exposure | Brighter or darker, in thirds of a stop |
| Shutter, ISO | Manual only. Set one and the other follows the light |
| Kelvin | Manual only. White balance from 2600 to 9000 |
| Focus | Manual only. Or slide a finger up and down the picture |
| Strength, Warmth, Tint, Grain, HDR | Change the finish, never the RAW file |

The A/M switch shows or hides the manual dials. Pinch to zoom up to 8×. Tap to focus and meter. Tap with two fingers for
the grid. The volume buttons take a photo. **Selfie** switches to the front camera, where the sun symbol on
the flash button lights your face with the screen. Changing cameras puts the manual dials back on Auto.

The camera/video switch changes to video. Press the shutter to start and stop. **VHS** turns the tape filter on or off,
and the Tape wear dial makes the tape cleaner or rougher. The screen stays put while recording.

The thumbnail opens the roll. Its Lab changes any recent shot without touching the original, and brings in photos
from the library.

Sideways, the picture sits in the middle, with looks and settings on the left and the shutter on the right.
Turn off the iPhone's Portrait Orientation Lock to use the sideways layout.

Looks live in `Clunk/Looks.swift`.
