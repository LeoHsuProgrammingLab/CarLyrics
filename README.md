# CarLyrics — Real-Time 2-Line Spotify Karaoke Lyrics on CarPlay (Free Apple ID)

`CarLyrics` displays **live, 2-line synced karaoke lyrics** for your currently playing Spotify songs right on your **CarPlay Dashboard** (iOS 26 / iOS 27+)—even when Spotify itself doesn't have lyrics for the song—and builds cleanly with a **Free Apple ID (Personal Team, 7-day weekly re-sign)** with **zero restricted CarPlay entitlements**.

---

## How It Works

1. **Bypasses Apple's CarPlay Entitlement Wall Legitimately (iOS 26+):**
   - Full standalone CarPlay apps (`CPTemplateApplicationScene`) require Apple's restricted `com.apple.developer.carplay-audio` approval and a $99/yr developer program membership.
   - Starting in **iOS 26**, CarPlay natively mirrors active **Live Activities** (`ActivityKit` with `.supplementalActivityFamilies([.small, .medium])`) onto the **CarPlay Dashboard** alongside Maps & Now Playing, and supports `.systemSmall` **CarPlay Widgets**—both work on real CarPlay hardware with a free Personal Team!
2. **Stays Alive Across Full Road Trips:**
   - Plays an in-memory synthesized zero-sample PCM buffer via `AVAudioSession` (`.playback` + `.mixWithOthers`) so iOS never suspends background playback tracking and never interrupts or ducks Spotify audio.
   - Uses a **single persistent Live Activity** whose `ContentState` updates across consecutive song changes (avoiding iOS's restriction against starting new Live Activities from the background) and deduplicates updates to only fire when the active lyric line changes.
3. **Multi-Source Lyrics Fallback + Custom Tap-to-Sync:**
   - **0. Local Custom / Offline Disk Cache** (0 ms load in tunnels/dead zones; preserves per-song `±0.25s` offset adjustments)
   - **1. LRCLIB** (`lrclib.net` — open global & indie time-synced `.lrc` database)
   - **2. NetEase Cloud Music (網易雲音樂)** (massive C-Pop, J-Pop, Anime, cover, and translation `.lrc` catalog — auto-converted to Traditional Chinese)
   - **3. QQ Music (QQ音樂)** (Mandarin, Cantonese, K-Pop, and regional releases with Base64 + HTML-entity decoding — auto-converted to Traditional Chinese)
   - **4. Built-in Custom Editor & Live Tap-to-Sync Maker** (paste raw lyrics or tap timestamps live if no online database has the track)

---

## 1. Spotify Free Developer Setup (2 Minutes, No Server Needed)

1. Go to [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and log in with your Spotify account.
2. Click **Create App**:
   - **App name:** `CarLyrics`
   - **Redirect URIs:** `carlyrics://callback` *(must match character-for-character)*
   - **APIs used:** Check **Web API**
3. Save and copy your **Client ID** (no Client Secret is needed—the app uses OAuth 2.0 PKCE).
4. *(Optional)* Pre-bake your Bundle ID & Spotify Client ID before opening Xcode:
   ```bash
   chmod +x scripts/configure.sh
   ./scripts/configure.sh com.yourname.carlyrics YOUR_SPOTIFY_CLIENT_ID
   ```
   *(You can also paste or change your Client ID anytime directly inside the iPhone app's **Settings** screen.)*

---

## 2. Build & Install on Your iPhone (Free Apple ID)

1. Install **Xcode** from the Mac App Store (or Apple Developer Downloads) and open `CarLyrics.xcodeproj`.
2. In Xcode, click `CarLyrics` in the left project navigator and select **Signing & Capabilities**:
   - Select the **`CarLyrics`** target -> choose your **Personal Team** (`Your Name (Personal Team)`). If Xcode says the bundle identifier is taken, change `com.leohsuith.carlyrics` to a unique string (e.g. `com.youruniquehandle.carlyrics`).
   - Select the **`CarLyricsWidgets`** target -> choose the same **Personal Team** and make sure its Bundle Identifier is `<your-app-bundle-id>.widgets`.
3. Plug your iPhone into your Mac, select your iPhone in Xcode's top device bar, and press **`Cmd + R`**.
4. **First-time Free Apple ID trust on iPhone:**
   - Open **Settings > Privacy & Security > Developer Mode** -> turn **ON** (if not already enabled).
   - Open **Settings > General > VPN & Device Management** -> tap your Apple ID under *Developer App* -> tap **Trust**.

---

## 3. Using It on CarPlay + Hands-Free Auto-Start

1. **Quick Test Without Spotify First:**
   - Open **CarLyrics** on your iPhone and tap **Test Demo on CarPlay**.
   - Connect to your car's CarPlay screen and open the **CarPlay Dashboard** (the split-screen view with Maps + Now Playing)—you'll see the **2-line Karaoke Live Activity** updating line by line!
2. **Connect Spotify:**
   - Tap the **Gear** icon in CarLyrics -> paste your Spotify **Client ID** -> tap **Connect Spotify Account**.
   - Tap **Start CarPlay Drive Mode** before locking your iPhone.
3. **Optional Hands-Free Automation (Recommended!):**
   - Open Apple's built-in **Shortcuts** app on your iPhone -> **Automation** tab -> tap **`+`** -> choose **CarPlay**.
   - Select **Connects** + **Run Immediately** -> New Blank Automation -> add action **Open URLs** -> enter:
     ```text
     carlyrics://start
     ```
   - *(Optional)* Create a second automation for **CarPlay Disconnects** -> **Open URLs** -> `carlyrics://stop`.
   - Now Drive Mode and your CarPlay Live Activity launch automatically every time you start your car!
4. **Optional CarPlay Widget Tile:**
   - On iPhone, go to **Settings > General > CarPlay > [Your Car] > Widgets** -> add **CarLyrics**.

---

## 4. Effortless Weekly Refresh (Free 7-Day Provisioning)

With a Free Apple ID, sideloaded apps expire every 7 days. Two easy ways to refresh in < 30 seconds (all cached lyrics, offsets, and your Spotify login stay intact as long as you don't delete the app first):

- **Option A — Wireless Xcode Re-Run:** In Xcode (`Window > Devices and Simulators`), check **Connect via network** for your iPhone once. Every week while on home Wi-Fi, just open `CarLyrics.xcodeproj` and press **`Cmd + R`**—no cable needed.
- **Option B — Automatic On-Device Refresh with SideStore:** Archive/export the `.ipa` once and install via [SideStore](https://sidestore.io), which refreshes your 7-day Personal Team signature right on your iPhone over Wi-Fi without opening your Mac.
