# Interview notes (ShopLite)

Answer pattern: **short answer, then "In ShopLite I..." story, then the why.**

---

## Q: A process is stuck or eating CPU. What do you do?
1. **Identify before acting.** `top` / `ps aux --sort=-%cpu | head`, then
   `pgrep -a <name>`. What is it, who owns it, since when (`TIME+`), is it
   managed by systemd (`systemctl status <unit>`)? Check its logs.
2. **If it's a service, use the service manager:** `systemctl restart/stop <unit>`,
   not a raw kill (otherwise systemd may just start it again).
3. **Ask it to stop nicely:** `kill <PID>` (SIGTERM). It can save work and clean up.
4. **Verify:** wait a few seconds, `ps -p <PID>`. Still there?
5. **Last resort:** `kill -9 <PID>` (SIGKILL). It can't be caught, so no cleanup
   and possible data loss.
6. **Verify again and find the root cause** (logs, recent deploys). Killing is
   only mitigation.

*In ShopLite:* I stopped a runaway worker with TERM, checked it was gone, and only
then would have used -9. With `kill -9` the worker logged no shutdown line, which is
how you can tell from logs that a process was killed rather than stopped.

---

## Q: What exactly happens on `systemctl stop`?
- systemd runs `ExecStop=` if defined, otherwise sends **SIGTERM** to the main
  process (and the rest of its cgroup).
- It waits up to **`TimeoutStopSec`** (default 90s) for it to exit.
- If it is still running, it sends **SIGKILL**.
- So it is **not** `kill -9`. It is "TERM, grace period, then KILL".
- A manual stop is not a failure, so `Restart=on-failure` does not restart it.
- Same idea in Kubernetes: SIGTERM, `terminationGracePeriodSeconds`, then SIGKILL.

*In ShopLite:* `systemctl stop shoplite-worker` logged "got SIGTERM, saving 3
pending orders" and wrote `queue.txt`. With `kill -9` there was no such line,
and systemd restarted it after 5 seconds because that counts as a failure.

---

## Q: Why run an app with systemd instead of `nohup ... &`?
| | nohup / & | systemd |
|---|---|---|
| Survives logout | Yes (nohup) | Yes |
| Starts on boot | No | Yes (`enable`, `WantedBy=multi-user.target`) |
| Restarts on crash | No | Yes (`Restart=on-failure`, `RestartSec`) |
| Runs as a dedicated user | Runs as you | `User=shoplite` |
| Graceful stop | Whatever kill you send | TERM, `TimeoutStopSec`, then KILL |
| Logs | `nohup.out` | `journalctl -u <unit>` |
| Status / health | `ps` and guessing | `systemctl status`, exit codes, restart count |

*In ShopLite:* I moved the order worker from a background job to a systemd unit
running as a nologin service user. I proved it with a graceful stop, a `kill -9`
(restarted in 5s), and a full reboot (came back on its own).

---

## Q: The service won't start: `status=203/EXEC`. What does it mean?
systemd could not execute the `ExecStart` program at all: missing execute bit,
wrong path, bad shebang, or the service user can't reach the file (a parent
folder without `x`). Check `ls -l` on the file **and** its parent folders, as the
service user: `sudo -u shoplite test -x /srv/shoplite/bin/order-worker.sh`.

*In ShopLite:* a hardening change set the script to 644. systemd looped 65 times.
I restored `root:shoplite 750` (not 777). See postmortem 2026-12-15.

---

## Q: Exit codes 0, 1, 126, 127?
- `0` success, non-zero failure. `$?` holds the code of the **last** command only,
  so read it immediately.
- `126`: found but **not executable** (permission problem).
- `127`: **command not found** (typo or not in `PATH`).

---

## Q: A user can edit a file but can't create a new one in the same folder. Why?
Editing needs `w` on the **file**. Creating, deleting or renaming needs `w` and
`x` on the **folder**. Folders also need `x` to be entered at all, which is why
`744` on a folder is wrong for anyone but the owner.

*In ShopLite:* the graceful stop test passed after the incident only because
`queue.txt` already existed. The data folder was still `root:root 755`, so a new
file could not have been created. I fixed it to `shoplite:shoplite 770` and
verified with `sudo -u shoplite touch`.

---

## Q: A user says the site is down. How do you debug it?
1. **Reproduce and scope:** can I reach it? Everyone, one region, or one user? Check monitoring.
2. **Walk the layers, and stop at the first failure:** DNS (`dig`) → network (`ping`/`traceroute`) → port (`nc -zv`, `ss`) → proxy (`curl -i`, read the status code) → app (status, logs).
3. **What changed?** Deploys, config edits, `/var/log/apt/history.log`, `systemctl cat` for drop-ins.
4. **Mitigate first** (roll back or restart), then find the root cause.
5. **Verify and communicate:** same check the user does, status updates, postmortem.

*In ShopLite:* 502 → nginx log "connection refused" to :8080 → `ss` showed the API on 0.0.0.0:8000 → `systemctl cat` showed an unreviewed drop-in. Removed it, verified 200, checked the logs for direct access.

---

## Q: 502 vs 503 vs 504?
- **502 Bad Gateway:** the proxy got no valid response (refused, crashed) → check the backend runs and is on the expected port.
- **503 Service Unavailable:** no capacity or no healthy backend (overload, maintenance, ALB with 0 healthy targets) → check health checks and instance count.
- **504 Gateway Timeout:** the backend is alive but too slow → check app latency, DB queries, proxy timeouts.

---

## Q: Why should an internal service listen on 127.0.0.1, not 0.0.0.0?
`127.0.0.1` is reachable only from the same machine. `0.0.0.0` means every interface, so it's reachable from the network.
1. **Smaller attack surface:** what can't be reached can't be attacked.
2. **No bypassing the proxy:** HTTPS, auth, rate limits and logs live in nginx.
3. **Defence in depth:** still safe even if a firewall rule is wrong.

*In ShopLite:* a drop-in rebound the API to 0.0.0.0. It broke nothing (0.0.0.0 includes 127.0.0.1), which is exactly why it was dangerous: silent exposure. Caught it with `ss -tlpn`.
