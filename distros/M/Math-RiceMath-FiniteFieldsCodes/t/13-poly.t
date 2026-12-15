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
sub list_text { my ( $a, $len ) = @_; return q{[} . join( q{,}, @{$a}[ 0 .. $len - 1 ] ) . q{]} }

sub invoke {
    my ( $name, @args ) = @_;
    my ( @out, @q, @r ) = ( (9) x 133 );
    @q = @r = @out;
    my $call = Math::RiceMath::FiniteFieldsCodes->can($name);
    return "value=" . ( $call->(@args) // "none" ) if $name eq "degree" || $name eq "eval";
    if ( $name eq "div_rem" ) {
        my ( $lq, $lr ) = $call->( @args, \@q, \@r );
        return "q=" . list_text( \@q, $lq ) . ";r=" . list_text( \@r, $lr );
    }
    return sprintf 'g1=%s;g2=%s', $call->(@args) if $name eq "qr_generators";
    return "value=" . $call->(@args)
        if $name =~ m{\A (?:bch_(?:generator|dimension|encode)|cyclic_encode) \z}xms;
    my $len = $call->( @args, \@out );
    $len = 2 * $args[2] if $name eq "bch_syndromes";
    ok( !grep( { $_ != 0 } @out[ $len .. $#out ] ), "$name clears tail" );
    return "out=" . list_text( \@out, $len );
}

my %counts;
my ( $invalid, $small )
    = map {"Math::RiceMath::FiniteFieldsCodes::Error::$_"} qw(InvalidInput BufferTooSmall);
for my $file ( "values.tsv",
    map {"$_.tsv"} qw(ext_minpoly poly_counts qr_codes rm1_ml rs_erasures) )
{
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, "fixtures", $file ) ) } ) {
        my ( $part, $name ) = $row->{function} =~ m{\A (poly|bch)::(\w+) \z}xms;
        next if !defined $part;
        my @args;
        for my $pair ( split m{;}xms, $row->{args} ) {
            my ( $key, $value ) = split m{=}xms, $pair, 2;
            $value = [ split m{,}xms, substr( $value, 1, length($value) - 2 ) ]
                if $value =~ m{\A \[}xms;
            $value = Math::RiceMath::FiniteFieldsCodes::Fp->new($value) if $key eq "p";
            push @args, $value;
        }
        my $got;
        my $err   = dies { $got = invoke( $name, @args ) };
        my $error = $err ? $err->kind . ( $err->can('name') ? ':' . $err->name : q{} ) : '-';
        is( $error . '|' . ( $got // '-' ), "$row->{error}|$row->{out}", "$name $row->{case}" );
        if ( !$counts{$name}++ && $name ne 'degree' ) {
            my @edge = @args;
            $edge[ $part eq 'poly' ? 1 : 0 ]
                = $part eq 'poly' ? [ (1) x 66 ] : $name eq 'qr_generators' ? 63 : 1;
            isa_ok( dies { invoke( $name, @edge ) }, [$invalid], "$name edge input" );
        }
    }
}
is( scalar keys %counts,   19,   'all functions' );
is( sum( values %counts ), 1180, 'all fixture rows' );

is( invoke( 'degree', [ 0, 0 ] ), 'value=none', 'zero degree' );
my $maxword = ( 1 << 63 ) - 1;
is( invoke( "cyclic_encode", 63, $maxword, 1 ), "value=$maxword", "63-bit cyclic code" );
my $fp = Math::RiceMath::FiniteFieldsCodes::Fp->new(5);
for my $case ( [ 'mul', [ $fp, [ 1, 1 ], [ 1, 1 ] ], 2 ], [ 'bch_syndromes', [ 4, 19, 2, 0 ], 3 ] )
{
    my ( $name, $args, $size ) = @{$case};
    my @out  = (99) x $size;
    my $call = Math::RiceMath::FiniteFieldsCodes->can($name);
    isa_ok( dies { $call->( @{$args}, \@out ) }, [$small], "$name short buffer" );
    is( \@out, [ (99) x $size ], "$name failure preserves output" );
}
done_testing();
1;
