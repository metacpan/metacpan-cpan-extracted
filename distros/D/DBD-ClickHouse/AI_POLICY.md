# AI and Automation Policy for DBD::ClickHouse

This file follows the CPAN-Security "Metadata v3 Automation Policy" draft
(`automation-policy.md`). The draft is not final; the values below are
stated in its terms.

| Field                     | Value               |
|---------------------------|---------------------|
| `version`                 | 1                   |
| `distribution`            | DBD-ClickHouse      |
| `code_generation`         | `machine_generated` |
| `automated_contributions` | `none`              |
| `automated_actions`       | `none`              |

## Summary

- **Code generation.** Much of the code, tests, and documentation was
  written with the help of an AI assistant (`machine_generated`).
- **Human review.** The maintainer, Mike Schienle (PAUSE ID MSCHIENLE),
  reviews every change, runs the test suite, and tests the module against
  a real ClickHouse server before each release.
- **Releases.** Releases are made only by the maintainer, by hand. No tool
  uploads a release to PAUSE or CPAN.
- **Production use.** The maintainer uses DBD::ClickHouse in production, in his
  own weather-data processing pipelines.
- **No automated merges.** No bot or agent merges changes or closes issues
  without the maintainer's review. There is no CI automation that changes
  the code.
- **Contributions.** Contributions that are machine-generated and submitted
  without human review are not accepted.

## Contact

Mike Schienle <mschienle@cpan.org>
