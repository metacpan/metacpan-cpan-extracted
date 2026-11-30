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

sub unpacked {
    my ($bits) = @_;
    my $target = room();
    Picture::Lock::_clock_bits($bits);
    my ($filled, $count, $sum, $where, $why, $told) = Picture::Lock::_tree_unpack($stream, $target);
    Picture::Lock::_clock_bits(0);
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
    is_deeply([ $filled, @$told ], ['ok'], 'a system whose clock is 64 bits fills the same directory and has nothing to tell');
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

# ---- the same through lock and unlock ----------------------------------------- #

SKIP: {
    skip 'this build cannot lock a directory', 9 unless Picture::Lock::_container_supported();
    skip 'this disk, or this perl, keeps no time after 2038 to lock', 9 unless kept_here(2_200_000_000);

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
