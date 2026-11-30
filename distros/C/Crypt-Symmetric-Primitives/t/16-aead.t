#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use overload ();
use Crypt::Symmetric::Primitives;

sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

my $sunscreen = "Ladies and Gentlemen of the class of '99: If I could offer you "
              . 'only one tip for the future, sunscreen would be it.';

is(unpack('H*', Crypt::Symmetric::Primitives::_chacha20poly1305(pack('C*', 0x80 .. 0x9f), pack('H*', '070000004041424344454647'),
        $sunscreen, pack('H*', '50515253c0c1c2c3c4c5c6c7'))),
    'd31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5a736ee62d6'
  . '3dbea45e8ca9671282fafb69da92728b1a71de0a9e060b2905d6a5b67ecd3b36'
  . '92ddbd7f2d778b8c9803aee328091b58fab324e4fad675945585808b4831d7bc'
  . '3ff4def08e4b7a9de576d26586cec64b6116'
  . '1ae10b594f09e26a7e902ecbd0600691',
    'the RFC 8439 section 2.8.2 vector');

open my $fh, '<', 't/data/chacha20poly1305.txt' or die "cannot read the vectors: $!";
my (@bad, $rows);
while (my $line = <$fh>) {
    chomp $line;
    my ($kind, $k, $n, $d, $p, $sealed) = split /\t/, $line;
    next unless $kind eq 'aead';
    $rows++;
    push @bad, "line $."
        if unpack('H*', Crypt::Symmetric::Primitives::_chacha20poly1305(bytes($k), bytes($n), bytes($p), bytes($d))) ne $sealed;
}
close $fh;
is($rows, 45, 'the pinned AEAD rows are all there');
is_deeply(\@bad, [], 'every one agrees, with data and plaintext on both sides of a 16 byte edge');

my $key   = join '', map { chr(($_ * 7 + 1) % 256) } 1 .. 32;
my $nonce = join '', map { chr(($_ * 11 + 3) % 256) } 1 .. 24;
my $data  = 'header v1';
my $plain = join '', map { chr(($_ * 13 + 5) % 256) } 1 .. 100;

my $sealed = Crypt::Symmetric::Primitives::seal($key, $nonce, $plain, $data);
is(length $sealed, 116, 'sealed is the plaintext and a 16 byte tag');
ok(!utf8::is_utf8($sealed), 'sealed is bytes');
isnt(substr($sealed, 0, 100), $plain, 'the plaintext is not in it');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $sealed, $data), $plain, 'it opens with the same key, nonce and data');
is(Crypt::Symmetric::Primitives::seal($key, $nonce, $plain, $data), $sealed, 'sealing is deterministic');

sub flips {
    my ($name, $length, $open) = @_;
    my @opened;
    for my $bit (0 .. 8 * $length - 1) {
        my $result = $open->(int($bit / 8), chr(1 << ($bit % 8)));
        push @opened, $bit if defined $result;
    }
    is_deeply(\@opened, [], "every one of the @{[ 8 * $length ]} bits of the $name flipped is refused");
}
flips('ciphertext and tag', length $sealed, sub {
    my $changed = $sealed;
    substr($changed, $_[0], 1) ^= $_[1];
    Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $changed, $data);
});
flips('nonce', 24, sub {
    my $changed = $nonce;
    substr($changed, $_[0], 1) ^= $_[1];
    Crypt::Symmetric::Primitives::open_sealed($key, $changed, $sealed, $data);
});
flips('key', 32, sub {
    my $changed = $key;
    substr($changed, $_[0], 1) ^= $_[1];
    Crypt::Symmetric::Primitives::open_sealed($changed, $nonce, $sealed, $data);
});
flips('data', length $data, sub {
    my $changed = $data;
    substr($changed, $_[0], 1) ^= $_[1];
    Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $sealed, $changed);
});

is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $sealed), undef, 'data left out is refused');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $sealed, "$data\0"), undef, 'data a byte longer is refused');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, substr($sealed, 0, -1), $data), undef, 'a byte cut off the end is refused');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, substr($sealed, 1), $data), undef, 'a byte cut off the start is refused');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, "$sealed\0", $data), undef, 'a byte added is refused');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, '', $data), undef, 'nothing at all is refused');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, 'x' x 15, $data), undef, 'less than a tag is refused');

{
    my $moved = Crypt::Symmetric::Primitives::seal($key, $nonce, 'ab', 'cd');
    isnt(Crypt::Symmetric::Primitives::seal($key, $nonce, 'abc', 'd'), $moved, 'where the data ends and the plaintext starts is sealed too');
}

for my $length (0, 1, 15, 16, 17, 63, 64, 65, 1000) {
    my $message = substr(($plain x 11), 0, $length);
    for my $extra (undef, '', 'x', 'y' x 16, 'z' x 17) {
        my $box = Crypt::Symmetric::Primitives::seal($key, $nonce, $message, $extra);
        my $got = Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $box, $extra);
        next if defined $got && $got eq $message && length $box == $length + 16;
        fail("$length bytes with data " . ($extra // 'undef'));
    }
    pass("$length bytes round trips under five kinds of data");
}
is(Crypt::Symmetric::Primitives::seal($key, $nonce, 'm', undef), Crypt::Symmetric::Primitives::seal($key, $nonce, 'm', ''), 'undef data is no data');
is(Crypt::Symmetric::Primitives::seal($key, $nonce, 'm'), Crypt::Symmetric::Primitives::seal($key, $nonce, 'm', ''), 'so is leaving it out');

{
    my $big = Crypt::Symmetric::Primitives::random_bytes(16 * 1024 * 1024);
    my $box = Crypt::Symmetric::Primitives::seal($key, $nonce, $big, $data);
    is(length $box, 16 * 1024 * 1024 + 16, '16 MiB seals');
    ok(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $box, $data) eq $big, 'and opens to what went in');
    substr($box, 9_000_000, 1) ^= "\x01";
    is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $box, $data), undef, 'one bit in the middle of it is refused');
}

my @refusals = (
    [ sub { Crypt::Symmetric::Primitives::seal('k' x 31, $nonce, 'm') },              qr/\Aa seal key is 32 bytes/,   'a 31 byte key' ],
    [ sub { Crypt::Symmetric::Primitives::seal('k' x 33, $nonce, 'm') },              qr/\Aa seal key is 32 bytes/,   'a 33 byte key' ],
    [ sub { Crypt::Symmetric::Primitives::seal($key, 'n' x 12, 'm') },                qr/\Aa seal nonce is 24 bytes/, 'a 12 byte nonce' ],
    [ sub { Crypt::Symmetric::Primitives::seal($key, 'n' x 25, 'm') },                qr/\Aa seal nonce is 24 bytes/, 'a 25 byte nonce' ],
    [ sub { Crypt::Symmetric::Primitives::open_sealed('k' x 31, $nonce, $sealed) },   qr/\Aa seal key is 32 bytes/,   'opening with a 31 byte key' ],
    [ sub { Crypt::Symmetric::Primitives::open_sealed($key, 'n' x 23, $sealed) },     qr/\Aa seal nonce is 24 bytes/, 'opening with a 23 byte nonce' ],
    [ sub { Crypt::Symmetric::Primitives::seal($key, $nonce, "\x{263a}") },           qr/\AWide character/,           'a wide character' ],
    [ sub { Crypt::Symmetric::Primitives::seal($key, $nonce, 'm', 'd', 'e') },        qr/\AUsage: Crypt::Symmetric::Primitives::seal/, 'a fifth argument to seal' ],
    [ sub { Crypt::Symmetric::Primitives::open_sealed($key, $nonce, 'm', 'd', 'e') }, qr/\AUsage: Crypt::Symmetric::Primitives::open_sealed/, 'a fifth argument to open_sealed' ],
    [ sub { Crypt::Symmetric::Primitives::_chacha20poly1305('k' x 31, 'n' x 12, 'm', 'd') },
      qr/\A_chacha20poly1305 takes a 32 byte key and a 12 byte nonce at /, 'the seal of RFC 8439 with a 31 byte key' ],
    [ sub { Crypt::Symmetric::Primitives::_chacha20poly1305('k' x 32, 'n' x 13, 'm', 'd') },
      qr/\A_chacha20poly1305 takes a 32 byte key and a 12 byte nonce at /, 'and with a 13 byte nonce' ],
);
for my $case (@refusals) {
    my ($code, $pattern, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

# Every argument is read before any is used. One that turns itself into a
# string can change one that was read before it, and what was a key is then
# not bytes at all: the call ends there and says so.
overload::OVERLOAD('Crypt::Symmetric::Primitives::Meddler', '""' => sub { $_[0]{does}->(); return $_[0]{text} }, fallback => 1);
{
    my $given   = $key;
    my $meddler = bless { text => 'the message', does => sub { $given = undef } }, 'Crypt::Symmetric::Primitives::Meddler';
    my $lived   = eval { Crypt::Symmetric::Primitives::seal($given, $nonce, $meddler); 1 };
    ok(!$lived, 'a key that is no longer a string by the time it is used ends the call');
    like($@, qr/\Aan argument was changed while the others were being read at /, 'which says that it was changed');
}

done_testing;
