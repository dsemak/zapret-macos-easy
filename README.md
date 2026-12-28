# zapret-macos-easy

DPI bypass for YouTube and Discord on macOS. Same idea as [Flowseal/zapret-discord-youtube](https://github.com/Flowseal/zapret-discord-youtube) on Windows: strategies, a `service` menu, autostart, domain lists, hosts, diagnostics.

There is no WinDivert on Mac, so the engine is different — [bol-van/zapret](https://github.com/bol-van/zapret), the **`tpws`** binary in SOCKS mode. Windows strategies with `--dpi-desync=fake,multisplit` and `.bin` fakes do not port here.

> [!CAUTION]
> Discord voice needs UDP, and the default engine `tpws` only handles TCP. For voice, switch to [`utunws`](#engines-tpws-and-utunws) or use a VPN.

> [!IMPORTANT]
> There are no prebuilt binaries in the repo. On first run the script clones `bol-van/zapret` and builds `tpws` (`make mac`). Xcode Command Line Tools are required.

On macOS 14.5+ (Sonoma and newer) zapret’s transparent PF mode is broken, so this project defaults to **SOCKS + PAC**: only domains from `lists/` go through the proxy; everything else goes direct.

---

## Quick start

1. Configure DNS in the browser (see below) — without working DNS the rest is often pointless.
2. Download/clone the project and unpack it.
3. In Terminal:

```bash
cd /path/to/zapret-macos-easy
xattr -cr .
chmod +x Install.command service.command general*.command utils/*.sh
./service.command
```

Or double-click `service.command` in Finder. For login autostart in one step, use `Install.command`.

4. On first launch, choose language **En** or **Ru** (saved for later runs).
5. Choose **Start** (or run `general.command` directly).
6. If YouTube/Discord still fail — run **Find Working Strategy** from the menu, or try `general (ALT).command`, `general (ALT2).command`, and so on until a strategy works.
7. When it works: `service.command` → **Install Service** (autostart at login).

---

## Browsers

The script enables a system PAC (`http://127.0.0.1:9877/zapret.pac`). Safari, Chrome, Edge, Yandex Browser, and other Chromium browsers usually pick it up. Firefox is separate — it has its own proxy logic.

**Secure DNS (DoH)** is worth enabling almost everywhere. Cloudflare (`1.1.1.1`) is blocked by some ISPs — then use Google: `https://dns.google/dns-query`.

**QUIC / HTTP/3** bypasses SOCKS (it is UDP). The project enables **QUIC Block** via PF by default. If the block did not apply (no PF rights, odd Wi‑Fi, etc.) — disable QUIC in the browser manually.

### Safari

Safari has no separate Secure DNS — it uses system DNS.

Simplest option on Sonoma/Sequoia:

1. Download a DoH `.mobileconfig` from a provider (Google / Quad9 / NextDNS — whichever is not blocked for you).
2. Double-click the file → **System Settings → Privacy & Security → Profiles** → Install.
3. Restart Safari.

Plain DNS without encryption: **System Settings → Network → your Wi‑Fi → Details → DNS** and set e.g. `8.8.8.8` / `8.8.4.4`.

Proxy: Safari uses system Auto Proxy — after **Start** you do not need to enable anything else.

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

Discord web in the browser uses the same PAC as YouTube.

The desktop app on macOS usually follows the system proxy in **pac** mode. Voice still will not work (UDP) — that is a `tpws` limit, not a browser issue.

If text/images fail to load with `PROXY_MODE=off` — either switch back to **pac**, or set SOCKS `127.0.0.1:9876` via a third-party proxy helper (Discord has no proper proxy UI).

### Quick check that the browser is “in the loop”

1. Start a strategy (**Start**).
2. Open YouTube in the target browser, try a video.
3. Open Discord (web or app) — chat/servers.
4. If it fails — switch strategy (ALT → ALT2 → …) before touching DNS.
5. Suspect DNS if domains “do not resolve” or an ISP stub page opens. Change DoH and restart the browser.
6. If video buffers oddly / ERR_QUIC / everything flickers — check QUIC Block or disable HTTP/3 manually.

---

## Files

- **service.command** — menu like `service.bat`: service, proxy, lists, diagnostics
- **general\*.command** — start a specific strategy
- **config.conf** — port, PAC/SOCKS, QUIC, ipset
- **lists/** — domains and IPs (Flowseal-style format)
- **utils/strategies.conf** — tpws flags per strategy

### service.command menu

- **Install Service** — LaunchAgent (autostart at login)
- **Remove Service** — unload agent, disable proxy, clear PF anchor
- **Start / Stop** — without autostart
- **Switch Strategy** — change tpws strategy
- **System Proxy** — `pac` (usually what you want) / `socks` (all traffic into tpws) / `off` (proxy only by hand in the browser: `127.0.0.1:9876`)
- **QUIC Block** — drop UDP/443 to YouTube/Discord via PF
- **IPSet Filter** — what else to bypass besides the domain lists: `none` / `loaded` (IPs from `ipset-all.txt`) / `any` (everything not excluded). Matters mostly in `socks` mode: PAC only sends listed domains to tpws
- **Language** — English (En) or Russian (Ru); stored in `state.conf`
- **Update IPSet / Hosts / Hostlists** — fresher files from Flowseal
- **Rebuild tpws** — rebuild from `bol-van/zapret`
- **Run Diagnostics / Tests** — checks and Discord cache cleanup
- **Find Working Strategy** — tries every strategy on a spare port and suggests the best one
- **Engine** — `tpws` or `utunws`, see below
- **Find YouTube Technique** — for `utunws`
- **TCP 16-20 KB Freeze Test** — shows hosts where the provider lets the connection open and then freezes it. Host list: [dpi-checkers](https://github.com/hyperion-cs/dpi-checkers)

From the terminal:

```bash
./service.command start
./service.command stop
./service.command status
./service.command install
./service.command remove
./service.command diagnostics
./service.command tests
./service.command find
./service.command dpi
./service.command language
```

---

## Engines: tpws and utunws

`tpws` is the default. It is a proxy: it cannot send fake packets and does not handle UDP.

`utunws` is the zapret2 engine with a macOS layer: PF routes outgoing traffic into a `utun` interface, the engine changes the packets and sends them out through BPF. It needs no proxy and also handles QUIC and Discord voice.

Switch in the menu (item 20) or in the terminal:

```bash
./service.command engine utunws    # or tpws
./service.command youtube          # if YouTube does not open: finds separate techniques for it
./utils/compare-engines.sh         # tpws against utunws on your network
```

Start, Stop, Install Service, Switch Strategy and IPSet Filter work for the chosen engine. When you switch, the new engine takes over autostart, and `tpws` with its proxy is turned off only after `utunws` has started.

With `utunws`:

- **Keep HTTP/3 (QUIC) on in the browser**: some providers block YouTube video servers over TCP so that only QUIC gets through. The advice above to turn QUIC off is for `tpws`
- Autostart is a LaunchDaemon: it starts at boot, before login, from a copy in `/Library/Application Support/zapret-macos-easy-utunws` that only root can change. After editing lists, press Start to update the copy
- TCP segmentation offload is off while it works and comes back on stop
- IPv4 only; traffic that goes through a VPN interface is left alone
- Built from source on first run, the commit is pinned
- Engine and strategies: [bropines/zapret-mac-discord-youtube](https://github.com/bropines/zapret-mac-discord-youtube) (MIT), based on [zapret2](https://github.com/bol-van/zapret2) and [Flowseal](https://github.com/Flowseal/zapret-discord-youtube)

---

## Strategies

These are not copies of Windows strategies, but techniques for **tpws**. `--oob` and `--disorder` together are not allowed on macOS.

Start with `general`. If it fails — ALT, then ALT6–ALT8 (tlsrec), then SIMPLE. Order differs by ISP: some get ALT2 immediately, others only tlsrec.

---

## Custom domains

- `lists/list-general-user.txt` — add
- `lists/list-exclude-user.txt` — exclude
- `lists/list-google-mac.txt` — extra Google domains (login, avatars) that Flowseal does not have; list updates do not touch it
- `lists/ipset-all.txt` / `ipset-exclude-user.txt` — IPs (if IPSet = `loaded`)

`*-user.txt` files appear after the first run. After edits: Stop → Start so PAC is rebuilt.

---

## If the internet “disappears” after start

Most likely **socks** mode is on — then everything goes through tpws. Switch back to **pac** or **off**.

YouTube over HTTP/3 bypasses SOCKS. Keep **QUIC Block=1** or disable QUIC in the browser (see above).

---

## How this differs from Windows

| Windows (Flowseal) | macOS (this project) |
|--------------------|----------------------|
| winws + WinDivert | tpws + SOCKS, or utunws + PF |
| UDP Discord / games | Discord and QUIC with utunws |
| services.msc | LaunchAgent / LaunchDaemon |
| fake TLS/QUIC `.bin` | split / oob / disorder / tlsrec |

zapret2 is not officially supported on macOS.

---

## Requirements

- macOS 12+
- Xcode Command Line Tools
- admin rights for proxy, `/etc/hosts`, and PF

## License

MIT. Domain lists from Flowseal; engine from bol-van/zapret.
