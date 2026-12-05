#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Path::Tiny;
use Test2::V0;
use Vcardtidy::Test qw(fixture normalise_vcard run_vcardtidy vcf);

my $empty = run_vcardtidy( input => '', args => ['-'] );
isnt $empty->{exit}, 0, 'empty input is reported as an error';
like $empty->{stderr}, qr/^-: /m, 'the failing input is named in the warning';
like $empty->{stderr}, qr/vcardtidy failure count: 1/,
  'empty input increments the failure count';

my $no_cards = run_vcardtidy( input => vcf('VERSION:3.0'), args => ['-'] );
is $no_cards->{exit},   0,  'input with no cards is not an error';
is $no_cards->{stdout}, '', 'input with no cards emits nothing';
like $no_cards->{stderr}, qr/No cards to tidy!/, 'no cards are reported';

my $missing = run_vcardtidy(
    input => fixture('invalid.vcf'),
    args  => ['-'],
);
isnt $missing->{exit}, 0,  'missing required fields is an error';
is $missing->{stdout}, '', 'failed filter emits nothing';
like $missing->{stderr}, qr/missing UID \(set to "/, 'missing UID is reported';
like $missing->{stderr}, qr/missing FN field!/,      'missing FN is reported';
like $missing->{stderr}, qr/vcardtidy failure count: 1/,
  'failure count is reported';

my $uid        = '12345678-1111-2222-3333-444444444444';
my $missing_fn = vcf(
    'BEGIN:VCARD',          'VERSION:3.0',
    'N:Contact;Missing;;;', "UID:$uid",
    'END:VCARD',
);
my $fn_error = run_vcardtidy( input => $missing_fn, args => ['-'] );
isnt $fn_error->{exit}, 0, 'missing FN without --force is an error';
like $fn_error->{stderr}, qr/missing FN field!/, 'missing FN warning is shown';

my $missing_n =
  vcf( 'BEGIN:VCARD', 'VERSION:3.0', 'FN:Missing N', "UID:$uid", 'END:VCARD', );
my $n_error = run_vcardtidy( input => $missing_n, args => ['-'] );
isnt $n_error->{exit}, 0, 'missing N without --force is an error';
like $n_error->{stderr}, qr/missing N field!/, 'missing N warning is shown';

my $bad_regex = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => [ '-r', 's/(', '-' ],
);
isnt $bad_regex->{exit}, 0, 'invalid --regex is an error';
like $bad_regex->{stderr}, qr/^Regex failed: s\/\(/m,
  'invalid --regex is reported';

my $generated =
  vcf( 'BEGIN:VCARD', 'VERSION:3.0', 'FN:No UID', 'N:UID;No;;;', 'END:VCARD', );
my $uid_result = run_vcardtidy( input => $generated, args => ['-'] );
is $uid_result->{exit}, 0, 'missing UID is auto-generated';
like $uid_result->{stderr}, qr/missing UID \(set to "/,
  'generating a UID warns';
like $uid_result->{stdout},
  qr/^UID:[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\r$/m,
  'generated UID is a UUID';

my $tmp  = Path::Tiny->tempdir( CLEANUP => 1 );
my $good = $tmp->child('good.vcf');
my $bad  = $tmp->child('bad.vcf');
$good->spew_utf8( fixture('basic.vcf') );
$bad->spew_utf8( fixture('invalid.vcf') );

my $mixed = run_vcardtidy( args => [ "$good", "$bad" ] );
isnt $mixed->{exit}, 0, 'a bad file makes the overall run fail';
is normalise_vcard( $good->slurp_utf8 ),
  normalise_vcard( fixture('basic.expected.vcf') ),
  'good files are still tidied';
is $bad->slurp_utf8, fixture('invalid.vcf'), 'bad file is left untouched';
like $mixed->{stderr}, qr/vcardtidy failure count: 1/,
  'failure count reflects only failed files';

done_testing();
