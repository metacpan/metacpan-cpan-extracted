#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test2::V0;
use Test2::Require::Module 'Number::Phone' => '3.9002';
use Vcardtidy::Test qw(fixture run_vcardtidy vcf);

note( 'Have Number::Phone version ' . Number::Phone->VERSION );

my $phone = run_vcardtidy( input => fixture('phone.vcf'), args => ['-'] );
is $phone->{exit}, 0, 'phone vCard tidies successfully';
like $phone->{stdout}, qr/^TEL;TYPE=voice:\+1 202-456-6213\r$/m,
  'valid phone number is reformatted';
like $phone->{stdout}, qr/^TEL;TYPE=invalid:11111111111\r$/m,
  'invalid phone number is left alone';
like $phone->{stderr}, qr/invalid: '11111111111'/, 'invalid phone number warns';

my $unparseable = run_vcardtidy(
    input => vcf(
        'BEGIN:VCARD',
        'VERSION:3.0',
        'FN:Unparseable TEL',
        'N:TEL;Unparseable;;;',
        'TEL;TYPE=VOICE:not-a-number',
        'UID:66666666-7777-8888-9999-aaaaaaaaaaaa',
        'END:VCARD',
    ),
    args => ['-'],
);
is $unparseable->{exit}, 0, 'unparseable TEL value is not fatal';
like $unparseable->{stdout}, qr/^TEL;TYPE=voice:not-a-number\r$/m,
  'unparseable TEL value is left alone';
like $unparseable->{stderr}, qr/invalid: 'not-a-number'/,
  'unparseable TEL value warns';

my $empty_tel = run_vcardtidy(
    input => vcf(
        'BEGIN:VCARD',     'VERSION:3.0',
        'FN:Empty TEL',    'N:TEL;Empty;;;',
        'TEL;TYPE=VOICE:', 'UID:55555555-6666-7777-8888-999999999999',
        'END:VCARD',
    ),
    args => ['-'],
);
is $empty_tel->{exit}, 0, 'empty TEL value is not fatal';
like $empty_tel->{stderr}, qr/TEL: empty entry!/, 'empty TEL value warns';

done_testing();
