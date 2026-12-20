use strict;
use warnings;
use Test::More;
use POSIX qw(_exit);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use Data::TripleBuffer::Shared;

plan skip_all => 'author test (set AUTHOR_TESTING=1)' unless $ENV{AUTHOR_TESTING};
my $duration = $ENV{TRIPLEBUFFER_STRESS_SECONDS} // 20;
die 'stress duration must be between 1 and 25 seconds'
    unless $duration =~ /\A[1-9][0-9]*\z/ && $duration <= 25;

my $tb = Data::TripleBuffer::Shared->new(undef, 'f32', [32768, 3], slots => 7, keep => 2);
my $words = $tb->frame_bytes / 8;
my $deadline = monotonic() + $duration;
my @readers;
pipe(my $start_r, my $start_w) or die "pipe: $!";
for my $id (1 .. 4) {
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $start_w;
        my $ok = eval {
            local $SIG{ALRM} = sub { die 'reader timed out' };
            alarm 28;
            srand(0x5442 + $id);
            sysread($start_r, my $ready, 1) == 1 or die "start: $!";
            read_frames();
            1;
        };
        warn "reader $id: $@" unless $ok;
        _exit($ok ? 0 : 1);
    }
    push @readers, $pid;
}
close $start_r;
syswrite($start_w, 'W' x @readers) == @readers or die "start: $!";
close $start_w;

my $written = 0;
my $aborted = 0;
my $blocked = 0;
srand 0x5442;
while (monotonic() < $deadline) {
    my $slot = $tb->writer_slot;
    if (!defined $slot) {
        $blocked++;
        next;
    }
    my $next = $written + 1;
    if (rand() < 0.05) {
        $tb->write($slot, frame_bytes(0));
        $tb->abort($slot);
        $aborted++;
        next;
    }
    $tb->write($slot, frame_bytes($next));
    my $seq = $tb->publish($slot, $next + 0.25);
    die "publish skipped from $written to $seq" unless $seq == $next;
    $written = $seq;
}
cmp_ok $written, '>', 10, 'writer repeatedly reclaimed and published slots';
cmp_ok $aborted, '>', 0, 'writer exercised aborted work';
is $tb->stats->{claims_failed}, $blocked, 'writer counted failed nonblocking attempts';
for my $pid (@readers) {
    waitpid($pid, 0);
    is $?, 0, "reader $pid saw complete frames in sequence";
}
diag "published $written frames, aborted $aborted claims, $blocked claims unavailable";
done_testing;

sub monotonic { clock_gettime(CLOCK_MONOTONIC) }

sub frame_bytes {
    my ($seq) = @_;
    my $first = int($words / 2);
    return (pack('Q', $seq) x $first) . (pack('Q', ~$seq) x ($words - $first));
}

sub check_frame {
    my ($frame) = @_;
    my ($slot, $seq, $stamp) = @$frame;
    die "wrong timestamp for $seq: $stamp" unless $stamp == $seq + 0.25;
    die "torn frame $seq in slot $slot" unless $tb->read($slot) eq frame_bytes($seq);
}

sub read_frames {
    my @held;
    my $last = 0;
    my $checked = 0;
    my $history = 0;
    my $old = 0;
    while (monotonic() < $deadline) {
        if (@held && (rand() < 0.6 || @held >= 3)) {
            my ($frame) = splice @held, int(rand @held), 1;
            $old++ if $tb->seq > $frame->[1] + 1;
            check_frame($frame);
            $tb->release($frame->[0]);
        }
        if (rand() < 0.35) {
            my @latest = $tb->acquire_latest;
            next unless @latest;
            die "sequence went backwards: $latest[1] < $last" if $latest[1] < $last;
            $last = $latest[1];
            check_frame(\@latest);
            $tb->release($latest[0]);
            $checked++;
        } else {
            my @frames = $tb->acquire_recent(1 + int rand 3);
            next unless @frames;
            die "sequence went backwards: $frames[0][1] < $last" if $frames[0][1] < $last;
            $last = $frames[0][1];
            if (@frames == 2) {
                die 'history was not consecutive' unless $frames[0][1] == $frames[1][1] + 1;
                $history++;
            }
            for my $frame (@frames) {
                check_frame($frame);
                if (rand() < 0.5 && @held < 3) {
                    push @held, $frame;
                } else {
                    $tb->release($frame->[0]);
                }
                $checked++;
            }
        }
    }
    for my $frame (@held) {
        check_frame($frame);
        $tb->release($frame->[0]);
    }
    die "insufficient coverage: $checked frames, $history pairs, $old old pins"
        unless $checked > 10 && $history && $old;
}
