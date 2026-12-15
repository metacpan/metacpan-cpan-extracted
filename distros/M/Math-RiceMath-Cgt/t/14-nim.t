#!/usr/bin/env perl

use strict;
use warnings;

use Carp    qw(croak);
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($Bin);
use lib File::Spec->catdir( $Bin, 'lib' );

require Test2::V0;
Test2::V0->import;
require Math::RiceMath::Cgt;
my @NAMES = qw(
    nim_product nim_square nim_power nim_inverse nim_sqrt nim_trace nim_order
    nim_discrete_log nim_is_primitive nim_product_128 nim_square_128 nim_power_128
    nim_inverse_128
);
Math::RiceMath::Cgt->import(@NAMES);

my %want = map { $_ => 1 } @NAMES;
my ( %counts, %errors );

# Preserve absent fields: the shared reader drops undef values in list context.
sub fixture_rows {
    my ($path) = @_;
    open my $fh, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    my @columns = qw(function case args error o x);
    my @rows;
    for my $line (@lines) {
        next if $line =~ m{\A \#}xms;
        chomp $line;
        my @fields = split /\t/xms, $line, -1;
        next                             if $fields[0] eq 'function';
        croak "Bad fixture row in $path" if @fields != @columns;
        my %row;
        @row{@columns} = @fields;
        push @rows, \%row;
    }
    return \@rows;
}

# Given the generated rows, when replayed, then each result is exact or the typed error agrees.
for my $file ( 'exact.tsv', 'nim_log.tsv', 'nim128.tsv' ) {
    for my $row ( @{ fixture_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        my $f = $row->{function};
        next if !$want{$f};
        $counts{$f}++;
        my @args  = split /;/xms, $row->{args};
        my $label = "$f $row->{case}";
        my $call  = Math::RiceMath::Cgt->can($f);
        my $got   = eval { $call->(@args) };
        my $err   = $@;

        if ( $row->{error} ne q{-} ) {
            my ( $kind, $name ) = split /:/xms, $row->{error};
            isa_ok( $err, ["Math::RiceMath::Cgt::Error::$kind"], $label );
            is( $err->name, $name, "$label argument" ) if defined $name && ref $err;
            $errors{$f}++;
            next;
        }
        $got = $got ? 'true' : 'false' if $f eq 'nim_is_primitive';
        is( $err,   q{},       "$label succeeds" );
        is( "$got", $row->{o}, "$label route O" );
        is( "$got", $row->{x}, "$label independent route" ) if $row->{x} ne q{-};
    }
}
is( \%counts,
    {   nim_product      => 248,
        nim_square       => 49,
        nim_power        => 90,
        nim_inverse      => 49,
        nim_sqrt         => 54,
        nim_trace        => 54,
        nim_order        => 54,
        nim_discrete_log => 39,
        nim_is_primitive => 10,
        nim_product_128  => 52,
        nim_square_128   => 22,
        nim_power_128    => 30,
        nim_inverse_128  => 24,
    },
    'all 775 fixture rows replayed'
);
is( $errors{nim_discrete_log}, 7, 'discrete log error rows replayed' );

# Given Rust edge inputs, when evaluated, then the same values and errors result.
my $max = '18446744073709551615';
is( nim_product( 1, $max ),    $max, 'product with one' );
is( nim_square(3),             2,    'square of 3' );
is( nim_power( 0, 0 ),         1,    'zero to the power zero' );
is( nim_power( 12_345, $max ), 1,    'power of the group order' );
my $err = eval { nim_inverse(0); 1 } ? undef : $@;
isa_ok( $err, ['Math::RiceMath::Cgt::Error::InvalidInput'], 'inverse of zero' );
is( nim_square( nim_sqrt(12_345) ), 12_345, 'sqrt squares back' );
is( nim_trace(1),                   0,      'trace of one' );
is( nim_order(2),                   3,      'order of two' );
is( nim_discrete_log( 2, 2 ),       1,      'log of the base' );
is( nim_is_primitive(2),            0,      'two is not primitive' );
is( nim_product_128( 0, 1 ) . q{},  '0',    '128-bit product with zero' );
is( nim_square_128(3) . q{},        '2',    '128-bit square of 3' );
is( nim_power_128( 0, 0 ) . q{},    '1',    '128-bit zero power' );
$err = eval { nim_inverse_128(0); 1 } ? undef : $@;
isa_ok( $err, ['Math::RiceMath::Cgt::Error::InvalidInput'], '128-bit inverse of zero' );
done_testing();
