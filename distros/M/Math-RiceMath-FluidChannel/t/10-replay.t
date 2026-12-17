package main;
use 5.020;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";

require Replay;
require Test2::V0;
Test2::V0->import;
if ( !-e "$Bin/../../.git" && !$ENV{RICEMATH_FLUID_CHANNEL_RESULTS} ) {
    plan( skip_all => 'repository fixture results required' );
}

my $path = Replay::results_path();

# Given an unset override, when replay starts, then the failure names the variable.
{
    local $ENV{RICEMATH_FLUID_CHANNEL_RESULTS} = undef;
    like(
        dies( sub { Replay::results_path() } ),
        qr/RICEMATH_FLUID_CHANNEL_RESULTS/xms,
        'missing results variable is diagnosed'
    );
}

# Given the Rust stream, when every row uses the public Perl API, then all bits and errors match.
my $report = Replay::replay($path);
note($_) for @{ $report->{messages} };
note("Perl replay: $report->{count} rows; $report->{differences} differences");
is( $report->{differences}, 0, 'every status, result bit and detail field equals Rust' );

# Given the complete stream, when counted, then END agrees and every function has both precisions.
is( $report->{count}, $report->{end}, 'R count equals END' );
for my $name ( Replay::function_names() ) {
    for my $precision (qw(f64 f32)) {
        ok( $report->{seen}{"$precision:$name"}, "$precision $name has a row" );
    }
}
my @exports = map { ( $_, "${_}_f32" ) } Replay::function_names();
is( [ sort @exports ],
    [ sort @Math::RiceMath::FluidChannel::EXPORT_OK ],
    'replay table covers every public function'
);

# Given malformed bit text, when decoded, then replay rejects it instead of rounding it.
like(
    dies( sub { Replay::from_bits('invalid') } ),
    qr/Invalid[ ]f64[ ]bits/xms,
    'malformed bit pattern is diagnosed'
);
done_testing();
1;
