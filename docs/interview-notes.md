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

---

## Q: A disk is 95% full in production. Walk me through it.
- First check the file system which is full and how full it is
- Identify the folder which it is mounted on and check the size of that folder
- If the folder is full check the huge file and if it not required delete it
- Afterwards check the if any process still holds the deleted file, if yes find the owner of that process and if its a service
  take necessary action it to stop or restart it
- After that check the reason behindthat fullness and check the unit file and fix it

---

## Q: Why can df and du disagree?
- df reads filesystem-level accounting. du walks the tree and adds up file sizes. They can disagree when:

* A process still holds a deleted file open. df sees the space used, du doesn't see the file at all.
* Sparse files exist. du sees the logical size, df sees the physical size on disk.

---

#A server is suddenly slow. What are your first checks, and how do you read load average
- check the load average with uptime and check number of cores with nproc
- The three numbers are the load average over the last 1 minute, 5 minutes, and 15 minutes. Each number is roughly the average 
  count of processes wanting the CPU during that window.
- The trick is comparing to the number of CPU cores:

Load below the core count means the machine has capacity to spare.
Load around the core count means fully utilized.
Load above the core count means processes are queuing for CPU. 

## Q: A disk is 95% full in production. Walk me through it.
- Impact first: which filesystem (`df -h`), what lives on it, and is it growing? 95% and stable is different from 95% and climbing (run `df` again after a minute).
- Find what's big: `sudo du -h --max-depth=1 <mount> | sort -h`, and repeat inside the biggest folder.
- Clean safely:
  - Live log that's still being written: **truncate it, don't delete it** (`sudo truncate -s 0 <file>`).
  - Old rotated logs, journal (`journalctl --vacuum-size=200M`), apt cache (`apt clean`): safe to clean.
  - Databases, backups, app data: check with the owner first.
- If df and du disagree, a deleted file is still held open: `sudo lsof +L1`, then `ps -o pid,user,unit,cmd -p <PID>`, then `systemctl restart <unit>`.
- Verify: `df -h` again to prove the space came back.
- Fix the cause: log rotation, lower the log level, retention policy, plus an alert at 80% so we catch it earlier.
- Real example (ShopLite SHOP-502): an exporter's DEBUG logs filled a log volume to 96%. The log had been `rm`'d while still open, so df said full and du said 20K. Found it with `lsof +L1` and stopped the service: 96% down to 1%. Growth was about 90 MB/day, so it would have refilled in about 2.5 days without a fix.

## Q: Why can df and du disagree?
- df asks the filesystem how many blocks are used. du walks the folders and adds up the files it can see.
- **Deleted but still open (most common):** a process keeps writing to a file that was deleted. The space stays used (df) but no file name exists (du). Fix: `lsof +L1`, then restart that process's service.
- **Files hidden under a mount point:** files written into a folder before a disk was mounted on top. df counts them; du can't see them.
- **du without sudo:** it silently skips folders it can't read, so its total is too low.
- (Not this pair: sparse files make `ls -l` and `du` disagree, not df and du.)

## Q: A server is suddenly slow. What are your first checks, and how do you read load average?
- `uptime`: three load numbers for 1, 5 and 15 minutes. Compare them with `nproc` (number of cores):
  - below the core count: spare capacity
  - about equal: fully used
  - above: processes are queuing
- Read the trend: 1-min much higher than 15-min means it's getting worse right now.
- On Linux, load also counts processes **waiting on disk**, so high load with idle CPU usually means an I/O problem.
- My order: CPU, then memory, then disk I/O, then disk space, then logs:
  - `top`: who's using CPU or memory (keys P and M)
  - `free -h`: look at "available", and whether swap is in use
  - `vmstat 1`: the `wa` column is time spent waiting on disk
  - `df -h`: a full disk makes everything fail or slow down
  - `journalctl -p err --since "30 min ago"`: recent errors
- Then ask "what changed?": a deploy, a cron job, a traffic spike.
- One-liner: "I use load as a hint, not the answer. I check CPU, memory, disk I/O and disk space before deciding."

## Q: A script works when you run it by hand but fails in cron. Why, and how do you debug it?
- By hand, my shell has loaded .bashrc, has my full PATH, and has a terminal. cron has none of that: a tiny PATH, 
  no .bashrc variables or aliases, and no terminal, so sudo can't prompt. To debug, I first check journalctl -u cron to confirm it
  actually ran. If it shows 'discarding output', it printed an error. Then I add >> log 2>&1 and read the real error. Typical 
  fixes: full paths, set variables in the cron file, and run as a user that doesn't need sudo. Then I verify through cron itself, 
  not by hand.

## Q: cron vs systemd timers: which do you use in production?
- For production I use systemd timers. Output goes to the journal automatically, a failed run shows up in systemctl status, 
  Persistent=true catches up runs missed while the machine was down, and list-timers shows what's scheduled and when it last ran. 
  I also get service features like User= for least privilege. In my ShopLite project I moved the hourly health snapshot to a timer
  running as a dedicated user. cron is still fine for quick personal tasks, and you meet it everywhere on older systems, so I 
  debug it too. A cron job I fixed recently failed silently because cron discarded its errors.

## Q: What's the difference between a shell variable and an environment variable?
- A shell variable exists only in the current shell. export makes it an environment variable, which means it's copied to every 
  child process the shell starts, like scripts and tools. It's a one-way copy: a child can't change its parent's value, and both 
  die with their shell. To make one permanent I put it in ~/.bashrc, but scheduled jobs don't read that file. That's exactly why a
  cron job of mine failed: the variable it needed only existed in my interactive shell.
