<p align="center">
<img src="docs/icon.png" height="256" width="256" alt="Link Router icon"/>
</p>

# Link Router

A macOS menu bar app that opens links in the browser window you choose.

macOS sends every link to one default browser, which puts it in whichever window is in front. Link Router catches the link first, then sends it to a specific Chrome or Safari window, either by your rules or by asking you.

## Installation

It needs macOS 13 or later and runs on Apple silicon and Intel.

### Homebrew

This builds the app on your Mac, so macOS opens it without a warning. You need Xcode 26 or later.

    brew tap egecavusoglu/link-router https://github.com/egecavusoglu/link-router
    brew install egecavusoglu/link-router/link-router
    rm -rf "/Applications/Link Router.app"
    ditto "$(brew --prefix)/opt/link-router/Link Router.app" "/Applications/Link Router.app"
    open "/Applications/Link Router.app"

To update, run `brew upgrade link-router`, quit Link Router and run the last three commands again.

### Download

Grab the latest `Link-Router.zip` from the [Releases](https://github.com/egecavusoglu/link-router/releases) page, unzip it and drag `Link Router` to your `Applications` folder.

> The app isn't notarized by Apple, so macOS blocks it the first time. Go to `System Settings` > `Privacy & Security`, scroll down to `Security` and choose to open `Link Router` anyway.

### Set up

Open the app and click **Make Default**.

### Permissions

The first time you click a link, macOS asks whether Link Router may control Chrome and Safari. It needs this to list your windows and open tabs in them. You can change it later in `System Settings` > `Privacy & Security` > `Automation`.

macOS may ask again after an update, because downloaded builds aren't signed with a developer certificate.

## Usage

When no rule applies, a picker lists your open windows. It stays open until you choose or cancel, and you can drag it out of the way.

| Do this | To |
|---|---|
| Arrow keys and Return, 1-9, or click | Open the link in that window |
| Hold ⌘ while choosing | Always do that for this site |
| Hold ⌥ while clicking a link | Get the picker even if a rule applies |
| Esc or the × button | Cancel and discard the link |

The version and links to report a problem are under `About Link Router` in the menu bar menu.

### Rules

A rule matches the link's address, the app you clicked it in, or both. It can send the link to:

- a window that has a tab on a certain site
- a Chrome window with a certain name (set one with `Window` > `Name Window`)
- the front window, or a new one

The first matching rule wins. Address patterns:

| Pattern | Matches |
|---|---|
| `github.com` | The site and its subdomains |
| `github.com/acme` | Only that path and anything under it |
| `*.notion.site/*` | `*` is a wildcard |

Rules are stored in `~/Library/Application Support/LinkRouter/config.json`.

### Limits

- Links clicked inside a browser stay in that browser, because macOS never sees them.
- Rules never pick Incognito windows. The picker does list them for Chrome.

## Development

`./build.sh` tests, builds and installs the app to `~/Applications`. It needs Xcode 26 or later installed, but not open. You can also open `LinkRouter.xcodeproj`.

Every push to `main` tests and builds the app on GitHub. Only commits marked as releases publish a download. To release:

1. Raise `MARKETING_VERSION` in `LinkRouter.xcodeproj`.
2. Put `[release]` in the message of the last commit you push, for example `Center the picker [release]`.

GitHub then creates the version tag and the release. If that version is already out, the build fails instead of replacing it.

The app icon is `Resources/AppIcon.icon`, which opens in Apple's Icon Composer. `docs/icon.svg` is the version shown above.

## Uninstall

Choose another default browser in `System Settings` > `Desktop & Dock`, then delete the app and its rules folder.

## License

[MIT](LICENSE)
