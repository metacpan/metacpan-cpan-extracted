package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay ();

# Given a tarball outside a clone and no results path, when run, then skip.
plan( skip_all => 'repository checkout or RICEMATH_DYNAMICS_RESULTS required' )
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_DYNAMICS_RESULTS};

# Given no results path, when replay starts, then it names the required variable.
{
    local $ENV{RICEMATH_DYNAMICS_RESULTS} = undef;
    delete $ENV{RICEMATH_DYNAMICS_RESULTS};
    like(
        dies { Replay::run() },
        qr/RICEMATH_DYNAMICS_RESULTS/xms,
        'missing results variable is an error'
    );
}

# Given native results, when every row runs, then status, bits and detail field agree.
my $report = Replay::run();
note($_) for @{ $report->{messages} };
note("Perl replay: $report->{count} rows, $report->{differences} differences");
note("Statuses: $report->{statuses}{success} success, $report->{statuses}{error} error");
is( $report->{differences}, 0, 'all rows have equal status, bits and detail field' );
ok( $report->{statuses}{success}, 'success rows compare result bits' );
ok( $report->{statuses}{error},   'error rows compare full C status codes and detail fields' );

# Given the stream, when counted, then END agrees and every precision has every function.
is( $report->{count}, $report->{end}, 'R count equals END' );
for my $name ( Replay::function_names() ) {
    for my $precision (qw(f64 f32)) {
        ok( $report->{seen}{"$precision:$name"}, "$precision $name has a row" );
    }
}
done_testing;
1;
