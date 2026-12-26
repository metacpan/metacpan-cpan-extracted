#!perl
use 5.010;
use strict;
use warnings;
use Config;
use Test::More;
use Time::HiRes ();
use Shared::Arena ();

# A PER-KEY DEADLINE ON A MAP.
#
# The case a plain map handles wrong: a denylist, a nonce, a dedup window.
# Without a deadline every caller writes its own `> time` check and its own
# delete, and the failure is always the same one - forgetting the check, which
# turns every ban permanent. This puts the deadline in the entry.
#
# TIMING IS A RANGE, NEVER A POINT. A sleep is a lower bound on elapsed time
# and nothing more, so the tests below say "before the deadline it is present,
# after it is gone", and wait for "after" on the clock the deadline is on.
#
# AND A CHECK THAT MUST LAND BEFORE THE DEADLINE IS ONLY A CHECK WHEN IT DID.
# A smoker running a dozen builds can park this process for longer than any
# ttl worth waiting out, and the FreeBSD box did exactly that between a store
# with a 40ms ttl and the `exists` three lines later, which then read as
# "expired early". So every live check runs inside a measured window: `live`
# stores, runs the checks, and accepts their answers only when the whole of it
# fitted inside the ttl. A window that overran says nothing about the map and
# is run again with a fresh store, a few times, before it is called a failure.
#
# THE WINDOW IS A TICK SHORTER THAN THE TTL. Where Makefile.PL finds the coarse
# clock the deadline is stamped from the kernel's last tick, up to ten
# milliseconds behind the clock this file times with, so the entry can lapse
# that much before the measured window says so.
#
# "AFTER THE DEADLINE" IS THE WALL CLOCK'S WORD. The deadline is a moment on
# the wall clock and a sleep is a lower bound on real time only, so `lapse`
# naps until that clock reads past the mark and no check after a deadline
# trusts a bare sleep.
#
# A DEADLINE NOBODY WAITS OUT IS A MINUTE LONG. A check that only needs a
# counter to be live says nothing better with a 60ms ttl than with a 60s one,
# and the short one turns a parked process into a wrong count.

my $TICK_MS = 10;

sub lapse {
    my ($since, $ms) = @_;
    my $until = $since + $ms / 1000;
    for (1 .. 500) {
        my $left = $until - Time::HiRes::time();
        return if $left <= 0;
        select undef, undef, undef, $left > 0.05 ? 0.05 : $left;
    }
}

plan skip_all => 'no atomics in this build' unless Shared::Arena::have_atomics();

#
# A RETRY IS A FRESH EXPERIMENT, AND A BODY THAT ACCUMULATES HAS TO SAY SO. The
# try number is handed to both closures for exactly one reason: a body that
# INCREMENTS a counter, run a second time on the same key, adds to what the
# first attempt left there. That is how this helper turned a parked process
# into a wrong answer rather than a retry - two hits inside the window read as
# three on a Linux smoker, and the map was never at fault. A body that stores
# can ignore the argument; a body that counts must key on it.
sub live {
    my ($ttl_ms, $store, $check) = @_;
    my @r;
    for my $try (1 .. 5) {
        my $t0 = Time::HiRes::time();
        $store->($try);
        @r = $check->($try);
        my $took = (Time::HiRes::time() - $t0) * 1000;
        return @r if $took < $ttl_ms - $TICK_MS;
        note sprintf 'the live window took %.0fms against a %dms ttl (try %d): '
                   . 'it says nothing, so again', $took, $ttl_ms, $try;
    }
    diag "five live windows in a row overran the ttl; these checks ran late";
    return @r;
}

my $arena = Shared::Arena->create(size => 2 * 1024 * 1024);

# ---- a key with a deadline is present, then absent -------------------------

{
    my $m = $arena->map('ttl', slots => 64, slot_size => 128);
    $m->store('perm', 'forever');
    my ($val, $there) = live(40,
        sub { $m->store('temp', 'briefly', ttl_ms => 40) },
        sub { (($m->fetch('temp'))[0], $m->exists('temp') ? 1 : 0) });
    my $seen = Time::HiRes::time();

    is(($m->fetch('perm'))[0], 'forever', 'a key with no ttl is stored');
    is($val, 'briefly', 'a key with a ttl is present before it');
    ok($there, 'exists agrees while it is live');

    lapse($seen, 70);

    is(scalar($m->fetch('temp')), undef, 'and absent once the deadline passes');
    ok(!$m->exists('temp'), 'exists agrees it is gone');
    is(($m->fetch('perm'))[0], 'forever', 'the key with no ttl is untouched');
}

# ---- the ttl in seconds, matching the cache's surface ----------------------

{
    my $m = $arena->map('secs', slots => 64, slot_size => 128);
    my ($there) = live(30,
        sub { $m->store('k', 'v', ttl => 0.03) },      # 30ms
        sub { $m->exists('k') ? 1 : 0 });
    my $seen = Time::HiRes::time();
    ok($there, 'ttl in seconds stores');
    lapse($seen, 60);
    ok(!$m->exists('k'), '...and lapses');
}

# ---- lazy collection: the fetch that finds it dead reclaims the slot -------

{
    my $m = $arena->map('lazy', slots => 64, slot_size => 128);
    $m->store("k$_", 'x', ttl_ms => 30) for 1 .. 10;
    my $stored = Time::HiRes::time();
    my %before = $m->stats;
    is($before{used}, 10, 'ten live keys');
    is($before{expired}, 0, 'none collected yet');

    lapse($stored, 60);

    # Reading each expired key is what collects it.
    is(scalar($m->fetch("k$_")), undef, "k$_ reads as absent") for 1 .. 10;

    my %after = $m->stats;
    is($after{expired}, 10, 'each fetch collected the lapsed entry it landed on');
    is($after{used}, 0, 'and used dropped to zero without a sweeper');
    cmp_ok($after{tombstones}, '>=', 10, 'the collected slots became tombstones');

    # And a tombstone is reusable: the table did not fill with corpses.
    is($m->store('fresh', 'y'), 1, 'a new key reuses a collected slot');
}

# ---- store refreshes the deadline ------------------------------------------

{
    my $m = $arena->map('refresh', slots => 64, slot_size => 128);
    my ($val) = live(200,
        sub {
            $m->store('k', 'first', ttl_ms => 30);
            select undef, undef, undef, 0.02;
            $m->store('k', 'second', ttl_ms => 200);   # renew, well before it lapses
            select undef, undef, undef, 0.05;          # past the FIRST deadline
        },
        sub { ($m->fetch('k'))[0] });
    is($val, 'second', 'a re-store renews the deadline');
}

# ---- an expired counter resets to zero, it does not accumulate -------------

{
    my $m = $arena->map('ctr', slots => 64, slot_size => 128);
    # incr does not take a ttl, so give the counter one via store, as 8 raw
    # bytes, then let it lapse. The bytes are built by hand: a perl without
    # 64-bit integers has no Q template (t/24 dodges it the same way).
    my $five = $Config{byteorder} =~ /^1234/
             ? pack('L', 5) . ("\0" x 4)
             : ("\0" x 4) . pack('L', 5);
    is($m->incr('hits'), 1, 'a fresh counter starts at one');
    is($m->incr('hits'), 2, '...and climbs');
    my ($read) = live(30,
        sub { $m->store('win', $five, ttl_ms => 30) },   # an 8-byte counter with a ttl
        sub { $m->counter('win') });
    my $seen = Time::HiRes::time();
    is($read, 5, 'a stored 8-byte value reads as a counter');

    lapse($seen, 60);

    # The lapsed counter is gone: incr must start it fresh at $by, not add to 5.
    is($m->incr('win', 3), 3, 'an expired counter resets to zero before adding');
}

# ---- a counter created with a deadline: a fixed window in one call ---------
#
# The deadline is set when the increment CREATES the counter or resets a lapsed
# one, and never renewed by a hit inside the window. The mutation this exists
# to catch is the sliding window - an incr that re-arms the deadline on every
# hit - which passes every "it expires" test and fails only the one that hits
# again INSIDE the window and then looks just after the ORIGINAL deadline.

{
    my $m = $arena->map('win', slots => 64, slot_size => 128);

    # These three only need the counter live, so its window is a minute. At
    # 60ms a FreeBSD smoker parked the process between the second hit and the
    # third: the counter had lapsed, the hit with no ttl restarted it at five
    # with no deadline at all, and the two checks at the foot of this block
    # then read eight and nine off a counter that could never lapse.
    is($m->incr('w', 1, ttl_ms => 60_000), 1, 'a counter created with a ttl starts at one');
    is($m->incr('w', 1, ttl_ms => 60_000), 2, '...and climbs inside its window');
    is($m->incr('w', 5), 7, 'an incr with no ttl adds to the same live counter');

    # A KEY PER ATTEMPT: these two increments are not idempotent, so a retried
    # window must not land on the counter the last one left behind. The key the
    # winning attempt used is what the assertions after it have to ask about.
    my ($slide, $opened);
    my ($late) = live(60,
        sub {
            $slide = "slide$_[0]";
            $m->incr($slide, 1, ttl_ms => 60);            # the window opens: t0
            $opened = Time::HiRes::time();
            select undef, undef, undef, 0.03;             # t0 + 30ms
            $m->incr($slide, 1, ttl_ms => 60);            # 2; MUST NOT re-arm
        },
        sub { $m->counter($slide) });
    is($late, 2, 'two hits inside the window count two');

    lapse($opened, 75);                                   # t0 + 75ms: past 60,
                                                          # before a slid 90
    is($m->incr($slide, 1, ttl_ms => 60), 1,
       'the counter lapsed at the FIRST deadline: the second hit did not '
     . 'slide the window');

    # A counter of its own, left to lapse, then restarted on a window a minute
    # long: the hit after it shows the fresh deadline without racing it.
    $m->incr('next', 9, ttl_ms => 60);
    lapse(Time::HiRes::time(), 90);
    is($m->incr('next', 3, ttl_ms => 60_000), 3,
       'after the deadline a hit starts the next window at $by');
    is($m->incr('next', 1), 4, '...with a fresh deadline: still live');
}

# ---- four workers on one window counter, across the deadline ---------------
#
# Every hit before the deadline vanishes at it, from every process, because the
# deadline is in the entry. Ten hits each from four children after it are
# exactly forty, and not forty plus whatever came before.

SKIP: {
    skip 'fork is POSIX-only here', 3 if $^O eq 'MSWin32';
    my $m = $arena->map('pool-win', slots => 64, slot_size => 128);

    # FORKING IS NOT PART OF THE WINDOW. Four children forked one after another
    # used to be timed inside the 100ms ttl their hits are counted in, and a
    # Cygwin smoker forks slower than that: each child found the counter the
    # one before it had started already lapsed, so the box read 25 of 100 on
    # every attempt. The children are all up and held on a pipe before the
    # clock starts, the window runs from their release to the read that follows
    # their last hit, and they are reaped after it.
    #
    # A HIT THAT WAS REFUSED IS NOT A HIT, so each one is retried rather than
    # lost: incr answers undef when another process held the key through the
    # whole wait, and a burst that discarded that answer would count short on a
    # loaded box and blame the deadline for it.
    my $heard = sub {
        my ($fh, $want) = @_;
        my $got = 0;
        while ($got < $want) {
            my $n = sysread $fh, my $buf, $want - $got;
            next if !defined $n && $!{EINTR};
            last unless $n;
            $got += $n;
        }
        return $got;
    };

    my $burst = sub {
        my ($key, $hits, $ttl_ms) = @_;
        pipe(my $up_r,   my $up_w)   or die "pipe: $!";
        pipe(my $go_r,   my $go_w)   or die "pipe: $!";
        pipe(my $done_r, my $done_w) or die "pipe: $!";
        my @kids;
        for (1 .. 4) {
            my $pid = fork;
            die "fork: $!" unless defined $pid;
            if (!$pid) {
                close $_ for $up_r, $go_w, $done_r;
                syswrite $up_w, 'u';
                sysread $go_r, my $go, 1;
                for (1 .. $hits) {
                    my $try = 0;
                    $try++ while !defined($m->incr($key, 1, ttl_ms => $ttl_ms))
                              && $try < 1000;
                }
                syswrite $done_w, 'd';
                exit 0;
            }
            push @kids, $pid;
        }
        close $_ for $up_w, $go_r, $done_w;
        my $up = $heard->($up_r, 4);

        my $t0 = Time::HiRes::time();
        close $go_w;
        my $done  = $heard->($done_r, 4);
        my $count = $m->counter($key);
        my $end   = Time::HiRes::time();

        waitpid $_, 0 for @kids;
        diag "only $up of 4 children came up and $done finished" if $up + $done < 8;
        return ($count, ($end - $t0) * 1000, $end);
    };

    # THE FIRST BURST IS A WINDOW, AND A WINDOW THAT OVERRAN SAYS NOTHING. Its
    # hundred hits and the read have to fit the ttl they are counted inside, or
    # the counter lapses MID-BURST and the total comes out short. An attempt
    # that overran runs again on a key of its own, since these bursts
    # INCREMENT, with the ttl doubled: 100ms to 1.6s. The second burst is not
    # a window at all. Its first hit restarts the lapsed counter, so it carries
    # a minute and only has to start past the first deadline.
    my ($before, $after, $fitted, $ttl_ms);
    for my $try (1 .. 5) {
        my $k = "pw$try";
        $ttl_ms = 100 * 2 ** ($try - 1);

        ($before, my $took, my $end) = $burst->($k, 25, $ttl_ms);
        $fitted = $took < $ttl_ms - $TICK_MS;
        if (!$fitted) {
            note sprintf 'the burst took %.0fms against a %dms ttl (try %d): '
                       . 'it says nothing, so again', $took, $ttl_ms, $try;
            next;
        }

        lapse($end, $ttl_ms + 30);
        ($after) = $burst->($k, 10, 60_000);
        last;
    }

    SKIP: {
        skip "no burst fitted its window, the last one ${ttl_ms}ms long", 2
            unless $fitted;
        is($before, 100, 'four children put a hundred hits into the window');
        is($after, 40,
           'after the deadline the count is exactly the forty hits that followed it');
    }

    # AND A REFUSED WRITE IS NOT A WRONG COUNT. Before 0.14 a writer that lost
    # its stripe for the whole wait dropped the write and answered "full", so a
    # short total had two possible causes and the stats could not tell them
    # apart. `busy` counts the refusals now, so a future regression names
    # itself here instead of arriving as an off-by-two.
    # This one holds whatever the clock did: five keys in sixty-four slots is
    # never a full table, so a `full` here would be a refusal wearing the wrong
    # name again.
    my %s = $m->stats;
    is($s{full}, 0, 'nothing was refused for a full table: there was room');
    note "writes refused for a held stripe: $s{busy}" if $s{busy};
}

# ---- shared across a pre-forked pool ---------------------------------------
#
# One worker sets a deadline; every worker sees the same lapse, because the
# deadline is a wall-clock timestamp in the shared entry, not per-process state.
#
# The child's first look has to land before the deadline, and a fork is where
# a loaded host is most likely to park the new process. So the child times its
# look against the parent's store, and a look that came after the deadline is
# reported as late (exit 3) rather than as a miss, and the parent runs the whole
# thing again.
#
# AND THE SECOND LOOK HAS TO LAND AFTER IT, BY THE CLOCK THE DEADLINE IS ON. A
# deadline is a moment on the wall clock, so "after" is that clock's word and
# not the sleep's: a wall clock stepped back during the sleep leaves the
# deadline still ahead and the entry correctly present, which says nothing
# about the map. A Linux smoker's did exactly that, and its child read a 200ms
# ban as live after a 300ms sleep. That look is reported as unmeasured (exit 4)
# and run again, like the late one.

SKIP: {
    skip 'fork is POSIX-only here', 2 if $^O eq 'MSWin32';

    my $m = $arena->map('pool', slots => 64, slot_size => 128);
    my ($rc, $t0);
    for my $try (1 .. 5) {
        $t0 = Time::HiRes::time();
        $m->store('ban', 'yes', ttl_ms => 200);

        my $pid = fork;
        die "fork: $!" unless defined $pid;
        if (!$pid) {
            # The child sees it live now...
            my $live = $m->exists('ban') ? 1 : 0;
            my $late = (Time::HiRes::time() - $t0) * 1000 >= 200;
            select undef, undef, undef, 0.3;
            # ...and gone after, from a deadline the parent set.
            my $past = (Time::HiRes::time() - $t0) * 1000 >= 200;
            my $gone = $m->exists('ban') ? 0 : 1;
            exit(!$live && $late ? 3
               : $live && $gone  ? 0
               : $live && !$past ? 4
               :                   1);
        }
        waitpid($pid, 0);
        $rc = $? >> 8;
        last unless $rc == 3 || $rc == 4;
        note $rc == 3
            ? "the child's first look came after the 200ms deadline (try $try): again"
            : "the clock went back during the child's sleep (try $try): again";
    }
    is($rc, 0, 'a child sees the deadline the parent set, live then gone');

    # And by now the parent agrees: "now" on the clock the deadline is on.
    select undef, undef, undef, 0.01
        while (Time::HiRes::time() - $t0) * 1000 < 200;
    ok(!$m->exists('ban'), 'the parent sees it gone too');
}

done_testing;
