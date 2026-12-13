#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown;

# An error for a person.

my $plain = \&Rocket::Touchdown::plainly;
for my $case ([ "no such thing at /a/b.pl line 12.\n", 'no such thing' ], [ "no such thing at /a/b.pl line 12\n", 'no such thing' ],
              [ "no such thing at b line 3, <\$fh> line 77.\n", 'no such thing' ], [ "no such thing at b line 3, <\$fh> chunk 77.\n", 'no such thing at b line 3, <$fh> chunk 77.' ],
              [ "a sentence\n", 'a sentence' ], [ 'no end', 'no end' ], [ "\n", '' ], [ '', '' ], [ undef, '' ],
              [ "file.flight: line 3: a second seed at x line 9.\n", 'file.flight: line 3: a second seed' ],
              [ "line 9\n", 'line 9' ], [ " line 9\n", ' line 9' ], [ "x line 9\n", 'x line 9' ], [ "at x line 9\n", 'at x line 9' ], [ "wat x line 9\n", 'wat x line 9' ],
              [ "y at x line\n", 'y at x line' ], [ "odd> line 9\n", 'odd> line 9' ], [ ", <f> line 9\n", ', <f> line 9' ], [ "9\n", '9' ], [ ".\n", '.' ],
              [ "caf\x{e9} \x{263a} at x line 1.\n", "caf\x{e9} \x{263a}" ]) {
    is($plain->($case->[0]), $case->[1], defined $case->[0] ? "'" . ($case->[0] =~ s/\n/\\n/gr =~ s/[^ -~]/?/gr) . "'" : 'nothing');
}
is($plain->($@), 'stop', 'one that was died of') if !eval { die 'stop' };

done_testing;
