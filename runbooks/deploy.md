# deploy

1. Run `task test`.
2. Run `task deploy`. It builds Invidious and the [beard detector](../beard-detector/README.md) in Docker on the Mac, tests the images, copies them to the Pi and restarts `invidious` there. If the new version does not start, the version from before runs again.
3. Open Invidious and test the change.

## Look at a change before the deploy

1. Run `task`. It opens http://localhost:3000, an empty Invidious.
2. Register an account there and test the change.
3. Run `task stop` at the end. It also deletes the account.

## Every day: get the newest release of Invidious

A workflow in the private Gitea repo `yattee-deploy` looks for a new release:

1. Gitea starts the job every day at 19:00. If the Mac is asleep, the job waits up to 24 hours.
2. `gitea-runner` on the Mac runs [update-server.sh](../scripts/update-server.sh).
3. If there is a new release, our commits get on top of it. Then it runs the tests, `task deploy` and pushes the fork.
4. If something fails, it opens an issue in `yattee-deploy` and Gitea sends it by mail.

If the job failed because our commits do not fit to the release:

1. Run `task update` and solve the conflicts.
2. Run `task test` and `task deploy`.
3. Run `git push --force-with-lease`.

## Go back to the original Invidious

Use the original image again. The fork only adds tables to the database, so the original works with it.
