# Project instructions

- Build this project as an original macOS wallpaper application. Do not reuse or wrap an existing wallpaper engine.
- The GUI must support dark mode and localization. Use localized string resources for every user-facing string.
- Keep corner radii restrained and consistent; avoid excessive rounded cards and pill controls.
- Apply SwiftFormat and SwiftLint to Swift source files. Keep formatting and lint configuration in the repository.
- Use `swift build --disable-sandbox` for SwiftPM builds only. Keep build caches and artifacts inside the project; do not change the overall sandbox configuration.
- Do not add Korean text to files tracked by Git. Use English for source comments, documentation, UI strings, and configuration. Exception: README translations such as `README.ko.md` may be written in their own language.
- Never commit identifying developer information, including personal usernames, home-directory paths, machine-specific paths, or other identifying details.
- When committing, add a `Co-Authored-By` trailer for every agent that contributed to the change (for example, `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`). Keep the subject and body within 150 characters; the trailers do not count toward that limit.
- Prefer native Swift, SwiftUI, AppKit, AVFoundation, and Metal APIs. Avoid external dependencies unless a concrete requirement cannot be met with system frameworks.
- Run Codex for this project with:

  ```sh
  codex --sandbox workspace-write --ask-for-approval on-request
  ```
