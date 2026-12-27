# deploy

1. Run `task test`.
2. Run `task deploy`. It builds Invidious in Docker on the Mac, copies the image to the Pi and restarts `invidious` there.
3. Open Invidious and test the change.

## Look at a change before the deploy

1. Run `task`. It opens http://localhost:3000, an empty Invidious.
2. Register an account there and test the change.
3. Run `task stop` at the end. It also deletes the account.

## Get the newest release of Invidious

1. Run `task update`. It puts our commits on top of the newest release.
2. Run `task test` and `task deploy`.
3. Run `git push --force-with-lease`.

## Go back to the original Invidious

Use the original image again. The fork only adds tables to the database, so the original works with it.
