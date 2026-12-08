#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;

# What Windows has of a disk, and nothing that a POSIX system alone has:
# plain files and directories, under names every system holds. The other
# tests of the disk make links, pipes and modes that Windows has no word for,
# and are skipped there. So on Windows this file is the whole of what tries
# the walk of a directory, the filling of one, and the order in which a lock
# puts its parts on a disk. It asks for nothing Windows lacks, so it runs
# everywhere, and holds every system to the same answers but where Windows
# is said below to answer otherwise.
#
# ON WINDOWS NOTHING HERE HAD RUN WHEN THIS WAS WRITTEN. The calls it reaches
# were compiled for Windows and never started there. A failure of this file
# on Windows is news about src/windows.c, and the first of it.

plan skip_all => 'this build cannot lock a directory' unless Picture::Lock::_container_supported();

my $windows = $^O eq 'MSWin32';

# Before perl 5.34 a perl on Windows sets and reads the time of a file
# through the C library, which is an hour out for a time on the other side of
# a change of the clocks from today. The engine asks the system itself. So
# there, and nowhere else, a time the engine read or set may be an hour from
# the one perl has for the same file, and is taken as perl has it.
my $hour_out = $windows && $] < 5.034;
sub as_perl_has_it { my ($seen, $set) = @_; return $hour_out && defined $seen && abs($seen - $set) == 3600 ? $set : $seen }
my %message = Picture::Lock::_errors();
my $dir     = File::Temp::tempdir(CLEANUP => 1);
my $png     = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
my @clicks  = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
my @others  = ([ 900, 900 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
my @secret  = (image_bytes => $png, clicks => \@clicks);
my @wrong   = (image_bytes => $png, clicks => \@others);
my @cost    = (memory => 8192, passes => 1);

sub put {
    my ($path, $bytes, $time, $mode) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    utime $time, $time, $path or die "cannot set the time of $path: $!" if defined $time;
    chmod $mode, $path or die "cannot set the mode of $path: $!" if defined $mode;
    return;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or return "(cannot read: $!)";
    local $/;
    my $bytes = <$in>;
    return $bytes // '';
}

sub said {
    my ($code) = @_;
    return 'done' if eval { $code->(); 1 };
    (my $why = $@) =~ s/ at \S+ line \d+\.\n\z//;
    return $why;
}

my $rooms = 0;
sub room { my $made = "$dir/room" . ++$rooms; mkdir $made or die "cannot make $made: $!"; return $made }

# The tree, with a time for every file and every mode set by hand: a file
# that may be written, one that may not, and directories. Those are the
# three modes Windows has, and it has them under these numbers.
my $big = join '', map { chr(($_ * 7 + ($_ >> 8)) & 255) } 0 .. 199_999;
my @files = (
    [ 'Read Me.txt',      "spaces\n",    1_700_000_003, 0644 ],
    [ 'empty',            '',            1_700_000_002, 0644 ],
    [ 'note.txt',         "kept\n",      1_700_000_001, 0644 ],
    [ 'shut.txt',         "read only\n", 1_700_000_004, 0444 ],
    [ 'sub/deep/big.bin', $big,          1_700_000_005, 0644 ],
    [ 'sub/second.txt',   "second\n",    1_700_000_006, 0644 ],
);
my $all = 0;
$all += length $_->[1] for @files;

sub tree_made {
    my ($root) = @_;
    mkdir $_ or die "cannot make $_: $!" for $root, "$root/sub", "$root/sub/deep";
    put("$root/$_->[0]", @$_[ 1 .. 3 ]) for @files;
    chmod 0755, $root, "$root/sub", "$root/sub/deep";
    return $root;
}

# What a directory holds of the files above: each one's bytes, its time, and
# whether it may be written.
sub tree_seen {
    my ($root) = @_;
    return join "\n", map {
        my $path = "$root/$_->[0]";
        my @st   = stat $path;
        join ' ', $_->[0], (@st ? (length(slurp($path)), (slurp($path) eq $_->[1] ? 'same' : 'other'), $st[9], ($st[2] & 0222 ? 'written' : 'shut')) : 'gone');
    } @files;
}
my $as_made = join "\n", map { join ' ', $_->[0], length($_->[1]), 'same', $_->[2], ($_->[3] & 0222 ? 'written' : 'shut') } @files;

# ---- a directory: locked, looked at, unlocked -------------------------------------- #

my $tree   = tree_made("$dir/tree");
my $locked = "$dir/tree.plock";
{
    is(tree_seen($tree), $as_made, 'a tree of plain files and directories is made, with a time for each file and one that may not be written');
    my $made = eval { Picture::Lock->lock(directory => $tree, to => $locked, @secret, @cost) };
    is(join(' ', map { $made->{$_} // 'none' } qw(records bytes)), "9 $all", 'it is locked: nine things, and every byte of its files') or diag $@;
    ok(-f $locked && !-e "$locked.partial", 'into a file, with nothing left beside it');
    is(tree_seen($tree), $as_made, 'and is as it was');

    my $info = Picture::Lock->info($locked);
    is(join(' ', map { "$_ $info->{$_}" } qw(version holds inside memory passes clicks passphrase)), 'version 1 holds directory inside 0 memory 8192 passes 1 clicks 5 passphrase 0',
        'the file says in the clear what it holds and what it was made with');

    my $whole = eval { Picture::Lock->verify(from => $locked, @secret) };
    is(join(' ', map { $whole->{$_} // 'none' } qw(holds records bytes)), "directory 9 $all", 'it is read whole') or diag $@;
    is(said(sub { Picture::Lock->verify(from => $locked, @wrong) }), $message{PICLOCK_E_UNLOCK}, 'and not with another click');

    my $entries = eval { Picture::Lock->list(from => $locked, @secret) } // [];
    my %made_at = map { $_->[0] => $_->[2] } @files;
    is(join("\n", map { join ' ', $_->{type}, sprintf('%04o', $_->{mode}), ($_->{type} eq 'file' ? ($_->{size}, as_perl_has_it($_->{mtime}, $made_at{ $_->{path} } // 0)) : ()), $_->{path} } @$entries),
        join("\n", 'directory 0755 ',
            (map { 'file ' . sprintf('%04o', $_->[3]) . ' ' . length($_->[1]) . " $_->[2] $_->[0]" } @files[ 0 .. 3 ]),
            'directory 0755 sub', 'directory 0755 sub/deep',
            (map { 'file ' . sprintf('%04o', $_->[3]) . ' ' . length($_->[1]) . " $_->[2] $_->[0]" } @files[ 4, 5 ])),
        'what it lists is every name in the order of a tree, each file with its size, its time and whether it may be written');

    my $back = eval { Picture::Lock->unlock(from => $locked, to => "$dir/back", @secret) };
    is(join(' ', map { $back->{$_} // 'none' } qw(holds records bytes times)), "directory 9 $all 0", 'it is unlocked into a new directory') or diag $@;
    is(tree_seen("$dir/back"), $as_made, 'which holds every file as it was: its bytes, its time, and the one that may not be written still may not');
    ok(-d "$dir/back/sub/deep" && !-e "$dir/back.partial", 'with its directories, and nothing left beside it');

    is(said(sub { Picture::Lock->unlock(from => $locked, to => "$dir/never", @wrong) }), $message{PICLOCK_E_UNLOCK}, 'another click does not unlock it');
    ok(!-e "$dir/never" && !-e "$dir/never.partial", 'and makes nothing');
    like(said(sub { Picture::Lock->unlock(from => $locked, to => "$dir/back", @secret) }), qr/back is there already\z/, 'a name that is taken is not unlocked over');
    like(said(sub { Picture::Lock->lock(directory => $tree, to => $locked, @secret, @cost) }), qr/tree\.plock is there already\z/, 'nor locked over');
    like(said(sub { Picture::Lock->lock(directory => "$dir/none", to => "$dir/none.plock", @secret, @cost) }), qr/\Acannot read .*none: /, 'and what is not there is said not to be read');
    ok(!-e "$dir/none.plock" && !-e "$dir/none.plock.partial", 'with nothing made');
}

# ---- other clicks for it, where it stands ------------------------------------------- #

{
    is(eval { Picture::Lock->rekey(file => $locked, @secret, new_clicks => \@others) }, 1, 'the file is given other clicks where it stands') or diag $@;
    ok(!-e "$locked.header-backup" && !-e "$locked.header-backup.partial", 'and the header that was kept meanwhile is gone');
    is(said(sub { Picture::Lock->verify(from => $locked, @secret) }), $message{PICLOCK_E_UNLOCK}, 'the old clicks no longer open it');
    my $whole = eval { Picture::Lock->verify(from => $locked, @wrong) };
    is(join(' ', map { $whole->{$_} // 'none' } qw(records bytes)), "9 $all", 'the new ones do, and it is whole') or diag $@;
}

# ---- one file, and bytes -------------------------------------------------------------- #

{
    my $made = eval { Picture::Lock->lock(file => "$tree/shut.txt", to => "$dir/shut.plock", @secret, @cost) };
    is(join(' ', map { $made->{$_} // 'none' } qw(records bytes)), '1 10', 'one file is locked') or diag $@;
    my $back = eval { Picture::Lock->unlock(from => "$dir/shut.plock", to => "$dir/shut.back", @secret) };
    is(join(' ', map { $back->{$_} // 'none' } qw(holds bytes times)), 'file 10 0', 'and unlocked to another name') or diag $@;
    my @st = stat "$dir/shut.back";
    is(join(' ', slurp("$dir/shut.back"), ($st[9] // 'none'), (@st && !($st[2] & 0222) ? 'shut' : 'written')), "read only\n 1700000004 shut",
        'with its bytes, its time, and still not to be written');

    # The file kept its name, and is made under it in a directory that is
    # there, and beside a locked file that is given no to.
    is($back->{name} // 'none', 'shut.txt', 'the name it was locked with is told');
    mkdir "$dir/into" or diag "cannot make $dir/into: $!";
    my $into = eval { Picture::Lock->unlock(from => "$dir/shut.plock", to => "$dir/into", @secret) };
    is(join(' ', map { $into->{$_} // 'none' } qw(holds bytes name)), 'file 10 shut.txt', 'unlocked into a directory, it is made there under its own name') or diag $@;
    is(-f "$dir/into/shut.txt" ? slurp("$dir/into/shut.txt") : 'no file', "read only\n", 'with its bytes');
    mkdir "$dir/beside" or diag "cannot make $dir/beside: $!";
    my $moved = eval { Picture::Lock->lock(file => "$tree/shut.txt", to => "$dir/beside/kept.plock", @secret, @cost) };
    my $near  = eval { Picture::Lock->unlock(from => "$dir/beside/kept.plock", @secret) };
    is(join(' ', map { $near->{$_} // 'none' } qw(holds bytes name)), 'file 10 shut.txt', 'and with no to it is made beside its locked file') or diag $@;
    is(-f "$dir/beside/shut.txt" ? slurp("$dir/beside/shut.txt") : 'no file', "read only\n", 'under the name it was locked with');

    my $bytes  = "bytes that are kept: \0 and \xff and the rest of them";
    my $sealed = eval { Picture::Lock->lock(data => $bytes, @secret, @cost) } // '';
    ok(length($sealed) > length($bytes) && index($sealed, 'bytes that are kept') < 0, 'bytes are locked with no file named') or diag $@;
    ok((eval { Picture::Lock->unlock(locked => $sealed, @secret) } // '') eq $bytes, 'and unlocked from memory') or diag $@;
    is(eval { Picture::Lock->unlock(locked => $sealed, to => "$dir/bytes.out", @secret)->{holds} }, 'bytes', 'or to a file') or diag $@;
    ok(slurp("$dir/bytes.out") eq $bytes, 'which holds them');
}

# ---- taking the source away ------------------------------------------------------------ #

{
    my $source = tree_made("$dir/going");
    my $done   = eval { Picture::Lock->lock(directory => $source, to => "$dir/going.plock", @secret, @cost, remove => 1) };
    is(join(' ', map { $done->{$_} // 'none' } qw(records removed kept)), '9 9 0', 'a directory locked and then taken away: every file, every directory, and itself') or diag $@;
    ok(!-e $source, 'it is gone, the file that may not be written with it');
    is(eval { Picture::Lock->unlock(from => "$dir/going.plock", to => "$dir/came-back", @secret)->{records} }, 9, 'and the locked file gives all of it back') or diag $@;
    is(tree_seen("$dir/came-back"), $as_made, 'as it was');
}

# ---- names, by a tree written by hand ---------------------------------------------------- #

sub unpacked {
    my (@entries) = @_;
    my ($wrote, $stream) = Picture::Lock::_tree_encode([ 'D', '', 0755, 1000, 0, 0, '' ], @entries);
    die "the entries are no tree: $wrote\n" unless $wrote eq 'ok';
    my $target = room();
    my ($filled, $count, $sum, $where) = Picture::Lock::_tree_unpack($stream, $target);
    return ($target, $filled, $where // '');
}

# What the engine's own walk finds in a directory: the kind and the name of
# everything, as the bytes a locked file would hold.
sub walked {
    my ($root) = @_;
    my ($packed, $stream) = Picture::Lock::_tree_pack($root);
    return "not walked: $packed" unless $packed eq 'ok';
    return join ' | ', map { "$_->[0] " . unpack('H*', $_->[1]) . ($_->[0] eq 'L' ? ' -> ' . $_->[6] : '') } @{ (Picture::Lock::_tree_list($stream))[1] };
}

{
    # Three names in three writing systems, one of them past the first 65536
    # code points, which is two units to Windows.
    my @names = ("caf\xc3\xa9.txt", "\xe6\x97\xa5\xe6\x9c\xac.txt", "\xf0\x9f\x94\x92.txt");
    my ($target, $filled) = unpacked(map { [ 'F', $_, 0644, 1_700_000_000, 0, 1, 'x' ] } @names);
    is($filled, 'ok', 'a tree whose names are not ASCII fills a directory');
    is(walked($target), join(' | ', 'D ', map { 'F ' . unpack('H*', $_) } @names), 'and the walk of it finds each name as the bytes it was');
}

for my $name ('aux', 'NUL.txt', 'trailing.', 'ends in a space ', 'two:parts', 'star*') {
    my ($target, $filled, $where) = unpacked([ 'F', '0-before', 0644, 1000, 0, 1, 'x' ], [ 'F', $name, 0644, 1000, 0, 1, 'x' ]);
    if ($windows) {
        is("$filled|$where", "$message{PICLOCK_E_NAME}|$name", "'$name' is a name Windows cannot hold: the filling stops there and says which");
    }
    else {
        ok($filled eq 'ok' || $filled eq $message{PICLOCK_E_NAME} || $filled eq $message{PICLOCK_E_FILE},
            "'$name' is made here, or refused by this disk in its own way: $filled");
    }
}

{
    my ($target, $filled, $where) = unpacked([ 'F', "raw\xff", 0644, 1000, 0, 1, 'x' ]);
    if ($windows) {
        is("$filled|" . unpack('H*', $where), "$message{PICLOCK_E_NAME}|726177ff", 'a name that is not UTF-8 is one Windows has no way to write');
    }
    else {
        ok($filled eq 'ok' || ($filled eq $message{PICLOCK_E_NAME} && $where eq "raw\xff"), "a name that is not UTF-8 is made here, or refused by its name: $filled");
    }
}

# ---- links -------------------------------------------------------------------------------- #

{
    # A link to a file, and a link to a directory that comes after it in the
    # tree, which on Windows is made as the wrong kind and then put right.
    my ($target, $filled, $where) = unpacked(
        [ 'L', 'a-way', 0, 1000, 0, 0, 'z-place' ],
        [ 'F', 'note', 0644, 1000, 0, 4, 'kept' ],
        [ 'L', 'to-note', 0, 1000, 0, 0, 'note' ],
        [ 'D', 'z-place', 0755, 1000, 0, 0, '' ],
        [ 'F', 'z-place/inside', 0644, 1000, 0, 6, 'inside' ],
    );
    if ($filled eq 'ok') {
        pass('a tree with links in it fills a directory');
        is(walked($target), join(' | ', 'D ', 'L ' . unpack('H*', 'a-way') . ' -> z-place', 'F ' . unpack('H*', 'note'), 'L ' . unpack('H*', 'to-note') . ' -> note',
            'D ' . unpack('H*', 'z-place'), 'F ' . unpack('H*', 'z-place/inside')), 'and the walk of it finds each link with the target it had');
        is(join(' ', slurp("$target/to-note"), slurp("$target/a-way/inside")), 'kept inside',
            'a link to a file leads to it, and a link to a directory that was made after the link leads into it');
    }
    else {
        ok($windows || $filled eq $message{PICLOCK_E_LINK}, 'only Windows, or a disk with no links, refuses a link') or diag $filled;
        is("$filled|$where", "$message{PICLOCK_E_LINK}|a-way", 'where no link can be made the filling stops at the first and says which');
        pass('and that is all there is to try of a link here');
    }
}

# ---- the files that ship --------------------------------------------------------------------- #

require './t/kept-kinds.pl';
$Picture::Lock::MEMORY        = 8192;
$Picture::Lock::PASSES        = 1;
$Picture::Lock::MEMORY_INSIDE = 8192;
for my $case (kept_kinds()) {
    my ($name, $file) = @$case{qw(name file)};
    my $to = room() . '/back';
    if ($case->{holds} eq 'directory') {
        is(said(sub { Picture::Lock->unlock(from => $file, to => $to, @{ $case->{opens} }) }), 'done', "$name: the file that ships unlocks here");
        is_deeply({ map { $_ => slurp("$to/$_") } keys %{ $case->{tree} } }, $case->{tree}, "$name: to the tree that was locked");
    }
    elsif ($case->{holds} eq 'file') {
        is(said(sub { Picture::Lock->unlock(from => $file, to => $to, @{ $case->{opens} }) }), 'done', "$name: the file that ships unlocks here");
        ok(slurp($to) eq $case->{bytes} && as_perl_has_it((stat $to)[9], $case->{mtime}) == $case->{mtime}, "$name: to the file that was locked, with its time");
    }
    else {
        ok((eval { Picture::Lock->unlock(from => $file, @{ $case->{opens} }) } // '') eq $case->{bytes}, "$name: the file that ships unlocks here to its bytes") or diag $@;
        ok((eval { Picture::Lock->unlock(locked => slurp($file), @{ $case->{opens} }) } // '') eq $case->{bytes}, "$name: and from memory");
    }
}

# ---- every other system's ---------------------------------------------------------------------- #

# t/54-cross.t opens these everywhere else, and holds every mode to its
# number. Here they are opened by a system that has one bit of a mode, and
# may be let make no link: what it finds is asked of the engine's own walk.
SKIP: {
    my @theirs = sort glob 't/data/cross/*.plock';
    skip 'this is for Windows, and t/54-cross.t has opened them here', 1 unless $windows;
    skip 'no system has made its files of the cross test yet', 1 unless @theirs;
    require './t/cross-kinds.pl';
    my @cross = (image_bytes => cross_picture(), clicks => cross_clicks());
    for my $file (@theirs) {
        my $to  = room() . '/back';
        my $got = said(sub { Picture::Lock->unlock(from => $file, to => $to, @cross) });
        if ($got eq 'done') {
            my $links = (grep { $_->[0] eq 'l' } cross_tree(1)) && walked($to) =~ / \| L / ? 1 : 0;
            is(walked($to), join(' | ', map { uc($_->[0]) . ' ' . unpack('H*', $_->[1]) . ($_->[0] eq 'l' ? " -> $_->[2]" : '') } cross_tree($links)),
                "$file: it unlocks here to every name that was locked");
            is(join(' ', map { length slurp("$to/$_") } 'note.txt', 'empty', 'sub/deep/big'), '5 0 200000', "$file: and the files hold what they held");
        }
        else {
            is($got, "$message{PICLOCK_E_LINK}: sub/link", "$file: it holds a link, which this user may not make, and the unlock says which");
            ok(!-e $to && !-e "$to.partial", "$file: and leaves nothing");
        }
    }
}

done_testing;
