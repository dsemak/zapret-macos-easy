# zapret-macos-easy

DPI bypass for YouTube and Discord on macOS. Same idea as [Flowseal/zapret-discord-youtube](https://github.com/Flowseal/zapret-discord-youtube) on Windows: strategies, a `service` menu, autostart, domain lists, hosts, diagnostics.

There is no WinDivert on Mac, so there are two engines to choose from:

| | `tpws` (default) | `utunws` |
|---|---|---|
| How it works | local SOCKS proxy + PAC, only domains from `lists/` go through it | changes outgoing packets, no proxy |
| TCP (sites, Discord chat) | yes | yes |
| UDP (QUIC, Discord voice) | no | yes |
| Fake packets, as in Windows strategies | no | yes |
| QUIC in the browser | off | **on** |
| Autostart | at login | at boot |

Try `utunws` if you need Discord voice or `tpws` does not open YouTube. More in [Engines](#engines).

> [!IMPORTANT]
> There are no prebuilt binaries in the repo. The engine is built from source on first run, so Xcode Command Line Tools are required.

---

## Quick start

1. Configure DNS in the browser (see [Browsers](#browsers)): without working DNS the rest is often pointless.
2. Download and unpack the [latest release](https://github.com/dsemak/zapret-macos-easy/releases/latest) or clone the project.
3. In Terminal:

```bash
cd /path/to/zapret-macos-easy
xattr -cr .
chmod +x Install.command service.command general*.command utils/*.sh
./service.command
```

4. Choose the language, **En** or **Ru** (asked once).
5. To use `utunws`, choose **Engine** (item 20). For `tpws` skip this step.
6. Choose **Start** (item 4) and check YouTube and Discord.
7. If something does not open:
   - `tpws`: **Find Working Strategy** (item 18)
   - `utunws`: **Find YouTube Technique** (item 21) for YouTube, **Switch Strategy** (item 6) for the rest
8. When it works, choose **Install Service** (item 1) for autostart.

Later you can open `service.command` from Finder. `Install.command` does the autostart step alone.

---

## Browsers

**With `utunws`** set up only DNS. Skip everything about the proxy and leave QUIC / HTTP/3 on: some providers let YouTube video through only over QUIC. If you turned it off for `tpws` before, turn it back on.

**With `tpws`** the script enables a system PAC (`http://127.0.0.1:9877/zapret.pac`). Safari, Chrome, Edge, Yandex Browser, and other Chromium browsers usually pick it up. Firefox is separate — it has its own proxy logic.

**Secure DNS (DoH)** is worth enabling almost everywhere. Cloudflare (`1.1.1.1`) is blocked by some ISPs — then use Google: `https://dns.google/dns-query`.

**QUIC / HTTP/3** (`tpws` only) bypasses SOCKS because it is UDP. The project enables **QUIC Block** via PF by default. If the block did not apply (no PF rights, odd Wi‑Fi, etc.) — disable QUIC in the browser manually.

### Safari

Safari has no separate Secure DNS — it uses system DNS.

Simplest option on Sonoma/Sequoia:

1. Download a DoH `.mobileconfig` from a provider (Google / Quad9 / NextDNS — whichever is not blocked for you).
2. Double-click the file → **System Settings → Privacy & Security → Profiles** → Install.
3. Restart Safari.

Plain DNS without encryption: **System Settings → Network → your Wi‑Fi → Details → DNS** and set e.g. `8.8.8.8` / `8.8.4.4`.

Proxy (`tpws`): Safari uses system Auto Proxy — after **Start** you do not need to enable anything else.

QUIC cannot be turned off in Safari stock UI. If YouTube still “floats” over HTTP/3 — keep **QUIC Block=1** in the menu or switch to Chrome/Firefox.

### Google Chrome

**DNS:**

1. `chrome://settings/security`
2. Enable **Use secure DNS**
3. Pick a provider or Custom → `https://dns.google/dns-query`

**Proxy:** Chrome uses the system PAC. After starting zapret, do not change proxy settings by hand.

**If QUIC Block did not help:**

1. `chrome://flags/#enable-quic`
2. **Experimental QUIC protocol** → Disabled
3. Restart Chrome

### Yandex Browser

Same family as Chrome.

**DNS:** Settings → **System** (or search for “DNS” / “secure DNS”) → enable protected DNS, set Google or your URL.

**Proxy:** system, same as Chrome.

**QUIC:** `browser://flags/#enable-quic` → Disabled → restart.

### Mozilla Firefox

Two important pieces: DoH and proxy.

**DNS:**

1. Settings → **Privacy & Security**
2. Scroll to **DNS over HTTPS**
3. Mode “Increased protection” or “Max protection”
4. Provider — Custom / your URL: `https://dns.google/dns-query`  
   (Cloudflare by default — only if it actually works for you)

**Proxy** (without this Firefox may ignore the system PAC):

1. Settings → General → **Network Settings** → Settings…
2. Choose **Use system proxy settings**
3. If sites still fail (SOCKS bug on macOS):  
   `about:config` → `network.proxy.default_pac_script_socks_version` = `5`

Alternative without system PAC — manual SOCKS:

- Type: Manual  
- SOCKS Host: `127.0.0.1`, port `9876`, SOCKS v5  
- Enable “Proxy DNS when using SOCKS v5” (`network.proxy.socks_remote_dns` = `true`)

**QUIC:**

1. `about:config`
2. `network.http.http3.enable` → `false`
3. Restart Firefox

### Microsoft Edge

Same as Chrome:

- DNS: `edge://settings/privacy` → Security → **Use secure DNS** → Google or custom URL
- Proxy: system
- QUIC: `edge://flags/#enable-quic` → Disabled

### Opera / Brave / Vivaldi and other Chromium

Same pattern:

| | DNS | QUIC |
|---|-----|------|
| Opera | Settings → Privacy → Secure DNS | `opera://flags/#enable-quic` |
| Brave | Settings → Privacy and security → Secure DNS | `brave://flags/#enable-quic` |
| Vivaldi | Settings → Privacy → Use secure DNS | `vivaldi://flags/#enable-quic` |

Proxy is system.

### Discord (app, not browser)

With `utunws` the app needs no settings, voice included.

With `tpws` the app usually follows the system proxy in **pac** mode, as Discord in the browser does. Voice does not work: it needs UDP. If text or images fail to load with `PROXY_MODE=off`, switch back to **pac**.

### Quick check that the browser is “in the loop”

1. Start a strategy (**Start**).
2. Open YouTube in the target browser, try a video.
3. Open Discord (web or app) — chat/servers.
4. If it fails — switch strategy (ALT → ALT2 → …) before touching DNS.
5. Suspect DNS if domains “do not resolve” or an ISP stub page opens. Change DoH and restart the browser.
6. If video buffers oddly / ERR_QUIC / everything flickers — with `tpws` check QUIC Block or disable HTTP/3 manually, with `utunws` make sure HTTP/3 is on.

---

## Files

- **service.command** — menu like `service.bat`: service, proxy, lists, diagnostics
- **general\*.command** — start a specific strategy
- **config.conf** — engine, port, PAC/SOCKS, QUIC, ipset
- **lists/** — domains and IPs (Flowseal-style format)
- **utils/strategies.conf** — `tpws` flags per strategy
- **utils/utunws-youtube.txt** — extra YouTube techniques for `utunws`

### service.command menu

- **Install / Remove Service** — autostart. Remove also stops the engine and turns the proxy off
- **Start / Stop** — the service stays installed: `utunws` stays stopped until a reboot, `tpws` may come back at once, so use Remove Service for it
- **Switch Strategy** — strategies of the chosen engine
- **System Proxy** (`tpws`) — `pac` (usually what you want) / `socks` (all traffic into tpws) / `off` (proxy only by hand in the browser: `127.0.0.1:9876`)
- **QUIC Block** (`tpws`) — drop UDP/443 to YouTube/Discord via PF
- **IPSet Filter** — what else to bypass besides the domain lists: `none` / `loaded` (IPs from `ipset-all.txt`) / `any` (everything not excluded). With `tpws` it matters mostly in `socks` mode: PAC only sends listed domains to it
- **Language** — English (En) or Russian (Ru)
- **Update IPSet / Hosts / Hostlists** — fresher files from Flowseal
- **Rebuild** — build the chosen engine again
- **Run Diagnostics / Tests** — checks and Discord cache cleanup
- **Find Working Strategy** (`tpws`) — tries every strategy on a spare port and suggests the best one. With `utunws` it is **Compare Strategies**
- **TCP 16-20 KB Freeze Test** — hosts where the provider lets the connection open and then freezes it. Host list: [dpi-checkers](https://github.com/hyperion-cs/dpi-checkers)
- **Engine** — switch between `tpws` and `utunws`
- **Find YouTube Technique** (`utunws`) — separate techniques for YouTube pages and video, about two minutes

From the terminal:

```bash
./service.command start
./service.command stop
./service.command status
./service.command install
./service.command remove
./service.command engine utunws    # or tpws
./service.command strategy
./service.command youtube
./service.command diagnostics
./service.command tests
./service.command find
./service.command dpi
./service.command language
```

---

## Engines

Switch in the menu (item 20) or with `./service.command engine utunws`. The new engine takes over autostart. `tpws` and its proxy are turned off only after `utunws` has started. To compare both on your network, run `./utils/compare-engines.sh`.

### tpws

From [bol-van/zapret](https://github.com/bol-van/zapret), in SOCKS mode: its transparent PF mode is broken on macOS 14.5+.

Its strategies are not copies of the Windows ones: there are no fake packets, only split, OOB, disorder and tlsrec. Start with `general`. If it fails, try ALT, then ALT6–ALT8 (tlsrec), then SIMPLE. The order differs by provider, **Find Working Strategy** checks them all.

### utunws

The zapret2 engine with a macOS layer: PF routes outgoing traffic into a `utun` interface, the engine changes the packets and sends them out through BPF. Strategies are ports of the Windows ones.

- The service starts before login, from a copy in `/Library/Application Support/zapret-macos-easy-utunws` that only root can change
- TCP segmentation offload is off while it works and comes back on stop
- IPv4 only; traffic that goes through a VPN interface is left alone
- Engine and strategies: [bropines/zapret-mac-discord-youtube](https://github.com/bropines/zapret-mac-discord-youtube) (MIT), based on [zapret2](https://github.com/bol-van/zapret2) and Flowseal. The commit is pinned

`general*.command` files start the strategy with the same name in the chosen engine. FAKE, HOST, SIMPLE and TLSREC exist only in `tpws`, SIMPLE FAKE in both.

---

## Custom domains

- `lists/list-general-user.txt` — add
- `lists/list-exclude-user.txt` — exclude
- `lists/list-google-mac.txt` — extra Google domains (login, avatars) that Flowseal does not have; list updates do not touch it
- `lists/ipset-all.txt` / `ipset-exclude-user.txt` — IPs (if IPSet = `loaded`)

`*-user.txt` files appear after the first run. After edits choose **Start** again: both engines read the lists at start.

---

## If the internet “disappears” after start

With `tpws`: most likely **socks** mode is on — then everything goes through tpws. Switch back to **pac** or **off**.

With `utunws`: choose **Stop**, then run `./service.command status` and **Run Diagnostics**.

---

## How this differs from Windows

| Windows (Flowseal) | macOS (this project) |
|--------------------|----------------------|
| winws + WinDivert | `tpws` + SOCKS, or `utunws` + PF |
| UDP: Discord voice, QUIC | `utunws` |
| games | no |
| services.msc | LaunchAgent (`tpws`), LaunchDaemon (`utunws`) |
| fake TLS/QUIC | `utunws` |

---

## Requirements

- macOS 12+
- Xcode Command Line Tools
- admin rights for the proxy, `/etc/hosts`, PF and the `utunws` service

## License

MIT. Domain lists from Flowseal; engines from bol-van/zapret and bropines/zapret-mac-discord-youtube.
