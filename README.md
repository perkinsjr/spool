# Spool

Spool is a desktop app for finding movies and TV episodes, sending downloads to TorBox, and watching saved videos offline. Both versions include a player.

- **Windows 10 and 11** — [Windows installation, usage and build guide](Windows/README.md) for x64 and Arm64. Use the x64 installer on Intel or AMD PCs.
- **macOS 14 or later** — The guide below covers the native Swift app for Apple silicon.

## macOS

## Start watching

1. Open **Spool** and click **TorBox → Connect account** at the bottom of the sidebar. Choose **Sign in with TorBox** and approve the code in your browser. You can also use **Use an API key instead** and paste your key into the secure field in Spool.
2. Press **⌘K** to find a movie or TV show. Pick a season and episode for a series. Compare quality, size, and seeders. When connected, the **Cached** filter shows torrents marked available by TorBox.
3. Click **Download**, check the source, and choose **Add to TorBox**. Leave **Save to this Mac when ready** checked for automatic transfer. If there are several candidates, use **Downloads → TorBox → Choose files** to pick videos and subtitles.
4. Follow the local copy in **Downloads → To Mac**. Open **On My Mac** to play the video. Spool remembers your position when you leave the player.

Already have files on TorBox? Go straight to **Downloads → TorBox**. Use **Save to Mac** for one file or **Choose files** for a collection. Use **Load older downloads** to see more of your account.

To try the app without signing in, search for **Big Buck Bunny**, open the 2008 movie, and click **Download** on the **W3C** source. Choose **Save directly to Mac** for the 249 MB MP4. You can also open an existing video with **⌘O**, drag it into the window, or choose Spool from Finder’s **Open With** menu.

## Download a whole season

1. Open a TV show, select a season and click **Download season**. Connect TorBox if prompted.
2. Choose **4K**, **1080p**, **720p** or **480p**. Each quality shows the number of available episodes. Spool skips episodes already saved or in Downloads and lists any missing matches before you confirm.
3. **Cached only** starts on every time. Leave it on to require a [cached TorBox source](https://api-docs.torbox.app/operations/create_torrent) at your chosen quality. Turn it off for this batch to allow uncached sources for gaps. Spool still prefers cached copies and keeps the same quality.
4. Check the episode count and confirm. Leave **Save to this Mac when ready** on to queue the matching videos in **Downloads → To Mac**. Turn it off to keep the downloads on TorBox for later.

Spool adds a shared season pack once and saves the matching episodes individually. If a file is ambiguous, use **Downloads → TorBox → Choose files**. **Stop** finishes the current request and leaves earlier additions in place. To fill gaps later, open **Download season** again.

## Sources and storage

- **Add link** accepts a magnet, a BitTorrent info hash, an HTTPS torrent URL, a local `.torrent` file, or a direct HTTP or HTTPS file link. TorBox handles torrent transfers and web downloads. Spool can also save supported public W3C and Internet Archive video links directly.
- Search uses Cinemeta and Internet Archive. Opening a catalog title queries Torrentio with its public title and episode IDs. Posters load from MetaHub or Internet Archive. When connected, Spool sends torrent hashes to TorBox for cache checks. Third-party availability, file quality, and TorBox plan and host limits vary. Only download media you have permission to use.
- Change the default folder, `~/Movies/Spool`, in **Settings**. This changes the location for future transfers. **Open folder** shows completed files. Removing a video from the library leaves its original file in place.
- Spool runs two local transfers at a time. Keep it running to process the queue. Interrupted transfers resume on launch when the account is available and the server supports byte ranges. Paused transfers wait for you to press **Resume**. Cancel removes the partial copy on your Mac. No action in Spool deletes files from your TorBox account.
- Spool stores the TorBox credential in macOS Keychain. **Settings → Disconnect** removes the local credential and pauses TorBox transfers. Reconnect the same account to see those transfers again. Your watchlist, file paths, queue, and playback positions are saved locally in `~/Library/Application Support/Spool/Library.json`. Temporary TorBox download links stay in memory.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘K or ⌘F | Search titles |
| ⌘L | Add a link or torrent |
| ⌘O | Open videos or a torrent |
| ⌘1–⌘6 | Discover, Movies, TV Shows, Watchlist, Downloads, On My Mac |
| ⌘, | Settings |
| ⌘[ | Back |
| Space | Play or pause |
| ← / → | Seek 10 seconds |
| ↑ / ↓ | Adjust player volume |
| M | Mute or unmute |
| F or double-click | Toggle full screen |
| Esc | Exit full screen or leave the player |

Use the speech-bubble menu in the player to select an audio track, choose embedded subtitles, or load a subtitle file. The speed menu supports 0.5× through 2×.

## Troubleshooting

- **A title has no sources.** Try the Internet Archive tab in search or add a file link. Catalog listings and downloadable sources come from separate services.
- **A transfer failed.** Use **Downloads → To Mac → Check link** on a failed or paused TorBox transfer. Spool requests a fresh link and checks the size reported by the file server with a one-byte range request. A successful check clears the old error and leaves the transfer paused. Choose **Resume** to save it. **Retry** also requests a fresh link and starts the transfer immediately.
- **Spool blocked a download address.** The app only sends TorBox file requests and redirects to [TorBox’s published domains](https://support.torbox.app/en/articles/13181686-accessing-torbox-with-nextdns) over HTTPS. Check the CDN selection in your TorBox settings. Keep the link private, as it can contain account credentials.
- **A file is missing.** Reconnect the drive or open the video from its new location. Videos imported from Finder stay in their original folders.
- **TorBox needs another sign-in.** Click **Reconnect** in the sidebar. You can still watch local files offline.

## Build and verify

The Swift package uses Swift 6, SwiftUI, AppKit, and the LGPL build of [MPVKit 1.1.1](https://github.com/mpvkit/MPVKit/tree/1.1.1). Use Xcode with a macOS SDK and Swift 6. The first build downloads the pinned dependency and its playback libraries. The build produces a locally ad hoc signed app at `dist/Spool.app`. It has no Apple notarization.

```sh
./Scripts/build.sh
open dist/Spool.app
```

Run the offline tests, then optionally include live public providers and an unapproved TorBox device sign-in.

```sh
swift test --disable-keychain
SPOOL_LIVE=1 swift test --disable-keychain
```

To verify file transfers on TorBox without an account, enable the optional [public CDN test](https://api-docs.torbox.app/operations/get_speedtest_files). It downloads a 100 MiB test file, resumes a half-finished copy, compares SHA-256 digests, and removes both copies. This uses about 150 MiB of network traffic.

```sh
SPOOL_LIVE=1 SPOOL_CDN=1 swift test --disable-keychain --filter torBoxPublicCDNTransfer
```

The native window check launches a separate debug app with a temporary library and disabled audio output. It uses sample TorBox records, a W3C MP4, and an [IETF Matroska test file](https://github.com/ietf-wg-cellar/matroska-test-files). Captures and results go in `.build/qa`. No test uses your real TorBox login or submits a download to your account.

```sh
./Scripts/window-check.sh all
```

See [acknowledgements](Resources/Acknowledgements.txt) for media credits and library sources. [TorBox authentication](https://api-docs.torbox.app/docs/authentication), [torrents](https://api-docs.torbox.app/docs/torrents), and [web downloads](https://api-docs.torbox.app/docs/web-downloads) describe the service integration.

Run `./Scripts/package.sh` to build the app and create separate binary and source ZIPs in `dist`. The script extracts the app and verifies the signature and executable before writing SHA-256 checksums.
