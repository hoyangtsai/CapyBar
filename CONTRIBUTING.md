# Contributing

You need macOS 27 and the Command Line Tools with Swift 6.

## Build

```bash
git clone https://github.com/stepn1k/CapyBar.git
cd CapyBar
scripts/bundle.sh --install
```

This builds CapyBar.app and installs it into /Applications. Builds are ad-hoc signed, so allow Accessibility again after each one.

## Changing the code

Before changing code, read [AGENTS.md](AGENTS.md): commands, where things live, the rules and the done checklist. [How it works](docs/HOW_IT_WORKS.md) explains the approach.

## Releases

Pull requests and pushes to `main` are linted, tested and built (`ci.yml`). A push to `main` that changes the app itself is released as the next patch version (`release.yml`, `scripts/next-version.sh`). For a minor or major release, raise `CFBundleShortVersionString` in `Resources/Info.plist`; local builds use that version as is.

The release's "What's new" list is the subjects of the commits that changed the app since the last release, so write them for people who use CapyBar: say what changed for them ("Open CapyBar with a keyboard shortcut", "Keep icons hidden after sleep"), not how ("Add HotkeyCenter"). One change per commit, so each gets its own line.

The app ships without symbol names. Each release carries `CapyBar-dSYM.zip` with the symbols of that exact build: unzip it and read a crash report's addresses with `atos -o CapyBar.app.dSYM -arch arm64 -l <load address> <address>`, or keep it next to the report and Console symbolicates it.

Changes to hiding should keep [Reliability](docs/RELIABILITY.md) true: run `scripts/check-reliability.sh agent` on a real Mac before releasing them.
