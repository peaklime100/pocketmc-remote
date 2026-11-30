# PocketMC persistent links

GitHub Pages landing and redirect pages for the PocketMC remote dashboard and
BlueMap.

- `/` — permanent landing page with current links
- `/dashboard.html` — redirects to the current dashboard tunnel
- `/bluemap.html` — redirects to the current BlueMap tunnel
- `links.json` — current destinations, rewritten by `publish.sh`

## Updating

```bash
/home/peak/pocketmc-pages/publish.sh
```

The script reads:

- `~/.config/PocketMC/remote-url.txt`
- `~/.config/PocketMC/bluemap-url.txt`

It rewrites `links.json`, commits only when the URLs changed, and pushes to the
repository. The dashboard calls it automatically after a tunnel starts.
