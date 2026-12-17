package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test2::V0;
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

plan( skip_all => 'repository results required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
    && !length( $ENV{RICEMATH_FRAME_RESULTS} // q{} );

croak 'RICEMATH_FRAME_RESULTS must name the Rust fixture results file'
    if !defined $ENV{RICEMATH_FRAME_RESULTS} || !length $ENV{RICEMATH_FRAME_RESULTS};
require Replay;

# Given a checkout with an unset environment variable, the test names the missing input.
if ( -e File::Spec->catfile( $Bin, '..', '..', '.git' ) ) {
    local %ENV = %ENV;
    delete $ENV{RICEMATH_FRAME_RESULTS};
    my $error  = gensym;
    my $pid    = open3( undef, my $output, $error, $^X, '-Iperl/lib', "$Bin/10-replay.t" );
    my $stderr = do { local $/ = undef; <$error> };
    close $error  or croak 'cannot close child stderr';
    close $output or croak 'cannot close child stdout';
    waitpid $pid, 0;
    isnt( $?, 0, 'missing environment fails' );
    like( $stderr, qr/RICEMATH_FRAME_RESULTS/msx, 'missing environment diagnostic names variable' );
}

# Given signed zero in either precision, when packed, then the sign bit survives.
is( Replay::bits( Replay::number('8000000000000000'), 'f64' ),
    '8000000000000000', 'f64 signed zero bits' );
is( Replay::bits( Replay::number('8000000000000000'), 'f32' ), '80000000', 'f32 signed zero bits' );

# Given C ABI records, replay compares encoded argument positions without translation.
# Given Rust records, when every row calls the public API, then status, bits and field agree.
my $report = Replay::run( $ENV{RICEMATH_FRAME_RESULTS} );
note($_) for @{ $report->{messages} };
note("replayed $report->{count} rows; END $report->{end}; $report->{differences} differences");
is( $report->{differences}, 0, 'every R line has equal status, bits and detail field' );

# Given the complete stream, when counted, then END and both-precision coverage agree.
is( $report->{count}, $report->{end}, 'R count equals END' );
for my $name ( Replay::names() ) {
    for my $type (qw(f64 f32)) {
        ok( $report->{seen}{"$type:$name"}, "$type $name has a record" );
    }
}
done_testing;
1;
