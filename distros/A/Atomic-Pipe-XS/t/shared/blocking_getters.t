use Test2::V0;
use Atomic::Pipe;

# A pipe is blocking until told otherwise, and the getters say so.
my ($r, $w) = Atomic::Pipe->pair;
is($r->read_blocking,  1, "a new reader is blocking");
is($w->write_blocking, 1, "a new writer is blocking");
is($r->blocking,       1, "blocking() agrees on the reader");
is($w->blocking,       1, "blocking() agrees on the writer");

my $p = Atomic::Pipe->new;
is($p->blocking, 1, "an unsplit pipe is blocking on both ends");

$r->blocking(0);
$w->blocking(0);
is($r->blocking, 0, "the reader reports non-blocking once set");
is($w->blocking, 0, "the writer reports non-blocking once set");

done_testing;
