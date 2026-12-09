use strict;
use warnings;

use Test::More;

# Retired (item 77): everything this test pinned has left the tree. The
# GitHub workflow whose coverage wiring it validated was consolidated
# away in 7f63776b, and both gate scripts it drove -
# script/check-all-metric-coverage and script/coverage-gate - were
# deleted in the item 53 slice 5 tidy. Jenkins is the CI this tree runs
# on, and t/34-scorecard-guardrails.t pins the workflows' absence. The
# file is kept as a recorded skip so the retirement and its reason stay
# in the tree; the POD below is the historical record of what it held.
plan skip_all =>
    'retired: the workflow and the coverage-gate scripts this test pinned no longer exist in the tree (item 77)';

__END__

=head1 NAME

t/107-all-metric-coverage-gate.t - acceptance contract for the all-metric coverage gate (retired)

=head1 PURPOSE

This test verified that the repository coverage gate accepts only a
Devel::Cover report whose C<lib/> Total row is 100.0 for statement,
subroutine, branch, and condition coverage. It also verified that missing,
malformed, or below-target reports fail closed and that CI invokes the gate.
It is retired: the workflow and the gate scripts it pinned no longer exist
in the tree, so the file now records a skip with its reason and runs no
assertions.

=head1 WHY IT EXISTS

The previous CI check requested only statement and subroutine coverage, so
branch and condition regressions could pass. These executable BDD scenarios
prevented the repository workflow and parser from weakening that contract.
The gate covered Perl modules under C<lib/>; it disabled optional gcov output
from compiled XS artefacts so extra C-file tables and diagnostics could not
contaminate the Perl coverage report. XS behavior remains protected by native
functional regression tests. The retirement is recorded here rather than by
deletion so the reason stays with the file: the GitHub workflows were
consolidated away in 7f63776b, the gate scripts were deleted in the item 53
slice 5 tidy, and coverage enforcement now lives in the Jenkins proof
configuration.

=head1 WHEN TO USE

It does not run. Read it as the historical record of the all-metric coverage
contract the GitHub workflow era enforced; the live coverage gate is the
Jenkins proof's, and t/34-scorecard-guardrails.t pins the workflows' absence.

=head1 HOW TO USE

Run C<prove -lv t/107-all-metric-coverage-gate.t> and it reports the
retirement skip with its reason. There are no scenarios left to extend; a
future coverage contract belongs in a new test written against the Jenkins
proof shape.

=head1 WHAT USES IT

Nothing runs it. The full Perl test suite loads the file and records the
skip, which is how the retirement stays visible in every run.

=head1 EXAMPLES

Example 1 (historical):

  prove -lv t/107-all-metric-coverage-gate.t

Ran the focused acceptance scenarios while the gate existed.

Example 2 (historical):

  cover -report text -select_re '^lib/' \
    -coverage statement -coverage branch \
    -coverage condition -coverage subroutine \
    | perl script/check-all-metric-coverage

Verified a collected coverage database using the same gate as CI, while
script/check-all-metric-coverage existed.

=cut
