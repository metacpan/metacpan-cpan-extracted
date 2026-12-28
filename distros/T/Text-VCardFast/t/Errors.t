# Before `make install' is performed this script should be runnable with
# `make test'. After `make install' it should work as `perl Text-VCardFast.t'

#########################

# change 'tests => 1' to 'tests => last_test_to_print';

use strict;
use warnings;

use Test::More tests => 101;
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

# An error is printable ASCII, with the rest of the input it quotes
# escaped: it can't forge a line in a log or send a terminal commands.
# Each input makes the C parser use a different form of message.
my $junk = "\e[2J\r\n \x{e9}\x{263a}\x07";
my @junk = (
    "BEGIN:VCARD\nX$junk\n",
    "BEGIN:VCARD\n" . ("A:1\n" x 20) . "X$junk\n",
    "BEGIN:VCARD\n" . ("A:1\n" x 20) . "X" . ($junk x 20) . "\n",
);
for my $n (0 .. $#junk) {
    for my $chars (0, 1) {
        my $in = $junk[$n];
        utf8::encode($in) unless $chars;
        for my $parser (qw(vcard2hash_c vcard2hash_pp)) {
            my $name = "$parser: junk $n" . ($chars ? ' as characters' : ' as octets');
            ok(!eval { Text::VCardFast->can($parser)->($in); 1 }, "$name: refused");
            like($@, qr/\A[\x20-\x7e]*\\x\{1b\}[\x20-\x7e]*\n\z/, "$name: escaped");
        }
    }
}
