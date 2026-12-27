# Before `make install' is performed this script should be runnable with
# `make test'. After `make install' it should work as `perl Text-VCardFast.t'

#########################

# change 'tests => 1' to 'tests => last_test_to_print';

use strict;
use warnings;

use Test::More tests => 77;
BEGIN { use_ok('Text::VCardFast') };

# http://en.wikipedia.org/wiki/VCard

my @cards = (
'ITEM:VALUE
END:VCARD',
'BEGIN:VCARD',
'BEGIN:VCARD
ITEM;VAL=',
'BEGIN:VCARD
ITEM:VALUE
END:VTHING
',
'BEGIN:VCARD
ITEM
END:VCARD',
);

my @expected = (
    'Closed a different card name than opened',
    'not completed',
    'End of data while parsing parameter value',
    'Closed a different card name than opened',
    'End of line while parsing entry name',
);

foreach my $n (0..$#cards) {
    my $hash = eval { Text::VCardFast::vcard2hash($cards[$n], multival => ['adr', 'n']) };
    my $error = $@;
    is(undef, $hash, "no return value");
    like($error, qr/$expected[$n]/i, $error);
}

# The message quotes a bounded amount of the input, however long the item
# the error is in: a whole card, for a mismatched END.
for my $size (10, 100, 121, 1000, 1_000_000) {
    for my $lead ('', "BEGIN:VCARD\nEND:VCARD\n" x 5) {
        my $card = $lead . "BEGIN:VCARD\nFN:" . ("x" x $size) . "\nEND:VTHING\n";
        ok(!eval { Text::VCardFast::vcard2hash($card); 1 }, "mismatched END after $size octets: refused");
        like($@, qr/Closed a different card name than opened at line \d+ char 0: /, "... with the reason and position");
        cmp_ok(length $@, '<', 400, "... in a short message") or diag length $@;
    }
}

# Whatever the error, both parsers quote a bounded amount of a long line.
my $long = "x" x 100_000;
my @long = (
    "$long",
    "a.b.$long:v",
    "a;$long",
    "a;b=$long",
    "a;b=\"$long",
    "a:$long\\",
    "BEGIN;b=$long:v",
    "g.BEGIN:$long",
    "END:$long",
);
for my $line (@long) {
    for my $parser (qw(vcard2hash_c vcard2hash_pp)) {
        my $name = "$parser: " . substr($line, 0, 10);
        ok(!eval { Text::VCardFast->can($parser)->("BEGIN:VCARD\n$line\nEND:VCARD\n"); 1 }, "$name: refused");
        cmp_ok(length $@, '<', 400, "$name: short message");
    }
}
