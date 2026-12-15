package main;
use strict;
use warnings;
use Test2::V0;
use List::Util qw(sum);
use FindBin    qw($Bin);
use File::Spec;
use lib File::Spec->catdir( $Bin, 'lib' );
use Fixture qw(read_fixture);
use Math::RiceMath::FiniteFieldsCodes;

sub invoke {
    my ( $part, $name, @args ) = @_;
    if ( $part eq 'ext' ) {
        my $f = Math::RiceMath::FiniteFieldsCodes::ExtField->new( @args[ 0, 1 ] );
        return 'm=' . $f->degree if $name eq 'new';
        splice @args, 0, 2;
        return 'value=' . $f->$name(@args) if $name =~ m{\A (?:trace|norm|order) \z}xms;
        my @out = (99) x ( @args > 1 && !ref $args[-1] && $name eq 'min_poly' ? pop @args : 40 );
        my $len = $f->$name( @args, \@out );
        $len = $f->degree if $name ne 'min_poly';
        ok( !grep( { $_ != 0 } @out[ $len .. $#out ] ), "$name clears tail" );
        return 'out=[' . join( ',', @out[ 0 .. $len - 1 ] ) . ']';
    }
    my $v = Math::RiceMath::FiniteFieldsCodes->can($name)->(@args);
    return join ';', map { "$_=" . $v->$_ } qw(codeword message errors)
        if $name eq 'bch_decode';
    return "value=$v";
}
my %counts;
for my $row ( map { @{ read_fixture( File::Spec->catfile( $Bin, 'fixtures', $_ ) ) } }
    qw(values.tsv ext_minpoly.tsv) )
{
    my ( $part, $name ) = $row->{function} =~ m{\A (ext|bounds|bch_decode)::(\w+) \z}xms;
    next if !defined $part;
    my @args;
    for my $pair ( split m{;}xms, $row->{args} ) {
        my ( $k, $v ) = split m{=}xms, $pair, 2;
        $v = [ split m{,}xms, substr( $v, 1, length($v) - 2 ) ] if $v =~ m{\A \[}xms;
        $v = Math::RiceMath::FiniteFieldsCodes::Fp->new($v)     if $k eq 'p';
        push @args, $v;
    }
    my $got;
    my $err   = dies { $got = invoke( $part, $name, @args ) };
    my $error = $err ? $err->kind . ( $err->can('name') ? ':' . $err->name : '' ) : '-';
    is( $error . '|' . ( $got // '-' ), "$row->{error}|$row->{out}", "$name $row->{case}" );
    isa_ok(
        $err,
        [ 'Math::RiceMath::FiniteFieldsCodes::Error::' . ( split m{:}xms, $row->{error} )[0] ],
        "$name edge error class"
    ) if $err;
    $counts{"$part\::$name"}++;
}
is( scalar keys %counts,   18,   'all module functions replayed' );
is( sum( values %counts ), 1079, 'all fixture rows replayed' );
done_testing();
1;
