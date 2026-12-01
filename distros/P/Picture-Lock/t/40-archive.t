#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;
use Crypt::Symmetric::Primitives;
use Crypt::Symmetric::Primitives::BLAKE2b;

# A directory as one stream of bytes and back. The streams that a reader must
# refuse are built here by hand, from the words of the format and with none
# of the engine's own writing, so that the reader is held to the format and
# not to its sister.

my $NOT    = 'not a tree this version wrote';
my $MAGIC  = "PICTREE\x01";
my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $serial = 0;
my @locked;

sub fresh {
    my $dir = "$scratch/d" . ++$serial;
    mkdir $dir or die "cannot make $dir: $!";
    return $dir;
}

# Directories made read-only by a test are opened again before the scratch
# directory is cleared away.
END { chmod 0700, reverse @locked if @locked }

sub put {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# ---- the format, written out a second time -------------------------------- #

sub le64 { my ($n) = @_; return pack 'V V', $n % 4294967296, int($n / 4294967296) }
sub record { my ($type, $body) = @_; return $type . pack('V', length $body) . $body }
sub when_  { my ($seconds, $nanoseconds) = @_; return le64($seconds) . pack('V', $nanoseconds) }

sub a_dir  { my ($path, $mode, @time) = @_; return record('D', pack('v', length $path) . $path . pack('V', $mode // 0755) . when_($time[0] // 1000, $time[1] // 0)) }
sub a_file {
    my ($path, $data, $mode, @time) = @_;
    return record('F', pack('v', length $path) . $path . pack('V', $mode // 0644) . when_($time[0] // 1000, $time[1] // 0) . le64(length $data)) . $data;
}
sub a_link {
    my ($path, $target, @time) = @_;
    return record('L', pack('v', length $path) . $path . pack('v', length $target) . $target . when_($time[0] // 1000, $time[1] // 0));
}
sub the_end {
    my ($before, $count, $sum) = @_;
    my $digest = Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => 32, personal => 'piclock archive')->add($before)->digest;
    return record('E', le64($count) . le64($sum) . $digest);
}

# A whole stream from records. The count and the sum are worked out from the
# records, or given, for a stream that lies about them.
sub stream {
    my ($records, %lie) = @_;
    my $before = $MAGIC . join '', @$records;
    my $sum = 0;
    for my $one (@$records) {
        next unless substr($one, 0, 1) eq 'F';
        my $body = unpack 'V', substr $one, 1, 4;
        $sum += length($one) - 5 - $body;
    }
    return $before . the_end($before, $lie{count} // scalar @$records, $lie{sum} // $sum);
}

sub listed { my ($bytes, @piece) = @_; return (Picture::Lock::_tree_list($bytes, @piece))[0] }
sub entries {
    my ($bytes, @piece) = @_;
    my ($said, $all) = Picture::Lock::_tree_list($bytes, @piece);
    return $said eq 'ok' ? join('|', map { join ' ', $_->[0], $_->[1], sprintf('%o', $_->[2]), @{$_}[3 .. 5], ($_->[6] // '') } @$all) : $said;
}

my @small = (a_dir(''), a_file('a', 'alpha'), a_dir('b', 0700, 5, 999999999), a_file('b/c', '', 0400),
    a_link('b/d', '../a'), a_file('c', 'xyz' x 50));
my $good = stream(\@small);

is(listed($good), 'ok', 'a stream written by hand from the words of the format is read');
is(entries($good), 'D  755 1000 0 0 |F a 644 1000 0 5 alpha|D b 700 5 999999999 0 |F b/c 400 1000 0 0 |L b/d 0 1000 0 0 ../a|F c 644 1000 0 150 ' . ('xyz' x 50),
    'and every entry comes out as it went in: its path, mode, time, size, and its data or target');
is(entries($good, 1), entries($good), 'fed a byte at a time it reads the same');
{
    # A name is bytes. It need not be text in any encoding.
    my $name = "not\xff\xfeutf8 \x01\n-";
    my ($said, $all) = Picture::Lock::_tree_list(stream([ a_dir(''), a_file($name, 'x'), a_link("$name!", "to\xff") ]));
    is($said, 'ok', 'a stream with names that are not UTF-8, and a newline and a control byte in them, is read');
    is(unpack('H*', $all->[1][1]), unpack('H*', $name), 'and the name comes out as the bytes it went in as');
    is(unpack('H*', $all->[2][6]), unpack('H*', "to\xff"), 'as a link\'s target does');
    my ($wrote, $made) = Picture::Lock::_tree_encode([ 'D', '', 0755, 1000, 0, 0, '' ], [ 'F', $name, 0644, 1000, 0, 1, 'x' ],
        [ 'L', "$name!", 0, 1000, 0, 0, "to\xff" ]);
    ok($wrote eq 'ok' && $made eq stream([ a_dir(''), a_file($name, 'x'), a_link("$name!", "to\xff") ]), 'and the engine writes the same bytes for it');
}
is(entries($good, 7), entries($good), 'and seven at a time');
is_deeply([ (Picture::Lock::_tree_list($good))[2, 3] ], [ 6, 155 ], 'it counts six records and 155 bytes of files');

{
    my ($said, $made) = Picture::Lock::_tree_encode(
        [ 'D', '', 0755, 1000, 0, 0, '' ], [ 'F', 'a', 0644, 1000, 0, 5, 'alpha' ], [ 'D', 'b', 0700, 5, 999999999, 0, '' ],
        [ 'F', 'b/c', 0400, 1000, 0, 0, '' ], [ 'L', 'b/d', 0, 1000, 0, 0, '../a' ], [ 'F', 'c', 0644, 1000, 0, 150, 'xyz' x 50 ]);
    is($said, 'ok', 'the engine writes the same six entries');
    is(unpack('H*', $made // ''), unpack('H*', $good), 'and its stream is the one written by hand, byte for byte');
}

{
    # The small tree of the format's own description, byte for byte.
    my $small = join '', qw(
        504943545245450144120000000000ed01000000ca9a3b000000000000000046
        1f0000000500612e747874a401000000ca9a3b000000000065cd1d0600000000
        00000068656c6c6f0a44150000000300737562c001000001ca9a3b0000000000
        0000004c1e00000006007375622f757008002e2e2f612e74787402ca9a3b0000
        0000000000004530000000040000000000000006000000000000001e619b5215
        4aab6fce3f85f9039bca9e5b931b76b4f0f3d9ce80836d1d2c7630
    );
    my @described = ([ 'D', '', 0755, 1_000_000_000, 0, 0, '' ], [ 'F', 'a.txt', 0644, 1_000_000_000, 500_000_000, 6, "hello\n" ],
        [ 'D', 'sub', 0700, 1_000_000_001, 0, 0, '' ], [ 'L', 'sub/up', 0, 1_000_000_002, 0, 0, '../a.txt' ]);
    is(unpack('H*', (Picture::Lock::_tree_encode(@described))[1] // ''), $small, 'the small tree in the description of the format is what the engine writes');
    is(unpack('H*', stream([ a_dir('', 0755, 1_000_000_000), a_file('a.txt', "hello\n", 0644, 1_000_000_000, 500_000_000),
        a_dir('sub', 0700, 1_000_000_001), a_link('sub/up', '../a.txt', 1_000_000_002) ])), $small, 'and what the format written out by hand comes to');
    is(entries(pack 'H*', $small), 'D  755 1000000000 0 0 |F a.txt 644 1000000000 500000000 6 hello' . "\n" . '|D sub 700 1000000001 0 0 |L sub/up 0 1000000002 0 0 ../a.txt',
        'and it is read as the tree it describes');
}

# ---- every way to cut it and every bit of it ------------------------------ #

{
    my @taken = grep { listed(substr $good, 0, $_) eq 'ok' } 0 .. length($good) - 1;
    is_deeply(\@taken, [], 'cut short at any of its ' . length($good) . ' bytes it is not a tree');
    is(listed($good . "\0"), $NOT, 'nor with one byte after its end');
    my @flipped;
    for my $bit (0 .. 8 * length($good) - 1) {
        my $changed = $good;
        vec($changed, $bit, 1) ^= 1;
        push @flipped, $bit if listed($changed) eq 'ok';
    }
    is_deeply(\@flipped, [], 'nor with any one of its ' . 8 * length($good) . ' bits changed');
}

# ---- streams that must be refused ----------------------------------------- #

my $root = a_dir('');
my %hostile = (
    'a path that climbs out'                   => [ $root, a_file('../x', 'no') ],
    'a path from the root of the disk'         => [ $root, a_file('/x', 'no') ],
    'a path that climbs out from inside'       => [ $root, a_dir('a'), a_file('a/../../x', 'no') ],
    'a path with .. in the middle'             => [ $root, a_dir('a'), a_file('a/../x', 'no') ],
    'a path that is ..'                        => [ $root, a_dir('..') ],
    'a path that is .'                         => [ $root, a_dir('.') ],
    'a component that is .'                    => [ $root, a_dir('a'), a_file('a/./x', 'no') ],
    'an empty component'                       => [ $root, a_dir('a'), a_file('a//x', 'no') ],
    'a path that ends in a slash'              => [ $root, a_dir('a/') ],
    'a zero byte in a path'                    => [ $root, a_file("a\0b", 'no') ],
    'a component of 256 bytes'                 => [ $root, a_file('n' x 256, 'no') ],
    'a path of 101 components'                 => [ $root, (map { a_dir(join '/', ('d') x $_) } 1 .. 100), a_file(join('/', ('d') x 101), 'no') ],
    'a file inside a link'                     => [ $root, a_link('a', '/tmp'), a_file('a/x', 'no') ],
    'a file inside a file'                     => [ $root, a_file('a', 'file'), a_file('a/x', 'no') ],
    'a file before its directory'              => [ $root, a_file('a/x', 'no'), a_dir('a') ],
    'a file whose directory never comes'       => [ $root, a_file('a/x', 'no') ],
    'a file in no directory, after one that is' => [ $root, a_dir('a'), a_file('b/x', 'no') ],
    'a file in what only begins as a directory' => [ $root, a_dir('ab'), a_file('ab/x', 'in'), a_file('a/y', 'no') ],
    'the same path twice'                      => [ $root, a_file('a', 'one'), a_file('a', 'two') ],
    'a link and then a directory of its name'  => [ $root, a_link('a', '/tmp'), a_dir('a') ],
    'two names out of order'                   => [ $root, a_file('b', 'one'), a_file('a', 'two') ],
    'a directory after what is inside it'      => [ $root, a_dir('a'), a_file('a/x', 'in'), a_dir('a') ],
    'a name back in a directory already left'  => [ $root, a_dir('a'), a_file('a/x', 'in'), a_file('b', 'out'), a_file('a/y', 'back') ],
    'a second root'                            => [ $root, a_file('a', 'one'), $root ],
    'a root that is a file'                    => [ a_file('', 'no') ],
    'no root'                                  => [ a_file('a', 'no') ],
    'no records at all'                        => [],
    'a mode with the setuid bit'               => [ $root, a_file('a', 'no', 04755) ],
    'a mode past the permission bits'          => [ $root, a_dir('a', 01777) ],
    'a thousand million nanoseconds'           => [ $root, a_file('a', 'no', 0644, 5, 1000000000) ],
    'a link to nothing at all'                 => [ $root, a_link('a', '') ],
    'a zero byte in a target'                  => [ $root, a_link('a', "x\0y") ],
    'a kind of record that does not exist'     => [ $root, record('X', 'whatever it is') ],
    'a directory with a byte too many'         => [ $root, record('D', pack('v', 1) . 'a' . pack('V', 0755) . when_(1, 0) . "\0") ],
    'a directory with a byte too few'          => [ $root, record('D', pack('v', 1) . 'a' . pack('V', 0755) . substr(when_(1, 0), 1)) ],
    'a path length that runs past its record'  => [ $root, record('D', pack('v', 500) . 'a' . pack('V', 0755) . when_(1, 0)) ],
    'a target length that runs past its record' => [ $root, record('L', pack('v', 1) . 'a' . pack('v', 500) . 'b' . when_(1, 0)) ],
);
for my $what (sort keys %hostile) {
    is(listed(stream($hostile{$what})), $NOT, "refused: $what");
}
is(listed(stream([ $root, a_file('a', 'one') ], count => 3)), $NOT, 'refused: an end that counts a record too many');
is(listed(stream([ $root, a_file('a', 'one') ], count => 1)), $NOT, 'refused: an end that counts a record too few');
is(listed(stream([ $root, a_file('a', 'one') ], sum => 4)), $NOT, 'refused: an end with the wrong sum of sizes');
is(listed(stream([ $root, a_file('a', 'one') ]) ^ ("\0" x 100 . "\1")), $NOT, 'refused: a digest that is not the stream\'s');
is(listed(stream([ $root, a_file('a', 'one') ]) ^ ("\0" x 40 . "\1")), $NOT, 'refused: a stream that is not the digest\'s');
is(listed('PICTREE' . "\x02" . substr($good, 8)), $NOT, 'refused: another version');
is(listed($MAGIC . $root . a_file('a', 'one')), $NOT, 'refused: no end record');
is(listed(''), $NOT, 'refused: nothing');
{
    # A file that says it is longer than what follows swallows the end.
    my $long = record('F', pack('v', 1) . 'a' . pack('V', 0644) . when_(1, 0) . le64(1000)) . 'short';
    is(listed(stream([ $root, $long ])), $NOT, 'refused: a size larger than the data');
    my $huge = record('F', pack('v', 1) . 'a' . pack('V', 0644) . when_(1, 0) . pack('V V', 0, 0x80000000));
    is(listed($MAGIC . $root . $huge), $NOT, 'refused: a size past all there could be, before a byte of data');
    my $far = record('D', pack('v', 1) . 'a' . pack('V', 0755) . pack('V V V', 0xFFFFFFFF, 0xFFFFFFFF, 0));
    is(entries(stream([ $root, $far ])), 'D  755 1000 0 0 |D a 755 -1 0 0 ', 'a time before 1970 is a time: it is read as -1');
    is(listed($MAGIC . record('D', 'x' x 200000)), $NOT, 'refused: a body longer than any record has, before it is taken in');
}
{
    # What the engine's own writer will not write.
    my @will_not = (
        [ 'the root as a file',        [ 'F', '', 0644, 1, 0, 0, '' ] ],
        [ 'a path that climbs out',    [ 'D', '', 0755, 1, 0, 0, '' ], [ 'F', '../x', 0644, 1, 0, 2, 'no' ] ],
        [ 'two names out of order',    [ 'D', '', 0755, 1, 0, 0, '' ], [ 'F', 'b', 0644, 1, 0, 1, 'x' ], [ 'F', 'a', 0644, 1, 0, 1, 'y' ] ],
        [ 'a file inside a link',      [ 'D', '', 0755, 1, 0, 0, '' ], [ 'L', 'a', 0, 1, 0, 0, '/tmp' ], [ 'F', 'a/x', 0644, 1, 0, 1, 'y' ] ],
        [ 'a mode with the sticky bit', [ 'D', '', 01755, 1, 0, 0, '' ] ],
        [ 'more data than its size',   [ 'D', '', 0755, 1, 0, 0, '' ], [ 'F', 'a', 0644, 1, 0, 2, 'three' ] ],
        [ 'less data than its size',   [ 'D', '', 0755, 1, 0, 0, '' ], [ 'F', 'a', 0644, 1, 0, 9, 'three' ] ],
        [ 'a kind that does not exist', [ 'D', '', 0755, 1, 0, 0, '' ], [ 'X', 'a', 0644, 1, 0, 0, '' ] ],
    );
    for my $case (@will_not) {
        my ($what, @list) = @$case;
        my ($said, $made) = Picture::Lock::_tree_encode(@list);
        ok($said eq 'invalid argument' && !defined $made, "the writer will not write $what");
    }
}

# ---- on a disk -------------------------------------------------------------- #

SKIP: {
    skip 'this build cannot walk a directory by its handles', 1 unless Picture::Lock::_tree_supported();
    skip 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs', 1 if $^O eq 'MSWin32';

    # Whether this disk takes two names that differ only by case for one,
    # and two spellings of one accented letter for one.
    my ($folds, $joins) = do {
        my $probe = fresh();
        put("$probe/Probe", 'x');
        put("$probe/e\xcc\x81", 'x');
        (-e "$probe/probe" ? 1 : 0, -e "$probe/\xc3\xa9" ? 1 : 0);
    };

    # What is in a directory, by this test's own walk: for each path its
    # kind, its permission bits, and its contents or where it points.
    my $seen;
    $seen = sub {
        my ($dir, $under) = @_;
        my %all;
        opendir my $handle, $dir or die "cannot read $dir: $!";
        for my $name (sort grep { $_ ne '.' && $_ ne '..' } readdir $handle) {
            my $path = "$dir/$name";
            my $rel  = length $under ? "$under/$name" : $name;
            my @st   = lstat $path or die "cannot look at $path: $!";
            if (-l _) {
                $all{$rel} = 'link to ' . readlink $path;
            }
            elsif (-d _) {
                $all{$rel} = sprintf 'directory %04o at %d', $st[2] & 07777, $st[9];
                chmod 0700, $path unless -r $path && -x $path;
                %all = (%all, %{ $seen->($path, $rel) });
                chmod $st[2] & 07777, $path;
            }
            else {
                $all{$rel} = sprintf 'file %04o at %d of %d: %s', $st[2] & 07777, $st[9], $st[7],
                    unpack 'H*', Crypt::Symmetric::Primitives::blake2b(slurp($path), 16);
            }
        }
        closedir $handle;
        return \%all;
    };

    # ---- a tree with everything that is kept ---------------------------- #

    my $in = fresh();
    mkdir "$in/$_" or die "cannot make $_: $!" for 'nested', 'nested/deeper', 'nested/deeper/deepest', 'empty', 'with space', '-dash';
    put("$in/empty-file", '');
    put("$in/one-byte", 'x');
    put("$in/nested/big", join '', map { chr(($_ * 131 + 7) % 256) } 1 .. 200 * 1024);
    put("$in/nested/one-buffer", 'b' x 65536);
    put("$in/nested/one-buffer-and-one", 'c' x 65537);
    put("$in/with space/a name with spaces", 'spaces');
    put("$in/new\nline", 'a name with a line end in it');
    put("$in/-dash/-rf", 'a leading dash');
    put("$in/nested/deeper/deepest/bottom", 'the bottom');
    put("$in/read-only", 'mode 0400');
    put("$in/program", 'mode 0755');
    put("$in/a-b", 'sorts before a/b by bytes and after it in a tree');
    mkdir "$in/a" or die $!;
    put("$in/a/b", 'inside a');
    my $odd = eval { put("$in/not\xffutf8", 'bytes that are no text'); 1 };
    symlink 'one-byte', "$in/link-to-file" or die "cannot link: $!";
    symlink 'nested', "$in/link-to-directory" or die "cannot link: $!";
    symlink 'there/is/nothing/here', "$in/link-to-nothing" or die "cannot link: $!";
    symlink '/etc/passwd', "$in/link-to-passwd" or die "cannot link: $!";
    symlink '../../outside', "$in/nested/link-that-climbs" or die "cannot link: $!";
    my $odd_target = symlink "not\xff\xfeutf8/target", "$in/link-to-bytes";
    chmod 0400, "$in/read-only";
    chmod 0755, "$in/program";
    chmod 0644, "$in/one-byte";
    utime 1_234_567_890, 1_234_567_890, "$in/one-byte";
    utime 86_400, 86_400, "$in/nested/deeper";
    chmod 0750, "$in/nested/deeper";

    my ($said, $packed, $notes, $records, $bytes) = Picture::Lock::_tree_pack($in);
    is($said, 'ok', 'a tree with everything that is kept is written as a stream');
    is_deeply($notes, [], 'with nothing to tell of');
    is(listed($packed), 'ok', 'and the stream is read');
    my @paths = map { $_->[1] } @{ (Picture::Lock::_tree_list($packed))[1] };
    is($records, scalar @paths, "$records records were counted, the root among them");
    is(join('|', @paths[ 0 .. 5 ]), "|-dash|-dash/-rf|a|a/b|a-b", 'a directory comes before what is in it, and a-b after a/b');
    SKIP: {
        skip 'this disk will not hold a name that is not UTF-8', 1 unless $odd;
        ok((grep { $_ eq "not\xffutf8" } @paths), 'a name that is not UTF-8 is kept as its bytes');
    }
    ok((Picture::Lock::_tree_pack($in))[1] eq $packed, 'the same tree written twice gives the same bytes');

    my $out = fresh();
    my ($filled, $made, $total, $where) = Picture::Lock::_tree_unpack($packed, $out);
    is($filled, 'ok', 'the stream fills an empty directory');
    is($made, $records, 'with every record');
    is($total, $bytes, 'and every byte');
    my ($theirs, $ours) = ($seen->($in, ''), $seen->($out, ''));
    is_deeply($ours, $theirs, 'what is there is what was there: every name, kind, mode, whole second, content and link');
    is($ours->{'link-to-passwd'}, 'link to /etc/passwd', 'a link out of the tree is kept as a link, and not followed');
    is($ours->{'nested/link-that-climbs'}, 'link to ../../outside', 'and so is one that climbs');
    SKIP: {
        skip 'this disk will not hold a link to a name that is not UTF-8', 1 unless $odd_target;
        is(unpack('H*', readlink("$out/link-to-bytes") // ''), unpack('H*', "not\xff\xfeutf8/target"),
            'a link to a name that is not UTF-8 is kept as its bytes');
    }
    like($ours->{'read-only'}, qr/\Afile 0400 /, 'a file that was read-only is read-only');
    like($ours->{'one-byte'}, qr/\Afile 0644 at 1234567890 /, 'a file has the time it had');
    like($ours->{'nested/deeper'}, qr/\Adirectory 0750 at 86400\z/, 'and so has a directory, though it was filled after it was made');
    {
        # Not every disk can be told the time of a link itself. Where the
        # links of the copy do not have the times asked for, all else must.
        my $again = (Picture::Lock::_tree_pack($out))[1] // '';
        my $but_links = sub {
            my ($said, $all) = Picture::Lock::_tree_list($_[0]);
            return join '|', $said, map {
                join ' ', @{$_}[ 0 .. 2 ], ($_->[0] eq 'L' ? '- -' : "$_->[3] $_->[4]"), $_->[5], unpack('H*', $_->[6] // '')
            } @$all;
        };
        if ($again eq $packed || $^O =~ /\A(?:darwin|linux|freebsd)\z/) {
            ok($again eq $packed, 'written again from the copy it is the same stream: every time to the nanosecond');
        }
        else {
            ok($but_links->($again) eq $but_links->($packed),
                'written again from the copy it is the same stream, but for the times of links, which this disk does not keep');
        }
    }
    for my $piece (1, 7, 4096, 65536) {
        my $again = fresh();
        is((Picture::Lock::_tree_unpack($packed, $again, $piece))[0], 'ok', "fed $piece bytes at a time it fills a directory");
        is_deeply($seen->($again, ''), $theirs, 'the same one');
    }

    # ---- a directory that is to be read-only ---------------------------- #
    {
        my $shut = fresh();
        mkdir "$shut/closed" or die $!;
        mkdir "$shut/closed/inner" or die $!;
        put("$shut/closed/inner/file", 'inside');
        put("$shut/closed/file", 'beside');
        chmod 0555, "$shut/closed/inner", "$shut/closed";
        push @locked, "$shut/closed", "$shut/closed/inner";
        my ($ok, $stream) = Picture::Lock::_tree_pack($shut);
        is($ok, 'ok', 'a tree with read-only directories is written');
        my $again = fresh();
        is((Picture::Lock::_tree_unpack($stream, $again))[0], 'ok', 'and fills a directory: each is closed after its last entry, the deepest first');
        push @locked, "$again/closed", "$again/closed/inner";
        is(sprintf('%04o %04o', map { (stat)[2] & 07777 } "$again/closed", "$again/closed/inner"), '0555 0555', 'and both are read-only when it is done');
        is(slurp("$again/closed/inner/file"), 'inside', 'with their files in them');
    }

    # ---- setuid is not kept, and two names for one file are two files ---- #
    {
        my $bits = fresh();
        put("$bits/set", 'x');
        chmod 04755, "$bits/set";
        my ($ok, $stream, $told) = Picture::Lock::_tree_pack($bits);
        is($ok, 'ok', 'a tree with a setuid file is written');
        is(entries($stream) =~ /\|F set (\d+) / ? $1 : 'not there', '755', 'with its permission bits and no other');
        SKIP: {
            skip 'no second name for a file on this disk', 3 unless eval { link "$bits/set", "$bits/twin" };
            ($ok, $stream, $told) = Picture::Lock::_tree_pack($bits);
            is($ok, 'ok', 'a tree with a file of two names is written');
            is_deeply([ map { "$_->[0] $_->[1]" } @$told ], [ 'many names set', 'many names twin' ], 'the caller is told of each name, once');
            like(entries($stream), qr/\|F set 755 \d+ \d+ 1 x\|F twin 755 \d+ \d+ 1 x\z/, 'and each is kept as a file of its own');
        }
    }

    # ---- what cannot be kept --------------------------------------------- #
    SKIP: {
        my $bad = fresh();
        mkdir "$bad/sub" or die $!;
        put("$bad/fine", 'a file');
        skip 'no named pipes or sockets here', 5
            unless eval { require POSIX; POSIX::mkfifo("$bad/sub/pipe", 0600) } && -p "$bad/sub/pipe"
                && eval { require IO::Socket::UNIX; IO::Socket::UNIX->new(Local => "$bad/sock", Listen => 1) } && -S "$bad/sock";
        put("$bad/sub/shut", 'cannot be read');
        chmod 0000, "$bad/sub/shut";
        my ($refused, $stream, $told, $count) = Picture::Lock::_tree_pack($bad);
        is($refused, 'the directory holds what cannot be kept', 'a tree with a pipe and a socket in it is refused');
        ok(!defined $stream, 'and nothing is written');
        my %told = map { $_->[1] => $_->[0] } @$told;
        is($told{'sub/pipe'}, 'pipe', 'the pipe is named');
        is($told{'sock'}, 'socket', 'and the socket, in the same answer');
        SKIP: {
            # Whether this user is refused is asked of the system, by the
            # same act: root is not the only one who reads what nobody may.
            skip 'this user reads a file that nobody may read', 1 if open my $probe, '<', "$bad/sub/shut";
            is($told{'sub/shut'}, 'unreadable', 'and the file that cannot be read');
        }
        chmod 0600, "$bad/sub/shut";
    }

    # ---- a tree that changes while it is walked --------------------------- #
    {
        # The walk can be made to do one thing to one file at one moment: when
        # the file has been listed, when it has been opened, and when its last
        # byte has been read. A tree is made afresh for each, the same tree.
        my $CHANGED = 'a file changed while it was being read';
        my $REFUSED = 'the directory holds what cannot be kept';
        my $moving = sub {
            my $dir = fresh();
            mkdir "$dir/tree" or die $!;
            mkdir "$dir/tree/sub" or die $!;
            put("$dir/tree/steady", 'steady');
            put("$dir/tree/moving", 'm' x 5000);
            put("$dir/tree/sub/inner", 'inner');
            put("$dir/twin", 'w' x 5000);
            put("$dir/secret", 'what is outside the tree');
            mkdir "$dir/elsewhere" or die $!;
            put("$dir/elsewhere/secret", 'what is outside the tree');
            # A time long gone, so that any writing of the file is a new time
            # whatever this disk rounds its times to.
            utime 1_000_000_000, 1_000_000_000, "$dir/tree/moving", "$dir/twin";
            return $dir;
        };
        my $walked = sub {
            my ($dir, @how) = @_;
            my ($said, $stream, $told) = Picture::Lock::_tree_pack("$dir/tree", touch => 'moving', touch_file => "$dir/tree/moving", @how);
            return join ' | ', $said, defined $stream ? 'a stream' : 'no stream', map { "$_->[0] $_->[1]" } @$told;
        };

        my $dir = $moving->();
        is($walked->($dir, touch_when => 'read'), "$CHANGED | no stream | changed moving",
            'a file added to when its last byte had been read fails the writing, and is named');
        is(-s "$dir/tree/moving", 5001, 'the byte was added, by the walk, as the test asked');
        is((Picture::Lock::_tree_pack("$dir/tree"))[0], 'ok', 'left alone, the same tree is written');

        $dir = $moving->();
        is($walked->($dir, touch_when => 'opened'), "$CHANGED | no stream | changed moving",
            'a file added to before its first byte was read gives a byte more than its size, and fails the writing');
        $dir = $moving->();
        is($walked->($dir, touch_when => 'opened', touch_how => 'cut'), "$CHANGED | no stream | changed moving",
            'a file cut short before its first byte was read gives fewer bytes than its size, and fails it');
        is(-s "$dir/tree/moving", 1, 'it was cut to one byte');
        $dir = $moving->();
        is($walked->($dir, touch_when => 'read', touch_how => 'cut'), "$CHANGED | no stream | changed moving",
            'and so does one cut short when its last byte had been read');
        $dir = $moving->();
        is($walked->($dir, touch_when => 'read', touch_how => 'time'), "$CHANGED | no stream | changed moving",
            'a file whose time alone is new when it has been read fails it: the size says nothing of what was written over');
        is(-s "$dir/tree/moving", 5000, 'its size was the same');
        $dir = $moving->();
        is($walked->($dir, touch_when => 'listed', touch_how => 'time'), "$CHANGED | no stream | changed moving",
            'and one whose time is new between its listing and its opening');
        # A byte more and the old time put back: nothing but the size says so.
        $dir = $moving->();
        is($walked->($dir, touch_when => 'read', touch_how => 'grow'), "$CHANGED | no stream | changed moving",
            'a file that grew while it was read, and has its old time again, fails it by its size');
        is(join(' ', (stat "$dir/tree/moving")[7, 9]), '5001 1000000000', 'it had a byte more, and the time it had before');
        $dir = $moving->();
        is($walked->($dir, touch_when => 'listed', touch_how => 'grow'), "$CHANGED | no stream | changed moving",
            'and so does one that grew between its listing and its opening');

        # Another file in its place: the same size and the same time, so that
        # nothing tells them apart but which file it is.
        $dir = $moving->();
        is($walked->($dir, touch_when => 'listed', touch_how => 'swap', touch_with => "$dir/twin"), "$CHANGED | no stream | changed moving",
            'another file moved into its place after it was listed is not the file that was listed');
        is(slurp("$dir/tree/moving"), 'w' x 5000, 'the other file was there, of the same size and time');

        # A link in its place, to a file outside the tree.
        $dir = $moving->();
        symlink "$dir/secret", "$dir/link" or die $!;
        my $answer = $walked->($dir, touch_when => 'listed', touch_how => 'swap', touch_with => "$dir/link");
        is($answer, "$REFUSED | no stream | unreadable moving", 'a link moved into a file\'s place after it was listed is not followed');
        ok(-l "$dir/tree/moving", 'the link was there');

        # A link in the place of a directory, to a directory outside the tree.
        $dir = $moving->();
        symlink "$dir/elsewhere", "$dir/link" or die $!;
        rename "$dir/tree/sub", "$dir/aside" or die $!;
        mkdir "$dir/tree/sub" or die $!;
        my ($said, $stream, $told) = Picture::Lock::_tree_pack("$dir/tree", touch => 'sub', touch_file => "$dir/tree/sub",
            touch_when => 'listed', touch_how => 'swap', touch_with => "$dir/link");
        ok(-l "$dir/tree/sub", 'a link was moved into the place of a directory after it was listed');
        is($said, $REFUSED, 'and it is not walked into');
        is_deeply([ map { "$_->[0] $_->[1]" } @$told ], [ 'unreadable sub' ], 'it is named');
        ok(!defined $stream, 'and nothing from outside the tree is in any stream, for there is none');

        # A pipe in its place: opening it must not wait for a writer. The
        # alarm ends the test itself, for a handler would wait for the call.
        # Most systems open the pipe, and it is seen to be no file. One
        # will not open it at all where a link would not be followed, and
        # it is then what cannot be read. Either way nothing is kept.
        SKIP: {
            $dir = $moving->();
            skip 'no named pipes here', 1 unless eval { require POSIX; POSIX::mkfifo("$dir/pipe", 0600) } && -p "$dir/pipe";
            local $SIG{ALRM} = 'DEFAULT';
            alarm 10;
            my $answer = eval { $walked->($dir, touch_when => 'listed', touch_how => 'swap', touch_with => "$dir/pipe") } // $@;
            alarm 0;
            ok((grep { $answer eq $_ } "$CHANGED | no stream | changed moving", "$REFUSED | no stream | unreadable moving"),
                'a pipe moved into a file\'s place is not waited on, and is not the file that was listed')
                or diag "the walk said: $answer";
        }

        for my $wrong ([ touch_when => 'never' ], [ touch_how => 'burn' ], [ touch_how => 'swap' ], [ touch_with => "$dir/twin" ]) {
            ok(!eval { $walked->($dir, @$wrong); 1 } && $@ =~ /\A_tree_pack takes paths with no zero byte/,
                "the walk is not asked for what it does not know: @$wrong[0, 1]");
        }
    }

    # ---- the file the stream is written to, inside the tree ---------------- #
    {
        my $self = fresh();
        put("$self/kept", 'kept');
        put("$self/out.piclock", 'the stream so far');
        my ($ok, $stream, $told) = Picture::Lock::_tree_pack($self, leave_out => "$self/out.piclock");
        is($ok, 'ok', 'a tree that holds the file it is being written to is written');
        is_deeply([ map { "$_->[0] $_->[1]" } @$told ], [ 'left out out.piclock' ], 'that file is told of');
        is(join('|', map { $_->[1] } @{ (Picture::Lock::_tree_list($stream))[1] }), '|kept', 'and is not in the stream');
    }

    # ---- as deep as the format goes ----------------------------------------- #
    {
        my $deep = fresh();
        my $at = $deep;
        for my $level (1 .. 100) {
            $at .= '/d';
            mkdir $at or die "cannot make level $level: $!";
        }
        my ($ok, $stream) = Picture::Lock::_tree_pack($deep);
        is($ok, 'ok', 'a tree a hundred directories deep is written');
        my $again = fresh();
        is((Picture::Lock::_tree_unpack($stream, $again))[0], 'ok', 'and fills a directory');
        ok(-d "$again/" . join('/', ('d') x 100), 'to the bottom');
        mkdir "$at/d" or die $!;
        my ($refused, $none, $told) = Picture::Lock::_tree_pack($deep);
        is($refused, 'the directory holds what cannot be kept', 'one level more is refused when it is written');
        is_deeply([ map { $_->[0] } @$told ], [ 'deep' ], 'and said to be too deep');
    }

    # ---- streams that must not get out of the directory --------------------- #
    {
        my $yard = fresh();
        mkdir "$yard/outside" or die $!;
        my @attempts = (
            [ 'a file through a link',                [ $root, a_link('evil', '../outside'), a_file('evil/x', 'got out') ] ],
            [ 'a directory of a link\'s name',        [ $root, a_link('evil', '../outside'), a_dir('evil'), a_file('evil/x', 'got out') ] ],
            [ 'the same in another case',             [ $root, a_link('Evil', '../outside'), a_dir('evil'), a_file('evil/x', 'got out') ] ],
            [ 'a file of a link\'s name',             [ $root, a_link('evil', '../outside/x'), a_file('evil', 'got out') ] ],
            [ 'the same in another case, link last',  [ $root, a_file('Evil', 'first'), a_link('evil', '../outside/x') ] ],
            [ 'a path that climbs',                   [ $root, a_file('../outside/x', 'got out') ] ],
            [ 'a path from the root of the disk',     [ $root, a_file("$yard/outside/x", 'got out') ] ],
            [ 'a link and then .. through it',        [ $root, a_link('evil', '../outside'), a_dir('other'), a_file('other/../evil/x', 'got out') ] ],
        );
        for my $attempt (@attempts) {
            my ($what, $records) = @$attempt;
            my $target = "$yard/target" . ++$serial;
            mkdir $target or die $!;
            my ($answer) = Picture::Lock::_tree_unpack(stream($records), $target);
            opendir my $handle, "$yard/outside" or die $!;
            my @got_out = grep { $_ ne '.' && $_ ne '..' } readdir $handle;
            closedir $handle;
            is_deeply(\@got_out, [], "nothing is written outside the directory by $what ($answer)");
        }
        opendir my $handle, $yard or die $!;
        my @strays = grep { !/\A(?:\.\.?|outside|target\d+)\z/ } readdir $handle;
        closedir $handle;
        is_deeply(\@strays, [], 'and nothing beside it');
    }

    # ---- two names that are one name on this disk ----------------------------- #
    {
        my $both = stream([ $root, a_file('Name', 'capital'), a_file('name', 'small') ]);
        my $target = fresh();
        my ($answer, $count, $sum, $where) = Picture::Lock::_tree_unpack($both, $target);
        if ($folds) {
            is($answer, 'two names in it are one name on this disk', 'on a disk that folds case, two names that differ by case are refused');
            is($where, 'name', 'and the second of them is named');
            is(slurp("$target/Name"), 'capital', 'the first is as it was written: nothing was guessed and nothing overwritten');
        }
        else {
            is($answer, 'ok', 'on a disk that tells case apart, two names that differ by case are two files');
            is(slurp("$target/Name") . ' ' . slurp("$target/name"), 'capital small', 'each with its own contents');
            pass('and nothing was refused');
        }
        # The letter e with an acute accent, as one character and as two.
        my $spelt = stream([ $root, a_file("e\xcc\x81", 'two'), a_file("\xc3\xa9", 'one') ]);
        is(listed($spelt), 'ok', 'two spellings of one accented letter are two names to the format');
        my $accents = fresh();
        ($answer, $count, $sum, $where) = Picture::Lock::_tree_unpack($spelt, $accents);
        if ($joins) {
            is($answer, 'two names in it are one name on this disk', 'on a disk that takes them for one name they are refused');
            is(unpack('H*', $where // ''), 'c3a9', 'the second of them is named');
            is(slurp("$accents/e\xcc\x81"), 'two', 'and the first is as it was written');
        }
        else {
            is($answer, 'ok', 'on a disk that tells them apart they are two files');
            is(slurp("$accents/e\xcc\x81") . ' ' . slurp("$accents/\xc3\xa9"), 'two one', 'each with its own contents');
            pass('and nothing was refused');
        }
        my ($again) = Picture::Lock::_tree_unpack(stream([ $root, a_file('once', 'x') ]), $target);
        is($again, 'ok', 'a directory that is not empty can take a stream whose names are not in it');
        is((Picture::Lock::_tree_unpack(stream([ $root, a_file('once', 'y') ]), $target))[0], 'two names in it are one name on this disk',
            'and refuses one whose name is there already');
        is(slurp("$target/once"), 'x', 'leaving what was there');
    }

    # ---- where there is no directory ----------------------------------------- #
    {
        my $place = fresh();
        put("$place/a-file", 'not a directory');
        symlink $place, "$scratch/link-to-a-directory" or die $!;
        my @answers = map { [ (Picture::Lock::_tree_pack($_))[0, 5] ] } "$place/none", "$place/a-file", "$scratch/link-to-a-directory";
        is($answers[0][0], 'the file could not be read', 'a directory that is not there cannot be written as a stream');
        ok($answers[0][1], 'and the system says why');
        is($answers[1][0], 'the file could not be read', 'nor can a file');
        is($answers[2][0], 'the file could not be read', 'nor a link to a directory: the root is not followed either');
        is((Picture::Lock::_tree_unpack($good, "$place/none"))[0], 'the file could not be read', 'a stream cannot fill a directory that is not there');
        is((Picture::Lock::_tree_unpack($good, "$scratch/link-to-a-directory"))[0], 'the file could not be read', 'nor a link to one');
        is((Picture::Lock::_tree_check($place))[0], 'ok', 'looking a tree over without writing it says the same as writing would');
    }
}

done_testing;
