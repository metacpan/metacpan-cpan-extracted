#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

my $PATTERN = "\xA5";

for my $len (0, 1, 255, 256, 257, 320, 1024 * 1024) {
    my $bytes = Crypt::Symmetric::Primitives::random_bytes($len);
    is(length $bytes, $len, "$len bytes asked for, $len given");
    ok(!utf8::is_utf8($bytes), "$len bytes are bytes");
}

{
    my $bytes = Crypt::Symmetric::Primitives::random_bytes(320);
    my $tail  = substr $bytes, 256;
    my $left  = () = $tail =~ /\Q$PATTERN\E/g;
    cmp_ok($left, '<', 16, 'the bytes past 256 are filled, not left as the pattern');
    my $head = () = substr($bytes, 0, 256) =~ /\Q$PATTERN\E/g;
    cmp_ok($head, '<', 32, 'the first 256 bytes are filled');
}

{
    my $bytes = Crypt::Symmetric::Primitives::random_bytes(1024 * 1024);
    my %seen;
    $seen{$_}++ for unpack 'C*', $bytes;
    is(scalar keys %seen, 256, 'a mebibyte holds every byte value');
    my ($low, $high) = (sort { $a <=> $b } values %seen)[0, -1];
    cmp_ok($low,  '>', 3500, "no byte value is rare (fewest $low of about 4096)");
    cmp_ok($high, '<', 4700, "no byte value is common (most $high of about 4096)");
    isnt(substr($bytes, -4096), $PATTERN x 4096, 'the last page is filled');
}

isnt(Crypt::Symmetric::Primitives::random_bytes(32), Crypt::Symmetric::Primitives::random_bytes(32), 'two calls differ');

{
    my %seen;
    $seen{ Crypt::Symmetric::Primitives::random_bytes(16) }++ for 1 .. 200;
    is(scalar keys %seen, 200, '200 draws of 16 bytes are 200 different values');
}

SKIP: {
    skip 'no real fork here', 3 if $^O eq 'MSWin32';
    pipe(my $read, my $write) or skip "no pipe: $!", 3;
    my $pid = fork;
    skip "no fork: $!", 3 unless defined $pid;
    if (!$pid) {
        close $read;
        print {$write} unpack 'H*', Crypt::Symmetric::Primitives::random_bytes(32);
        close $write;
        require POSIX;
        POSIX::_exit(0);
    }
    close $write;
    my $child = do { local $/; <$read> };
    close $read;
    waitpid $pid, 0;
    is($?, 0, 'the child left cleanly');
    is(length $child, 64, 'the child drew 32 bytes');
    isnt($child, unpack('H*', Crypt::Symmetric::Primitives::random_bytes(32)),
        'parent and child do not draw the same bytes after a fork');
}

{
    Crypt::Symmetric::Primitives::_random_fails(1);
    my $bytes = eval { Crypt::Symmetric::Primitives::random_bytes(32) };
    my $error = $@;
    Crypt::Symmetric::Primitives::_random_fails(0);
    is($bytes, undef, 'a source that fails gives no bytes');
    like($error, qr/\Athe system gave no random bytes at /, 'and croaks saying so');
    is(length Crypt::Symmetric::Primitives::random_bytes(32), 32, 'the system source is back afterwards');
}

like(Crypt::Symmetric::Primitives::_random_source(),
    qr{\A(?:getrandom|getentropy|arc4random_buf|/dev/urandom|BCryptGenRandom)\z},
    'the source is one of the five');

done_testing;
