# Stage 1: Linux server

The ShopLite order worker running on a Linux server, managed by systemd.

| Path on server | Owner | Mode | File here |
|---|---|---|---|
| `/etc/systemd/system/shoplite-worker.service` | root:root | 644 | `systemd/shoplite-worker.service` |
| `/srv/shoplite/bin/order-worker.sh` | root:shoplite | 750 | `scripts/order-worker.sh` |
| `/srv/shoplite/data/` | shoplite:shoplite | 770 | (runtime data, not in Git) |

Runs as `shoplite`, a system user with no login shell.

## Install
```
sudo useradd --system --shell /usr/sbin/nologin shoplite
sudo install -d -o root -g shoplite -m 755 /srv/shoplite/bin
sudo install -d -o shoplite -g shoplite -m 770 /srv/shoplite/data
sudo install -o root -g shoplite -m 750 scripts/order-worker.sh /srv/shoplite/bin/
sudo install -m 644 systemd/shoplite-worker.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now shoplite-worker
```

## Tested
- Graceful stop saves pending orders (SIGTERM handler).
- `kill -9` -> systemd restarts it after 5s.
- Reboot -> starts on its own.
- Incident drill: broken permissions (203/EXEC). See `docs/postmortems/`.
