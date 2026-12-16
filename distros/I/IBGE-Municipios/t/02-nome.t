use strict;
use warnings;
use utf8;
use Test::More tests => 6;

use IBGE::Municipios;

my ($city, $uf) = IBGE::Municipios::nome('3304557');
is( $city, 'Rio de Janeiro', 'nome returns city for known code' );
is( $uf,   'RJ',             'nome returns state for known code' );

my ($sp_city, $sp_uf) = IBGE::Municipios::nome('3550308');
is( $sp_city, 'São Paulo', 'nome returns accented city name' );
is( $sp_uf,   'SP',        'nome returns state for accented city' );

my @unknown = IBGE::Municipios::nome('9999999');
is( scalar @unknown, 0, 'nome returns empty list for unknown code' );

my @missing = IBGE::Municipios::nome();
is( scalar @missing, 0, 'nome returns empty list when no code given' );
