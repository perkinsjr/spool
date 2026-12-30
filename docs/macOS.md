# Spool for Mac

**Spool does not host or own any videos.** Videos come from your device or third-party sources.

## Install or update

[Download Spool for Apple silicon](https://github.com/perkinsjr/spool/releases/latest/download/Spool-macOS-arm64.zip) on macOS 14 or later. Quit Spool if it’s already running, unzip the file, and drag **Spool** into **Applications**. Open it from there or search for Spool in Spotlight.

## Start watching

1. Open **Spool** and click **TorBox → Connect account** at the bottom of the sidebar. Choose **Sign in with TorBox** and approve the code in your browser. You can also use **Use an API key instead** and paste your key into the secure field in Spool.
2. Press **⌘K** to find a movie or TV show. Pick a season and episode for a series. Compare quality, size, and seeders. When connected, the **Cached** filter shows torrents marked available by TorBox.
3. Click **Download**, check the source, and choose **Add to TorBox**. Leave **Save to this Mac when ready** checked for automatic transfer. If there are several candidates, use **Downloads → TorBox → Choose files** to pick videos and subtitles.
4. Follow the local copy in **Downloads → To Mac**. Open **On My Mac** to play the video. Spool remembers your position when you leave the player.

Already have files on TorBox? Go straight to **Downloads → TorBox**. Use **Save to Mac** for one file or **Choose files** for a collection. Use **Load older downloads** to see more of your account.

To try the app without signing in, search for **Big Buck Bunny**, open the 2008 movie, and click **Download** on the **W3C** source. Choose **Save directly to Mac** for the 249 MB MP4. You can also open an existing video with **⌘O**, drag it into the window, or choose Spool from Finder’s **Open With** menu.

## Find new releases and episodes

**Discover** features popular movies and TV shows in Spotlight. The arrows cycle through the current picks. Spool has a small built-in selection for times when the catalogs are unavailable.

- Open **Movies → New releases** or **TV Shows → New releases** for premieres in the last 90 days, newest first. Spool combines Cinemeta’s year and popular listings, removes duplicates and leaves out titles without a known release day.
- Open **TV Shows → Recently aired** for the last 30 days of episodes from shows in those listings. **Latest per show** gives each series one card. Choose **All episodes** to see the rest. Select a card to open the exact season and episode.
- Under **All titles**, combine **All years** with a genre and a sort order. A show’s year is the year the series premiered. **Load more** expands the results. Search by name if a title hasn’t appeared in the loaded pages.

Spool checks the catalog on launch, when you restore the window and every four hours. Click the refresh arrow next to **Updated** to check again. Hover to see the time of the last successful check. If a refresh fails, Spool keeps the previous results and retries automatically. The time reflects the last successful fetch from Cinemeta, which may cache listings. A listing doesn’t guarantee a download is available.

With **Relevance** selected, search puts exact title matches first. If you search for a show, the **TV Shows** section can appear above movies that only share a word in the title. Each source loads independently. Spool retries a stalled search once. If a source still fails, click **Retry** in that section to keep your other results on screen.

## Sort and remove videos

Use the sort menu beside the year picker in **Movies** or **TV Shows**. Choose newest or oldest release, **Title A–Z**, **Title Z–A**, or **Highest rated**. **Popular** restores the catalog order. Each choice applies to all loaded titles, including any you add with **Load more**.

Search results, **Watchlist**, and **On My Mac** each remember their own order. Spool uses the premiere date for shows, falls back to the year when needed, and puts unknown dates last. Local sorting keeps episodes in season order.

In **On My Mac**, open a show and select a season. Use **Remove → Remove Season 2** to remove the selected season, or **Remove → Remove entire show** to include every season and Specials. You can also right-click the show in the library. To remove one movie or episode, use **… → Remove from library**.

Check the title and video count before confirming. The count includes every copy, even if you filtered the library. **Remove Only** keeps your files. **Move to Trash** also removes the video files Spool can verify. If some files are unavailable, the confirmation tells you how many can be moved.

Both choices clear progress and queue entries for the removed videos. If a file move fails, Spool stops and keeps the unfinished entries. Separate subtitles, your Watchlist, and TorBox downloads stay in place.

## Play a season on this Mac

Open **On My Mac**, select a show, then choose a season. **Play Season 18**, for example, replaces the current queue and plays the saved episodes in order, starting with the first. Click a single episode to play or resume just that video. To start partway through a season, open the episode’s **…** menu and choose **Play from here**.

**Queue season** adds the season without starting playback. Add more seasons or individual videos, then choose **Play queue**. In the player, use **Up next** to jump ahead or the next button to skip one episode. Go back to stop. Spool keeps your position and the remaining queue on your Mac. Reopen the app and choose **Resume queue** to continue.

Spool groups catalog downloads and recognizes common import names such as `Show.S18E02.mkv`, `Show.18x02.mp4`, and `Show/Season 18/E02.mp4`. It leaves your files in place. If you have multiple copies of an episode, the season plays it once. You can still choose a specific copy. Season playback uses only local files and never starts a download.

## Watch on Apple TV

1. Connect your Mac and Apple TV to the same Wi-Fi network. Open a saved movie or start a season in **On My Mac**.
2. Click **AirPlay** at the top of the player. Once the video is ready, click the device icon beside **Choose Apple TV** and select your TV.
3. Keep Spool open on your Mac. You can pause, seek, or skip to the next episode in Spool. Choose **Play on This Mac** to bring the video back. If the connection drops, Spool pauses at your place.

Spool opens compatible MP4, MOV, and M4V files directly. For MKV files with H.264 or HEVC video and compatible audio, Spool makes a temporary MP4 without re-encoding the video. Allow about one extra file’s worth of free space. Spool removes the copy when you leave AirPlay. You can cancel preparation with **×**.

Use the speech bubble to switch audio or subtitles. Spool converts common embedded MKV text subtitles, including SubRip and ASS, to Apple’s timed text format. Styling may change. For picture-based subtitles, separate subtitle files, or formats that AirPlay can’t play, stay in Spool’s local player and choose **Control Center → Screen Mirroring** on your Mac.

## Download a whole season

1. Open a TV show, select a season and click **Download season**. Connect TorBox if prompted.
2. Choose **4K**, **1080p**, **720p** or **480p**. Each quality shows the number of available episodes. Spool skips episodes already saved or in Downloads and lists any missing matches before you confirm.
3. **Cached only** starts on every time. Leave it on to require a [cached TorBox source](https://api-docs.torbox.app/operations/create_torrent) at your chosen quality. Turn it off for this batch to allow uncached sources for gaps. Spool still prefers cached copies and keeps the same quality.
4. Check the episode count and confirm. Leave **Save to this Mac when ready** on to queue the matching videos in **Downloads → To Mac**. Turn it off to keep the downloads on TorBox for later.

Spool adds a shared season pack once and saves the matching episodes individually. If a file is ambiguous, use **Downloads → TorBox → Choose files**. **Stop** finishes the current request and leaves earlier additions in place. To fill gaps later, open **Download season** again.

## Delete from TorBox

In **Downloads → TorBox**, click the trash icon next to a torrent or web download. Check its name and choose **Delete from TorBox**. If you have a transfer for that item, finish or cancel it in **To Mac** first. You can still use **Stop tracking on this Mac** to leave the download on TorBox.

For automatic cleanup, connect your account and turn on **Settings → Downloads → Delete from TorBox after download**. The switch starts off for each account on this Mac. Turning it on leaves earlier downloads alone.

Spool checks the saved videos on disk and waits for every main video in a pack and all selected transfers to finish. A paused, failed or cancelled transfer keeps the item on TorBox. If cleanup fails, you can retry with the trash icon. Your local copy stays in place.

Both actions permanently remove the whole [torrent](https://api-docs.torbox.app/operations/control_torrent) or [web download](https://api-docs.torbox.app/operations/control_web_download) from your account, including unselected extras and subtitles.

## Sign-in and app lock

The **Spool download on GitHub** uses session-only sign-in for new connections. If you’re upgrading from 1.2.0, Spool can still read or remove your existing login Keychain item. macOS may ask you to allow access after an update.

- **Session only** applies to both browser and API-key sign-ins. Spool holds the key in memory while connected. Closing the last window quits Spool. Reconnect to resume TorBox jobs.
- **Remember me on this Mac** is available with a provisioned build. Its [Data Protection Keychain](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains) item is limited to Spool’s signed access group. The item uses [WhenUnlockedThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly) and has sync disabled. On upgrade, Spool copies the old login into this Keychain, reads it back, and then removes the previous copy. If macOS denies access, Spool reports the problem. Use a build signed for the same Keychain group to manage an existing protected login.
- Turn off **Remember me** in **Settings → Security** to remove the saved key immediately while staying connected. **Disconnect** also ends the current session and pauses TorBox transfers. Neither action revokes the API key at TorBox. If a key or signed download link has been exposed, rotate the key in TorBox.
- **Lock Spool on launch** asks macOS to verify you before opening the library, restoring a saved account or resuming transfers. [macOS controls the authentication options](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication), including Touch ID and your Mac password. Changing the lock also requires verification. Cancelling leaves the window locked. The lock preference is separate from the library and a provisioned build also stores it in Keychain.
- Locking Spool guards access through the app. Other programs running in your account can still access ordinary files such as your videos and library history. Use a separate Mac account on a shared device and lock the screen when you step away.

## Sources and storage

- **Add link** accepts a magnet, a BitTorrent info hash, an HTTPS torrent URL, a local `.torrent` file, or a direct HTTP or HTTPS file link. TorBox handles torrent transfers and web downloads. Spool can also save supported public W3C and Internet Archive video links directly.
- Search uses Cinemeta and Internet Archive. Opening a catalog title queries Torrentio with its public title and episode IDs. Posters load from MetaHub or Internet Archive. When connected, Spool sends torrent hashes to TorBox for cache checks. Third-party availability, file quality, and TorBox plan and host limits vary. Only download media you have permission to use.
- Change the default folder, `~/Movies/Spool`, in **Settings**. This changes the location for future transfers. **Open folder** shows completed files.
- Spool runs two local transfers at a time. Keep it running to process the queue. Interrupted transfers resume on launch when the account is available and the server supports byte ranges. Paused transfers wait for you to press **Resume**. Cancel removes only the partial copy on your Mac.
- Your watchlist, file paths, queue, and playback positions are saved in `~/Library/Application Support/Spool/Library.json`. TorBox jobs keep IDs. The app requests temporary links over HTTPS, checks the destination on every redirect, and keeps signed links out of its library and logs.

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

### Private development build with Keychain access

Use an installed Apple Development identity and a valid macOS development provisioning profile that includes this Mac, authorizes `app.spool.mac` and allows the matching Keychain group. A matching wildcard profile also works. Keep the profile outside your source tree.

```sh
SPOOL_PROVISIONING_PROFILE="/path/to/Spool.provisionprofile" ./Scripts/build.sh
open .build/development/release/Spool.app
```

The signing script restricts the app to its own Keychain group and enables the hardened runtime. It requires a matching, installed certificate and private key. The profile contains device identifiers. Keep this build private. The package script refuses a development profile. Public distribution with the protected Keychain requires a suitable distribution identity and entitlements.

### Tests

To test the real Keychain APIs with a development profile, run the following check. It signs a temporary test executable, creates randomly named test items, verifies migration, access attributes and launch-lock persistence, then deletes the items. It uses scripted authentication decisions and leaves the Spool account alone.

```sh
SPOOL_PROVISIONING_PROFILE="/path/to/Spool.provisionprofile" ./Scripts/check-keychain.sh
```

Run the offline tests first. The catalog check queries public listings and episode metadata only. The full live check also uses other providers and starts an unapproved TorBox device sign-in.

```sh
swift test --disable-keychain
SPOOL_CATALOG_LIVE=1 swift test --disable-keychain --filter liveDiscovery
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

The AirPlay checks use synthetic clips, mute both players, and simulate the TV connection without selecting a receiver. The fixture script requires FFmpeg with x264, x265, and VP9 encoders. Spool itself needs no separate FFmpeg installation.

```sh
export SPOOL_AIRPLAY_FIXTURES="$(mktemp -d)/clips"
./Scripts/airplay-fixtures.sh "$SPOOL_AIRPLAY_FIXTURES"
swift test --disable-keychain --filter AirPlayTests
./Scripts/window-check.sh airplay
```

See [acknowledgements](../Resources/Acknowledgements.txt) for media credits and library sources. [TorBox authentication](https://api-docs.torbox.app/docs/authentication), [torrents](https://api-docs.torbox.app/docs/torrents), and [web downloads](https://api-docs.torbox.app/docs/web-downloads) describe the service integration.

### Sign and notarize a public release

Running `./Scripts/package.sh` alone builds an ad hoc signed app and creates separate app and source ZIPs in `dist`. For a public release, use Xcode’s Direct Distribution workflow with a team that has [Developer ID access](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). Xcode can use the team’s cloud-managed signing certificate.

1. Unset `SPOOL_PROVISIONING_PROFILE` and run `./Scripts/build.sh` on an Apple silicon Mac. Use `security find-identity -v -p codesigning` to find the fingerprint of your valid **Apple Development** identity.
2. Run `python3 Scripts/archive-mac.py --identity <fingerprint>`, replacing `<fingerprint>` with the 40-character value. The script signs a copy with the hardened runtime and adds it to Xcode Organizer. It leaves the app in `dist` unchanged.
3. In **Xcode → Window → Organizer → Archives**, select the matching Spool version and build. Choose **Distribute App → Direct Distribution**. Check the team and submit the app. Wait for notarization to succeed, then choose **Export Notarized App**.
4. Run `./Scripts/package.sh --notarized-app "/path/to/export/Spool.app"`. The script checks the version, architecture and [stapled notarization ticket](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). It extracts the ZIP, checks the ticket again and runs Gatekeeper against the extracted app.
5. Publish `dist/Spool-macOS-arm64.zip` and copy its line from `dist/SHA256SUMS` into the cross-platform `SHA256SUMS.txt`. Keep the four Windows entries. Keep the Xcode archive and development profile on your Mac.
