# FrameTrail

FrameTrail is a Mac app that helps you figure out where and when you took your film photos. It matches the order of your scans to the route you recorded in Google Maps Timeline.

## How it works

1. Open a folder of JPEG scans from one roll. If scan 1 is your newest photo, select **Reverse order**.
2. Load your [Google Maps Timeline export](https://support.google.com/maps/answer/6258979?hl=en&co=GENIE.Platform%3DiOS) as JSON and choose the trip dates and time zone.
3. Find a photo you recognize near each end of the roll. Use the route slider to find each spot and press Return to confirm it.
4. FrameTrail uses those two points and the order of the photos to suggest locations for the frames in between. Check each pin and move it if needed.
5. If Timeline is missing a time, choose **Set date & time**. You can also use it without a map pin or Timeline export.
6. Choose **Review & save** to export copies or update the originals. You can also save estimated capture times from Timeline.

Reopen a roll to pick up where you left off. FrameTrail reads saved pins from the JPEGs and keeps drafts and settings in a hidden `.frametrail.json` file. Keep it with the roll when moving folders. It can contain private locations.

FrameTrail processes your files locally and uses Apple Maps for the map. See the [user guide](Guide.txt) for export instructions and keyboard shortcuts.

## Getting started

FrameTrail requires an Apple silicon Mac running macOS 14 or later. For a published version, open the DMG from [Releases](https://github.com/spy14/FrameTrail/releases), drag FrameTrail onto Applications, then eject the disk image. macOS may block the app because it hasn’t been notarized.

To build from source with Xcode or the Swift command-line tools installed, run these commands.

```sh
./test.sh
./build.sh
open build/FrameTrail.app
```

Run `./package.sh` to test the app and create a DMG in `build/`.

## License

Copyright © 2026 FrameTrail contributors. FrameTrail is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). Each DMG includes the matching source code and build scripts in `Source/`.
