# Runbook: A scheduled job isn't doing its work

**Symptom:** the job's expected result (a file, report, cleanup, backup) is missing or stale.
**Applies to:** cron jobs (crontab, /etc/cron.d, /etc/cron.daily...) and systemd timers.

## 1. Did it run at all?
```
journalctl -u cron --since "1 hour ago"      # cron: look for "CMD (...)" lines
systemctl list-timers                         # timer: LAST and NEXT run
journalctl -u <name>.service -n 50            # timer: what the job printed
```
- **Run record found:** the scheduler is fine. The job ran and failed, so go to step 2.
- **No run record:** check that
  - the scheduler is running (`systemctl status cron`, or the timer is enabled with `enable --now <name>.timer`)
  - the schedule means what you think (`* 3 * * *` = 60 runs, `0 3 * * *` = once)
  - for /etc/cron.daily etc.: the file is executable (`chmod +x`) and its name has **no dot** (`backup`, not `backup.sh`)

## 2. It ran: find the error
Send the job's output AND errors to a log, then wait for the next run:
```
*/5 * * * * user /path/to/job >> /var/log/job.log 2>&1
```
- `>>` only captures normal output (stdout). Errors go to stderr, so without `2>&1` the log stays empty.
- `(CRON) info (No MTA installed, discarding output)` = cron tried to email the output and threw it away.
- On a job that should be quiet, "discarding output" is a warning sign: it printed something, which is usually an error.

## 3. Usual causes (works by hand, fails on schedule)
Jobs don't load `.bashrc`, have a tiny PATH, and have no terminal.
| Cause | How to spot it | Fix |
|---|---|---|
| PATH | `command not found` | full path in the script, or `PATH=` at the top of the cron file |
| Missing environment variable | paths like `/file.txt` (empty variable), odd behaviour | set it in the cron file or the unit; guard it in the script: `: "${VAR:?VAR is not set}"` |
| sudo in the script | `sudo: a terminal is required to read the password` | run the job as a user that already has access; remove sudo |
| Alias in the script | different output than by hand | write the full command (`df -h`, not an alias) |
| Wrong user / permissions | `Permission denied` | check which user the job runs as (`ls -l`, `ls -ld` on folders) |
| Dot in a cron.daily name | never runs, no error at all | rename without a dot, `chmod +x` |

## 4. Verify (the way the scheduler runs it, not by hand)
- Timer: `sudo systemctl start <name>.service`, then read `journalctl -u <name>.service`.
- cron: wait for the next run, then read the log. It should be empty, meaning no errors.
- Check the **output** is correct (real data in the file), not just that the error is gone.

## 5. Stop it failing silently again
- Always log output with `>> log 2>&1` (or use a systemd timer: journal for free).
- Freshness alert: warn if the newest result is older than expected, and run the check with a different mechanism than the job itself.
- If the job creates files, add retention (delete files older than N days, agreed with the owner).

## Never
- "Fix" by hiding the error (for example, echoing the command instead of running it). Fix the cause.
- Add `source ~/.bashrc` to a job. Ubuntu's .bashrc exits early for non-interactive shells, and it ties the job to one person's settings.
- Put `sudo` in scheduled scripts.
- Test only "by hand" and call it fixed.

## Escalate when
- You can't find or fix the cause within 30 minutes and the output is business-critical.
- Missed results need regenerating and you don't own that data.
- The fix needs another team's code, access, or a change to shared servers.
