package main;
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import;

skip_all('repository checkout required') if !-e "$Bin/../../.git";
require Math::RiceMath::Paraxial;

sub text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $value = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    return $value;
}

my $root      = "$Bin/../..";
my @requested = qw(thick_lens_matrix thick_lens_focal_length thin_lens_image abbe_number
    partial_dispersion axial_colour achromat_powers secondary_spectrum propagation thin_lens
    curved_mirror curved_interface compose grin_medium matrix_power system_matrix trace_ray
    real_refract real_transfer determinant surface_seidel system_seidel stop_shift_seidel
    thin_lens_seidel best_form_shape);
my @missing = qw(achromat_powers matrix_power system_seidel);
my %missing = map { $_ => 1 } @missing;
my $header  = text("$root/capi/include/ricemath_paraxial.h");
my %exports = map { $_ => 1 } $header =~ /int32_t\s+rm_paraxial_(\w+)\(/gxms;

# Given this row's names, when compared to C, then all have C exports.
is( [ sort grep { !$exports{$_} } @requested ], [], 'All requested C exports exist' );
for my $name (@requested) {
    for my $suffix ( q{}, '_f32' ) {
        is( !!$exports{"$name$suffix"}, 1, "$name$suffix C availability" );
        is( !!Math::RiceMath::Paraxial->can("$name$suffix"),
            !$missing{$name}, "$name$suffix Perl availability" );
    }
}
my $pod = text("$root/perl/lib/Math/RiceMath/Paraxial.pm");
$pod =~ s/.*?__END__//xms;

# Given all public names, when POD is inspected, then each exported name is documented.
for my $name (@Math::RiceMath::Paraxial::EXPORT_OK) {
    like( $pod, qr/\b\Q$name\E\b/xms, "POD covers $name" );
}
my $source       = text("$root/wasm/src/lib.rs");
my ($name_table) = $source =~ /FUNCTION_NAMES.*?=\s*\[(.*?)\];/xms;
my @names        = $name_table =~ /c"(\w+)"/gxms;
my %requested    = map { $_ => 1 } @requested;
my @table        = @Math::RiceMath::Paraxial::FFI::TABLE;
is( scalar @Math::RiceMath::Paraxial::FFI::TABLE, 42, 'C table remains complete' );
my %rows = map { $_->[0] => $_ } @table;
my ( %seen, %skipped );

sub arguments {
    my ( $base, $input ) = @_;
    my @values = map { unpack 'd>', pack 'H*', $_ } split /;/xms, $input;
    my @args;
    for my $parameter ( split /,/xms, $rows{$base}[1] ) {
        my ( $argument, $kind ) = split /:/xms, $parameter;
        next if $kind eq 'size';
        if ( $argument eq 'elements' ) {
            my @matrices;
            while (@values) {
                push @matrices, { map { $_ => shift @values } qw(a b c d) };
            }
            push @args, \@matrices;
        }
        elsif ( exists $Math::RiceMath::Paraxial::FFI::FIELDS{$kind} ) {
            push @args,
                { map { $_ => shift @values } @{ $Math::RiceMath::Paraxial::FFI::FIELDS{$kind} } };
        }
        else { push @args, shift @values; }
    }
    return @args;
}

sub replay {

    # Given generated inputs, when bound functions run, then bits match one Rust core run:
    # the gate's fixture_results example. No reference values are entered by hand.
    for my $line ( split /\n/xms,
        text( $ENV{RICEMATH_PARAXIAL_RESULTS} // "$root/target/perl/fixture_results.tsv" ) )
    {
        next if $line !~ /^R\t/xms;
        my ( undef, $precision, $id, $case, $input, $output, $status, $field ) = split /\t/xms,
            $line;
        my $base = $names[$id];
        next if !$requested{$base};
        if ( $missing{$base} ) {
            $skipped{$base}++;
        SKIP: { skip( "Deferred Perl binding: $base ($case)", 1 ); }
            next;
        }
        my $name   = $base . ( $precision eq 'f32' ? '_f32' : q{} );
        my $result = eval { Math::RiceMath::Paraxial->can($name)->( arguments( $base, $input ) ) };
        my $error  = $EVAL_ERROR;
        if ($status) {
            my $kind = $status & 255;
            isa_ok( $error,
                'Math::RiceMath::Paraxial::Error::' . ( $kind == 1 ? 'InvalidInput' : 'NoValue' ) );
            is( [ $error->kind, $error->field ],
                [ $kind,        $field eq '-' ? q{} : $field ],
                "$name $case core detail"
            );
            next;
        }
        is( $error, q{}, "$name $case succeeds" );
        my @actual
            = ref $result eq 'HASH'
            ? @{$result}{ @{ $Math::RiceMath::Paraxial::FFI::FIELDS{ $rows{$base}[2] } } }
            : ($result);
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /;/xms, $output;
        my $format   = $precision eq 'f32' ? 'f*' : 'd*';
        is( pack( $format, @actual ), pack( $format, @expected ), "$name $case bits" );
        $seen{$name}{$input} = 1;
    }
    return;
}
replay();
is( [ sort keys %skipped ], [ sort @missing ], 'Replay skips exactly the deferred Perl names' );
for my $base ( grep { !$missing{$_} } @requested ) {
    for my $suffix ( q{}, '_f32' ) {
        my $name = "$base$suffix";
        cmp_ok( scalar keys %{ $seen{$name} // {} },
            '>=', 2, "$name has two distinct valid inputs" );
    }
}

# Given invalid lens, matrix and Seidel inputs, when called, then all C fields survive.
for my $suffix ( q{}, '_f32' ) {
    for my $case (
        [ thick_lens_matrix => [ 1, -1, 1, 0, 1 ], 1025, 'lens_index',   'must be greater than 0' ],
        [ thin_lens         => [0],                257,  'focal_length', 'must not be 0' ],
        [ best_form_shape   => [ 0, 0 ],           257,  'lens_index',   'must be greater than 1' ]
        )
    {
        my ( $base, $args, $status, $field, $reason ) = @{$case};
        my $failed = !eval { Math::RiceMath::Paraxial->can("$base$suffix")->( @{$args} ); 1; };
        my $error  = $EVAL_ERROR;
        ok( $failed, "$base$suffix fails" );
        isa_ok( $error, 'Math::RiceMath::Paraxial::Error::InvalidInput' );
        is( [   map { $error->$_ }
                    qw(status kind kind_name position field reason expected found
                    index expected_value found_value)
            ],
            [ $status, 1, 'invalid_input', ( $status >> 8 ) - 1, $field, $reason, (undef) x 5 ],
            "$base$suffix complete C detail"
        );
    }
    my $system   = Math::RiceMath::Paraxial->can("system_matrix$suffix");
    my $identity = { a => 1, b => 0, c => 0, d => 1 };
    is( $system->( [] ),                   $identity, "Empty system$suffix is identity" );
    is( $system->( [ ($identity) x 64 ] ), $identity, "64 matrices$suffix accepted" );

    # C rejects an excessive count before reading any element, even an invalid payload.
    my $failed = !eval { $system->( [ ( [] ) x 65 ] ); 1; };
    my $error  = $EVAL_ERROR;
    ok( $failed, "65 matrices$suffix rejected" );
    isa_ok( $error, 'Math::RiceMath::Paraxial::Error::InvalidInput' );
    is( [   map { $error->$_ }
                qw(status kind kind_name position field reason expected found
                index expected_value found_value)
        ],
        [   513, 1, 'invalid_input', 1, 'elements_len', 'must not be greater than 64',
            64,  65, (undef) x 3
        ],
        "System$suffix length C detail"
    );
}
done_testing();
1;
