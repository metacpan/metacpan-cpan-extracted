#!/usr/bin/perl
# A zero-length INTEGER or ENUMERATED is invalid BER (X.690 8.3.1 and 8.4:
# at least one content octet). It used to be decoded as 0 with an
# "uninitialized value" warning.

use strict;
use warnings;
use lib 'lib';
use Convert::ASN1;
BEGIN { require './t/funcs.pl' }

print "1..13\n";

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my ($asn, $ret);
btest 1, $asn = Convert::ASN1->new;
btest 2, $asn->prepare('i INTEGER') or warn $asn->error;

# zero-length INTEGER is rejected with the INTEGER error, without a Perl warning
$ret = $asn->decode("\x02\x00");
btest 3, !defined($ret);
btest 4, ($asn->error || '') =~ /^INTEGER decode error \(zero length\)/;
btest 5, !@warnings;

# valid INTEGERs still decode
btest 6, ($ret = $asn->decode("\x02\x01\x05")) && $ret->{i} == 5;
btest 7, ($ret = $asn->decode("\x02\x02\xff\x7f")) && $ret->{i} == -129;

# ENUMERATED shares the INTEGER decoder and is rejected the same way
btest 8, $asn->prepare('e ENUMERATED') or warn $asn->error;
$ret = $asn->decode("\x0a\x00");
btest 9, !defined($ret);
btest 10, ($asn->error || '') =~ /^INTEGER decode error \(zero length\)/;
btest 11, !@warnings;

# valid ENUMERATED still decodes
btest 12, ($ret = $asn->decode("\x0a\x01\x03")) && $ret->{e} == 3;
btest 13, !@warnings;
