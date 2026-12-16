use strict;
use warnings;
use utf8;
use Test::More tests => 3;

use Business::BR::NFSe;
pass 'Business::BR::NFSe loaded successfully';

can_ok 'Business::BR::NFSe', qw(new emitir danfse consulta_url);

is(
    Business::BR::NFSe->consulta_url('3' x 50),
    'https://www.nfse.gov.br/ConsultaPublica?tpc=1&chave=' . ('3' x 50),
    'consulta_url() monta a URL pública',
);
