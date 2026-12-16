# Postmortem: Order worker down after permission hardening (SHOP-302)

| Field    | Value |
|----------|-------|
| Date     | 2026-12-15 |
| Severity | SEV2 |
| Outage   | 22:01:41 to 22:06:51 (about 5 minutes) |
| Latent risk | Until 22:42 (data folder not writable by the worker) |
| Status   | Resolved |
| Author   | Mani |

## Summary
On 2026-12-15 at 22:01, a permission hardening change made the order worker
script non-executable (mode 644) and changed `/srv/shoplite/data` to `root:root 755`.
systemd could not start the worker (`status=203/EXEC`) and kept restarting it
every 5 seconds (restart counter reached 65). No orders were processed for about
5 minutes. Service was restored at 22:06:51.

A second, latent problem remained: the service user `shoplite` could no longer
create files in the data folder, so pending orders would have been lost on the
next graceful stop if the queue file had to be created. It was found and fixed at 22:42.

## Impact
- Order processing stopped for about 5 minutes (22:01:41 to 22:06:51).
- Orders lost: **0** (journal around 22:01 shows the worker saved its pending
  orders on shutdown and no `LOST` line appears).
- From 22:06:51 to 22:42 the worker was running but a graceful stop could have
  lost orders if `queue.txt` had been missing.
- No customer data exposed.

## Timeline (local time)
| Time     | Event |
|----------|-------|
| 22:01:41 | Hardening change applied. First `status=203/EXEC` in the journal. |
| 22:01 to 22:06 | systemd retries every 5s (`Restart=on-failure`, `RestartSec=5`). Restart counter reaches 65. |
| 22:0x    | `systemctl status` shows `activating (auto-restart) (Result: exit-code)`. Investigation starts. |
| 22:06:51 | Script restored to `root:shoplite 750`. Service `active (running)` as `shoplite`. |
| 22:07:54 | Graceful stop test passes (`queue.txt` written). Incident declared resolved (too early). |
| 22:42    | Latent bug found: data folder `root:root 755`. Fixed to `shoplite:shoplite 770`, verified with `sudo -u shoplite touch`. Fully resolved. |

## Root cause
**What happened**
1. `order-worker.sh` lost its execute bit (644). systemd cannot exec a file
   without `x`, so it failed with `203/EXEC` before the script even started.
2. `/srv/shoplite/data` became `root:root 755`. The `shoplite` user falls into
   "others" (`r-x`), so it can read the folder but cannot create files in it.

**Why it happened (5 whys)**
1. Why did the worker stop? Its script was no longer executable.
2. Why? Permissions were changed by hand directly on the production server.
3. Why was the mistake not caught before applying? No review, no dry run, no
   config management. One person typed the commands live.
4. Why was it not caught right after? No post-change check that the service is
   active and that the service user can still do its job (write to `data/`).
5. Why did it rely on someone noticing? Nothing alerts when the service is not
   active or is in a restart loop.

## Why the graceful stop test passed (latent bug)
`queue.txt` already existed and was owned by `shoplite`. Overwriting an existing
file needs `w` on the **file**. Creating a new file needs `w` (and `x`) on the
**folder**. So the test passed while the folder was still broken. The test gave
false confidence.

## Evidence (captured during the incident)
```
$ systemctl status shoplite-worker
Active: activating (auto-restart) (Result: exit-code)
Process: ExecStart=/srv/shoplite/bin/order-worker.sh (code=exited, status=203/EXEC)

$ ls -l /srv/shoplite/bin/order-worker.sh
-rw-r--r-- 1 root shoplite ... order-worker.sh

$ ls -ld /srv/shoplite/data
drwxr-xr-x 2 root root ... /srv/shoplite/data
```

## Resolution
```
sudo chmod 750 /srv/shoplite/bin/order-worker.sh          # 22:06:51
sudo chown shoplite:shoplite /srv/shoplite/data           # 22:42
sudo chmod 770 /srv/shoplite/data
sudo -u shoplite touch /srv/shoplite/data/.write-test     # verify as the service user
sudo systemctl restart shoplite-worker && systemctl status shoplite-worker
```
Permissions were restored to the intended values, not opened up (no 777).

## What went well
- `203/EXEC` pointed straight at the executable, so the first fix was quick.
- `Restart=on-failure` meant the worker came back on its own as soon as it could start.
- The fix restored the exact intended modes instead of a broad `chmod 777`.
- The second fix was verified as the service user (`sudo -u shoplite`), not as admin.

## What went badly
- The incident was declared resolved after the first fix. The latent bug stayed for 36 minutes.
- Detection was manual. No alert fired during 65 restarts.
- A production permission change was applied by hand with no review.
- The graceful stop test only overwrote an existing file, so it did not prove the folder was writable.

## Action items
| Action | Owner | Priority |
|--------|-------|----------|
| Alert when `shoplite-worker` is not active or its restart count (`NRestarts`) increases | DevOps | High |
| Manage file permissions through config management (Ansible in Git) with peer review | DevOps | High |
| Post-change smoke test: `systemctl is-active`, `sudo -u shoplite test -x /srv/shoplite/bin/order-worker.sh`, `sudo -u shoplite touch data/.write-test` | DevOps | High |
| Incident close checklist: check every component the change touched, not only "service running" | Team | Medium |
| Move pending orders to a durable queue (SQS) so a stop or crash cannot lose them | Backend + DevOps | Medium |

## Lessons
- `203/EXEC` means systemd could not execute `ExecStart` (missing `x`, wrong path, bad shebang).
- Creating or deleting files needs `w` on the folder. Editing a file needs `w` on the file.
- "Running" is not "healthy". Test what the service actually does, as the service user.
- Don't close an incident until every change in the triggering event has been checked.
