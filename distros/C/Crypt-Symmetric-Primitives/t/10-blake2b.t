#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

is(unpack('H*', Crypt::Symmetric::Primitives::blake2b('abc')),
    'ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1'
  . '7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923',
    'the RFC 7693 appendix A vector');

open my $fh, '<', 't/data/blake2b.txt' or die "cannot read t/data/blake2b.txt: $!";
my (%rows, %bad);
while (my $line = <$fh>) {
    chomp $line;
    next if $line =~ /^#/ || $line eq '';
    my ($kind, @field) = split /\t/, $line;
    $rows{$kind}++;
    my $want = pop @field;
    my $got;
    if ($kind eq 'hash') {
        my ($size, $key, $data) = @field;
        $got = Crypt::Symmetric::Primitives::blake2b(bytes($data), $size, $key eq '-' ? undef : bytes($key));
    }
    elsif ($kind eq 'long') {
        my ($size, $data) = @field;
        $got = Crypt::Symmetric::Primitives::_blake2b_long(bytes($data), $size);
    }
    elsif ($kind eq 'counter') {
        my ($low, $high, $data) = @field;
        $got = Crypt::Symmetric::Primitives::_blake2b_from_counter(bytes($data), bytes($low), bytes($high));
    }
    else {
        next;
    }
    next if unpack('H*', $got) eq $want;
    push @{ $bad{$kind} }, "line $.";
}
close $fh;

is($rows{hash}, 2 + 256 + 256 + 36, 'the hash rows are all there');
is($rows{long}, 33, 'the long hash rows are all there');
is($rows{counter}, 7, 'the counter rows are all there');
is($rows{param}, 36, 'the salt and personalisation rows are there for the object test');

is_deeply($bad{hash} || [], [], 'every known answer, keyed and unkeyed, at every length');
is_deeply($bad{long} || [], [], 'the long hash on both sides of 64 bytes');
is_deeply($bad{counter} || [], [], 'the counter carries into its high half');

is(length Crypt::Symmetric::Primitives::blake2b(''), 64, '64 bytes when no length is given');
is(Crypt::Symmetric::Primitives::blake2b('x', undef), Crypt::Symmetric::Primitives::blake2b('x', 64), 'undef length is 64');
is(Crypt::Symmetric::Primitives::blake2b('x', 64, undef), Crypt::Symmetric::Primitives::blake2b('x'), 'undef key is no key');
is(Crypt::Symmetric::Primitives::blake2b('x', 64, ''), Crypt::Symmetric::Primitives::blake2b('x'), 'an empty key is no key');
isnt(Crypt::Symmetric::Primitives::blake2b('x', 64, "\0"), Crypt::Symmetric::Primitives::blake2b('x'), 'a key of one zero byte is a key');
isnt(substr(Crypt::Symmetric::Primitives::blake2b('x', 64), 0, 32), Crypt::Symmetric::Primitives::blake2b('x', 32),
    '32 bytes is not the first half of 64');
ok(!utf8::is_utf8(Crypt::Symmetric::Primitives::blake2b('x')), 'a digest is bytes');

{
    my $plain = "caf\xe9";
    my $wide  = $plain;
    utf8::upgrade($wide);
    is(Crypt::Symmetric::Primitives::blake2b($wide), Crypt::Symmetric::Primitives::blake2b($plain),
        'a string perl holds upgraded hashes as the same bytes');
}

my @refusals = (
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', 0) },            qr/\Ablake2b gives 1 to 64 bytes/,           'zero bytes' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', 65) },           qr/\Ablake2b gives 1 to 64 bytes/,           '65 bytes' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', -1) },           qr/\Ablake2b gives 1 to 64 bytes/,           'a length below zero' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', 2**33 + 32) },   qr/\Ablake2b gives 1 to 64 bytes/,           'a length past 32 bits, which is not taken for 32' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', 64, 'k' x 65) }, qr/\Aa blake2b key is at most 64 bytes/,     'a 65 byte key' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b("\x{263a}") },        qr/\AWide character/,                        'a wide character in the data' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', 64, "\x{263a}") }, qr/\AWide character/,                      'a wide character in the key' ],
    [ sub { Crypt::Symmetric::Primitives::blake2b('x', 64, 'k', 1) },   qr/\AUsage: Crypt::Symmetric::Primitives::blake2b/,         'a fourth argument' ],
    [ sub { Crypt::Symmetric::Primitives::_blake2b_long('x', 0) },      qr/\Ainvalid argument at /,                  'a long hash of no bytes, which the engine itself refuses' ],
    [ sub { Crypt::Symmetric::Primitives::_blake2b_long('x', 1024 * 1024 + 1) }, qr/\A_blake2b_long gives at most 1 MiB/, 'a long hash of more than 1 MiB' ],
    [ sub { Crypt::Symmetric::Primitives::_blake2b_from_counter('x', "\0" x 7, "\0" x 8) }, qr/\A_blake2b_from_counter takes two 8 byte halves/, 'a counter whose low half is 7 bytes' ],
    [ sub { Crypt::Symmetric::Primitives::_blake2b_from_counter('x', "\0" x 8, "\0" x 9) }, qr/\A_blake2b_from_counter takes two 8 byte halves/, 'a counter whose high half is 9 bytes' ],
);
for my $case (@refusals) {
    my ($code, $message, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $message, "$name says why");
}

done_testing;
