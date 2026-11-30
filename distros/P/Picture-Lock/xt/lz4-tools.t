#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;

my ($lz4)   = grep { -x } map { "$_/lz4" } split /:/, $ENV{PATH} // '';
my ($apple) = grep { -x } '/usr/bin/compression_tool';
plan skip_all => 'neither lz4 nor compression_tool is here' unless $lz4 || $apple;

my $reference = do './t/lz4-reference.pl'
    or die 'cannot load t/lz4-reference.pl: ' . ($@ || $!);
my $build = $reference->{block};

my $dir = File::Temp::tempdir(CLEANUP => 1);

sub spew {
    my ($name, $bytes) = @_;
    open my $out, '>:raw', "$dir/$name" or die "cannot write $dir/$name: $!";
    print {$out} $bytes;
    close $out;
    return "$dir/$name";
}

sub slurp {
    my ($name) = @_;
    return undef unless -e "$dir/$name";
    open my $in, '<:raw', "$dir/$name" or die "cannot read $dir/$name: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# The same inputs on every run, so that one that fails can be tried again.
my $state = 1128;
sub noise {
    my ($length) = @_;
    use integer;
    my $out = '';
    for (1 .. $length) {
        $state = ($state * 1103515245 + 12345) & 0x7fffffff;
        $out .= chr(($state >> 16) & 255);
    }
    return $out;
}

my @words = qw(the lock picture click and a of directory image key);
my $text  = join ' ', map { $words[ ($_ * 7 + int($_ / 3)) % @words ] } 1 .. 16000;
my @inputs = (
    [ 'nothing',            '' ],
    [ 'one byte',           'a' ],
    [ '12 bytes',           'abcdefghijkl' ],
    [ '13 of one byte',     'a' x 13 ],
    [ 'a run of 70000',     'x' x 70000 ],
    [ 'text',               substr $text, 0, 12000 ],
    [ 'noise',              noise(5000) ],
    [ '64 KiB of noise',    noise(65536) ],
    [ '64 KiB of text',     substr $text, 0, 65536 ],
    [ '64 KiB of zeros',    "\0" x 65536 ],
    [ '64 KiB of a period', substr 'abcdefghijklmnopqrstuvwxy' x 3000, 0, 65536 ],
    [ 'a megabyte of text', join("\n", map { "line $_ of the file, " . $words[ $_ % @words ] x ($_ % 9) } 1 .. 20000) ],
    (map { [ "period $_", substr(join('', map { chr(65 + $_) } 0 .. 25) x 400, 0, 300 * $_) x 2 ] } 1 .. 9),
    (map { [ "$_ bytes of noise", noise($_) ] } 14 .. 40),
);

SKIP: {
    skip 'lz4 is not on the path', 7 unless $lz4;

    # The old frame the tool still reads and writes: a number, then each
    # block behind its length. It decodes into a buffer of 8 MiB.
    my $legacy = pack 'V', 0x184C2102;
    my (@theirs_fails, @ours_fails, @exact_fails, $blocks, $exact);
    for my $case (@inputs) {
        my ($name, $bytes) = @$case;

        my $block = Picture::Lock::compress($bytes);
        my $frame = spew('ours.lz4', $legacy . pack('V', length $block) . $block);
        my $got   = `"$lz4" -d -c "$frame" 2>/dev/null`;
        push @theirs_fails, $name if $? != 0 || $got ne $bytes;

        # The frame of today with blocks of 64 KiB: there the tool decodes
        # into a buffer of exactly the output's length, and so holds a block
        # to the rules for how one ends.
        if (length $bytes == 65536 && length $block < 65536) {
            $frame = spew('exact.lz4', "\x04\x22\x4d\x18\x60\x40\x82" . pack('V', length $block) . $block . "\0\0\0\0");
            $got   = `"$lz4" -d -c "$frame" 2>/dev/null`;
            $exact++;
            push @exact_fails, $name if $? != 0 || $got ne $bytes;
        }

        my $plain = spew('plain', $bytes);
        for my $level (1, 9) {
            unlink "$dir/theirs.lz4";
            system qq{"$lz4" -l -$level -f -q "$plain" "$dir/theirs.lz4" 2>/dev/null};
            my $written = slurp('theirs.lz4') // '';
            my ($back, $at, $fine) = ('', 4, $? == 0 && substr($written, 0, 4) eq $legacy);
            while ($fine && $at < length $written) {
                my $size  = unpack 'V', substr $written, $at, 4;
                my $piece = Picture::Lock::decompress(substr($written, $at + 4, $size), length($bytes) - length $back);
                $at += 4 + $size;
                $blocks++;
                $fine = defined $piece;
                $back .= $piece if $fine;
            }
            push @ours_fails, "$name at level $level" unless $fine && $back eq $bytes;
        }
    }
    is_deeply(\@theirs_fails, [], 'the lz4 command reads every block written here, and says it did');
    cmp_ok($exact, '>=', 3, 'three blocks or more of exactly 64 KiB were put to it in a frame of that size');
    is_deeply(\@exact_fails, [], 'and it reads those too, where it is told just how long the output is');
    is_deeply(\@ours_fails, [], 'every block the lz4 command writes is read here, fast and high compression');
    cmp_ok($blocks, '>=', 2 * (@inputs - 1), 'and it wrote a block for all but the empty input');

    # That the frame of 64 KiB does hold a block to those rules: one whose
    # last match starts 12 bytes before the end, and one where it starts 11.
    my $edge = sub {
        my ($before) = @_;
        return $build->(
            { literals => 'a', offset => 1, match => 65520 },
            { literals => substr('bcde', 0, 15 - $before), offset => 1, match => $before - 5 },
            { literals => 'tail!' },
        );
    };
    my $twelve = spew('twelve.lz4', "\x04\x22\x4d\x18\x60\x40\x82" . pack('V', length $edge->(12)) . $edge->(12) . "\0\0\0\0");
    my $eleven = spew('eleven.lz4', "\x04\x22\x4d\x18\x60\x40\x82" . pack('V', length $edge->(11)) . $edge->(11) . "\0\0\0\0");
    my $kept   = `"$lz4" -d -c "$twelve" 2>/dev/null`;
    my $twelve_exit = $?;
    `"$lz4" -d -c "$eleven" 2>/dev/null`;
    my $eleven_exit = $?;
    ok($twelve_exit == 0 && defined Picture::Lock::decompress($edge->(12), 65536)
        && $kept eq Picture::Lock::decompress($edge->(12), 65536),
        'a last match 12 bytes before the end is read by the lz4 command and here, to the same bytes');
    ok($eleven_exit != 0 && !defined Picture::Lock::decompress($edge->(11), 65536),
        'and one 11 bytes before it is refused by both');
}

SKIP: {
    skip 'compression_tool is not here', 3 unless $apple;
    my $probe = spew('probe', 'probe probe probe probe');
    system qq{"$apple" -encode -a lz4_raw -i "$probe" -o "$dir/probe.out" 2>/dev/null};
    skip 'this compression_tool does not know lz4_raw', 3 unless -s "$dir/probe.out";

    # Apple's tool writes nothing for an empty input and cannot read the block
    # 00, so the empty input is left out both ways.
    my (@theirs_fails, @ours_fails, $blocks);
    for my $case (grep { length $_->[1] } @inputs) {
        my ($name, $bytes) = @$case;

        my $block = spew('ours.raw', Picture::Lock::compress($bytes));
        unlink "$dir/theirs.out";
        my $failed = system qq{"$apple" -decode -a lz4_raw -i "$block" -o "$dir/theirs.out" 2>/dev/null};
        my $got = slurp('theirs.out');
        push @theirs_fails, $name unless !$failed && defined $got && $got eq $bytes;

        my $plain = spew('plain', $bytes);
        unlink "$dir/theirs.raw";
        $failed = system qq{"$apple" -encode -a lz4_raw -i "$plain" -o "$dir/theirs.raw" 2>/dev/null};
        my $written = slurp('theirs.raw');
        $blocks++ if !$failed && defined $written && length $written;
        my $back = defined $written ? Picture::Lock::decompress($written, length $bytes) : undef;
        push @ours_fails, $name unless defined $back && $back eq $bytes;
    }
    is_deeply(\@theirs_fails, [], "Apple's decoder reads every block written here but the empty one, which it cannot");
    is_deeply(\@ours_fails, [], "every block Apple's encoder writes is read here");
    is($blocks, @inputs - 1, 'and it wrote a block for all but the empty input');
}

done_testing;
