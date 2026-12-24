package main;

use 5.008;

use strict;
use warnings;

use Test::More 0.88;	# Because of done_testing();

BEGIN {
    local $@ = undef;
    eval {
	require Test::Pod::LinkCheck::Lite;
	Test::Pod::LinkCheck::Lite->import( ':const' );
	1;
    } or plan skip_all => 'Unable to load Test::Pod::LinkCheck::Lite';
}

Test::Pod::LinkCheck::Lite->new(
    ignore_url	=> [
	'https://www.iso.org/iso-3166-country-codes.html',
	# The SIMBAD links have been unavailable since early November
	# 2026 because of a cybersecurity incident -- TRW 2026-11-26.
	'https://simbad.cds.unistra.fr/simbad/',
    ],
    prohibit_redirect	=> ALLOW_REDIRECT_TO_INDEX,
)->all_pod_files_ok(
    qw{ blib script eg },
);

done_testing;

1;

# ex: set textwidth=72 :
