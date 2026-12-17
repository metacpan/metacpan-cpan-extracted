package main;
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use English    qw(-no_match_vars);
use FindBin    qw($Bin);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);
use lib "$Bin/lib";
require Test2::V0;
Test2::V0->import;
skip_all('repository checkout required for fixture results')
    if replay_requires_checkout();
require Replay;

my $path = $ENV{RICEMATH_PARAXIAL_RESULTS}
    or croak "RICEMATH_PARAXIAL_RESULTS must name the native fixture results file";

# Given no results variable, when this test runs, then it fails and names the variable.
{
    local $ENV{RICEMATH_PARAXIAL_RESULTS} = undef;
    delete $ENV{RICEMATH_PARAXIAL_RESULTS};
    my $stderr = gensym;
    my $pid    = open3( undef, my $stdout, $stderr, $EXECUTABLE_NAME,
        '-I', "$Bin/../lib", "$Bin/10-replay.t" );
    my $error = do { local $INPUT_RECORD_SEPARATOR = undef; <$stderr> };
    close $stderr or croak "Cannot close child stderr: $OS_ERROR";
    close $stdout or croak "Cannot close child stdout: $OS_ERROR";
    waitpid $pid, 0;
    ok( $CHILD_ERROR != 0, 'Unset results variable fails' );
    like( $error, qr/RICEMATH_PARAXIAL_RESULTS/xms, 'Failure names the results variable' );
}
my $replay = Replay::run($path);

# Given the catalog, when inspected, then only the owner-listed exports are absent.
is( $replay->{missing},
    [   sort qw(achromat_powers divergence_half_angle_m2
            gouy_phase_hermite_gauss gouy_phase_laguerre_gauss matrix_power rayleigh_range_m2
            system_seidel)
    ],
    'Exact missing public functions'
);
is( [ sort keys %{ $replay->{skipped} } ], $replay->{missing}, 'Only listed functions skipped' );

# Given the transport, when read, then END counts all R lines and every function has both precisions.
is( $replay->{count},  $replay->{end}, 'R count equals END' );
is( $replay->{unseen}, [],             'Every function has a row in both precisions' );

# Given each available row, when called publicly, then status, bits and field match Rust.
note($_) for @{ $replay->{messages} };
note(
    "Status differences: $replay->{status_differences}; bit differences: $replay->{bit_differences}; field differences: $replay->{field_differences}"
);
note(
    "Rows: $replay->{count}; replayed: $replay->{replayed}; skipped: $replay->{skip_count}; differences: $replay->{differences}"
);
is( $replay->{differences}, 0, 'All available rows have equal status, bits and detail field' );

# Given changed transport results, when compared, then each mismatch kind is reported.
open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
my %examples;
while ( my $line = <$fh> ) {
    chomp $line;
    my @cells = split /\t/xms, $line;
    next if $cells[0] ne 'R' || $cells[2] ne '0';
    $examples{ $cells[1] }{ $cells[6] ? 'error' : 'success' } //= \@cells;
}
close $fh or croak "Cannot close $path: $OS_ERROR";
for my $precision (qw(f64 f32)) {
    for my $kind (qw(bit status field)) {
        my @cells = @{ $examples{$precision}{ $kind eq 'bit' ? 'success' : 'error' } };
        if ( $kind eq 'bit' ) {
            my @values  = Replay::decode_values( $cells[5] );
            my $format  = $precision eq 'f32' ? 'f<' : 'd<';
            my $integer = $precision eq 'f32' ? 'L<' : 'Q<';
            $values[0] = unpack $format, pack $integer,
                ( unpack $integer, pack $format, $values[0] ) ^ 1;
            $cells[5] = join ';', map { Replay::bits( $_, 'f64' ) } @values;
        }
        elsif ( $kind eq 'status' ) {
            $cells[6] += 256;
        }
        else {
            $cells[7] = 'incorrect_field';
        }
        my %changed = ( %{$replay}, seen => {}, messages => [] );
        Replay::check_row( \%changed, join "\t", @cells );
        is( $changed{differences},              1, "$precision detects changed $kind" );
        is( $changed{ $kind . '_differences' }, 1, "$precision counts changed $kind" );
        like( $changed{messages}[0], qr/\Q$cells[3]\E/xms, 'Difference names the fixture row' );
    }
}

rare_status_codes_decode();
done_testing();

sub rare_status_codes_decode {

    # Given C rare statuses, when decoded, then preserve the exception class and details.
    open my $header_fh, '<', "$Bin/../../capi/include/ricemath_paraxial.h"
        or croak "Cannot read C header: $OS_ERROR";
    my $header = do { local $INPUT_RECORD_SEPARATOR = undef; <$header_fh> };
    close $header_fh or croak "Cannot close C header: $OS_ERROR";
    for my $row (
        [ 'NULL_POINTER',  'null_pointer',  'NullPointer' ],
        [ 'PANIC',         'panic',         'Panic' ],
        [ 'UNKNOWN_ERROR', 'unknown_error', 'UnknownError' ]
        )
    {
        my ( $constant, $name, $class ) = @{$row};
        my ($kind) = $header =~ /\#define\s+RM_PARAXIAL_\Q$constant\E\s+(\d+)/xms;
        ok( defined $kind, "$constant exists in C header" );
        for my $position ( 0, 1, 7 ) {
            my $status = $kind + 256 * $position;
            my $detail = Math::RiceMath::Paraxial::FFI::Detail->new;
            $detail->code($status);
            $detail->set(0);
            $detail->field('out');
            $detail->reason('synthetic failure');
            my $returned
                = eval { Math::RiceMath::Paraxial::Error->from_detail( $status, $detail ); };
            my $error = $EVAL_ERROR;
            ok( !defined $returned, "$constant throws" );
            isa_ok( $error, 'Math::RiceMath::Paraxial::Error::' . $class );
            isa_ok( $error, 'Math::RiceMath::Paraxial::Error' );
            is( [ $error->status, $error->kind, $error->kind_name ],
                [ $status,        $kind,        $name ],
                "$constant status and kind"
            );
            is( $error->position, $position ? $position - 1 : undef, "$constant position" );
            is( [ $error->field, $error->reason ],
                [ 'out',         'synthetic failure' ],
                "$constant detail text"
            );
            is( [   $error->expected,       $error->found, $error->index,
                    $error->expected_value, $error->found_value
                ],
                [ undef, undef, undef, undef, undef ],
                "$constant unset numbers"
            );
        }
    }
    return;
}

sub replay_requires_checkout {
    return !-e "$Bin/../../.git" && !$ENV{RICEMATH_PARAXIAL_RESULTS};
}

1;
