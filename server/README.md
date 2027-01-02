# Lindero's sync service

Keeps one locked copy of your workspaces, so Lindero on the iPad and the Edge extension on your PCs stay the same. It only needs Docker, or Python 3.11 and later.

**What it can see:** when your devices connect and how big the copy is. Names, addresses and everything else are locked on your devices with a key that never reaches the server.

## Start it

```bash
mkdir -p lindero-sync/data && cd lindero-sync
# put compose.yml and server.py from this folder here
docker compose up -d
curl http://localhost:8790/health     # {"lindero": 1}
```

If your user and group aren't 1000, set `PUID` and `PGID` in a `.env` file next to `compose.yml`. They need to own the `data` folder.

Keep it on your own network, or reach it through something like Tailscale. Don't forward its port on your router.

## Connect your devices

1. **PC:** open the extension in Edge, type the server's address under "This is my first device", such as `http://192.168.1.10:8790`. Add a second address after a space if you have one for when you're away.
2. In each workspace, open the extension and choose which workspace the window is.
3. **Copy the sync code** and save it in your password manager. Whoever has it can read and change your tabs.
4. **iPad:** Settings → Sync, paste the code.

The server accepts one sync code. More people can use it with a higher `LINDERO_ACCOUNTS`.

## Good to know

- Older copies are in `data/<account>/history`: the last 30 changes, and one per day for 30 days. To go back, stop the service, put one in place of `doc.json` and give it a higher `version` number than the newest.
- To start over with a new code, disconnect every device, stop the service, delete what's in `data` and start it again.
- Logins, history, favorites and private tabs are never synced.
