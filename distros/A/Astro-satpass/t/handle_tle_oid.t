package main;

use 5.006002;

use strict;
use warnings;

use Astro::Coord::ECI::TLE qw{ :tle_oid };
use Test::More 0.88;	# Because of done_testing();

sub test_encode_tle_oid;
sub test_decode_tle_oid;

test_decode_tle_oid '    5',      5;

test_encode_tle_oid     5, '00005';

test_decode_tle_oid '00005',      5;

test_encode_tle_oid;	# Round-trip previous decode

test_decode_tle_oid   '100',    100;

test_encode_tle_oid    100, '00100';

test_decode_tle_oid '00100',    100;

test_encode_tle_oid;	# Round-trip previous decode

test_decode_tle_oid '99999',  99999;

test_encode_tle_oid;	# Round-trip previous decode

test_decode_tle_oid 'A0000', 100000;

test_encode_tle_oid;	# Round-trip previous decode

done_testing;

my ( $decoded, $encoded );

sub test_decode_tle_oid {
    ( $encoded, $decoded, my $name ) = @_;
    defined $name
	or $name = "Parse of '$encoded' gives $decoded";
    my $got;
    if ( eval {
	    $got = __decode_tle_oid( $encoded );
	    1;
	} ) {
	@_ = ( $got, '==', $decoded, $name );
	goto &cmp_ok;
    } else {
	@_ = ( "$name threw @_" );
	goto &fail;
    }
}

sub test_encode_tle_oid {
    my ( $input, $want, $name ) = @_;
    defined $input
	or $input = $decoded;
    defined $want
	or $want = $encoded;
    defined $name
	or $name = "Encode of $input gives '$want'";
    my $got;
    if ( eval {
	    $got = __encode_tle_oid( $input );
	    1;
	} ) {
	@_ = ( $got, 'eq', $want, $name );
	goto &cmp_ok;
    } else {
	@_ = ( "$name threw @_" );
	goto &fail;
    }
}

1;

# ex: set textwidth=72 :
