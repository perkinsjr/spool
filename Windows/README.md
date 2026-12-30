# Spool for Windows

Search for movies and TV shows, send a download to TorBox, save the files to your PC and watch them offline. The app includes .NET and a LibVLC player with support for MP4, MKV, WebM, AVI and other video formats.

**Spool does not host or own any videos.** Videos come from your device or third-party sources.

## Install or update

| Your Windows PC | Installer | Portable ZIP |
| --- | --- | --- |
| 64-bit Intel or AMD | [Spool-Setup-x64.exe](https://github.com/perkinsjr/spool/releases/latest/download/Spool-Setup-x64.exe) | [Spool-Windows-x64.zip](https://github.com/perkinsjr/spool/releases/latest/download/Spool-Windows-x64.zip) |
| Arm64, including Snapdragon | [Spool-Setup-arm64.exe](https://github.com/perkinsjr/spool/releases/latest/download/Spool-Setup-arm64.exe) | [Spool-Windows-arm64.zip](https://github.com/perkinsjr/spool/releases/latest/download/Spool-Windows-arm64.zip) |

Use Windows 10 22H2 or Windows 11. Find the processor type in **Settings → System → About → System type**. These builds are unsigned, so Windows may show an unknown-publisher warning. Compare the SHA-256 hash against the [published checksums](https://github.com/perkinsjr/spool/releases/latest/download/SHA256SUMS.txt) to verify the file you downloaded.

- **Installer** — Run the installer for your processor, then open Spool from the Start menu. Setup installs to `%LOCALAPPDATA%\Programs\Spool` for the current user and offers Spool in **Open with** for videos and torrents. Your default apps stay the same.
- **Portable** — Extract the entire ZIP to a folder before opening `Spool.exe`. Keep the DLLs and the `libvlc` folder together with the executable. This version runs without an installer. It uses the same Windows profile data as the installed app.
- To update, close Spool first. To uninstall, use **Settings → Apps → Installed apps → Spool**. Uninstalling removes the saved TorBox key from this Windows profile. Your downloaded videos, library and preferences remain on the PC.

## Start watching

1. Choose **TorBox → Connect account** in the lower left. Select **Sign in with TorBox** and approve the displayed code in your browser. Alternatively, choose **Use an API key instead**. Sign in separately on each PC. You can use the same TorBox account as on your Mac.
2. For a download already available on TorBox, open **Downloads → TorBox**. Choose **Save to PC** or **Choose files**. Select the episodes and subtitle files you want, then click **Save to PC**.
3. For something new, press **Ctrl+K**, find a title and choose a season and episode when needed. Filter by quality or TorBox cache status. Click **Download**, review the source and click **Add to TorBox**. With auto-save enabled, Spool saves the matching video when ready. If more than one file matches, choose the files in Downloads.
4. Watch local progress in **Downloads → To PC**. Open **On This PC** to play a completed video. Spool remembers your playback position.

You can also use **Add link** for a magnet, a BitTorrent hash, an HTTPS torrent URL or an HTTP or HTTPS file link. Use **Ctrl+O** or drop a .torrent file or local videos onto the window. Only download media you have permission to use.

To try a public download without TorBox, search for **Big Buck Bunny**, choose the 2008 movie and select **Download** on the W3C source. Choose **Save directly to PC** for the 249 MB MP4. Spool also supports direct downloads of public Internet Archive videos.

## Find new releases and episodes

**Discover** features popular movies and TV shows in Spotlight. The arrows cycle through the current picks. Spool has a small built-in selection for times when the catalogs are unavailable.

- Open **Movies → New releases** or **TV Shows → New releases** for premieres in the last 90 days, newest first. Spool combines Cinemeta’s year and popular listings, removes duplicates and leaves out titles without a known release day.
- Open **TV Shows → Recently aired** for the last 30 days of episodes from shows in those listings. **Latest per show** gives each series one card. Choose **All episodes** to see the rest. Select a card to open the exact season and episode.
- Under **All titles**, combine **All years** with a genre and a sort order. A show’s year is the year the series premiered. **Load more** expands the results. Search by name if a title hasn’t appeared in the loaded pages.

Spool checks the catalog on launch, when you restore the window and every four hours. Click the refresh arrow next to **Updated** to check again. Hover to see the time of the last successful check. If a refresh fails, Spool keeps the previous results and retries automatically. The time reflects the last successful fetch from Cinemeta, which may cache listings. A listing doesn’t guarantee a download is available.

With **Relevance** selected, search puts exact title matches first. If you search for a show, the **TV Shows** section can appear above movies that only share a word in the title. Each source loads independently. Spool retries a stalled search once. If a source still fails, click **Retry** in that section to keep your other results on screen.

## Sort and remove videos

Use the sort menu beside the year picker in **Movies** or **TV Shows**. Choose newest or oldest release, **Title A–Z**, **Title Z–A**, or **Highest rated**. **Popular** restores the catalog order. Each choice applies to all loaded titles, including any you add with **Load more**.

Search results, **Watchlist**, and **On This PC** each remember their own order. Spool uses the premiere date for shows, falls back to the year when needed, and puts unknown dates last. Local sorting keeps episodes in season order.

In **On This PC**, open a show and select a season. Use **Remove → Remove Season 2** to remove the selected season, or **Remove → Remove entire show** to include every season and Specials. You can also right-click the show in the library. To remove one movie or episode, use **Video options → Remove from library**.

Check the title and video count before confirming. The count includes every copy, even if you filtered the library. **Remove only** keeps your files. **Move to Recycle Bin** also removes the video files Spool can verify. If some files are unavailable, the confirmation tells you how many can be moved. Windows may ask before permanently deleting a file it can’t recycle. You can cancel that prompt.

Both choices clear progress and queue entries for the removed videos. If a file move fails, Spool stops and keeps the unfinished entries. Separate subtitles, your Watchlist, and TorBox downloads stay in place.

## Delete from TorBox

In **Downloads → TorBox**, click the trash icon next to a torrent or web download. Check its name and choose **Delete from TorBox**. Finish or cancel any transfers for that item in **To PC** first. **Stop tracking** leaves the download on TorBox.

To automate this, connect your account and enable **Settings → Download folder → Delete from TorBox after download**. The switch starts off for each account on this PC. Turning it on leaves earlier downloads alone.

Spool checks the saved videos on disk and waits for every main video in a pack and all selected transfers to finish. A paused, failed or cancelled transfer keeps the item on TorBox. If cleanup fails, you can retry with the trash icon. Your local copy stays in place.

Both actions permanently remove the whole [torrent](https://api-docs.torbox.app/operations/control_torrent) or [web download](https://api-docs.torbox.app/operations/control_web_download) from your account, including unselected extras and subtitles.

## Play a season on this PC

Open **On This PC** and choose a show. Pick a season and click **Play Season 18** to replace the current queue and play your saved episodes in order. **Queue season** adds the season for later. You can queue more than one season, then click **Play queue**.

- **Play** or **Resume** on an episode plays just that file. Choose **Video options → Play from here** to continue through the rest of the season.
- Choose **Video options → Add to queue** to mix individual episodes and movies. Open **Queue** to start at a specific video.
- Use **Up next** in the player to jump ahead, or press the next button to skip one video. Go back to stop. Your place and remaining queue are saved when you quit.

Spool recognizes names like `Show.S18E02.mkv`, `Show.18x02.mp4` and `Show\Season 18\E02.mp4`. If you have multiple copies of an episode, the season plays it once. The individual files remain available. Spool leaves files in place and skips missing episodes during playback.

## Download a whole season

1. Open a TV show, select a season and click **Download season**. Connect TorBox if prompted.
2. Choose **4K**, **1080p**, **720p** or **480p**. Each quality shows the number of available episodes. Spool skips episodes already saved or in Downloads and lists any missing matches before you confirm.
3. **Cached only** starts on every time. Leave it on to require a [cached TorBox source](https://api-docs.torbox.app/operations/create_torrent) at your chosen quality. Turn it off for this batch to allow uncached sources for gaps. Spool still prefers cached copies and keeps the same quality.
4. Check the episode count and confirm. Leave **Save to this PC when ready** on to queue the matching videos in **Downloads → To PC**. Turn it off to keep the downloads on TorBox for later.

Spool adds a shared season pack once and saves the matching episodes individually. If a file is ambiguous, use **Downloads → TorBox → Choose files**. **Stop** finishes the current request and leaves earlier additions in place. To fill gaps later, open **Download season** again.

## Playback and shortcuts

| Key | Action |
| --- | --- |
| Ctrl+K or Ctrl+F | Search |
| Ctrl+L | Add a link |
| Ctrl+O | Open videos or a torrent |
| Ctrl+1 through Ctrl+6 | Discover, Movies, TV Shows, Watchlist, Downloads, On This PC |
| Ctrl+, | Settings |
| Alt+Left | Back |
| Space | Play or pause |
| Left or Right | Seek 10 seconds |
| Up or Down | Adjust player volume |
| M | Mute or unmute |
| F or double-click | Toggle full screen |
| Esc | Exit full screen, close the player or dismiss a dialog |

Use the speech-bubble control to switch audio tracks or subtitles, turn subtitles off or load a subtitle file. Use the speed control for 0.5× through 2× playback. If you have sound but no picture, enable **Settings → Playback → Use software decoding and video output**, then reopen the video.

## Sign-in and app lock

Upgrading from 1.2.0 keeps your saved login. You can choose how long to stay signed in.

- **Remember me on this PC** starts off for both browser and API-key sign-in. Leave it off to keep the key in the running app only. Closing Spool ends that session. Reconnect to resume TorBox transfers.
- If you opt in, [Windows Data Protection (DPAPI)](https://learn.microsoft.com/en-us/dotnet/standard/security/how-to-use-data-protection) encrypts the key for the current Windows account in `%LOCALAPPDATA%\Spool\TorBox.bin`. Spool never falls back to plaintext. The portable app uses this same per-user location.
- Turn off **Remember me** in **Settings → Security** to remove the saved key without ending your current session. **Disconnect** also signs you out locally and pauses TorBox transfers. If the saved key is unreadable, Settings offers **Remove saved login**. Rotate an exposed key in TorBox.
- On Windows 11, enable **Lock Spool on launch** to require Windows Hello before opening the library, restoring TorBox or starting transfers. Set up a PIN, face or fingerprint under **Windows Settings → Accounts → Sign-in options** first. Changing the lock also requires verification. Cancelling keeps Spool locked. The preference is kept in `%LOCALAPPDATA%\Spool\AppLock` and `HKEY_CURRENT_USER\Software\Spool`. Both store only the lock setting.
- Windows 10 22H2 supports session-only sign-in and DPAPI. The [desktop Windows Hello prompt](https://learn.microsoft.com/en-us/windows/win32/api/userconsentverifierinterop/nf-userconsentverifierinterop-iuserconsentverifierinterop-requestverificationforwindowasync) requires Windows 11. If Hello becomes unavailable after enabling the lock, restore your Windows sign-in options to unlock Spool.
- The app lock guards the Spool interface. A program running as your Windows user may be able to decrypt DPAPI data or change your settings. Downloaded videos and the library file are ordinary local files. Use separate Windows accounts on a shared PC and lock the screen when you step away.

## Transfers and privacy

- The default download folder is **Videos → Spool**. Change it in Settings for future transfers. Spool runs up to two local transfers at a time while open. It resumes interrupted transfers on launch when possible. Paused transfers wait for **Resume**. Cancel removes only the partial file.
- For a failed TorBox download, choose **Downloads → To PC → Check link**. Spool requests a fresh signed link and verifies its file size with a one-byte range request. The job stays paused after verification. Choose **Resume** to save it, or **Retry** to immediately request a new link and start copying.
- A signed URL may contain your login token. The app keeps it in memory and checks every TorBox file URL and redirect against [TorBox’s published CDN domains](https://support.torbox.app/en/articles/13181686-accessing-torbox-with-nextdns). File requests use HTTPS. If a download address is blocked, check your TorBox CDN selection.
- `%LOCALAPPDATA%\Spool\Library.json` contains the watchlist, local paths, queue, download folder and playback positions. The app caches public artwork in the nearby Artwork folder. Preferences, local videos and progress stay on this PC. No Mac login or Mac library is included.
- Searches go to Cinemeta and Internet Archive. Public title and episode IDs go to Torrentio. Images come from MetaHub and Internet Archive. When signed in, TorBox receives torrent hashes for cache checks and sources you submit. Availability varies by source, region and TorBox plan.
- See the [TorBox authentication](https://api-docs.torbox.app/docs/authentication), [torrent](https://api-docs.torbox.app/docs/torrents) and [web download](https://api-docs.torbox.app/docs/web-downloads) documentation and the included [acknowledgements](Spool/Notices/Acknowledgements.txt).

## Build from source

From the Windows source directory, use the .NET 10 SDK, Python 3.10 or newer and NSIS 3.13 with `makensis` on PATH. The dependencies are pinned in the project lock files. The same commands work from PowerShell or a cross-build host with the tools installed. Use `python3` where needed.

```powershell
dotnet run --project Tests -c Release
python build.py
```

The packaging command builds both architectures in a temporary folder, checks native PE architectures and content, generates the per-user installers and portable ZIPs, verifies extracted files against the originals and creates a source ZIP and SHA-256 manifest in the sibling `dist` folder. Use `--arch x64` or `--arch arm64` to build one architecture, or `--portable-only` to skip NSIS.

For a single self-contained app folder without packaging, run the following command.

```powershell
dotnet publish Spool -c Release -r win-x64 --self-contained true -p:RestoreLockedMode=true -o ..\dist\Spool-x64
```

## Verification

The default console tests use local HTTP fixtures. When run on Windows they also test credential encryption and deletion with a temporary profile directory. Run the optional public provider tests with the following commands.

```powershell
dotnet run --project Tests -c Release -- --catalog
dotnet run --project Tests -c Release -- --live
dotnet run --project Tests -c Release -- --cdn
```

The catalog check queries public listings and episode metadata only. The live check uses public listings, a W3C sample video and a TorBox sign-in code left unapproved. The CDN check downloads a public 100 MiB TorBox test file and resumes a half copy, using about 150 MiB of traffic. Neither test uses your account.

On Windows, the `security` smoke check uses a disposable DPAPI credential, a simulated TorBox account and scripted verification outcomes. It checks the lock and sign-in controls without media files or a Windows Hello prompt. Use `cleanup` in place of `security` to test automatic and confirmed deletion with a simulated account and no playback.

```powershell
dotnet run --project Smoke -c Release -r win-x64 -- ..\security-results . security
```

The `search` smoke check switches between queries while requests are in flight, then verifies exact matches and retrying one source. The `discovery` smoke check uses simulated releases to check Spotlight, episode selection, year and genre filters, and recovery from a failed refresh. The `library` smoke check uses a simulated catalog and temporary files. It checks sorting across pages, separate sort preferences, cancellation, season and show removal, playback queue updates, and keeping the files on disk.

The separate `Smoke` project checks the actual windows with a temporary library, audio explicitly disabled and no saved user account. Its `cloud` mode uses a simulated TorBox service. The `series` check selects a TV episode and saves a public W3C trailer without playing it. `all` exercises public browsing, muted video playback and automatic episode changes. Use the [W3C trailer](https://media.w3.org/2010/05/bunny/trailer.mp4) and the [IETF Matroska fixture](https://github.com/ietf-wg-cellar/matroska-test-files/blob/master/test_files/test5.mkv) as `trailer.mp4` and `test5.mkv` in a samples folder.

```powershell
dotnet run --project Smoke -c Release -r win-x64 -- ..\window-results ..\samples all
dotnet run --project Smoke -c Release -r win-x64 -- ..\cloud-results ..\samples cloud
dotnet run --project Smoke -c Release -r win-x64 -- ..\series-results ..\samples series
```

Add `--foreground` to include a visible full-screen check. Audio output stays disabled in the test runner.
