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
gh did-it-run [PR | URL] [-R owner/repo] [--deep] [--json] [--keep DIR]
```

Without `PR` and without `-R`, the pull request of the current branch is used. With `-R`,
give the pull request number or address.

`PR` is a number, or the address of a pull request as pasted from the browser:

```
gh did-it-run https://github.com/cli/cli/pull/15377
gh did-it-run https://github.com/cli/cli/pull/15377/files?diff=split#top
```

`-R` also takes the address of the repository, as `gh` does: `-R https://github.com/cli/cli`
(with `.git`, a trailing slash or a tail such as `/pulls`, `?...`, `#...`), `-R github.com/cli/cli`
the `www.github.com` forms and the SSH form of the "Code" button (`-R git@github.com:cli/cli.git`, exactly that user and host) give exactly the output of `-R cli/cli`. `www.github.com` is
`github.com` everywhere. Any other host, a port or credentials in the address are refused with
exit `2`. An owner may contain `_` (managed accounts of an enterprise). A pull request address without `https://` is refused too, with a message asking for the
full address.

The repository comes from the address (anything after `/pull/<n>` is ignored). If `-R` is also
given it must name the same repository (case is ignored; an address is accepted there too), otherwise the exit code is `2`. Only
`github.com` addresses are read: an address on another host, an issue address or a malformed one
ends with exit `2`, and so does `GH_HOST` set to another host (the tool never reads another host
in place of the one in the address).

Exit codes: `0` nothing found, `1` defect on a required check, `2` usage or API error,
or required checks that could not be read. When the branch rules cannot be read, or the
classic branch protection cannot be read either directly or through the branch endpoint
(a refused call, or a body that carries no list of required checks), the verdict is
`UNREADABLE` (exit 2, and
`required_readable` is `false` in `--json`), never `CLEAN`. A defect found on a
required check that was read still gives exit 1. Every failed REST call, whatever its status (a 4xx, a 5xx, or a network error with no
status), is cited in the `source` lines (status `error` when none) and never turns into
exit 1. It is also reported on stderr as `gh did-it-run: warning: ...`, with these
exceptions: the answer of the classic protection endpoint is not reported when the branch
endpoint then settles the question (that 404 or 403 is the normal answer for a branch with
no classic protection, or for a token without admin rights), and a classic answer
"Branch not protected" is never reported (the branch endpoint is then not called, and the
call still appears in the `source` lines). If the branch endpoint cannot
settle it either, the classic answer is reported too, and the verdict is `UNREADABLE`.
If the GraphQL call fails, no report is printed: the exit code is `2` and the message
`gh did-it-run: GraphQL request failed: ...` goes to stderr.
An unexpected internal failure also ends with exit 2 and the failing command on stderr.

## Evidence

Each report starts with `source` lines: the API calls the verdict rests on and the HTTP
status each returned (`--json` has the same list under `sources`). `--keep DIR` also saves
the raw data read from GitHub in `DIR/data.tsv`, so the verdict can be replayed or inspected
later without network access:

```
gh did-it-run 15377 -R cli/cli --keep ./evidence
gh did-it-run --from-data ./evidence/data.tsv
```

## Classes

Reported on required checks only:

- `REQUIRED_MISSING`: no check or status with that name on the head commit.
- `REQUIRED_FAILED`: the check ended with any conclusion other than success, skipped or
  neutral (failure, cancelled, timed out, action required, startup failure, error).
- `REQUIRED_PENDING`: the check is queued or still running.
- `REQUIRED_SKIPPED`: conclusion `SKIPPED`, which GitHub treats as a pass.
- `REQUIRED_NEUTRAL`: conclusion `NEUTRAL`.
- `REQUIRED_WRONG_SOURCE`: the publisher is known and the required `integration_id`
  differs from it, or several known apps/workflows publish the same name. When the
  required check is tied to an `integration_id` and nobody can tell who published it (a
  commit status, or a check run of an app this token cannot see), nothing is concluded:
  the report has a `note` line, the verdict is `UNREADABLE` (exit 2), and the app id is
  never guessed from a bot name.
- `HOLLOW_GREEN` (with `--deep`): the job succeeded but every step other than
  "Set up job" and "Complete job" was skipped.

Informational, never changes the exit code:

- `BEHIND_THE_GATE`: a required check succeeded while other jobs of the same workflow run
  were skipped or cancelled. They are counted and named.

## Example

Real output on a merged pull request of a public repository, read with a token that has
no admin right on it (no defect found). The classic protection endpoint is refused for such
a token, so the tool falls back to the branch endpoint, which lists the required checks:

```
$ gh did-it-run 15377 -R cli/cli
cli/cli#15377  base=trunk  head=c2b9994  checks=11  required=3
  source    POST graphql -> 200
  source    GET repos/cli/cli/rules/branches/trunk -> 200
  source    GET repos/cli/cli/branches/trunk/protection/required_status_checks -> 404
  source    GET repos/cli/cli/branches/trunk -> 200
  ok        build (ubuntu-latest)  [SUCCESS]
  ok        build (windows-latest)  [SUCCESS]
  ok        build (macos-latest)  [SUCCESS]
verdict: CLEAN
```

When a required check is missing, the output looks like this (taken from a test fixture,
which has no `source` lines):

```
$ gh did-it-run 2 -R o/r
o/r#2  base=main  head=2222222  checks=2  required=2
  ok        gate  [SUCCESS]
  DEFECT    REQUIRED_MISSING  secret  - no check or status with this name on the head commit
verdict: DEFECT (1 defect(s))
```

`--json` prints one JSON object with the verdict, the required checks and the `source`
list. The `note` lines are not in it (a required check whose publisher is not established
has a `detail` instead).

## Which record counts

A required name can have several records on the head commit: re-runs, several check runs
of the same name, or a check run and a commit status. GitHub's documentation says that
required status checks only evaluate the latest check suite of each workflow, and that
when a check and a commit status have the same name, both must pass
(https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/collaborating-on-repositories-with-code-quality-features/troubleshooting-required-status-checks;
the REST list of check runs returns "the most recent check runs" by default,
https://docs.github.com/en/rest/checks/runs). The tool therefore groups the records of a
name in series (type, app, workflow), keeps the newest of each series (start time of the
check run, creation time of the status) and requires every series to pass. The result does
not depend on the order in which GitHub returns the records. When the newest record cannot
be established (no dates, equal dates, or the same name from an app this token cannot
see, with different outcomes), nothing is guessed: the report says so in a `note` line and
the verdict is `UNREADABLE`. Data files saved by earlier versions carry no dates: they are
read the same way, and give `UNREADABLE` only when their records disagree.

## Limits

- Required checks are read as they are configured today (repository rulesets, then classic
  branch protection). For an old pull request the rules may have been different when it was merged.
- If neither source returns a required check, the result is `UNREADABLE` (exit 2): it can mean
  that none is configured, or that the token cannot read them. The same verdict is given when
  the classic protection answered with an error other than "Branch not protected" (for example
  403 or 404) and the branch endpoint (`GET repos/{o}/{r}/branches/{base}`, readable without admin
  rights) gave no clear list of required checks, because a required check may then be missing.
- Control characters (the NUL byte included), escape sequences, C1 controls, line and paragraph
  separators and bidirectional overrides in a check name, context, workflow, app, base branch or
  error message are replaced by `?` as the records are read (the same rule as gh-late-commits),
  and so are those of a saved data file given to `--from-data`. A text report therefore writes no
  control byte other than the newline, and `--json` is valid JSON, for the data this tool read
  or replays; the test suite checks both on every hostile case it holds. A tab or newline in a
  name also becomes `?` (a tab was a space before 0.1.8). Cleaning can make two different names
  identical: a required check that would be `ok` only through a name altered by cleaning is
  reported `UNKNOWN`, with a `note` line, and the verdict is `UNREADABLE` (exit 2). A defect found
  on such a name is still reported, with a mention on its line that the name was altered, since
  it may belong to another check. The pagination cursor is not cleaned (it is sent back to GitHub
  as is). Whether GitHub accepts such names has not been verified.
- `jq` is not required. Without it (`--from-data` on a machine with no `jq`, and the error
  messages of `gh`) the same cleaning is done byte by byte: bytes that are not valid UTF-8 cannot
  be told apart from a control sequence, so every non-ASCII byte of such a text becomes `?`
  (a valid accent is kept). With `jq` an invalid byte becomes U+FFFD instead. In both cases a name
  that cleaning altered is never reported `ok`. If the data file cannot be read or cleaned, the
  exit code is `2`, never `CLEAN`.
- The base branch is put into the URL from the name GitHub gave, percent-encoded before any
  cleaning (a name with `/`, `#`, `?` or `%` reads the rules of its own branch). The rules of
  the branch (`GET repos/{o}/{r}/rules/branches/{base}`) are read page by page; a page that cannot
  be read makes the rules unreadable, never the first page alone.
- Only the head commit of the pull request is inspected. Merge queue runs are not.
- Required workflows defined in rulesets are not read.
- `--deep` costs one API call per required job published by GitHub Actions. A required check
  published by another app (a CLA bot, an external CI) has no step data: the report says so
  in a `note` line (`no step data, <check> published by <app>, not GitHub Actions`; a
  commit status says `a commit status`), and the verdict is the same as without `--deep`. If the steps of a GitHub Actions job cannot be
  read, the verdict is `UNREADABLE`.
  `HOLLOW_GREEN` is a heuristic: some jobs legitimately do all their work in one step.
- Skipped jobs behind a gate are often intended (path filters, conditions). `BEHIND_THE_GATE`
  tells you they exist, not that they should have run.

## Tests

`bash test-fast.sh` (which runs `test/run.sh`) classifies the fixtures in `test/fixtures/` and runs the whole command
against a test double of `gh` (`test/fakebin/gh`, `test/gh/`), without network access.

## More

https://runtally-tools.bdelpech.chatgpt.site/?via=cc-ghext
