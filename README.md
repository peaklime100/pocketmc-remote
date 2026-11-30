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
