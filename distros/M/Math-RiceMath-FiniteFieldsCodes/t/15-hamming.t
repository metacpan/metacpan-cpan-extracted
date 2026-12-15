package main;
use strict;
use warnings;
use Test2::V0;
use List::Util qw(sum);
use FindBin    qw($Bin);
use File::Spec;
use lib File::Spec->catdir( $Bin, "lib" );
use Fixture qw(read_fixture);
use Math::RiceMath::FiniteFieldsCodes;

sub invoke {
    my ( $name, @args ) = @_;
    my $call = Math::RiceMath::FiniteFieldsCodes->can($name);
    if ( $name =~ m{\A first_}xms ) {
        my @out = (99) x 70;
        my $len = $call->( @args, \@out );
        is( $len, $args[1] + 1, "$name length" );
        ok( !grep( { $_ != 0 } @out[ $len .. $#out ] ), "$name clears tail" );
        return "out=[" . join( ",", @out[ 0 .. $len - 1 ] ) . "]";
    }
    my $v = $call->(@args);
    return join ";", map { "$_=" . $v->$_ } qw(codeword message errors)
        if $name =~ m{decode \z}xms;
    $v = $v ? "true" : "false" if $name =~ m{\A is_}xms;
    return "value=$v";
}
my %counts;
for my $file (qw(values.tsv ext_minpoly.tsv poly_counts.tsv)) {
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, "fixtures", $file ) ) } ) {
        my ($name) = $row->{function} =~ m{\A (?:hamming|irreducible)::(\w+) \z}xms;
        next if !defined $name;
        my @args;
        for my $pair ( split m{;}xms, $row->{args} ) {
            my ( $k, $v ) = split m{=}xms, $pair, 2;
            $v = [ split m{,}xms, substr( $v, 1, length($v) - 2 ) ] if $v =~ m{\A \[}xms;
            $v = Math::RiceMath::FiniteFieldsCodes::Fp->new($v)     if $k eq "p";
            push @args, $v;
        }
        my $got;
        my $err   = dies { $got = invoke( $name, @args ) };
        my $error = $err ? $err->kind . ( $err->can("name") ? ":" . $err->name : "" ) : "-";
        is( $error . "|" . ( $got // "-" ), "$row->{error}|$row->{out}", "$name $row->{case}" );
        isa_ok( $err,
            [ "Math::RiceMath::FiniteFieldsCodes::Error::" . ( split m{:}xms, $row->{error} )[0] ] )
            if $err;
        $counts{$name}++;
    }
}
is( scalar keys %counts,   12,  "all functions replayed" );
is( sum( values %counts ), 575, "all fixture rows replayed" );
my $f = Math::RiceMath::FiniteFieldsCodes::Fp->new(2);
for my $name (qw(first_irreducible first_primitive)) {
    my @out = (7) x 3;
    my $err = dies { Math::RiceMath::FiniteFieldsCodes->can($name)->( $f, 3, \@out ) };
    isa_ok( $err, ["Math::RiceMath::FiniteFieldsCodes::Error::BufferTooSmall"] );
    is( \@out, [ (7) x 3 ], "$name preserves short output" );
}

# Given Rust boundary inputs, each API preserves its result or error class.
my $api = 'Math::RiceMath::FiniteFieldsCodes';
for my $case (
    [ hamming_encode          => [ 1,  0 ],        'InvalidInput' ],
    [ hamming_syndrome        => [ 2,  8 ],        'InvalidInput' ],
    [ hamming_decode          => [ 1,  0 ],        'InvalidInput' ],
    [ extended_hamming_encode => [ 2,  2 ],        'InvalidInput' ],
    [ extended_hamming_decode => [ 2,  16 ],       'InvalidInput' ],
    [ order_of_x              => [ $f, [ 0, 1 ] ], 'InvalidInput' ],
    [ count_irreducible       => [ $f, 0 ],        'InvalidInput' ],
    [ count_primitive         => [ $f, 65 ],       'InvalidInput' ]
    )
{
    my ( $name, $args, $kind ) = @{$case};
    isa_ok( dies { $api->can($name)->( @{$args} ) }, ["${api}::Error::$kind"], "$name edge" );
}
is( $api->can('is_irreducible')->( $f, [ 0, 1, 0 ] ), 1, 'x with trailing zero is irreducible' );
is( $api->can('is_primitive')->( $f, [ 0, 1 ] ),      0, 'x is not primitive' );

# Given each single-bit corruption, decoding recovers the exact full-width word.
for my $r ( 2, 6 ) {
    my $message = ( 1 << ( ( 1 << $r ) - 1 - $r ) ) - 1;
    for my $extended ( 0, 1 ) {
        my $prefix = $extended ? 'extended_' : '';
        my $word   = $api->can( $prefix . 'hamming_encode' )->( $r, $message );
        for my $bit ( 0 .. ( 1 << $r ) - 2 + $extended ) {
            my $d = $api->can( $prefix . 'hamming_decode' )->( $r, $word ^ ( 1 << $bit ) );
            is( [ $d->codeword, $d->message, $d->errors ],
                [ $word,        $message,    1 ],
                "r=$r bit=$bit extended=$extended"
            );
        }
    }
}
done_testing();
1;
