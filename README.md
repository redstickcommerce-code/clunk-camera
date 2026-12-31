# Clunk

A playful film-look camera for a phone, drawn as a chunky toy camera body. Pick a look, turn the big knob, and press the shutter.

## Features

- Nine built-in looks, plus a slot for your own 3D `.cube` LUT (up to 64 points)
- One knob for exposure, warmth, strength and grain
- Tap the picture to set exposure for that spot
- Self-timer, 3:4 / 1:1 / 9:16 shapes, thirds grid, date stamp and four body colours
- Can apply a look to a photo you already have
- Photos stay in the browser on your device; nothing is uploaded

## Run it

The whole app is `index.html`. There is no build step and nothing to install.

```sh
python3 -m http.server 8000
```

Then open <http://localhost:8000>. Browsers only allow the live camera on `https://` or `localhost`, so using it on a phone needs HTTPS hosting. It also needs WebGL 2.

## Good to know

- The roll is stored in the browser (IndexedDB). Clearing site data deletes it, so save the photos you want to keep.
- The Lexend font loads from Google Fonts; without it the app uses a system font.

## Make your own look

Edit the `LOOKS` list in `index.html`. The comment above it explains each setting.
