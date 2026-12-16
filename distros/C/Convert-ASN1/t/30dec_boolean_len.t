#!/usr/bin/perl
# A BOOLEAN must have exactly one content octet (X.690 8.2.1).
# A zero-length BOOLEAN used to read the next element's tag byte as its value.

use strict;
use warnings;
use lib 'lib';
use Convert::ASN1;
BEGIN { require './t/funcs.pl' }

print "1..12\n";

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my ($asn, $ret);
btest 1, $asn = Convert::ASN1->new;
btest 2, $asn->prepare('SEQUENCE { b BOOLEAN, i INTEGER }') or warn $asn->error;

# zero-length BOOLEAN followed by INTEGER 1: used to return b => 1 (the 0x02 tag)
$ret = $asn->decode("\x30\x05\x01\x00\x02\x01\x01");
btest 3, !defined($ret);
btest 4, ($asn->error || '') =~ /^BOOLEAN decode error/;

# zero-length BOOLEAN at end of buffer
btest 5, $asn->prepare('b BOOLEAN') or warn $asn->error;
$ret = $asn->decode("\x01\x00");
btest 6, !defined($ret);
btest 7, ($asn->error || '') =~ /^BOOLEAN decode error/;

# more than one content octet is also invalid
$ret = $asn->decode("\x01\x02\x00\x01");
btest 8, !defined($ret);
btest 9, ($asn->error || '') =~ /^BOOLEAN decode error/;

# valid BOOLEANs still decode
btest 10, ($ret = $asn->decode("\x01\x01\x00")) && $ret->{b} == 0;
btest 11, ($ret = $asn->decode("\x01\x01\xff")) && $ret->{b} == 1;

btest 12, !@warnings;
