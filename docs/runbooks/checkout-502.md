# Runbook: Checkout returns 502 Bad Gateway

**Meaning:** nginx is up, but it can't get a valid answer from the checkout API behind it.
**Expected setup:** nginx `0.0.0.0:80` → `shoplite-api` on `127.0.0.1:8080`, running as `shoplite`.

## 1. Confirm the symptom
```
curl -i http://localhost/api/health.json      # 502 = nginx up, backend unreachable
curl -i http://localhost/                      # 200 = nginx itself is fine
```

## 2. Ask nginx why
```
sudo tail -n 20 /var/log/nginx/error.log
```
| Error says | Means | Go to |
|---|---|---|
| `111: Connection refused` | nothing listening on the upstream port | 3 |
| `upstream timed out` | API is up but too slow (usually a 504) | 5 |
| `no live upstreams` / `host not found` | wrong upstream in nginx config | 4 |

## 3. Is the API running, and where?
```
systemctl status shoplite-api --no-pager       # active? any "Drop-In:" line?
sudo ss -tlpn | grep python3                   # must be 127.0.0.1:8080
systemctl cat shoplite-api                     # full config systemd uses, incl. drop-ins
journalctl -u shoplite-api -n 50 --no-pager    # crash reasons
```
| Finding | Fix |
|---|---|
| inactive / failed | read the journal, fix the cause, then `sudo systemctl restart shoplite-api` |
| `203/EXEC` | permissions on the script/dirs (see 2026-12-15 postmortem) |
| wrong port or bind, `Drop-In:` present | remove the unreviewed drop-in: `sudo rm -r /etc/systemd/system/shoplite-api.service.d`, then `sudo systemctl daemon-reload && sudo systemctl restart shoplite-api` |
| running on 127.0.0.1:8080 | go to 4 |

## 4. Check the nginx side
```
grep -n proxy_pass /etc/nginx/sites-enabled/shoplite   # must be http://127.0.0.1:8080/
sudo nginx -t && sudo systemctl reload nginx            # never restart with an untested config
```

## 5. Verify (all must pass)
```
curl -i http://localhost/api/health.json       # 200
sudo ss -tlpn | grep 8080                       # 127.0.0.1:8080 only, never 0.0.0.0
ps -o user,cmd -C python3                       # user = shoplite
```

## 6. If the API was bound to 0.0.0.0
It was reachable from the network without going through nginx. Check for direct hits:
```
journalctl -u shoplite-api --since "<start of incident>" | grep -v "127.0.0.1 - -"
```
Any lines = possible unauthorised access. **Escalate to security.**

## Escalate when
- Service is not restored within **15 minutes**.
- The cause is unknown, or the same failure comes back after the fix.
- Step 6 shows direct access, or secrets may have been exposed.
- The fix needs a change you can't make (code change, other team's config).

## After
Post a Slack update (impact, cause, fix, verified), open a ticket, and write a postmortem if customers were affected.
