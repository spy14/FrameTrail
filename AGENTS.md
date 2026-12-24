# Repository Guidelines

## Project Structure

FrameTrail is a native macOS app for matching scanned film frames to Google Maps Timeline locations. Keep application Swift files in the repository root.

- `FrameTrail.swift` defines the SwiftUI window, film strip, shortcuts, and review sheet.
- `Map.swift` connects SwiftUI to MapKit and handles pins and route navigation.
- `Roll.swift` manages drafts, previews, undo, exports, and backups.
- `Timeline.swift` parses routes and estimates positions from frame order and confirmed pins. Ignore scan dates when estimating locations.
- `JPEG.swift` writes GPS and orientation metadata while preserving compressed image data.

`Info.plist` supplies app metadata. `Icon.swifttool` generates the app icon. Update `Guide.txt` when the user workflow changes.

## Build and Run

Use an Apple silicon Mac running macOS 14 or newer with Xcode or Swift command-line tools installed. Run these commands from the repository root.

- `./test.sh` compiles and runs the standalone checks.
- `./build.sh` builds an optimized app, signs it locally, and verifies the signature.
- `open build/FrameTrail.app` launches the built app.

The build compiles every root-level `*.swift` file. Keep test entry points under `Tests/` and generated files under `build/`.

## Swift Style

Indent with four spaces. Use UpperCamelCase for types and lowerCamelCase for functions and properties. Match nearby argument spacing and brace placement. No formatter or linter is configured.

## Testing

Run `./test.sh` before and after changing metadata or save logic. Add regression checks to `Tests/Checks.swift` using `precondition`, temporary JPEGs, and inline JSON. Give fixture helpers descriptive names such as `fixtureJPEG`. No coverage threshold is configured.

For map changes, check pin alignment after zooming and date filtering in the trip time zone. Test exports on copies first and verify GPS and orientation in Preview. Keep personal photos, Timeline exports, and backups outside the repository.

## Commits and Pull Requests

Use short, imperative commit subjects such as `Preserve GPS tags when rotating frames`. In pull requests, describe the behavior change, link relevant issues, and report automated and manual checks. Include screenshots for visible changes with private locations removed.
