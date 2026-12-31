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

| Dial | What it does |
|---|---|
| Exposure | Brighter or darker, in thirds of a stop |
| Shutter | Auto, or a fixed speed. With ISO on Auto, ISO follows the light |
| ISO | Auto, or a fixed value. With Shutter on Auto, shutter follows the light |
| Focus | Auto, or near to far by hand. The viewfinder magnifies while you turn |
| Warmth, Strength, Grain | Change the look, never the RAW file |

Double-tap the knob to reset a dial. With both Shutter and ISO set by hand, the Exposure dial does nothing
and the readout shows how far you are from the meter. The volume buttons also take a photo.
Changing lenses puts Shutter, ISO and Focus back on Auto. The .5 and front cameras may have fixed focus.

Looks live in `Clunk/Looks.swift`.
