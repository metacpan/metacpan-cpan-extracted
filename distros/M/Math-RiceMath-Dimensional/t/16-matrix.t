package main;
use 5.020;
use strict;
use warnings;
use utf8;
use Test2::V0;
use File::Spec;
use Encode  qw(decode);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/lib";
use Carp qw(croak);
use Math::RiceMath::Dimensional;
use Math::RiceMath::Dimensional::Matrix    qw(rank product_dimension);
use Math::RiceMath::Dimensional::Notation  qw(format_dimension parse_dimension);
use Math::RiceMath::Dimensional::Nullspace qw(nullspace_basis);
my $D = 'Math::RiceMath::Dimensional::Dimension';
my $E = 'Math::RiceMath::Dimensional::Error';
my %wanted
    = map { $_ => 1 } qw(rank product_dimension format_dimension parse_dimension nullspace_basis);

sub read_fixture {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path: $!";
    my @lines = grep { !m{\A\#}x } <$fh>;
    close $fh or croak "Cannot close $path: $!";
    chomp @lines;
    my @columns = split /\t/x, shift @lines;
    my @rows;
    for my $line (@lines) {
        my %row;
        @row{@columns} = map { $_ eq q{-} ? undef : $_ } split /\t/x, $line, -1;
        push @rows, \%row;
    }
    return \@rows;
}

sub invoke {
    my ($row) = @_;
    my $name = $row->{function};
    return join q{,}, @{ parse_dimension( decode( 'UTF-8', $row->{args} ) )->{exponents} }
        if $name eq 'parse_dimension';
    my @a = split /,/x, $row->{args};
    if ( $name eq 'format_dimension' ) {
        my $d   = $D->new( splice @a, 0, 7 );
        my @buf = (0) x $a[0];
        return format_dimension( $d, \@buf );
    }
    my $n    = shift @a;
    my @vars = map { $D->new( splice @a, 0, 7 ) } 1 .. $n;
    return rank( \@vars ) if $name eq 'rank';
    return join q{,}, @{ product_dimension( \@vars, \@a )->{exponents} }
        if $name eq 'product_dimension';
    my @out = map { [ (7) x 16 ] } 1 .. $a[0];
    my $k   = nullspace_basis( \@vars, \@out );
    return join q{,}, $k, map { @{$_}[ 0 .. $n - 1 ] } @out[ 0 .. $k - 1 ];
}

sub error_matches {
    my ( $want, $got ) = @_;
    return ref $got && $got->isa("${E}::NoValue") if $want eq 'NoValue';
    my ($name) = $want =~ m{\AInvalidInput:(.*)\z}x;
    return ref $got && $got->isa("${E}::InvalidInput") && $got->name eq $name;
}
subtest 'Given exact fixtures, when replayed, then values and error classes match Rust' => sub {
    my %counts;
    for my $file ( glob File::Spec->catfile( $Bin, 'fixtures', "*.tsv" ) ) {
        for my $row ( grep { $wanted{ $_->{function} } } @{ read_fixture($file) } ) {
            $counts{ $row->{function} }++;
            my $value;
            my $error = dies { $value = invoke($row) };
            my $label = "$row->{function}($row->{args})";
            if ( defined $row->{error} ) {
                ok( error_matches( $row->{error}, $error ), $label );
            }
            else {
                is( $error,   undef,                            "$label succeeds" );
                is( "$value", decode( 'UTF-8', $row->{value} ), $label );
                is( ( split /,/x, $value )[0], $row->{x},       'route X' )
                    if defined $row->{x} && $row->{function} ne 'product_dimension';
            }
        }
    }
    is( [ @counts{ sort keys %wanted } ], [ 30, 64, 37, 89, 26 ], 'all 246 exact rows replayed' );
    for my $suffix ( q{}, '_f32' ) {
        my @rows = grep { $wanted{ $_->{function} } }
            @{ read_fixture( File::Spec->catfile( $Bin, 'fixtures', "values$suffix.tsv" ) ) };
        is( \@rows, [], 'these exact functions have no float rows' );
    }
};
subtest 'Given Rust edge inputs, when called, then boundaries and properties hold' => sub {
    my @v = map { $D->named($_) } qw(AREA LENGTH TIME);
    is( rank( \@v ), 2, 'rank with dependent column' );
    my $form = Math::RiceMath::Dimensional::Matrix::Echelon->new( \@v );
    is( $form->pivots,                   [ 0, 2 ], 'first independent columns' );
    is( $form->entry( 0, 1 )->to_string, '1/2',    'exact rational entry' );
    is( $form->entry( 9, 9 )->to_string, '0',      'outside entry' );
    is( $form->variables,                3,        'variable count' );
    ok( error_matches( 'InvalidInput:vars', dies { rank( [] ) } ), 'empty vars' );
    ok( error_matches( 'NoValue',           dies { product_dimension( [ $v[1] ], [ 1 << 40 ] ) } ),
        'product overflow' );
    ok( product_dimension( [ $D->new( (16) x 7 ), $D->new( (-16) x 7 ) ],
            [ ('9223372036854775807') x 2 ] )->is_dimensionless,
        'exact i64 cancellation'
    );
    my $d    = $D->new( (-2_147_483_648) x 7 );
    my @buf  = (0) x 100;
    my $text = format_dimension( $d, \@buf );
    is( parse_dimension($text)->{exponents}, $d->{exponents}, 'extreme round trip' );
    my @short = (0);
    ok( error_matches(
            'InvalidInput:buf',
            dies { format_dimension( $D->named('TEMPERATURE'), \@short ) }
        ),
        'UTF-8 byte capacity'
    );
    ok( error_matches( 'NoValue', dies { parse_dimension('M^2147483647 M') } ),
        'checked repeated sum' );
    my @out = map { [ (7) x 16 ] } 1 .. 3;
    is( nullspace_basis( \@v, \@out ), 1,                   'one free column' );
    is( $out[0],                       [ -1, 2, (0) x 14 ], 'primitive vector and zero padding' );
    is( $out[1],                       [ (7) x 16 ],        'tail unchanged' );
    ok( product_dimension( \@v, [ @{ $out[0] }[ 0 .. 2 ] ] )->is_dimensionless,
        'basis is dimensionless' );
};
done_testing;
1;
