# AudioHandoff Agent Instructions

## Deploy after code changes

When a task changes app code, run the deploy for the affected target before replying:

- iOS tweak: `./deploy.sh iphone` and `./deploy.sh ipad`
- macOS companion: `./deploy.sh mac`
- Google TV / Android: `./deploy.sh atv`

Do not deploy for documentation-only changes: README, CHANGELOG, comments, notes, or other text-only edits.

If a deploy fails, stop after three attempts and report the error.
