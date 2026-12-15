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

sub invoke {
    my ( $name, $text ) = @_;
    my ( @args, %params );
    for ( split m{;}xms, $text ) {
        my ( $key, $v ) = split m{=}xms, $_, 2;
        $params{$key} = $v;
        next if $key eq 'room';
        $v = [ split m{,}xms, substr( $v, 1, length($v) - 2 ) ] if $v =~ m{\A \[}xms;
        $v = Math::RiceMath::FiniteFieldsCodes::Fp->new($v)     if $key eq 'p';
        push @args, $v;
    }
    my @out    = (99) x ( $params{room} // 70 );
    my $buffer = $name =~ m{generator|\A rs_}xms;
    my $v      = $api->can($name)->( @args, $buffer ? \@out : () );
    if ($buffer) {
        my $len
            = $name eq 'rm_generator' || $name eq 'rs_generator' ? $v
            : $name eq 'rs_syndromes'                            ? $params{n} - $params{k}
            :                                                      $params{n};
        ok( !grep( { $_ != 0 } @out[ $len .. $#out ] ), "$name clears tail" );
        my $s = ( $name eq 'rm_generator' ? 'rows' : 'out' ) . '=['
            . join( ',', @out[ 0 .. $len - 1 ] ) . ']';
        return $s . ( $name =~ m{\A rs_decode}xms ? ";errors=$v" : '' );
    }
    return join ';', map { "$_=" . $v->$_ } qw(codeword message errors) if ref $v;
    return "value=$v";
}
my %counts;
for my $file (qw(values.tsv rm1_ml.tsv rs_erasures.tsv)) {
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        my ($name) = $row->{function} =~ m{\A (?:reed_muller|reed_solomon|rs_decode)::(\w+) \z}xms;
        next if !defined $name;
        my $got;
        my $err   = dies { $got = invoke( $name, $row->{args} ) };
        my $error = $err ? $err->kind . ( $err->can('name') ? ':' . $err->name : '' ) : '-';
        is( "$error|" . ( $got // '-' ), "$row->{error}|$row->{out}", "$name $row->{case}" );
        isa_ok( $err, [ "${api}::Error::" . ( split m{:}xms, $row->{error} )[0] ] ) if $err;
        $counts{$name}++;
    }
}
is( scalar keys %counts,   11,  'all eleven APIs replayed' );
is( sum( values %counts ), 634, 'all fixture rows replayed' );

# Given an undersized generator buffer, when called, then the Rust error class is thrown.
isa_ok( dies { invoke( 'rm_generator', 'r=1;m=3;room=0' ) }, ["${api}::Error::BufferTooSmall"] );
done_testing();
1;
