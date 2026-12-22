# Runbook: A filesystem is nearly full

**Alert:** a filesystem is over 80% (warning) or 95% (critical) full.
**Why it matters:** at 100%, apps can't write logs, temp files or data. Writes fail, services crash, databases can corrupt.

## 1. Confirm which filesystem
```
df -h -x tmpfs -x fuse.snapfuse     # Use% column; note the "Mounted on" path
df -i <mount>                       # inodes: 100% here = too many small files, even with space left
```

## 2. Find what's using it (drill down from the full mount)
```
sudo du -h --max-depth=1 <mount> 2>/dev/null | sort -h    # biggest at the bottom
# repeat inside the biggest folder until you find the culprit
```

## 3a. du FINDS the space: usual suspects and safe cleanup
| Found | Safe action |
|---|---|
| Old rotated logs (`*.gz`, `*.1`) | delete old rotated files only |
| A live log that keeps growing | **truncate**, don't delete: `sudo truncate -s 0 <file>` (or `: > <file>`) |
| Journal | `sudo journalctl --vacuum-size=200M` |
| apt cache | `sudo apt clean` |
| Docker images/layers | `docker system df`, then `docker image prune` (check with the owner first) |
| Backups / dumps / core files | confirm with the owner, move off-box, then delete |

## 3b. du does NOT find it (df says full, du says small)
A deleted file is still held open by a process:
```
sudo lsof +L1                         # look at the SIZE column for the big one
ps -o pid,user,unit,cmd -p <PID>      # which service owns it?
sudo systemctl restart <unit>         # releases the space; use kill only if there's no unit
```

## 4. Verify
```
df -h <mount>                         # Use% back to normal
sleep 60; df -h <mount>               # still growing? find the source (step 5)
```

## 5. Stop it happening again
- Why did it grow? Debug logging, a missing log rotation, a job writing in a loop, traffic growth?
- Fix the source (log level, logrotate, retention), add or tune the alert, and note the growth rate (MB/day).

## Never
- `rm -rf` on a hunch, or on anything you haven't identified.
- `rm` a log a process is writing to: no space is freed and the logs are lost. Truncate instead.
- Delete database files, `/var/lib/*` data or anything in `/etc` to "make space".
- Reboot as the "fix": it hides the cause and it'll fill again.

## Escalate when
- Over 95% and you can't free space within 15 minutes.
- The space is used by a database or data you can't safely touch.
- It fills again right after cleanup (something is writing fast).
- The fix needs a bigger disk or a code/config change by another team.

## After
Slack update (status, impact, cause, done, next), ticket, and a postmortem if customers were affected.
