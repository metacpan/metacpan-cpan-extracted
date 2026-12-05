#!/usr/bin/env perl

use strict;
use warnings;
use utf8;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test2::V0;
use Vcardtidy::Test qw(fixture normalise_vcard run_vcardtidy);

my $utf8 = run_vcardtidy( input => fixture('utf8.vcf'), args => ['-'] );
is $utf8->{exit}, 0, 'UTF-8 vCard tidies successfully';
is normalise_vcard( $utf8->{stdout} ),
  normalise_vcard( fixture('utf8.expected.vcf') ),
  'UTF-8 content round-trips';
like $utf8->{stdout},   qr/^FN:Renée Éclair\r$/m, 'accented name is preserved';
unlike $utf8->{stdout}, qr/(?<!\r)\n/, 'CRLF line endings are preserved';

done_testing();
