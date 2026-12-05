#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test2::V0;
use Vcardtidy::Test qw(run_vcardtidy);

my $version = run_vcardtidy( args => ['--version'] );
isnt $version->{exit}, 0,  '--version exits non-zero';
is $version->{stdout}, '', '--version writes nothing to stdout';
like $version->{stderr}, qr/vcardtidy version v\d+\.\d+\.\d+/,
  '--version reports the version';

my $short_version = run_vcardtidy( args => ['-V'] );
is $short_version->{stderr}, $version->{stderr}, '-V is an alias for --version';

my $help = run_vcardtidy( args => ['--help'] );
isnt $help->{exit}, 0, '--help exits non-zero';
like $help->{stderr}, qr/usage: vcardtidy/, '--help prints usage';
like $help->{stderr}, qr/--no-rev/,         '--help lists --no-rev';
like $help->{stderr}, qr/--vcard-version/,  '--help lists --vcard-version';

my $short_help = run_vcardtidy( args => ['-h'] );
is $short_help->{stderr}, $help->{stderr}, '-h is an alias for --help';

done_testing();
