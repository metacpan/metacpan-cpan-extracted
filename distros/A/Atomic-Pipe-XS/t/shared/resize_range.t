use Test2::V0;
use Atomic::Pipe;

# resize() rejects sizes the kernel's int argument cannot hold, rather than
# letting them wrap and shrink the pipe.

my ($r, $w) = Atomic::Pipe->pair;

for my $bad (undef, 0, -1, 1.5, 'abc', 2**31, 2**32, 2**32 + 65536) {
    my $name = $bad // 'undef';
    like(dies { $w->resize($bad) }, qr/Invalid pipe size: \Q$name\E/, "resize($name) croaks");
}

ok(lives { $w->resize(65536) }, "a normal size is accepted");
ok(lives { $w->resize(2**31 - 1) }, "the largest size passes validation (the kernel may still refuse it)");

done_testing;
