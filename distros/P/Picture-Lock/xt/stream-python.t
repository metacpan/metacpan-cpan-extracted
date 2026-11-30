#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# The sealed stream against a reading of it that shares nothing with the
# engine: tools/stream/stream.py has its own ChaCha20, Poly1305 and LZ4
# decoder, and is first held to the published vectors.

my $python = $ENV{PYTHON3} || 'python3';
my $script = 'tools/stream/stream.py';
plan skip_all => 'the outside reading of the stream is not in this tree' unless -f $script;
plan skip_all => 'python3 is not on the path' unless (`$python -I -c "print(6 * 7)" 2>&1` // '') =~ /\A42\s*\z/;

my $dir    = File::Temp::tempdir(CLEANUP => 1);
my $key    = join '', map { chr(7 * $_ % 251) } 1 .. 32;
my $prefix = join '', map { chr(250 - 3 * $_) } 1 .. 19;
my @named  = (unpack('H*', $key), unpack('H*', $prefix));
my $serial = 0;

# The script run on some bytes: how it left, what it wrote, what it said.
sub python {
    my ($bytes, @arguments) = @_;
    my $stem = "$dir/" . ++$serial;
    open my $out, '>:raw', "$stem.in" or die "cannot write $stem.in: $!";
    print {$out} $bytes;
    close $out or die "cannot write $stem.in: $!";
    system(qq{$python -I $script @arguments < "$stem.in" > "$stem.out" 2> "$stem.err"});
    my $left = $? >> 8;
    my @read = map { open my $in, '<:raw', "$stem.$_" or die "cannot read $stem.$_: $!"; local $/; scalar(<$in>) // '' } 'out', 'err';
    $read[1] =~ s/\s+\z//;
    return ($left, @read);
}

my ($left, $said, $why) = python('', 'check', 't/data/chacha20poly1305.txt');
like($said, qr/\Aok, \d+ checks\s*\z/, 'the outside reading has ChaCha20, Poly1305, XChaCha and LZ4 as the published vectors have them')
    or BAIL_OUT("the outside reading cannot be trusted: $why");

my $state = 4242;
sub noise {
    my ($count) = @_;
    my $out = '';
    while (length($out) < $count) {
        # The product is past what a perl whose integers are 32 bits holds whole,
        # so it is made in two halves. The numbers are the same on every perl.
        my ($high, $low) = ($state >> 16, $state & 0xFFFF);
        $state = (($high * 1103515245 % 32768) * 65536 + $low * 1103515245 + 12345) % 2147483648;
        $out .= pack 'n', $state >> 15;
    }
    return substr $out, 0, $count;
}
my $text = join '', map { "line $_ of a text that says much the same on every line\n" } 1 .. 4000;
my %plain = (
    'nothing'                    => '',
    'one byte'                   => 'x',
    'text'                       => $text,
    '65000 bytes of noise'       => noise(65000),
    '70000 bytes of noise'       => noise(70000),
    'noise, text and noise'      => noise(140000) . $text . noise(9000),
);

my %sealed;
for my $name (sort keys %plain) {
    my ($answer, $sealed) = Picture::Lock::_stream_seal($key, $prefix, $plain{$name});
    $sealed{$name} = $sealed;
    my ($status, $opened, $error) = python($sealed, 'open', @named);
    ok($status == 0 && $opened eq $plain{$name}, "$name: what the engine seals, the outside reading opens to the same bytes") or diag($error);
    ($status, my $theirs, $error) = python($plain{$name}, 'seal', @named);
    my ($back, $released) = Picture::Lock::_stream_open($key, $prefix, $theirs);
    ok($status == 0 && $back eq 'ok' && $released eq $plain{$name}, 'and what it seals, the engine opens to the same bytes') or diag("$error $back");
}

{
    my (undef, $frames) = python($sealed{'noise, text and noise'}, 'frames', @named);
    my @frames = split /\n/, $frames;
    my $chunks = int(length($sealed{'noise, text and noise'}) / 65552) + 1;
    cmp_ok($chunks, '>=', 3, "the longest stream here is sealed in $chunks chunks");
    like($frames[0], qr/\AS 65536 65536\z/, 'the outside reading finds a first block kept as it was');
    like($frames[3], qr/\AC 65536 \d+\z/, 'a fourth compressed');
    like($frames[-1], qr/\AE \d+ inside \d+ chunks $chunks\z/, 'and an end, in as many chunks as the length says');
    my ($inside) = $frames[-1] =~ /inside (\d+)/;
    is(Picture::Lock::_padme($inside), $inside, 'the stream inside is a padded length');
    is(length $sealed{'noise, text and noise'}, $inside + 16 * $chunks, 'and the sealed bytes are that and a tag for each chunk');
}

{
    # A changed bit in each chunk, and a cut.
    my $whole = $sealed{'noise, text and noise'};
    for my $chunk (0 .. int(length($whole) / 65552)) {
        my $at = 65552 * $chunk + 100;
        my $changed = $whole;
        substr($changed, $at, 1) ^= "\x20";
        my ($status, undef, $error) = python($changed, 'open', @named);
        my ($answer, undef, $where) = Picture::Lock::_stream_open($key, $prefix, $changed);
        is("$status $error", "1 D2 at chunk $chunk", "a bit changed in chunk $chunk: the outside reading says so");
        is("$answer $where", "damaged data $chunk", 'and so does the engine');
    }
    my ($status, undef, $error) = python(substr($whole, 0, 2 * 65552), 'open', @named);
    is("$status $error", '1 D1 at chunk 2', 'cut where the second chunk ends, the outside reading finds no last chunk');
    is(join(' ', (Picture::Lock::_stream_open($key, $prefix, substr $whole, 0, 2 * 65552))[0, 2]), 'damaged data 2', 'nor does the engine');
}

{
    # Sealed rightly by hand, and not a stream: the rule each reading names.
    my $seal = sub { Crypt::Symmetric::Primitives::seal($key, $prefix . pack('V', 0) . "\1", $_[0]) };
    my $block = 'S' . pack('v', 20) . 'a block of 21 bytes..';
    my $end   = 'E' . pack('V V', 3, 0) . "\0\0\0";
    my %not = (
        T1 => 'X' . pack('v', 0) . 'x' . $end,
        T2 => 'C' . pack('v v', 9, 9) . ('x' x 10),
        T4 => $block . $block . $end,
        T5 => $block . 'E' . pack('V V', 4, 0) . "\0\0\0\0",
        T6 => $block . 'E' . pack('V V', 3, 0) . "\0\1\0",
        T7 => $block . $end . "\0",
        T8 => $block . 'E' . pack('V V', 3, 0) . "\0\0",
    );
    for my $rule (sort keys %not) {
        my $sealed = $seal->($not{$rule});
        my ($status, undef, $error) = python($sealed, 'open', @named);
        my ($answer) = Picture::Lock::_stream_open($key, $prefix, $sealed);
        is("$status $error | $answer", "1 $rule at chunk 0 | not a stream this version wrote", "$rule: both readings refuse it, and the outside one by that rule");
    }
    my ($status, $opened) = python($seal->($block . $end), 'open', @named);
    ok($status == 0 && $opened eq 'a block of 21 bytes..', 'and the stream those were made from is one');
}

{
    my $TOP = 4294967295;
    my ($answer, $sealed) = Picture::Lock::_stream_seal($key, $prefix, 'the last place', first => $TOP);
    my ($status, $opened) = python($sealed, 'open', @named, $TOP);
    ok($answer eq 'ok' && $status == 0 && $opened eq 'the last place', 'a stream sealed in the last place there is opens there for the outside reading');
    ($status, undef, my $error) = python($sealed, 'open', @named);
    is("$status $error", '1 D2 at chunk 0', 'and not in the first');
    my @lengths = (9 .. 300, map { 1000 * $_ + 7 } 1 .. 300);
    my (undef, $theirs) = python('', 'padme', @lengths);
    is_deeply([ split ' ', $theirs ], [ map { Picture::Lock::_padme($_) } @lengths ], 'the two pad ' . @lengths . ' lengths alike');
}

done_testing;
