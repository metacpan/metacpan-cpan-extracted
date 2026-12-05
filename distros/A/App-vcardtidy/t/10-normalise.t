#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test2::V0;
use Vcardtidy::Test qw(fixture normalise_vcard run_vcardtidy vcf);

my $basic = run_vcardtidy( input => fixture('basic.vcf') );
is $basic->{exit}, 0, 'basic vCard tidies successfully';
is normalise_vcard( $basic->{stdout} ),
  normalise_vcard( fixture('basic.expected.vcf') ),
  'field order, categories, duplicates and PRODID are tidied';
like $basic->{stdout}, qr/^REV:\d{4}-\d{2}-\d{2}T\d{6}Z\r$/m,
  'REV is refreshed';
unlike $basic->{stdout}, qr/(?<!\r)\n/, 'CRLF line endings are preserved';

my $multi = run_vcardtidy( input => fixture('multi-cards.vcf') );
is $multi->{exit}, 0, 'multiple cards tidy successfully';
is normalise_vcard( $multi->{stdout} ),
  normalise_vcard( fixture('multi-cards.expected.vcf') ),
  'cards are sorted by name';

my $tel_input = vcf(
    'BEGIN:VCARD',                              'VERSION:3.0',
    'FN:TEL Sort',                              'N:Sort;TEL;;;',
    'TEL;TYPE=VOICE:z-number',                  'TEL;TYPE=VOICE:a-number',
    'UID:33333333-4444-5555-6666-777777777777', 'END:VCARD',
);
my $tel = run_vcardtidy( input => $tel_input );
is $tel->{exit}, 0, 'TEL-only vCard tidies successfully';
like $tel->{stdout},
  qr/TEL;TYPE=voice:a-number\r\nTEL;TYPE=voice:z-number\r\n/,
  'TEL entries are sorted';

my $prodid_input = vcf(
    'BEGIN:VCARD',         'VERSION:3.0',
    'FN:External PRODID',  'N:PRODID;External;;;',
    'PRODID:OtherApp 1.0', 'UID:44444444-5555-6666-7777-888888888888',
    'END:VCARD',
);
my $prodid = run_vcardtidy( input => $prodid_input );
is $prodid->{exit}, 0, 'external PRODID vCard tidies successfully';
like $prodid->{stdout}, qr/^PRODID:OtherApp 1\.0\r$/m,
  'PRODID from another provider is preserved';
unlike $prodid->{stdout}, qr/PRODID:vcardtidy/,
  'external PRODID is not overwritten';

my $tie_input = vcf(
    'BEGIN:VCARD',                              'VERSION:3.0',
    'FN:Same Name',                             'N:Same;Name;;;',
    'UID:bbbbbbbb-0000-0000-0000-000000000001', 'END:VCARD',
    'BEGIN:VCARD',                              'VERSION:3.0',
    'FN:Same Name',                             'N:Same;Name;;;',
    'UID:aaaaaaaa-0000-0000-0000-000000000002', 'END:VCARD',
);
my $tie = run_vcardtidy( input => $tie_input, args => ['-R'] );
is $tie->{exit}, 0, 'cards with the same name tidy successfully';
like $tie->{stdout}, qr/UID:aaaaaaaa-.*UID:bbbbbbbb-/s,
  'cards with equal names are sorted by UID';

done_testing();
