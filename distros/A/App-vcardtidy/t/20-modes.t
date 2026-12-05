#!/usr/bin/env perl

use strict;
use warnings;
use utf8;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Path::Tiny;
use Test2::V0;
use Vcardtidy::Test qw(fixture normalise_vcard run_vcardtidy);

my $expected = normalise_vcard( fixture('basic.expected.vcf') );

my $tmp  = Path::Tiny->tempdir( CLEANUP => 1 );
my $file = $tmp->child('contact.vcf');
$file->spew_utf8( fixture('basic.vcf') );

my $in_place = run_vcardtidy( args => ["$file"] );
is $in_place->{exit},   0,  'in-place tidy succeeds';
is $in_place->{stdout}, '', 'in-place tidy writes nothing to stdout';
is normalise_vcard( $file->slurp_utf8 ), $expected, 'file is tidied in place';

my $after_first = $file->slurp_utf8;
my $again       = run_vcardtidy( args => ["$file"] );
is $again->{exit},    0,            'second tidy succeeds';
is $file->slurp_utf8, $after_first, 'already-tidy file is left unchanged';

$file->spew_utf8( fixture('basic.vcf') );
my $nothing = run_vcardtidy( args => [ '-n', "$file" ] );
is $nothing->{exit},  0,                    '--nothing succeeds';
is $file->slurp_utf8, fixture('basic.vcf'), '--nothing leaves file untouched';

my $filter_nothing = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => [ '-n', '-' ],
);
is $filter_nothing->{exit}, 0, 'filter --nothing succeeds';
is $filter_nothing->{stdout}, fixture('basic.vcf'),
  'filter --nothing emits the original vCard';

my $first  = $tmp->child('first.vcf');
my $second = $tmp->child('second.vcf');
$first->spew_utf8( fixture('basic.vcf') );
$second->spew_utf8( fixture('utf8.vcf') );

my $multiple = run_vcardtidy( args => [ "$first", "$second" ] );
is $multiple->{exit}, 0, 'multiple files tidy successfully';
is normalise_vcard( $first->slurp_utf8 ), $expected,
  'first file matches the single-file result';
like $second->slurp_utf8, qr/FN:Renée Éclair/, 'second file is tidied';

my $debug = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => [ '-d', '-' ],
);
is $debug->{exit}, 0, '--debug succeeds';
like $debug->{stderr}, qr/^\s*\@\@ /m, '--debug prints a diff for changes';

my $debug_no_change = run_vcardtidy(
    input => $debug->{stdout},
    args  => [ '-d', '-' ],
);
like $debug_no_change->{stderr}, qr/no change/,
  '--debug reports when nothing changes';

done_testing();
