#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use overload ();
use Crypt::Symmetric::Primitives;

sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

my $key = pack 'H*', '85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b';
my $msg = 'Cryptographic Forum Research Group';

is(unpack('H*', Crypt::Symmetric::Primitives::_poly1305($key, $msg)), 'a8061dc1305136c6c22b8baf0c0127a9',
    'the RFC 8439 section 2.5.2 tag');

my %a3 = (
    1 => '03000000000000000000000000000000',
    2 => '03000000000000000000000000000000',
    3 => '05000000000000000000000000000000',
    4 => '00000000000000000000000000000000',
    5 => 'faffffffffffffffffffffffffffffff',
    6 => '14000000000000005500000000000000',
    7 => '13000000000000000000000000000000',
);

open my $fh, '<', 't/data/chacha20poly1305.txt' or die "cannot read the vectors: $!";
my (@bad, @splits, $rows);
while (my $line = <$fh>) {
    chomp $line;
    my ($kind, $k, $m, $tag) = split /\t/, $line;
    next unless $kind eq 'poly';
    $rows++;
    is($tag, $a3{$rows}, "row $rows is RFC 8439 appendix A.3 vector " . ($rows + 4)) if $a3{$rows};
    my ($pk, $pm) = (bytes($k), bytes($m));
    push @bad, "line $." if unpack('H*', Crypt::Symmetric::Primitives::_poly1305($pk, $pm)) ne $tag;
    for my $cut (0 .. length $pm) {
        next if unpack('H*', Crypt::Symmetric::Primitives::_poly1305($pk, substr($pm, 0, $cut), substr($pm, $cut))) eq $tag;
        push @splits, "line $. cut $cut";
        last;
    }
}
close $fh;
is($rows, 27, 'the pinned tag rows are all there');
is_deeply(\@bad, [], 'every tag agrees, the carry and reduction cases among them');
is_deeply(\@splits, [], 'and at every split of every message into two updates');

is(Crypt::Symmetric::Primitives::_poly1305($key), Crypt::Symmetric::Primitives::_poly1305($key, ''), 'no message is the empty message');
is(unpack('H*', Crypt::Symmetric::Primitives::_poly1305("\0" x 32, 'anything at all')), '0' x 32, 'a zero key gives a zero tag');
isnt(Crypt::Symmetric::Primitives::_poly1305($key, "$msg\0"), Crypt::Symmetric::Primitives::_poly1305($key, $msg), 'a trailing zero byte changes the tag');
is(Crypt::Symmetric::Primitives::_poly1305($key, split //, $msg), Crypt::Symmetric::Primitives::_poly1305($key, $msg), 'a byte at a time');

{
    my $lived = eval { Crypt::Symmetric::Primitives::_poly1305('k' x 31, $msg); 1 };
    ok(!$lived, 'a key of 31 bytes is refused');
    like($@, qr/\A_poly1305 takes a 32 byte key at /, 'and the refusal says what is taken');
}

# Every piece is read before the key is taken up. A piece that turns itself
# into a string can change one that was read before it, and by then the key
# is in hand: the call must end with nothing of the key left behind and say
# what happened.
overload::OVERLOAD('Crypt::Symmetric::Primitives::Meddler', '""' => sub { $_[0]{does}->(); return $_[0]{text} }, fallback => 1);
for my $case (
    [ 'is no longer a string',         sub { $_[0] = undef } ],
    [ 'holds a character above 255',   sub { $_[0] = "\x{263a}" } ],
) {
    my ($what, $does) = @$case;
    my $first   = 'the first piece';
    my $meddler = bless { text => 'the second', does => sub { $does->($first) } }, 'Crypt::Symmetric::Primitives::Meddler';
    my $lived   = eval { Crypt::Symmetric::Primitives::_poly1305($key, $first, $meddler); 1 };
    ok(!$lived, "a piece that $what by the time it is hashed ends the call");
    like($@, qr/\Aan argument was changed while the others were being read at /, 'which says that it was changed');
}

done_testing;
