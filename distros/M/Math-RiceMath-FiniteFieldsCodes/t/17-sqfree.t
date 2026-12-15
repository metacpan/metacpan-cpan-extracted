package main;
use strict;
use warnings;
use Test2::V0;
use List::Util qw(sum);
use FindBin    qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture qw(read_fixture);
use Math::RiceMath::FiniteFieldsCodes;
my $api = 'Math::RiceMath::FiniteFieldsCodes';

sub render {
    my ( $name, $v, $out, $params ) = @_;
    if ( $name =~ m{factor}xms ) {
        my @parts = grep { @{ $_->{poly} } } @{$out};
        return 'factors=-' if !@parts;
        return 'factors=' . join q{|},
            map { '[' . join( q{,}, @{ $_->{poly} } ) . "]^$_->{multiplicity}" } @parts;
    }
    return "value=$v" if $name eq 'krawtchouk';
    my $len = $params->{n} + 1;
    ok( !grep( { $_ != 0 } @{$out}[ $len .. $#{$out} ] ), "$name clears tail" );
    return 'out=[' . join( q{,}, @{$out}[ 0 .. $len - 1 ] ) . ']';
}

sub invoke {
    my ( $name, $text ) = @_;
    my ( @args, %params );
    for ( split m{;}xms, $text ) {
        my ( $key, $v ) = split m{=}xms, $_, 2;
        $params{$key} = $v;
        $v            = [ split m{,}xms, substr( $v, 1, length($v) - 2 ) ] if $v =~ m{\A \[}xms;
        $v            = Math::RiceMath::FiniteFieldsCodes::Fp->new($v)     if $key eq 'p';
        push @args, $v;
    }
    my @out = $name =~ m{factor}xms ? (undef) x 70 : (99) x 70;
    my $v   = $api->can($name)->( @args, $name eq 'krawtchouk' ? () : \@out );
    return render( $name, $v, \@out, \%params );
}
my %counts;
for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, 'fixtures', 'values.tsv' ) ) } ) {
    my ($name) = $row->{function} =~ m{\A (?:sqfree|factor|weights)::(\w+) \z}xms;
    next if !defined $name;
    my $got;
    my $err   = dies { $got = invoke( $name, $row->{args} ) };
    my $error = $err ? $err->kind . ( $err->can('name') ? ':' . $err->name : '' ) : '-';
    is( "$error|" . ( $got // '-' ), "$row->{error}|$row->{out}", "$name $row->{case}" );
    isa_ok( $err, [ "${api}::Error::" . ( split m{:}xms, $row->{error} )[0] ] ) if $err;
    $counts{$name}++;
}
is( scalar keys %counts,   7,   'all seven APIs replayed' );
is( sum( values %counts ), 150, 'all fixture rows replayed' );

# Given an empty buffer, when a one-part function runs, then BufferTooSmall is thrown.
my $f3 = Math::RiceMath::FiniteFieldsCodes::Fp->new(3);
for my $name (qw(squarefree_factorization distinct_degree_factorization)) {
    isa_ok(
        dies { $api->can($name)->( $f3, [ 1, 1 ], [] ) },
        ["${api}::Error::BufferTooSmall"],
        "$name room"
    );
    is( $api->can($name)->( $f3, [2], [ ( { multiplicity => 9 } ) x 2 ] ), 0, "$name constant" );
}

# Given a repeated factor, when factor runs, then the exponent is returned.
my @out = (undef) x 4;
is( $api->can('factor')->( Math::RiceMath::FiniteFieldsCodes::Fp->new(2), [ 1, 0, 1 ], \@out ),
    1, 'factor count' );
is( $out[0], { poly => [ 1, 1 ], multiplicity => 2 }, 'factor (x+1)^2' );

# Given a degree that does not divide, when equal-degree runs, then InvalidInput d is thrown.
is( ( dies { $api->can('equal_degree_factorization')->( $f3, [ 1, 0, 1 ], 3, \@out ) } )->name,
    'd', 'equal-degree d' );

# Given q=2, when krawtchouk and macwilliams run, then the digits equal the Rust value.
is( q{} . $api->can('krawtchouk')->( 2, 7, 3, 0 ), '35', 'krawtchouk K_3(0)' );
my @dual = (99) x 4;
$api->can('macwilliams')->( 2, 3, 2, [ 1, 0, 3, 0 ], \@dual );
is( \@dual, [ 1, 0, 0, 1 ], 'macwilliams dual' );

# Given dependent generator rows, when weights are counted, then message multiplicity is retained.
my @weights = (99) x 4;
$api->can('weight_distribution')
    ->( Math::RiceMath::FiniteFieldsCodes::Fp->new(2), 2, 2, [ 1, 0, 1, 0 ], \@weights );
is( \@weights, [ 2, 2, 0, 0 ], 'dependent generator rows retain multiplicity and clear tail' );
done_testing();
1;
