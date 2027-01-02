# Clunk: instructions for Claude Code

Clunk is a native iPhone camera app (SwiftUI, AVFoundation, Core Image, Metal). The owner has an iPhone 13
and may not have a Mac, so GitHub Actions compiles the app on a macOS runner.

**The code has never been compiled.** It was written without a Swift compiler and only passed a syntax check.
Expect some compile errors on the first build.

## Your job

1. Put this folder in a GitHub repository.
2. Get the **Build Clunk** workflow to pass, fixing compile errors as they appear.
3. Download `Clunk.ipa` and tell the owner where it is.

Stop there. The owner installs the app on the phone.

## Step 1: Check the tools

```
git --version
gh --version
gh auth status
```

- If `git` or `gh` is missing, tell the owner how to install it on this computer.
- If `gh` isn't signed in, ask the owner to run `gh auth login` themselves. Never ask for a password or token in chat.
- Pushing a workflow file needs the `workflow` permission. If the push is refused for that reason, ask the owner to run
  `gh auth refresh -h github.com -s workflow`.

## Step 2: Create the repository

Run these from the folder that contains `project.yml`. That folder must be the root of the repository, or GitHub
won't find `.github/workflows/build.yml`.

First check whether it is already a repository with `git status` and `git remote -v`. If it has a remote, use that one
and skip to step 3. Make sure you aren't inside some other project's repository.

Ask the owner to confirm the name and that it should be private, then:

```
git init -b main
git add .
git status
git commit -m "Add Clunk iPhone app"
gh repo create clunk --private --source=. --remote=origin --push
```

Before committing, check that `git status` lists `.github/workflows/build.yml` and no `.ipa` or `build/` files.

Private repositories have a monthly allowance of Actions minutes, and macOS runners use it up faster than Linux ones.
Tell the owner if a run is refused over billing or minutes. Don't make the repository public to get around it
unless they ask.

## Step 3: Watch the build

Each push starts a build.

```
gh run list --workflow build.yml --limit 3
gh run watch <run-id> --exit-status
```

If no run appears, start one with `gh workflow run build.yml`.

## Step 4: Fix a failed build

```
gh run view <run-id> --log-failed
```

- Look for lines containing `error:`. The **Show compile errors** step lists them without the noise.
- Fix every error you can see before pushing again, because each build takes several minutes.
- Fix the cause with the smallest change. Don't remove a feature, stub it out or silence it to get a passing build.
- If the failure is in the workflow and not in Swift (XcodeGen, a runner image, an action version), fix `build.yml`.
- Commit with a message that says what was wrong, push, and watch again.
- If the same error survives three attempts, stop and show the owner the error and what you tried.

## Step 5: Get the app

```
gh run download <run-id> --name Clunk --dir dist
```

This gives `dist/Clunk.ipa`. Don't commit it. Tell the owner its full path, and that it still needs signing.

## Installing (the owner does this)

1. Install Sideloadly on a Windows PC or Mac and connect the iPhone by USB.
2. Drop in `Clunk.ipa`, enter an Apple Account and start.
3. On the iPhone, turn on Settings > Privacy & Security > Developer Mode, and trust the account under
   Settings > General > VPN & Device Management.

With a free Apple Account, the app has to be reinstalled every 7 days. Never ask for or handle the Apple Account password.

## Where things are

| File | What it holds |
|---|---|
| `project.yml` | XcodeGen project: bundle ID, iOS version, permission messages |
| `.github/workflows/build.yml` | Cloud build that produces an unsigned IPA |
| `Clunk/Camera.swift` | Capture session, RAW, manual controls, lenses, metering, saving to Photos |
| `Clunk/Grader.swift` | `Edit` and `Recipe`, crop, look, HDR, grain, zebra, peaking, histogram, RAW developing, file output |
| `Clunk/Looks.swift` | The film looks, the `.cube` LUT reader and the LUT library |
| `Clunk/Viewfinder.swift` | Metal preview, volume-button shutter, screen rotation reports |
| `Clunk/ContentView.swift` | The main screen: fixed controls around the picture, and the tray |
| `Clunk/Controls.swift` | Buttons, flash slide, lens drum, scales and the Lab's rulers |
| `Clunk/BodyPicker.swift` | The "choose your camera" screen |
| `Clunk/Reels.swift`, `Clunk/Tape.swift`, `Clunk/Recorder.swift` | Video styles and old sound, the VHS filter, and movie writing |
| `Clunk/Wheel.swift` | The rolling wheels |
| `Clunk/Motion.swift` | How the phone is held, level line and tilt lighting |
| `Clunk/Skin.swift`, `Clunk/SettingsView.swift` | Body colours and settings |
| `Clunk/Roll.swift`, `Clunk/Gallery.swift` | Saved originals, gallery, Lab, activity |
| `Clunk/Shortcuts.swift` | Siri and Action button |
| `Clunk/Haptics.swift` | Vibration and synthesised sounds |
| `Tests/` | Image tests and simulator screen tests. They run when a commit message contains `[test]` |

## Rules for changing the code

- Edit `project.yml`, never the `.xcodeproj` or `Info.plist`. Both are generated and ignored by git.
- Keep iOS 17.2 as the minimum and Swift 5 language mode.
- Don't add packages. The app uses only Apple frameworks.
- Touch `AVCaptureDevice` and the capture session only on `Camera.queue`. Change `@Published` values only on the main thread.
- Lock the device before changing its settings, and clamp shutter and ISO to `activeFormat` limits. Out-of-range values crash.
- RAW must be plain Bayer RAW. The iPhone 13 doesn't support ProRAW. RAW captures use `.speed` quality and no
  `videoZoomFactor`; the 2x lens is a crop made in `Grader`.
- Check that a capability exists before using it. The front and ultra-wide cameras may lack manual focus or RAW.
- Keep the app's name, looks and artwork original. Don't copy another camera app's assets.

## Check on the phone

A passing build doesn't prove the camera works, and the simulator has no camera. Ask the owner to try these and
report anything wrong:

- [ ] The preview is upright and not mirrored on the back camera
- [ ] A photo reaches Photos with the look applied, held upright and sideways
- [ ] With RAW on, Photos shows the shot as having a RAW file
- [ ] Shutter fixed with ISO on Auto: brightness settles after moving to a darker spot
- [ ] Focus moves from near to far, and the view magnifies while turning
- [ ] Tapping focuses and meters on the spot tapped, on both cameras
- [ ] The wheels click at each step and knock at their end stops
- [ ] The volume buttons take a photo
- [ ] Switching lenses, and leaving and reopening the app, doesn't freeze the preview

If the app crashes, ask for the crash report from Settings > Privacy & Security > Analytics & Improvements > Analytics Data.
