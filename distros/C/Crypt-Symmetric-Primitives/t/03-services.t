#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

my $key = join '', map { chr } 0 .. 255;

ok(Crypt::Symmetric::Primitives::equal($key, $key), 'a buffer equals itself');
ok(Crypt::Symmetric::Primitives::equal($key, "$key"), 'a buffer equals a copy');
ok(Crypt::Symmetric::Primitives::equal('', ''), 'empty equals empty');

for my $at (0, 1, 127, 128, 254, 255) {
    for my $bit (0x01, 0x80) {
        my $other = $key;
        substr($other, $at, 1) = chr(ord(substr $other, $at, 1) ^ $bit);
        ok(!Crypt::Symmetric::Primitives::equal($key, $other),
            sprintf 'a difference of bit 0x%02x at byte %d is seen', $bit, $at);
    }
}

is(Crypt::Symmetric::Primitives::equal($key, $key), 1, 'equal is 1');
is(Crypt::Symmetric::Primitives::equal('a', 'b'), '', 'unequal is the empty string');

is(Crypt::Symmetric::Primitives::equal('abc', 'ab'), '', 'two lengths are not equal');
is(Crypt::Symmetric::Primitives::equal('ab', 'abc'), '', 'whichever of them is the longer');

{
    my $secret = join '', map { chr(1 + $_ % 255) } 1 .. 1000;
    unlike($secret, qr/\0/, 'the secret starts with no zero byte');
    Crypt::Symmetric::Primitives::_wipe($secret);
    is(length $secret, 1000, 'a wiped buffer keeps its length');
    is($secret, "\0" x 1000, 'a wiped buffer is all zeros');
}

{
    my $literal = 'a shared literal';
    my $copy    = $literal;
    Crypt::Symmetric::Primitives::_wipe($copy);
    is($copy, "\0" x 16, 'a copy of a literal is wiped');
    is($literal, 'a shared literal', 'and the literal it was copied from is not');
}

{
    my $empty = '';
    Crypt::Symmetric::Primitives::_wipe($empty);
    is($empty, '', 'wiping nothing is harmless');
}

# All that the scalar holds is wiped, and not only the part in use. What lies
# past the end of a string, or before its start, is read back here through a
# pointer to its buffer.
{
    my $whole = join '', map { chr(65 + $_ % 26) } 1 .. 64;
    my $cut = $whole;
    substr($cut, 44) = '';
    is(substr(unpack('P64', pack 'p', $cut), 45), substr($whole, 45), 'a string cut short still has the rest behind its end');
    Crypt::Symmetric::Primitives::_wipe($cut);
    is(unpack('P64', pack 'p', $cut), "\0" x 64, 'and wiping it wipes that as well');
    is($cut, "\0" x 44, 'the string is as long as it was');

    my $front = join '', map { chr(65 + $_ % 26) } 1 .. 64;
    substr($front, 0, 20) = '';
    Crypt::Symmetric::Primitives::_wipe($front);
    is($front, "\0" x 44, 'a string cut at the front is wiped');
    is(unpack('P64', pack 'p', $front), "\0" x 64, 'with whatever was left before its start');

    my $wide = join '', map { chr(200 + $_ % 50) } 1 .. 40;
    utf8::upgrade($wide);
    Crypt::Symmetric::Primitives::_wipe($wide);
    is(unpack('P80', pack 'p', $wide), "\0" x 80, 'a string held in its longer form is wiped in that form, every byte of it');

    like(eval { Crypt::Symmetric::Primitives::_wipe(undef); 1 } ? 'wiped' : $@, qr/\A_wipe takes a string at /, 'what is not a string is not wiped: undef');
    like(eval { Crypt::Symmetric::Primitives::_wipe([ 'a secret' ]); 1 } ? 'wiped' : $@, qr/\A_wipe takes a string at /, 'nor a reference');
}

for my $len (0, 1, 4096) {
    my $locked = Crypt::Symmetric::Primitives::_lock_memory($len);
    ok($locked eq '1' || $locked eq '', "locking $len bytes answers yes or no");
}
diag('memory lock: ' . (Crypt::Symmetric::Primitives::_lock_memory(4096) ? 'yes' : 'no'));

{
    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my $lived = eval { Crypt::Symmetric::Primitives::_lock_memory(16); 1 };
    my $why   = $@;
    Crypt::Symmetric::Primitives::_allocator_restore();
    ok(!$lived, 'with no memory to lock, the door croaks');
    like($why, qr/\Aout of memory at /, 'and says that there was none');
}

# The engine can make a block longer or shorter through whichever allocator
# is set. Nothing in this dist does, so the door that does it is the only
# caller, and what a test sees through it is the allocator that tests
# install: it counts a resize, refuses one on demand, and fills what it hands
# out from nothing.
{
    my $resize = \&Crypt::Symmetric::Primitives::_allocator_resize;
    is($resize->(100, 200), 100, 'the system keeps the bytes of a block that is made longer');
    is($resize->(200, 100), 100, 'and as many as there is room for when it is made shorter');
    is($resize->(0, 50), 0, 'a block made from nothing holds none of them');

    my $hooked = sub {
        my ($fail_after, $from, $to) = @_;
        Crypt::Symmetric::Primitives::_allocator_hook($fail_after);
        my $kept = $resize->($from, $to);
        my @seen = ($kept, Crypt::Symmetric::Primitives::_allocator_calls(), Crypt::Symmetric::Primitives::_allocator_live());
        Crypt::Symmetric::Primitives::_allocator_restore();
        return "@seen";
    };
    is($hooked->(-1, 100, 200), '100 2 0', 'through the allocator of the tests: the bytes kept, two calls counted, nothing left held');
    is($hooked->(-1, 200, 100), '100 2 0', 'the same when the block is made shorter');
    is($hooked->(-1, 0, 64),    '0 1 0',   'from nothing it is one call, counted and let go as a first one is');
    is($hooked->(2, 100, 200),  '100 2 0', 'a refusal set for the third call lets these two through');
    is($hooked->(1, 100, 200),  '-1 2 0',  'a refusal set for the second call refuses the resize, and the first block is let go');
    is($hooked->(0, 100, 200),  '-1 2 0',  'a refusal set for the first call refuses both');
    is($hooked->(0, 0, 64),     '-1 1 0',  'and from nothing there is then nothing to let go');
}

done_testing;
