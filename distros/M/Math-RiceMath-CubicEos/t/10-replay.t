package main;

use strict;
use warnings;

use Test2::V0;
use Carp       qw( croak );
use English    qw( -no_match_vars );
use File::Temp qw( tempfile );
use FindBin    qw( $Bin );
use IPC::Open3 qw( open3 );
use Symbol     qw( gensym );
use lib "$Bin/lib";
use Replay;

my $path = $ENV{RICEMATH_CUBIC_EOS_RESULTS};
if ( ( !defined $path || !length $path ) && !-e "$Bin/../../.git" ) {
    plan skip_all => 'repository checkout required: RICEMATH_CUBIC_EOS_RESULTS is unset';
}
die "RICEMATH_CUBIC_EOS_RESULTS must name the Rust fixture results file\n"
    if !defined $path || !length $path;

# Given logical positions, translation counts the documented C length parameters.
is Replay::c_status( 'rachford_rice', 513 ),  769,  'second vector follows its length';
is Replay::c_status( 'wilson_flash',  1025 ), 1537, 'pressure follows two lengths';
is Replay::c_status( 'ln_phi',        1793 ), 1793, 'output follows omitted work';
is Replay::c_status( 'pt_flash',      1793 ), 1793, 'last output follows omitted work';
is Replay::c_status( 'pure_a',        513 ),  513,  'component position stays unchanged';
is Replay::c_status( 'pt_flash',      2 ),    2,    'kind without position stays unchanged';
like dies { Replay::c_status( 'pt_flash', 1281 ) }, qr/No\sC\sargument/xms,
    'omitted work has no C position';

# Given an unset variable, the test script must fail and name it.
{
    local $ENV{RICEMATH_CUBIC_EOS_RESULTS} = undef;
    delete $ENV{RICEMATH_CUBIC_EOS_RESULTS};
    my $err = gensym;
    my $pid = open3( my $input, my $output, $err, $EXECUTABLE_NAME,
        '-I', "$Bin/../lib", "$Bin/10-replay.t" );
    close $input or croak "Cannot close child input: $OS_ERROR";
    my $message = do { local $INPUT_RECORD_SEPARATOR = undef; <$err> };
    my $stdout  = do { local $INPUT_RECORD_SEPARATOR = undef; <$output> };
    waitpid $pid, 0;
    isnt $CHILD_ERROR, 0, 'unset results variable fails';
    like $message, qr/RICEMATH_CUBIC_EOS_RESULTS/xms, 'failure names results variable';
    is $stdout, q{}, 'unset variable fails before replay';
}

# Given the Rust results, every row must preserve status, bits, and detail field.
my $report = Replay::replay($path);
note $_ for @{ $report->{differences} };
note "Perl replay: $report->{count} rows, $report->{errors} error rows, "
    . "$report->{translated} translated rows, $report->{mismatches} differences";
is $report->{mismatches}, 0, 'every R line has equal status, bits, and detail field';

# Given END, the row count and coverage must include every public precision.
is $report->{count}, $report->{end}, 'R count equals END';
is [ sort keys %{ $report->{seen} } ], [ sort @Math::RiceMath::CubicEos::EXPORT_OK ],
    'every public function has a row';

# Given malformed framing, the reader must reject missing or repeated END rows.
sub framed {
    my ($text) = @_;
    my ( $fh, $sample ) = tempfile( UNLINK => 1 );
    print {$fh} $text or croak "Cannot write replay sample: $OS_ERROR";
    close $fh         or croak "Cannot close replay sample: $OS_ERROR";
    return Replay::replay($sample);
}
like dies { framed(q{}) },              qr/Missing\sEND/xms,         'reject missing END';
like dies { framed("END 0\nEND 0\n") }, qr/Row\safter\sEND/xms,      'reject repeated END';
like dies { framed("END 0\nR\n") },     qr/Row\safter\sEND/xms,      'reject row after END';
like dies { framed("R\n") },            qr/eight\sR\sfields/xms,     'reject short row';
like dies { Replay::from_bits('bad') }, qr/Invalid\sfloat\sbits/xms, 'reject malformed bits';
done_testing;

1;
