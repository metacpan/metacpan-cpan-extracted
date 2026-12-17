#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
require Test2::V0;
Test2::V0->import();
require Replay;
plan( skip_all => 'repository checkout or RICEMATH_PLATES_SHELLS_RESULTS required' )
    if !-e File::Spec->catdir( $Bin, '..', '..', '.git' )
    && !defined $ENV{RICEMATH_PLATES_SHELLS_RESULTS};

# Given R records, when public Perl subs replay them, then status, bits and field match.
my %seen;
my $differences = 0;
my ( $count, $end ) = Replay::read_results(
    sub {
        my ($case) = @_;
        $seen{ $case->{precision} }{ $case->{name} }++;
        my $difference = Replay::compare_call($case);
        if ( defined $difference ) {
            note($difference) if $differences < 10;
            $differences++;
        }
    }
);
note("Replayed $count R records; END $end; $differences differences (first ten shown)");
is( $differences, 0, 'Every R record has equal status, result bits and detail field' );

# Given a complete stream, when counted, then END and both function catalogs agree.
is( $count, $end, 'R count equals END' );
ok( $count > 0, 'Stream contains R records' );
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} // {} } ],
        [ sort( Replay::function_names() ) ],
        "$precision covers every function"
    );
}

# Given an unset variable, when results are requested, then the error names it.
{
    local $ENV{RICEMATH_PLATES_SHELLS_RESULTS} = undef;
    like(
        dies(
            sub {
                Replay::read_results( sub {return} );
            }
        ),
        qr/RICEMATH_PLATES_SHELLS_RESULTS/xms,
        'Missing results variable is fatal'
    );
}
done_testing();
