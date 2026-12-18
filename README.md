# gh-did-it-run

A pull request shows green, but did the required checks actually run on its head commit?
GitHub counts a skipped required check as passing, and a check whose name was never
published is easy to miss when a gate job only aggregates other jobs.

`gh did-it-run` lists the required checks of the base branch and tells you, for each one,
whether it ran, was skipped, was neutral, came from the wrong source, or is missing.

## Install

```
gh extension install benjiidelpech-ctrl/gh-did-it-run
```

Requires only the `gh` CLI, authenticated, with read access to the repository.

## Usage

```
gh did-it-run [PR] [-R owner/repo] [--deep] [--json]
```

Without `PR`, the pull request of the current branch is used.

Exit codes: `0` nothing found, `1` defect on a required check, `2` usage or API error,
or required checks that could not be read (unreadable is never reported as clean).

## Classes

Reported on required checks only:

- `REQUIRED_MISSING`: no check or status with that name on the head commit.
- `REQUIRED_FAILED`: the check ended with any conclusion other than success, skipped or
  neutral (failure, cancelled, timed out, action required, startup failure, error).
- `REQUIRED_PENDING`: the check is queued or still running.
- `REQUIRED_SKIPPED`: conclusion `SKIPPED`, which GitHub treats as a pass.
- `REQUIRED_NEUTRAL`: conclusion `NEUTRAL`.
- `REQUIRED_WRONG_SOURCE`: the required `integration_id` differs from the app that
  published the check, or several apps/workflows publish the same name.
- `HOLLOW_GREEN` (with `--deep`): the job succeeded but every step other than
  "Set up job" and "Complete job" was skipped.

Informational, never changes the exit code:

- `BEHIND_THE_GATE`: a required check succeeded while other jobs of the same workflow run
  were skipped or cancelled. They are counted and named.

## Example

Real output on a merged pull request of a public repository (a healthy case, no defect found):

```
$ gh did-it-run 15377 -R cli/cli
cli/cli#15377  base=trunk  head=c2b9994  checks=11  required=3
  ok        build (ubuntu-latest)  [SUCCESS]
  ok        build (windows-latest)  [SUCCESS]
  ok        build (macos-latest)  [SUCCESS]
verdict: CLEAN
```

When a required check is missing, the output looks like this (taken from a test fixture):

```
$ gh did-it-run 2 -R o/r
o/r#2  base=main  head=2222222  checks=2  required=2
  ok        gate  [SUCCESS]
  DEFECT    REQUIRED_MISSING  secret  - no check or status with this name on the head commit
verdict: DEFECT (1 defect(s))
```

`--json` prints one JSON object with the same information.

## Limits

- Required checks are read as they are configured today (repository rulesets, then classic
  branch protection). For an old pull request the rules may have been different when it was merged.
- If neither source returns a required check, the result is `UNREADABLE` (exit 2): it can mean
  that none is configured, or that the token cannot read them.
- Only the head commit of the pull request is inspected. Merge queue runs are not.
- Required workflows defined in rulesets are not read.
- `--deep` costs one API call per required job and only understands GitHub Actions jobs.
  `HOLLOW_GREEN` is a heuristic: some jobs legitimately do all their work in one step.
- Skipped jobs behind a gate are often intended (path filters, conditions). `BEHIND_THE_GATE`
  tells you they exist, not that they should have run.

## Tests

`test/run.sh` classifies the fixtures in `test/fixtures/` without network access.

## More

https://runtally-tools.bdelpech.chatgpt.site/?via=cc-ghext
