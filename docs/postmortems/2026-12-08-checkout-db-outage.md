# Postmortem: Checkout database outage

**Date:** 2026-12-08  **Severity:** SEV1  **Author:** Mani
**Status:** Resolved

## Summary
The checkout service was down. Users experienced issue for about 18 min

## Impact
- Checkout returned HTTP 500
- 32 failed checkouts between 10:41 and 10:58
- no data corrupted; 32 checkouts failed (possible lost sales)

## Timeline (all times UTC)
| Time | Event |
|---|---|
| 10:41:02 | First 500 error in logs |
| 10:41:30 | First db error |
| 10:45 | Users reported the issue |
| 10:48 | Checked access logs and found 500 is the error |
| 10:49 | checked app logs and found db connection refused |
| 10:50 | Looped DB team and made them aware about the root cause |
| 10:59:30 | Last DB error in available logs; recovery confirmed by DB team |

## Root cause
db-primary stopped accepting connections at ~10:41 (cause to be confirmed by the DB team). 
Checkout has a single DB dependency with no failover, and no alert fired, 
so the outage lasted until it was noticed manually.
  
Error from app logs

```
2026-12-08 10:52:30 ERROR checkout-service Connection refused: db-primary:5432
```

## How we found it
The on-call Engineer found it by checking the error first i.e,. grep '" 500 ' access.log and found

172.16.4.9 - - [08/Dec/2026:10:41:02 +0000] "GET /api/checkout HTTP/1.1" 500 1629 "-" "Mozilla/5.0"
10.0.1.22 - - [08/Dec/2026:10:42:41 +0000] "GET /api/checkout HTTP/1.1" 500 2683 "-" "kube-probe/1.29"

First I have checked with grep ' 500 ' access.log , but it also included the HTTP 200 with size 500 line and the count was 33.
Then I realized and used grep '" 500 ' access.log , by supplying a unique prefix(") to 500 error, at this time I got only 500 
error lines and the count was 32 now

## Resolution
DB team restored db-primary; checkout recovered without a code change. DB-side cause tracked in their ticket.

## What went well / what went badly
- Went well: Correlating the access log and the app log by timestamp found the cause within minutes
- Went badly: Users experienced this issue for 18 min, it's a loss for business; no alert, so nobody was paged.

## Action items (to stop it happening again)
| Action | Owner | Priority |
|---|---|---|
| alert on 500 rate above 1% | DevOps team | High |
| an alert on DB connection errors | DevOps and DB team | High |
| failover to a replica | DevOps team | High |
| retries with backoff in checkout | DevOps team | Moderate |
| a runbook for "checkout returning 500s" | DevOps | Moderate |

## Lessons learned

- Correlate logs across layers by timestamp (nginx → app → DB).
- Anchor grep patterns to the exact field; verify matches before trusting counts.
- A single DB dependency with no alerting turns a DB blip into a customer outage.
