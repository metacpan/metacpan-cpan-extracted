use strict;
use warnings;

use FindBin;
use File::Spec;
use Test::More;

# The D1 pins (Hugo's last-minute scan of PR 186, the item 53
# slice 5 landing). The slice deletes the script forms of the
# gates; their working lives are the t/lib module forms the
# tests invoke (Local::CoverageGate, Local::DeclaredChainAudit).
# Live guidance in the tree still sends readers to two of the
# deleted scripts as the way to run those gates. These pins
# fail while any of the live guidance sites names a deleted
# script path, and pass when each site names its gate in the
# module form. Historical mentions are out of scope by design:
# the files pinned here are the live sites Hugo named, and the
# record files (Changes, FIXED_BUGS.md, provenance comments,
# the t/15 exclusion fixture) are not among them.

my $root = File::Spec->catdir( $FindBin::Bin, '..' );

# The slice 5 deletion set: the 23 files the landing branch
# removes under script/, read from the branch diff at
# 9f210eec. A live guidance site must name none of them.
my @DELETED = qw(
    audit-action-pins
    check-all-metric-coverage
    coverage-gate
    cpan-audit-declared-chain
    markdown-coverage-gate
    pod-coverage-gate
    problem48-collector-config-benchmark
    problem48-config-alias-mce-benchmark
    problem48-html-attribute-escape-benchmark
    problem48-indicator-list-benchmark
    problem48-indicator-watch-benchmark
    problem48-inline-html-escape-benchmark
    problem48-inline-xs-benchmark
    problem48-mce-scaling-benchmark
    problem48-memoize-benchmark
    problem48-page-id-benchmark
    problem48-resident-path-benchmark
    problem48-saved-page-route-benchmark
    problem48-skill-layer-inventory-benchmark
    problem48-stash-decode-benchmark
    problem48-status-route-benchmark
    problem48-template-service-benchmark
    select-ci-platforms
);

my @SITES = (
    {   file   => File::Spec->catfile( 'script', 'cpan-audit-project' ),
        gate   => 'the declared-chain audit',
        module => 'Local::DeclaredChainAudit',
    },
    {   file   => File::Spec->catfile( 'docs', 'gate-map.md' ),
        gate   => 'the declared-chain audit',
        module => 'Local::DeclaredChainAudit',
    },
    {   file => File::Spec->catfile(
            'lib', 'Developer', 'Dashboard', 'Guide', 'Maintainer.pod'
        ),
        gate   => 'the coverage gate',
        module => 'Local::CoverageGate',
    },
    {   file   => 't/03-web-app.t',
        gate   => 'the coverage gate',
        module => 'Local::CoverageGate',
    },
    {   file   => 't/115-collectorrunner-coverage-2.t',
        gate   => 'the coverage gate',
        module => 'Local::CoverageGate',
    },
);

# Checkout-only gate, in the shape the sibling metadata
# files use: the live guidance sites include files a release
# tarball does not ship (the audit script and the gate map),
# so where any site or module form is absent this file skips
# with its reason instead of dying on the first missing read.
my @ABSENT = grep { !-f File::Spec->catfile( $root, $_ ) } (
    ( map { $_->{file} } @SITES ),
    File::Spec->catfile( 't', 'lib', 'Local', 'CoverageGate.pm' ),
    File::Spec->catfile( 't', 'lib', 'Local', 'DeclaredChainAudit.pm' ),
);
plan skip_all =>
    'checkout-only live-guidance gate; a site it reads is absent in this tree: '
    . join( ', ', @ABSENT )
    if @ABSENT;

sub _read {
    my ($rel) = @_;
    my $path = File::Spec->catfile( $root, $rel );
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

# The module forms the positives point at are real files in
# this tree, so a green pin can never be satisfied by naming a
# module that does not exist.
ok( -f File::Spec->catfile( $root, 't', 'lib', 'Local', 'CoverageGate.pm' ),
    'the coverage gate module form exists at t/lib/Local/CoverageGate.pm' );
ok( -f File::Spec->catfile( $root, 't', 'lib', 'Local', 'DeclaredChainAudit.pm' ),
    'the declared-chain audit module form exists at t/lib/Local/DeclaredChainAudit.pm' );

for my $site (@SITES) {
    my $text = _read( $site->{file} );
    my @offenders = grep { index( $text, "script/$_" ) >= 0 } @DELETED;
    is( scalar @offenders, 0,
        "$site->{file} names no deleted script path" );
    diag("deleted script paths named: @offenders") if @offenders;
    ok( index( $text, $site->{module} ) >= 0,
        "$site->{file} names $site->{gate} in its module form $site->{module}" );
}

# The two sharpest sites, pinned at the region itself: the
# refusal escape route a user is handed, and the gate map row
# a release judge is told to trust.
{
    my $text  = _read( File::Spec->catfile( 'script', 'cpan-audit-project' ) );
    my $start = index( $text, 'To audit the product against a shared tree' );
    my $end   = index( $text, 'To audit an isolated root' );
    my $region = ( $start >= 0 && $end > $start )
        ? substr( $text, $start, $end - $start )
        : '';
    ok( length $region && index( $region, 'script/cpan-audit-declared-chain' ) < 0,
        'the cpan-audit-project refusal escape route names no deleted script' );
    ok( length $region && index( $region, 'Local::DeclaredChainAudit' ) >= 0,
        'the cpan-audit-project refusal escape route names Local::DeclaredChainAudit' );
}
{
    my $text = _read( File::Spec->catfile( 'docs', 'gate-map.md' ) );
    my ($row) = grep { index( $_, '100% CVE FREE' ) >= 0 }
        split /\n/, $text;
    $row = '' if !defined $row;
    ok( length $row && index( $row, 'script/cpan-audit-declared-chain' ) < 0,
        'the gate-map CVE row names no deleted script' );
    ok( length $row && index( $row, 'Local::DeclaredChainAudit' ) >= 0,
        'the gate-map CVE row names Local::DeclaredChainAudit' );
}

done_testing();

__END__

=head1 NAME

t/1035-live-guidance-gate-forms.t - live guidance names the gates in their module forms

=head1 PURPOSE

Pins Hugo's D1 finding on PR 186: the live guidance sites that
direct readers to the coverage gate and the declared-chain
audit must name those gates as they now run - the t/lib
module forms the tests invoke - and must name none of the
script paths the slice 5 landing deletes.

=head1 WHY IT EXISTS

The slice 5 landing deletes the script forms of the gates.
Nothing executable reaches for them, but the tree's own
instructions still did: the refusal message of the surviving
script/cpan-audit-project handed users the deleted
script/cpan-audit-declared-chain as its escape route, the
gate map named the same deleted command as the audit to
trust, and the maintainer guide and two test files' POD
examples named the deleted script/coverage-gate. A reader
following the project's own guidance reaches a command that
does not exist; for the CVE gate that risks the check being
skipped or improvised.

=head1 WHEN TO USE

Run whenever a gate's entry point moves, a script under
script/ is deleted, or the live guidance files change
(script/cpan-audit-project, the gate map document, the maintainer
guide, or the POD of the pinned test files).

=head1 HOW TO USE

    prove -v t/1035-live-guidance-gate-forms.t

The file reads the five live guidance sites as text and
asserts both directions per site: no deleted script path is
named, and the gate's module form is named. Two region
assertions pin the refusal escape route and the gate map's
CVE row directly.

=head1 WHAT USES IT

Nothing calls this file directly. It guards the correction
of the D1 finding on the slice 5 landing branch: the pins
stand red at the branch head and go green when the fix
commits repoint the five sites.

=head1 EXAMPLES

A failing site reports as: not ok - the gate map names
no deleted script path, with a diagnostic listing the
deleted paths the file still names.

=head1 EXPECTED STATE

All five live guidance sites name their gates in the t/lib
module forms (Local::CoverageGate, Local::DeclaredChainAudit)
and name none of the 23 deleted script paths.

=cut
