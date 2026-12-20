use strict;
use warnings;
use Test::More;
use POSIX qw(_exit);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
use File::Temp qw(tempdir);
use Data::DDSketch::Shared;

my $class = 'Data::DDSketch::Shared';
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/window.dd";
my $dd = $class->new($path, 0.01, 512, window => 4, buckets => 2);
$dd->add_many([-9, 0, 9], 0);
$dd->add_many([-3, 0, 4], 2);

pipe my $ready_r, my $ready_w or die $!;
pipe my $start_r, my $start_w or die $!;
my @children;
for my $i (0, 1) {
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $ready_r;
        close $start_w;
        my $ok = eval {
            my $writer = $i ? $class->new($path) : $dd;
            syswrite($ready_w, 'r') == 1 or die 'cannot signal readiness';
            close $ready_w;
            sysread($start_r, my $start, 1) == 1 or die 'cannot read start signal';
            my $value = $i ? 2 : -2;
            $writer->add_many([($value) x 200], 4) == 200 or die 'wrong batch size';
            $writer->add($value, 4.5) >= 204 or die 'wrong post-rotation count';
            1;
        };
        warn $@ unless $ok;
        _exit($ok ? 0 : 1);
    }
    push @children, $pid;
}
close $ready_w;
close $start_r;
for (1 .. 2) {
    is sysread($ready_r, my $ready, 1), 1, 'writer is ready at the rotation boundary';
}
close $ready_r;
is syswrite($start_w, 'go'), 2, 'release both writers';
close $start_w;
for my $pid (@children) {
    waitpid $pid, 0;
    is $?, 0, 'writer exits successfully';
}

is_deeply [@{$dd->stats(4.5)}{qw(count zero_count sum min max)}], [405, 1, 1, -3, 4],
    'both writers survive one slot reuse and the previous epoch is retained';
is $dd->count(6), 402, 'previous epoch expires without a writer';
cmp_ok abs($dd->quantile(0.5, 6) + 2), '<=', 0.020001, 'negative half survives rotation';
cmp_ok abs($dd->quantile(0.51, 6) - 2), '<=', 0.020001, 'positive half survives rotation';
is $dd->count(8), 0, 'both newly written cohorts expire together';

my $fd = $class->new_memfd('window-clock', window => 3600, buckets => 2);
my $pid = fork // die "fork: $!";
if (!$pid) {
    my $ok = eval {
        my $writer = $class->new_from_fd($fd->memfd);
        undef $fd;
        $writer->add(3) == 1 && $writer->add_many([0, 5]) == 2;
    };
    warn $@ if $@;
    _exit($ok ? 0 : 1);
}
waitpid $pid, 0;
is $?, 0, 'memfd reopen uses the default clock in the child';
my $now = clock_gettime(CLOCK_MONOTONIC);
is_deeply [@{$fd->stats}{qw(count zero_count sum window buckets)}], [3, 1, 8, 3600, 2],
    'parent default clock sees both automatic insert paths';
is $fd->count($now), 3, 'automatic writes use CLOCK_MONOTONIC seconds';
is $fd->count($now + 3600), 0, 'shared automatic writes expire at explicit monotonic time';

{
    my $interrupted = "$dir/interrupted.dd";
    my $h = $class->new($interrupted, 0.01, 512, window => 4, buckets => 2);
    $h->add_many([-1, 1], 0);
    $h->add(3, 2);
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        open my $raw, '+<:raw', $interrupted or die $!;
        # Leave the first slot partway through a dead owner's reset.
        my $neg = 256 + 1024 * 16 + 128;
        my $slots = -s $raw;
        $slots -= 2 * 48;
        for my $field ([112, pack('L<', 0x80000000 | $$)],
                      [$slots, "\xff" x 8], [$neg, "\0" x (512 * 8)]) {
            my ($offset, $data) = @$field;
            sysseek($raw, $offset, 0) == $offset or die $!;
            syswrite($raw, $data) == length($data) or die $!;
        }
        close $raw or die $!;
        kill 'KILL', $$;
        _exit(1);
    }
    waitpid $pid, 0;
    is $? & 127, 9, 'writer died with the reset in progress';
    is $h->count(2), 1, 'recovery hides the interrupted reset and preserves the other epoch';
    is $h->add(7, 4), 2, 'next writer reuses the interrupted slot';
    cmp_ok abs($h->quantile(0, 4) - 3), '<=', 0.030001, 'no old counter survives reset retry';
}

{
    my $hostile = "$dir/geometry.dd";
    my $h = $class->new($hostile, 0.01, 512, window => 4, buckets => 2);
    $h->add(3, 0);
    open my $raw, '+<:raw', $hostile or die $!;
    for my $field ([8, pack('L<', 0xffffffff)], [80, pack('Q<2', 1, 1)],
                  [140, pack('L< d<', 0xffffffff, 1e-100)]) {
        my ($offset, $data) = @$field;
        sysseek($raw, $offset, 0) == $offset or die $!;
        syswrite($raw, $data) == length($data) or die $!;
    }
    close $raw or die $!;
    is $h->add(-2, 2), 2, 'attached writes use cached geometry';
    is $h->add(5, 4), 2, 'attached rotation uses cached store offsets and slot count';
    cmp_ok abs($h->quantile(0, 4) + 2), '<=', 0.020001, 'attached rank scan uses cached geometry';
    is_deeply [@{$h->stats(4)}{qw(window buckets num_buckets sum)}], [4, 2, 512, 3],
        'attached stats report cached geometry and live values';
    eval { $class->new($hostile) };
    like $@, qr/invalid DDSketch file/, 'corrupt geometry cannot be attached';
}

done_testing;
