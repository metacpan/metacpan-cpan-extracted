use strict;
use Config;

BEGIN {
    if (!$Config{useithreads}) {
        print "1..0 # SKIP needs a threaded perl\n";
        exit;
    }
}

use threads;
use Test::More tests => 3;
use re::engine::PCRE2;

my $re = qr/(b)(c)/;

sub captures { return "abc" =~ $re ? "$1|$2" : "no match" }

my @threads = map { threads->create(\&captures) } 1 .. 2;
is($_->join, 'b|c', 'a pattern from the parent thread') for @threads;
is(captures(), 'b|c', 'the pattern in the parent thread afterwards');
