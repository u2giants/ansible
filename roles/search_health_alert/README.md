# search_health_alert

Emails the owner once when the PopDAM text search service is down
([popdam3 #2190](https://github.com/u2giants/popdam3/issues/2190), owner ruling
2026-12-24: a check every 5 minutes, and one email per outage, sent only after two
failed checks in a row).

`search-health-check.timer` runs `/usr/local/bin/search-health-check`, which reads the
service's public address `/health/search`. A check fails when there is no good answer,
**either model is missing, or the service's own test search (one a minute) fails or takes
over 3 seconds** ([popdam3 #2670](https://github.com/u2giants/popdam3/issues/2670)).

- First failure: counted, no email. Second in a row: one email. None while it lasts.
- A good check ends the outage. No "working again" email, like the POP CRM alerts.
- The count and the "already reported" mark live in `/var/lib/search-health-check`, so a
  restart does not send again. The mark is written before sending and removed only when the
  email was refused. If the outcome is unknown, it is not resent.
- A failing check exits 1, so the unit shows as failed while search is down.

It sends through the `popcrm_worker_notify` mailer and `/etc/popcrm-worker-notify.env`.
No new account or credential. It never touches the search service itself.

## Release and proof

Dispatch `apply.yml` (see `docs/deployment.md`) with these tags:

| Tags | Effect |
|---|---|
| `popcrm_worker_notify,search_health_alert` | installs the mailer wording support and the check |
| `search_health_status` | read-only: prints the timer state and the last checks |
| `search_health_test_email` | sends one email marked TEST; never part of a routine run |

Test: `bash tests/test-search-health-alert.sh`.
