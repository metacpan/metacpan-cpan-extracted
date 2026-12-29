#!perl
# Timeout setters reject NaN like read_timeout does; 0 still disables and
# negatives still croak on the setters that document "non-negative".
use warnings;
use strict;
use Test::More tests => 27;
use Feersum;

my $inf = 9**9**9;
my $nan = $inf - $inf;
ok $nan != $nan, "test setup really made a NaN"
    or diag "inf=$inf nan=$nan";

my $f = Feersum->new_instance;

eval { $f->read_timeout($nan) };
like $@, qr/positive/, "read_timeout(NaN) croaks (control)";

my @setters = qw(header_timeout write_timeout linger_timeout eof_park_timeout
                 body_timeout response_idle_timeout);
for my $setter (@setters) {
    eval { $f->$setter($nan) };
    like $@, qr/non-negative/, "$setter(NaN) croaks";

    eval { $f->$setter(-1) };
    like $@, qr/non-negative/, "$setter(-1) still croaks";

    ok eval { $f->$setter(0); 1 }, "$setter(0) disables";
    is eval { $f->$setter(0); $f->$setter() }, 0, "$setter(0) reads back 0";
}

my $g = Feersum->new_instance;
my %want = map { $setters[$_] => $_ + 1 } 0 .. $#setters;
$g->$_($want{$_}) for @setters;
is_deeply { map { $_ => $g->$_() } @setters }, \%want, "each setter owns its field";
