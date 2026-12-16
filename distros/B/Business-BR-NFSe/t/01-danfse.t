use strict;
use warnings;
use utf8;
use Test::More tests => 4;

use Business::BR::NFSe::DANFSe;

is(
    Business::BR::NFSe::DANFSe::status_from_events([
        '<evento><e101101>cancelamento</e101101></evento>',
    ]),
    'cancelled',
    'evento de cancelamento pede marca d\'água CANCELADA',
);

is(
    Business::BR::NFSe::DANFSe::status_from_events([
        '<evento><e105102>substituição</e105102></evento>',
        '<evento><e101101>cancelamento</e101101></evento>',
    ]),
    'replaced',
    'substituição tem precedência sobre cancelamento',
);

is(
    Business::BR::NFSe::DANFSe::status_from_events([
        '<evento><e202201>confirmação</e202201></evento>',
    ]),
    undef,
    'evento que não invalida a nota não gera marca d\'água',
);

is(
    Business::BR::NFSe::DANFSe::_city_label('3304557'),
    'Rio de Janeiro / RJ',
    'tabela do IBGE resolve código municipal em nome/UF',
);
