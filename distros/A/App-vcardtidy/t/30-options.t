#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Path::Tiny;
use Test2::V0;
use Vcardtidy::Test qw(fixture run_vcardtidy vcf);

my $no_rev = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => [ '-R', '-' ],
);
is $no_rev->{exit}, 0, '--no-rev succeeds';
unlike $no_rev->{stdout}, qr/^REV:/m, '--no-rev omits the REV field';

my $no_version = vcf(
    'BEGIN:VCARD',     'FN:No Version',
    'N:Version;No;;;', 'UID:12345678-1111-2222-3333-444444444444',
    'END:VCARD',
);
my $add_version = run_vcardtidy(
    input => $no_version,
    args  => [ '-v', '3.1', '-' ],
);
is $add_version->{exit}, 0, 'missing VERSION is added';
like $add_version->{stdout}, qr/^VERSION:3\.1\r$/m,
  '--vcard-version sets a missing VERSION';
like $add_version->{stderr}, qr/missing VERSION \(set to "3\.1"\)/,
  'adding VERSION warns';

my $old_version = vcf(
    'BEGIN:VCARD',                              'VERSION:3.0',
    'FN:Old Version',                           'N:Version;Old;;;',
    'UID:12345678-1111-2222-3333-444444444444', 'END:VCARD',
);
my $keep_version = run_vcardtidy(
    input => $old_version,
    args  => [ '-v', '3.1', '-' ],
);
like $keep_version->{stdout}, qr/^VERSION:3\.0\r$/m,
  'VERSION mismatch is left alone without --force';

my $forced_version = run_vcardtidy(
    input => $old_version,
    args  => [ '-f', '-v', '3.1', '-' ],
);
is $forced_version->{exit}, 0, '--force succeeds';
like $forced_version->{stdout}, qr/^VERSION:3\.1\r$/m,
  '--force overwrites VERSION';
like $forced_version->{stderr}, qr/forcing VCARD 0 VERSION to 3\.1/,
  'forcing VERSION warns';

my $forced_fields = run_vcardtidy(
    input => fixture('invalid.vcf'),
    args  => [ '-f', '-' ],
);
is $forced_fields->{exit}, 0, '--force handles missing UID/FN/N';
my ($uid) = $forced_fields->{stderr} =~ /missing UID \(set to "([^"]+)"\)/;
ok $uid, 'a UID was generated';
my ($prefix) = $uid =~ /^([^-]+)/;
like $forced_fields->{stdout}, qr/^UID:\Q$uid\E\r$/m, 'generated UID is used';
like $forced_fields->{stdout}, qr/^FN:\Q$prefix\E\r$/m,
  '--force derives FN from the UID';
like $forced_fields->{stdout}, qr/^N:\Q$prefix\E;;;;\r$/m,
  '--force derives N from the UID';

my $regex = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => [ '-r', 's/Cat2/Cat3/', '-r', 's/Test Contact/Test User/', '-', ],
);
is $regex->{exit}, 0, '--regex succeeds';
like $regex->{stdout}, qr/^CATEGORIES:Cat1,Cat3\r$/m,
  'first --regex replacement is applied before tidying';
like $regex->{stdout}, qr/^FN:Test User\r$/m,
  'multiple --regex replacements are applied in order';

my $debug_regex = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => [ '-d', '-r', 's/Cat2/Cat3/', '-' ],
);
is $debug_regex->{exit}, 0, '--debug with --regex succeeds';
like $debug_regex->{stderr}, qr/^Regex: s\/Cat2\/Cat3\/$/m,
  '--debug prints the regex before applying it';

my $tmp  = Path::Tiny->tempdir( CLEANUP => 1 );
my $file = $tmp->child('tidy.vcf');
$file->spew_utf8( $no_rev->{stdout} );
utime 0, 0, "$file";
my $forced_write = run_vcardtidy( args => [ '-f', "$file" ] );
is $forced_write->{exit}, 0, '--force rewrite succeeds';
isnt $file->stat->mtime,  0, '--force rewrites an otherwise tidy file';

done_testing();
