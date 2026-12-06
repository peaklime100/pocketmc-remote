# PocketMC persistent links

Permanent GitHub Pages entry point for the PocketMC remote dashboard and
BlueMap:

- Landing: <https://peaklime100.github.io/pocketmc-remote/>
- Dashboard: <https://peaklime100.github.io/pocketmc-remote/dashboard.html>
- BlueMap: <https://peaklime100.github.io/pocketmc-remote/bluemap.html>

`dashboard.html` and `bluemap.html` read `links.json` and redirect to the
current Cloudflare tunnel. The addresses above stay the same when tunnels
restart.

## Updating

```bash
/home/peak/pocketmc-pages/publish.sh
```

The script reads:

- `~/.config/PocketMC/remote-url.txt`
- `~/.config/PocketMC/bluemap-url.txt`

It rewrites `links.json`, commits only when the URLs changed, and pushes to the
repository. The dashboard calls it automatically after a tunnel starts, and
`pocketmc-watchdog.sh` re-checks it whenever either URL changes.

## Boot automation

`sync.sh` is the boot-safe updater. It waits for the network, starts the
dashboard tunnel if it is missing, refreshes both URL files from the
cloudflared logs, and publishes `links.json`. It also checks that each public
URL actually answers and restarts an expired quick tunnel (with a 30-minute
cooldown). A shared `/tmp/pocketmc-tunnel.lockdir` lock stops the watchdog and
this script from starting duplicate tunnels.

It is installed in three places:

```text
~/.local/bin/pocketmc-pages-sync.sh      -> symlink to sync.sh
~/.config/autostart/pocketmc-pages-sync.desktop
crontab: @reboot sleep 30 && .../pocketmc-pages-sync.sh
crontab: */15 * * * * .../pocketmc-pages-sync.sh
```

Run it manually any time:

```bash
/home/peak/.local/bin/pocketmc-pages-sync.sh
tail -f ~/.config/PocketMC/pages-sync.log
```

`pocketmc-watchdog.sh` also starts the dashboard tunnel (port 8091) when the
dashboard is up but the tunnel is missing, so a reboot no longer leaves the
GitHub Pages links pointing at a dead URL.
