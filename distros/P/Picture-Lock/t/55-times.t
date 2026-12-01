#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp ();
use Picture::Lock;
use Picture::Lock::CLI;

# A locked file keeps a time as it was. A machine whose clock counts seconds
# in 32 bits has no day after 19 January 2038 and none before 13 December
# 1901. When such a machine unlocks a file that holds a later or an earlier
# time, the thing is given the nearest time its clock holds, and the unlock
# says which things those were. A time is never left as the moment of the
# unlock, and never set to what the number becomes with its top half cut off.
#
# Few machines have such a clock now, so every system can be told to answer
# as one that has, and the same checks run on all of them. A system that
# really has one runs them twice.
#
# Some systems set no time before 1970, whatever their clock holds, and
# refuse one. A thing with such a time is given the first second of 1970 and
# told of in the same way. Every system can be told to answer as one of
# those as well.

plan skip_all => 'this build cannot fill a directory' unless Picture::Lock::_tree_supported();
plan skip_all => 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs' if $^O eq 'MSWin32';

my ($LEAST, $MOST) = (-2147483648, 2147483647);
my $dir = File::Temp::tempdir(CLEANUP => 1);
my $own = Picture::Lock::_clock_bits(0);
ok($own == 32 || $own == 64, "this system's clock has $own bits");

my $rooms = 0;
sub room { my $made = "$dir/room" . ++$rooms; mkdir $made or die "cannot make $made: $!"; return $made }

sub put {
    my ($path, $bytes, $time) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return defined $time ? utime($time, $time, $path) : 1;
}

# Whether this disk and this perl keep a time. Some disks keep no day before
# 1970 or 1980, some none after 2038, and a perl whose clock is 32 bits can
# set no time outside it.
my %kept;
sub kept_here {
    my ($time) = @_;
    return $kept{$time} //= put("$dir/probe", '', $time) && (stat "$dir/probe")[9] == $time ? 1 : 0;
}

sub times_of { my ($in, @names) = @_; return join ' ', map { (lstat(length $_ ? "$in/$_" : $in))[9] } @names }

# ---- a tree written by hand, with times a clock of 32 bits has not ---------- #

my @entries = (
    [ 'D', '',         0755, 4_000_000_000, 5, 0, '' ],
    [ 'F', 'early',    0644, -3_000_000_000, 7, 1, 'e' ],
    [ 'F', 'fine',     0644, 1_700_000_000, 9, 1, 'f' ],
    [ 'F', 'late',     0644, 2_200_000_000, 11, 1, 'l' ],
    [ 'D', 'sub',      0755, 2_147_483_648, 0, 0, '' ],
    [ 'F', 'sub/edge', 0644, 2_147_483_647, 13, 1, 'x' ],
    [ 'L', 'sub/link', 0, 5_000_000_000, 0, 0, 'edge' ],
);
my ($wrote, $stream) = Picture::Lock::_tree_encode(@entries);
is($wrote, 'ok', 'a tree with times from 1874 to 2128 is a stream: the format holds them all');

my @told_32 = ('time ', 'time early', 'time late', 'time sub', 'time sub/link');
my %time_of = map { $_->[1] => $_->[3] } @entries;

# Fills a new directory from a stream: the main one, or the one given. The
# clock is taken to have the bits given, and to begin in the year given.
# Where the filling stops, what the system said is put beside the test that
# fails for it.
sub unpacked {
    my ($bits, $begins, $from) = @_;
    my $target = room();
    Picture::Lock::_clock_bits($bits);
    Picture::Lock::_clock_begins($begins // 0);
    my ($filled, $count, $sum, $where, $why, $told) = Picture::Lock::_tree_unpack($from // $stream, $target);
    Picture::Lock::_clock_bits(0);
    Picture::Lock::_clock_begins(0);
    diag "the filling stopped at '" . ($where // '') . "' and the system said: " . do { local $! = $why // 0; "$! ($why)" }
        if $filled ne 'ok';
    return ($target, $filled, [ map { "$_->[0] $_->[1]" } @{ $told // [] } ]);
}

{
    my ($target, $filled, $told) = unpacked(32);
    is($filled, 'ok', 'a system whose clock is taken to be 32 bits fills a directory from it');
    is_deeply($told, \@told_32, 'and tells, by its path, of each thing whose time is past either end of that clock: the directory itself by no path');
    is(times_of($target, 'fine', 'sub/edge'), '1700000000 2147483647', 'a time the clock holds is the time it gets, the last second of the clock among them');
    SKIP: {
        skip 'this disk does not keep the last second of a clock of 32 bits', 1 unless kept_here($MOST);
        is(times_of($target, 'late', 'sub', ''), "$MOST $MOST $MOST", 'a later time is set to the last second the clock holds, on a file and on a directory');
    }
    SKIP: {
        skip 'this disk does not keep the first second of a clock of 32 bits', 1 unless kept_here($LEAST);
        is(times_of($target, 'early'), $LEAST, 'and an earlier one to the first');
    }
}

SKIP: {
    skip 'the clock of this system is 32 bits, and the checks above were its own', 3 unless $own == 64;
    my ($target, $filled, $told) = unpacked(0);
    # A time is told of there only where the system would not set it, and
    # one it would not set is one this disk does not keep.
    my @kept_and_told = grep { my $name = substr $_, 5; !exists $time_of{$name} || kept_here($time_of{$name}) } @$told;
    is_deeply([ $filled, @kept_and_told ], ['ok'],
        'a system whose clock is 64 bits fills the same directory, and tells of no time that its disk keeps');
    SKIP: {
        skip 'this disk does not keep a time after 2038', 1 unless kept_here(2_200_000_000) && kept_here(4_000_000_000);
        is(times_of($target, 'late', 'sub', ''), '2200000000 2147483648 4000000000', 'each later time is as it was locked');
    }
    SKIP: {
        skip 'this disk does not keep a time before 1901', 1 unless kept_here(-3_000_000_000);
        is(times_of($target, 'early'), -3_000_000_000, 'and so is the earlier one');
    }
}

SKIP: {
    skip 'the clock of this system is 64 bits', 1 unless $own == 32;
    my ($target, $filled, $told) = unpacked(0);
    is_deeply([ $filled, @$told ], [ 'ok', @told_32 ], 'a system whose clock is 32 bits says the same of itself, with nothing pretended');
}

# ---- a system that sets no time before 1970 ------------------------------------ #

{
    my ($target, $filled, $told) = unpacked(0, 1970);
    is_deeply([ $filled, @$told ], [ 'ok', $own == 64 ? 'time early' : @told_32 ],
        'a system taken to set no time before 1970 fills the directory all the same, and tells of the time it would not set');
    SKIP: {
        skip 'this disk does not keep the first second of 1970', 1 unless kept_here(0);
        is(times_of($target, 'early', 'fine'), '0 1700000000', 'which is given the first second of 1970, and a later time is as it was locked');
    }

    ($target, $filled, $told) = unpacked(32, 1970);
    is_deeply([ $filled, @$told ], [ 'ok', @told_32 ],
        'where the clock is 32 bits as well, a time that is past its end and then refused is told of once');
    SKIP: {
        skip 'this disk does not keep the first second of 1970', 1 unless kept_here(0);
        is(times_of($target, 'early'), 0, 'and has the first second of 1970, which the system sets, not the first of the clock, which it does not');
    }

    # A directory gets its time after everything in it, and the one that is
    # filled gets its own last of all.
    my @old = (
        [ 'D', '',          0755, -86_400, 0, 0, '' ],
        [ 'D', 'attic',     0755, -1_000_000_000, 0, 0, '' ],
        [ 'F', 'attic/box', 0644, -3_600, 3, 1, 'b' ],
        [ 'F', 'new',       0644, 1_700_000_000, 0, 1, 'n' ],
    );
    my ($made, $older) = Picture::Lock::_tree_encode(@old);
    is($made, 'ok', 'a tree with a directory, a file and its own time before 1970 is a stream');
    ($target, $filled, $told) = unpacked(0, 1970, $older);
    is_deeply([ $filled, @$told ], [ 'ok', 'time ', 'time attic', 'time attic/box' ],
        'each is told of where no such time is set: the directory that is filled, one inside it, and a file');
    SKIP: {
        skip 'this disk does not keep the first second of 1970', 1 unless kept_here(0);
        is(times_of($target, '', 'attic', 'attic/box', 'new'), '0 0 0 1700000000', 'and each has the first second of 1970, after all that was made inside it');
    }
    SKIP: {
        skip 'this disk, or this perl, keeps no time before 1970', 2 unless 3 == grep { kept_here($_) } -86_400, -1_000_000_000, -3_600;
        ($target, $filled, $told) = unpacked(0, 0, $older);
        is_deeply([ $filled, @$told ], ['ok'], 'a system that sets such a time fills the same directory and has nothing to tell');
        is(times_of($target, '', 'attic', 'attic/box'), '-86400 -1000000000 -3600', 'and each time is as it was locked');
    }
}

# ---- the same through lock and unlock ----------------------------------------- #

SKIP: {
    skip 'this build cannot lock a directory', 13 unless Picture::Lock::_container_supported();
    skip 'this disk, or this perl, keeps no time after 2038 to lock', 13 unless kept_here(2_200_000_000);

    my $png    = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
    my @clicks = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
    my @secret = (image_bytes => $png, clicks => \@clicks);
    my @cost   = (memory => 8192, passes => 1);
    my $room   = room();
    put("$room/harbour.png", $png);
    mkdir "$room/tree" or die "cannot make $room/tree: $!";
    put("$room/tree/fine", 'f', 1_700_000_000);
    put("$room/tree/late", 'l', 2_200_000_000);
    utime 1_700_000_001, 1_700_000_001, "$room/tree" or die "cannot set a time: $!";
    Picture::Lock->lock(directory => "$room/tree", to => "$room/tree.plock", @secret, @cost);
    Picture::Lock->lock(file => "$room/tree/late", to => "$room/late.plock", @secret, @cost);

    Picture::Lock::_clock_bits(32);
    my $said = eval { Picture::Lock->unlock(from => "$room/tree.plock", to => "$room/back", @secret) };
    my $one  = eval { Picture::Lock->unlock(from => "$room/late.plock", to => "$room/late", @secret) };
    Picture::Lock::_clock_bits(0);
    is(join(' ', map { $said->{$_} // 'none' } qw(holds records bytes times)), 'directory 3 2 1',
        'a directory unlocked where the clock is 32 bits is whole, and the unlock counts the time it could not give back');
    is_deeply($said->{told}, [ [ 'time', 'late' ] ], 'and names what has it');
    is(times_of("$room/back", 'fine', 'late', ''), "1700000000 $MOST 1700000001", 'which has the last second of the clock, and the rest their own');
    is(join(' ', map { $one->{$_} // 'none' } qw(holds bytes times)), 'file 1 1', 'one file unlocked there counts its time');
    is_deeply($one->{told}, [ [ 'time', '' ] ], 'and names it by no path, for it has none in the locked file');
    is(times_of($room, 'late'), $MOST, 'and it too has the last second of the clock');

    SKIP: {
        skip 'the clock of this system is 32 bits', 1 unless $own == 64;
        my $whole = Picture::Lock->unlock(from => "$room/tree.plock", to => "$room/whole", @secret);
        is(join(' ', $whole->{times}, scalar @{ $whole->{told} }, times_of("$room/whole", 'late')), '0 0 2200000000',
            'where the clock is 64 bits the same file unlocks with nothing to tell, and the time is as it was');
    }

    # One file from before 1970, where no such time is set. It can be locked
    # only from a disk that keeps its time.
    SKIP: {
        skip 'this disk, or this perl, keeps no time before 1970 to lock', 4 unless kept_here(-1_000_000_000);
        put("$room/old", 'o', -1_000_000_000);
        Picture::Lock->lock(file => "$room/old", to => "$room/old.plock", @secret, @cost);
        Picture::Lock::_clock_begins(1970);
        my $old = eval { Picture::Lock->unlock(from => "$room/old.plock", to => "$room/old-back", @secret) };
        Picture::Lock::_clock_begins(0);
        is(join(' ', map { $old->{$_} // 'none' } qw(holds bytes times)), 'file 1 1',
            'one file from before 1970 is unlocked where no such time is set, and the unlock counts its time');
        is_deeply($old->{told}, [ [ 'time', '' ] ], 'and names it by no path');
        SKIP: {
            skip 'this disk does not keep the first second of 1970', 1 unless kept_here(0);
            is(times_of($room, 'old-back'), 0, 'and it has the first second of 1970');
        }
        my $as_was = Picture::Lock->unlock(from => "$room/old.plock", to => "$room/old-as-was", @secret);
        is(join(' ', $as_was->{times}, scalar @{ $as_was->{told} }, times_of($room, 'old-as-was')), '0 0 -1000000000',
            'where such a time is set the same file unlocks with nothing to tell, and the time is as it was');
    }

    # The command says it in a sentence, after the line that says it is done.
    my @words = ('--image', "$room/harbour.png", '--clicks', join(':', map { "$_->[0],$_->[1]" } @clicks));
    # Standard input is taken from it as well: the command asks whether a
    # person is at it, and says more to one, and whoever starts these tests
    # at a terminal is one.
    my $ran = sub {
        my ($err, @command) = @_;
        open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
        open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
        open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
        open STDIN, '<', File::Spec->devnull or die "cannot read nothing: $!";
        open STDOUT, '>', "$err.out" or die "cannot write $err.out: $!";
        open STDERR, '>', $err or die "cannot write $err: $!";
        Picture::Lock::_clock_bits(32);
        my $status = Picture::Lock::CLI->run(@command);
        Picture::Lock::_clock_bits(0);
        open STDIN, '<&', $in_was or die "cannot give standard input back: $!";
        open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
        open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
        close $_ for $in_was, $out_was, $err_was;
        open my $read, '<', $err or die "cannot read $err: $!";
        local $/;
        my $complained = <$read>;
        return "$status|" . ($complained // '');
    };
    is($ran->("$room/said-1", 'unlock', "$room/tree.plock", '--to', "$room/by-command", @words),
        "0|piclock: 1 time is past what this system's clock holds, and was set to the nearest it does: late\n",
        'the command unlocks it all the same, ends as done, and says which time it could not give back');
    is($ran->("$room/said-2", 'unlock', "$room/late.plock", '--to', "$room/late-by-command", @words),
        "0|piclock: the file's time is past what this system's clock holds, and was set to the nearest it does\n",
        'and of one file that it was the file\'s own');
}

done_testing;
