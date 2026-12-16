# 001: Run the order worker as a systemd service

- **Status:** Accepted
- **Date:** 2026-12-15
- **Author:** Mani

## Context
The order worker was started by hand (`./order-worker.sh &` / `nohup`). Problems:
- It died when the terminal closed or the server rebooted.
- Nothing restarted it after a crash. Orders piled up until someone noticed.
- It ran as a personal login user, so a bug could touch that user's files.
- Logs went to `nohup.out` with no rotation or timestamps from the system.
- On shutdown it could be killed without a chance to save pending orders.

## Decision
Run it as a systemd unit, `/etc/systemd/system/shoplite-worker.service`:

```
[Unit]
Description=Shoplite order worker
After=network.target

[Service]
User=shoplite
ExecStart=/srv/shoplite/bin/order-worker.sh
Restart=on-failure
RestartSec=5
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
```

Least-privilege layout:

| Path | Owner | Mode | Why |
|------|-------|------|-----|
| `/srv/shoplite/bin` | root:shoplite | 755 | Worker can run code but not change it |
| `/srv/shoplite/bin/order-worker.sh` | root:shoplite | 750 | Group can read+execute, others nothing |
| `/srv/shoplite/data` | shoplite:shoplite | 770 | Worker can create and update its files |

`shoplite` is a system user (uid 997) with a `nologin` shell, so nobody can log in as it.

## Alternatives considered
- **nohup / screen / tmux:** no restart on crash, no start on boot.
- **cron `@reboot`:** starts at boot but does not supervise or restart.
- **supervisord:** works, but adds a dependency; systemd is already on every server.
- **Containers:** planned for the Docker checkpoint; this unit will then be replaced.

## Consequences
**Good**
- Starts on boot, restarts 5s after a crash, survives logout.
- Graceful stop: SIGTERM, up to 30s to save pending orders, then SIGKILL.
- Logs in the journal: `journalctl -u shoplite-worker`.
- Runs with only the permissions it needs.

**Trade-offs**
- `Restart=on-failure` does not restart after a clean exit (code 0) or a manual `systemctl stop`.
- Pending orders are still kept in memory/a local file. A durable queue (SQS) is needed later.
- Permissions are now load-bearing: a wrong chmod stops the service (see postmortem 2026-12-15).

## Verification (2026-12-15)
- `systemctl status`: active (running), User shoplite, enabled.
- Graceful stop logged "got SIGTERM, saving 3 pending orders" and wrote `queue.txt`.
- `kill -9` on the main PID: systemd restarted it after 5 seconds.
- `wsl --shutdown` and reboot: the service came back on its own.
