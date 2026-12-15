package main;

use 5.020;
use strict;
use warnings;
use utf8;

use Test2::V0;
use File::Spec;
use Carp    qw(croak);
use FindBin qw($Bin);
use POSIX   qw(isfinite);

use lib "$Bin/../lib", "$Bin/lib";
use Fixture qw(float_failure);
use Math::RiceMath::Dimensional;
use Math::RiceMath::Dimensional::Catalog qw(catalog find);
use Math::RiceMath::Dimensional::Convection;

my $E        = 'Math::RiceMath::Dimensional::Error';
my $C        = 'Math::RiceMath::Dimensional::Convection';
my $dir      = File::Spec->catdir( $Bin, 'fixtures' );
my %fn       = map { $_ => $C->can($_) } qw(grashof rayleigh richardson eckert);
my $replayed = 0;

# The shared reader drops a "-" field from the list, which shifts the columns of the row.
# This reader keeps the column and gives it the value undef.
sub read_rows {
    my ($path) = @_;
    open my $in, '<', $path or croak "Cannot open $path: $!";
    my @line = <$in>;
    close $in or croak "Cannot close $path: $!";
    chomp @line;
    @line = grep { $_ !~ m{\A\#}x } @line;
    my @column = split /\t/x, shift @line, -1;
    my @rows;

    for my $line (@line) {
        my @field = split /\t/x, $line, -1;
        croak "Bad row in $path: $line" if @field != @column;
        my %row;
        @row{@column} = map { $_ eq q{-} ? undef : $_ } @field;
        push @rows, \%row;
    }
    return \@rows;
}

sub error_matches {
    my ( $want, $got ) = @_;
    return ref $got && $got->isa("${E}::NoValue") if $want eq 'NoValue';
    my ($name) = $want =~ m{\AInvalidInput:(.*)\z}x;
    return ref $got && $got->isa("${E}::InvalidInput") && $got->name eq $name;
}

sub replay_floats {
    my ( $file, $epsilon, $tiny ) = @_;
    my @failure;
    my $count = 0;
    for my $row ( grep { $fn{ $_->{function} } }
        @{ read_rows( File::Spec->catfile( $dir, $file ) ) } )
    {
        $replayed++;
        $count++;
        my @arg = map { 0 + $_ } split /,/x, $row->{args};
        my $y;
        my $got = dies {
            $y = $fn{ $row->{function} }->(@arg);

            # Perl computes in float64; narrow the result for the Rust float32 range check.
            if ( $file eq 'values_f32.tsv' ) {
                $y = unpack 'f', pack 'f', $y;
                ( $E . '::NoValue' )->throw( reason => 'the result is not finite' )
                    if !isfinite($y);
            }
        };
        if ( defined $row->{error} ) {
            push @failure, "$file $row->{function}($row->{args}): wrong error"
                if !error_matches( $row->{error}, $got );
            next;
        }
        my $why = defined $got ? "threw $got" : float_failure( $row, $y, $epsilon, $tiny );
        push @failure, "$file $row->{function}($row->{args}): $why" if defined $why;
    }
    is( $count, 139, "$file replay count" );
    return @failure;
}

subtest
    'Given the float fixture rows, when replayed, then every row is within the Rust tolerance' =>
    sub {
    is( [ replay_floats( 'values.tsv',     2**-52, 2**-1022 ) ], [], 'float64 rows' );
    is( [ replay_floats( 'values_f32.tsv', 2**-23, 2**-126 ) ],  [], 'float32 rows' );
    is( $replayed, 278, 'all float rows replayed' );
    };

sub factor_text {
    my ($f) = @_;
    return join q{:}, $f->{name}, $f->{exponent}, join q{,}, @{ $f->{dimension}{exponents} };
}

sub number_text {
    my ($n) = @_;
    return join q{|}, @{$n}{qw(symbol name function definition denominator)},
        join q{;}, map { factor_text($_) } @{ $n->{factors} };
}

subtest 'Given the exact rows, when replayed, then catalog and find equal the Rust text' => sub {
    my @failure;
    my @number = catalog();
    for my $row ( grep { $_->{function} =~ m{\A(?:catalog|find)\z}x }
        @{ read_rows( File::Spec->catfile( $dir, 'exact.tsv' ) ) } )
    {
        $replayed++;
        my ( $text, $got );
        if ( $row->{function} eq 'catalog' ) {
            $text = number_text( $number[ $row->{args} ] );
        }
        else {
            $got = dies { $text = find( $row->{args} )->{function} };
        }
        if ( defined $row->{error} ) {
            push @failure, "find($row->{args}): wrong error"
                if !error_matches( $row->{error}, $got );
        }
        elsif ( !defined $text || $text ne $row->{value} ) {
            push @failure, "$row->{function}($row->{args}): got " . ( $text // 'undef' );
        }
    }
    is( \@failure,      [],  'no failure' );
    is( scalar @number, 23,  'the catalog has 23 numbers' );
    is( $replayed,      330, 'all exact and float rows replayed' );
};

subtest 'Given an edge input of each function, when called, then the Rust unit-test result comes' =>
    sub {
    is( find('Fr')->{denominator}, 2, 'catalog stores the square of Froude' );
    my $unknown = dies { find(' Re') };
    is( $unknown->name,                              'symbol', 'find does not trim symbols' );
    is( $C->can('grashof')->( 2, 0.5, 4, 2, 2 ),      8,       'grashof example' );
    is( $C->can('rayleigh')->( 2, 0.5, 4, 2, 2, 1 ),  16,      'rayleigh example' );
    is( $C->can('richardson')->( 2, 0.5, 4, 2, 2 ),   2,       'richardson example' );
    is( $C->can('richardson')->( 2, 0.5, -4, 2, 2 ), -2,       'richardson with a negative dt' );
    is( $C->can('eckert')->( 0, 1, 4 ),               0,       'eckert at rest' );
    my $zero = dies { $C->can('eckert')->( 1, 1, 0 ) };
    is( [ $zero->kind,    $zero->name, "$zero" ],
        [ 'InvalidInput', 'dt',        'invalid input dt: must not be 0' ],
        'eckert dt 0'
    );
    };

diag("replayed $replayed fixture rows");
done_testing;

1;
