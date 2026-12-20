use strict;
use warnings;
use Test::More;
use IO::Select;
use POSIX qw(_exit);
use Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $tb = $class->new(undef, 'u8', [32]);
publish_frame($tb, 1);
my $pid = holder(sub {
    my $w = $tb->writer_slot;
    die 'writer could not claim' unless defined $w;
    $tb->write($w, "X" x 32);
});
is $tb->writer_slot, undef, 'live writer claim excludes other writers';
is $tb->seq, 1, 'writer has not published its partial work';
kill_holder($pid, 'writer');
my $w = $tb->writer_slot(1);
ok defined $w, 'claim reclaimed from killed writer';
is $tb->stats->{recoveries}, 1, 'writer recovery counted';
my ($r, $seq) = $tb->acquire_latest;
is $seq, 1, 'previous publication survives writer crash';
is $tb->read($r), chr(1) x 32, 'previous payload survives writer crash';
$tb->release($r);
$tb->write($w, chr(2) x 32);
is $tb->publish($w, 2), 2, 'recovering writer continues sequence without a gap';

$tb = $class->new(undef, 'u8', [32], slots => 4, keep => 2);
publish_frame($tb, 1);
publish_frame($tb, 2);
$pid = holder(sub {
    my @frames = $tb->acquire_recent(2);
    die 'missing reader history' unless @frames == 2;
    die 'incorrect held bytes' unless $tb->read($frames[1][0]) eq chr(1) x 32;
});
is $tb->stats->{readers}, 1, 'child pinned two frames with one reader record';
publish_frame($tb, 3);
publish_frame($tb, 4);
is $tb->writer_slot, undef, 'old reader pins plus retained history fill all slots';
kill_holder($pid, 'reader');
$w = $tb->writer_slot(1);
ok defined $w, 'writer recovered a dead reader pin';
is $tb->stats->{readers}, 0, 'entire dead reader mask cleared';
is $tb->stats->{recoveries}, 1, 'reader recovery counted once';
$tb->write($w, chr(5) x 32);
$tb->publish($w, 5);
my @frames = $tb->acquire_recent(2);
is_deeply [map $tb->read($_->[0]), @frames], [chr(5) x 32, chr(4) x 32],
    'history remains correct after reader recovery';
$tb->release($_->[0]) for @frames;

$tb = $class->new(undef, 'u8', [32]);
publish_frame($tb, 1);
($r) = $tb->acquire_latest;
$w = $tb->writer_slot;
$pid = fork // die "fork: $!";
if (!$pid) {
    my $ok = eval {
        eval { $tb->release($r) };
        die 'child could release parent pin' unless $@ =~ /not held/;
        eval { $tb->abort($w) };
        die 'child could abort parent claim' unless $@ =~ /not claimed/;
        my ($child_slot) = $tb->acquire_latest;
        die 'child did not get its own reader record' unless $tb->stats->{readers} == 2;
        die 'child could take a competing claim' if defined $tb->writer_slot;
        undef $tb;
        1;
    };
    warn $@ unless $ok;
    _exit($ok ? 0 : 1);
}
waitpid($pid, 0);
is $?, 0, 'inherited handle uses child ownership and cleans up only its own pins';
is $tb->stats->{readers}, 1, 'parent pin survived child destruction';
is $tb->read($r), chr(1) x 32, 'parent can still read its frame';
$tb->release($r);
$tb->write($w, chr(2) x 32);
is $tb->publish($w, 2), 2, 'parent claim survived child destruction';

$tb = $class->new(undef, 'u8', [32]);
my @holds;
for (1 .. 3) {
    publish_frame($tb, $_);
    my ($slot) = $tb->acquire_latest;
    push @holds, $slot;
}
pipe(my $start_r, my $start_w) or die "pipe: $!";
$pid = fork // die "fork: $!";
if (!$pid) {
    CORE::close($start_r);
    my $ok = eval {
        die 'competing writer can claim a held slot' if defined $tb->writer_slot;
        syswrite($start_w, 'W') == 1 or die "ready: $!";
        my $slot = $tb->writer_slot(2);
        die 'wait did not claim the released slot' unless defined $slot && $slot == $holds[0];
        $tb->write($slot, chr(4) x 32);
        $tb->publish($slot, 4);
        1;
    };
    warn $@ unless $ok;
    _exit($ok ? 0 : 1);
}
CORE::close($start_w);
wait_ready($start_r);
$tb->release($holds[0]);
is $tb->wait_for_publish(3, 3), 4, 'writer waiting for space can publish after release';
waitpid($pid, 0);
is $?, 0, 'waiting writer exited successfully';
is $tb->read($holds[1]), chr(2) x 32, 'other older reader pin was not overwritten';
$tb->release($_) for @holds[1, 2];

done_testing;

sub publish_frame {
    my ($handle, $n) = @_;
    my $slot = $handle->writer_slot;
    die "no slot for frame $n" unless defined $slot;
    $handle->write($slot, chr($n) x 32);
    die 'wrong publish sequence' unless $handle->publish($slot, $n) == $n;
}

sub wait_ready {
    my ($fh) = @_;
    die 'child did not become ready' unless IO::Select->new($fh)->can_read(3);
    my $status;
    sysread($fh, $status, 1) == 1 && $status eq 'W' or die 'child failed to hold slot';
}

sub holder {
    my ($action) = @_;
    pipe(my $ready_r, my $ready_w) or die "pipe: $!";
    my $child = fork // die "fork: $!";
    if (!$child) {
        CORE::close($ready_r);
        my $ok = eval {
            $action->();
            syswrite($ready_w, 'W') == 1 or die "ready: $!";
            1;
        };
        warn $@ unless $ok;
        _exit(1) unless $ok;
        local $SIG{ALRM} = sub { _exit(2) };
        alarm 8;
        POSIX::pause();
        _exit(3);
    }
    CORE::close($ready_w);
    wait_ready($ready_r);
    return $child;
}

sub kill_holder {
    my ($child, $name) = @_;
    is kill(9, $child), 1, "kill $name";
    is waitpid($child, 0), $child, "reap $name";
    is $? & 127, 9, "$name was killed while holding slots";
}
