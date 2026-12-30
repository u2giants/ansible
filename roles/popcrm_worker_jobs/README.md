# popcrm_worker_jobs

Owns the unit files of the five POP CRM timer jobs and moves them, one at a time, from the
server folder `/worksp/popcrm-web` to the released image
([popcrm-web #102](https://github.com/u2giants/popcrm-web/issues/102), step D).

**The switch** is `popcrm_worker_jobs_from_image` in `defaults/main.yml`. It starts empty.

- A listed job runs in a container from the exact image that the healthy Coolify app
  `popcrm-worker` is running. The container ends with the job. Coolify still owns the app.
- Any other job gets its previous unit file, kept byte for byte in `files/previous/`.
  So going back is: take the job off the list, merge, apply.

## Behaviour

- No healthy `popcrm-worker`: the job fails. It never guesses a version.
- The image is never pulled. It is on the server already, and `ai` has no login for the
  private package.
- Settings stay in `/home/ai/.crm-worker.env`. systemd reads them and the script passes them
  on by name, so a new setting needs no change here.
- A second copy of a running job is refused. At the time limit the container is stopped too.
- Outlook's quarantine file is `/home/ai/.crm-worker-state/outlook-quarantine.json`. Before
  Outlook goes back, move it, if it exists, to `/home/ai/.crm-worker-outlook-quarantine.json`.
- The role refuses to run while a POP CRM job is running, and never starts or stops one.

## Release

Dispatch `apply.yml` (see `docs/deployment.md`) with only the tag `popcrm_worker_jobs`. The
role is **not** in `phase1` yet, so a routine apply cannot switch a job at an unplanned
moment. Add the tag after all five jobs have moved, and then remove `files/previous/`.

First check that no popcrm-web release is in progress: a job still in the server folder can
run a different version from the image for a moment.

Test: `bash tests/test-popcrm-worker-jobs.sh`. In CI it also applies the role to the
throwaway runner and runs a job both ways, including the way back.
