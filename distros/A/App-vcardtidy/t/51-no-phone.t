#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use Config;
use FindBin;
use lib "$FindBin::Bin/lib";

use Test2::V0;
use Vcardtidy::Test qw(fixture fixture_path run_vcardtidy);

my $stub = fixture_path('no-phone');
my $lib  = join $Config{path_sep},
  "$stub", ( $ENV{PERL5LIB} ? $ENV{PERL5LIB} : () );

my $no_phone = run_vcardtidy(
    input => fixture('phone.vcf'),
    args  => ['-'],
    env   => { PERL5LIB => $lib },
);

is $no_phone->{exit}, 0, 'vCard tidies without Number::Phone::Lib';
like $no_phone->{stdout},
  qr/TEL;TYPE=invalid:11111111111\r\nTEL;TYPE=voice:\+1  202456 -6213\r\n/,
  'TEL values are sorted but not reformatted';
is $no_phone->{stderr}, '', 'no phone warnings without Number::Phone::Lib';

done_testing();
