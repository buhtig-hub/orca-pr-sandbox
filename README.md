# orca-pr-sandbox

Throwaway repository for trying a pull request UI against real GitHub. Everything here is made up.

```sh
./seed.sh                          # close open PRs and create the set again
REVIEWER=<second-login> ./seed.sh  # also: reviews, review requests and a PR by that account
```

| PR | State |
| --- | --- |
| ready | checks pass |
| failing | a check fails |
| slow | a check runs for 10 minutes |
| cancelled | the run cancels itself |
| draft | draft |
| comments | unresolved review threads |
| conflict | conflicts with `main` |
| no-checks | targets `develop`, where no workflow runs |
| merged | already merged |

`main` requires the `build` check and resolved conversations. Auto-merge is on.
