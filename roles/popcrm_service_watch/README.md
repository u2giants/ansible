# popcrm_service_watch

Emails the owner when the always-on POP CRM service stops, and when staff screens
report errors ([popcrm-web #138](https://github.com/u2giants/popcrm-web/issues/138)).
`popcrm-service-watch.timer` runs every 5 minutes.

**The service.** A check asks its public health address up to three times, 20 seconds
apart, so a restart for a release is not an outage. One email when it goes down, one
when it works again, at most one every 30 minutes.

**Error reports.** The service writes one `"event":"client_error"` line for each error on
a staff screen. The first is emailed at once, later ones together, at most every 30
minutes. The email holds only screen area, error name, code and count. The message, page
and person stay in the log.

**If the log cannot be read** for about 30 minutes (six checks), one email says so.

## How it works

- `popcrm-client-error-read` runs as root, because only root may read container logs. It
  only reads, and leaves counts for the next script.
- `popcrm-service-watch` runs without rights, decides and sends. Its state is one file in
  `/var/lib/popcrm-service-watch`, replaced in one move, so a crash neither loses nor
  doubles a report.
- A refused email is tried again at the next check. One with an unknown outcome is not.
- It sends through the `popcrm_worker_notify` mailer and `/etc/popcrm-worker-notify.env`.
  No new account or credential.
- It never starts, stops or changes a container.

## Which container

`popcrm_service_watch_containers` in `defaults/main.yml` lists `docker ps` filters. Every
match is read, stopped ones too, so an old and a new container can run side by side. The
Coolify app is found by its app name, which stays the same when the container name
changes. Remove the `popcrm-fireflies` line once that container is gone for good.

## Limits

- It runs on the same server as the service, so it is silent when the server is down.
- Removing a container deletes its log. Reports since the last check, normally at most 5
  minutes, are lost with it.

## Release and proof

Dispatch `apply.yml` (see `docs/deployment.md`) with these tags:

| Tags | Effect |
|---|---|
| `popcrm_worker_notify,popcrm_service_watch` | installs the mailer and the watch |
| `popcrm_service_watch_status` | read-only: prints the timer state and the last checks |
| `popcrm_service_watch_drill` | sends three emails marked TEST: down, working again, one report. It asks for a page that does not exist and never touches the service |

Test: `bash tests/test-popcrm-service-watch.sh`.
