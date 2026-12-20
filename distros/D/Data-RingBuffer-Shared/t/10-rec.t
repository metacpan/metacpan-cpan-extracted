use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Data::RingBuffer::Shared;

my $class = 'Data::RingBuffer::Shared::Rec';
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/rec";
my ($a, $b, $c, $d) = map { pack('Q>C', $_, 255 - $_) } 0 .. 3;
my $r = $class->new($path, 3, length($a), 0640);
is((stat $path)[2] & 0777, 0640, 'file mode');
is $r->record_size, 9, 'record size';
is $r->capacity, 3, 'capacity';
is $r->latest, undef, 'empty latest';
is $r->latest_multi(5), '', 'empty bulk read';

for my $bad ('', 'a' x 8, 'a' x 10) {
    eval { $r->write($bad) };
    like $@, qr/invalid record length.*9 bytes/, 'wrong record length croaks';
}
is $r->head, 0, 'invalid writes claim no sequence';
is_deeply [map { $r->write($_) } ($a, $b, $c, $d)], [0 .. 3], 'write sequences';
is $r->head, 4, 'write cursor';
is $r->count, 4, 'published count';
is $r->stats->{overwrites}, 1, 'oldest entry overwritten';
is $r->size, 3, 'size capped at capacity';
is $r->latest, $d, 'latest bytes';
is $r->latest(2), $b, 'oldest bytes';
is $r->latest(3), undef, 'relative index out of window';
is $r->read_seq(0), undef, 'overwritten sequence';
is $r->read_seq(4), undef, 'unwritten sequence';
is $r->read_seq(1), $b, 'read by sequence';
is $r->latest_multi(0), '', 'zero records requested';
is $r->latest_multi(2), $c . $d, 'bulk read wraps, oldest first';
is $r->latest_multi(40), $b . $c . $d, 'bulk count capped at available records';
is_deeply [$r->to_list], [$b, $c, $d], 'inherited list conversion';

$r->sync;
my $reopen = $class->new($path, 1, 9);
is $reopen->capacity, 3, 'reopen uses stored capacity';
is $reopen->latest_multi(3), $b . $c . $d, 'reopened bytes';
eval { $class->new($path, 3, 10) };
like $@, qr/record_size does not match/, 'reopen checks record size';
eval { Data::RingBuffer::Shared::Int->new($path, 3) };
like $@, qr/invalid ring file/, 'numeric variant rejects record file';
eval { $class->new(undef, 1, 0) };
like $@, qr/invalid record_size/, 'zero-sized records rejected';

my $ro = $class->new_readonly($path);
is $ro->path, $path, 'read-only attachment has path';
is $ro->latest_multi(3), $b . $c . $d, 'read-only attachment reads packed records';
for my $method (qw(write clear sync unlink wait_for)) {
    my @args = $method eq 'write' ? ($a) : $method eq 'wait_for' ? ($ro->count, 0) : ();
    eval { $ro->$method(@args) };
    like $@, qr/read-only/, "$method rejects read-only handle";
}

open my $raw, '+<:raw', $path or die $!;
sysseek($raw, 8, 0) // die $!;
syswrite($raw, pack('L2Q', 0xffffffff, 2, 0)) == 16 or die $!;
is $r->record_size, 9, 'attached record size is cached';
is $r->capacity, 3, 'attached capacity is cached';
is $ro->latest_multi(3), $b . $c . $d, 'read stays within validated geometry';
eval { $class->new_readonly($path) };
like $@, qr/invalid ring/, 'new attachments reject corrupted geometry';
close $raw or die $!;
$r->clear;
is $r->write($a), 0, 'clear resets sequence';
is $ro->latest, $a, 'existing reader sees writes after clear';
$r->unlink;

my $legacy = "$dir/legacy";
open my $old, '>:raw', $legacy or die $!;
print {$old} pack('L4 Q4 x16 Q2 x48 Q2 q2',
    0x524e4732, 2, 8, 0, 2, 160, 144, 128, 1, 1, 2, 0, -17, 0);
close $old or die $!;
my $int = Data::RingBuffer::Shared::Int->new($legacy, 9);
is $int->latest, -17, 'released v2 ring data opens';
is $int->write(29), 1, 'released v2 ring remains writable';

my $mem = $class->new_memfd('rec', 2, 9);
my $fd = $mem->eventfd;
my $pid = fork // die $!;
unless ($pid) {
    my $peer = $class->new_from_fd($mem->memfd);
    $peer->eventfd_set($fd);
    _exit(1) unless $peer->record_size == 9 && $peer->write($a) == 0;
    _exit($peer->notify ? 0 : 2);
}
ok $mem->wait_for(0, 2), 'wait sees forked writer publication';
waitpid $pid, 0;
is $?, 0, 'forked memfd writer completed';
is $mem->eventfd_consume, 1, 'eventfd notified across fork';
is $mem->read_seq(0), $a, 'parent sees bytes through memfd';
my $dup = $class->new_from_fd($mem->memfd);
cmp_ok $dup->memfd, '!=', $mem->memfd, 'memfd attachment duplicates descriptor';
undef $mem;
is $class->new_from_fd($dup->memfd)->latest, $a, 'descriptor survives original handle destruction';

my $width = 8195;
my $rounds = 40_000;
my $block = 4_000;
my $stress = $class->new(undef, 3, $width);
$stress->write(chr(0) x $width);
pipe(my $go, my $start) or die $!;
pipe(my $done, my $checkpoint) or die $!;
local $SIG{ALRM} = sub { die "record stress timed out\n" };
alarm 10;
$pid = fork // die $!;
unless ($pid) {
    alarm 8;
    close $start;
    close $done;
    for my $seq (1 .. $rounds) {
        $stress->write(chr($seq % 251) x $width) == $seq or _exit(3);
        if ($seq % $block == 0) {
            syswrite($checkpoint, 'x') == 1 or _exit(4);
            sysread($go, my $signal, 1) == 1 or _exit(5);
        }
    }
    _exit(0);
}
close $go;
close $checkpoint;
my ($samples, $bad, $checkpoints) = (0, 0, 0);
for my $part (1 .. $rounds / $block) {
    my $end = $part * $block;
    my $first = $end - $block + 1;
    while ((my $seq = $stress->head - 1) < $end) {
        next if $seq < $first;
        my $rec = $stress->read_seq($seq);
        unless (defined $rec) {
            --$seq;
            $rec = $stress->read_seq($seq) if $seq >= $first;
        }
        if (defined $rec) {
            ++$samples;
            ++$bad unless $rec eq chr($seq % 251) x $width;
        }
    }
    last unless sysread($done, my $signal, 1) == 1;
    my $rec = $stress->read_seq($end);
    ++$checkpoints if defined $rec && $rec eq chr($end % 251) x $width;
    syswrite($start, 'x') == 1 or die $!;
}
close $start;
waitpid $pid, 0;
alarm 0;
is $?, 0, 'forked record stress writer completed';
is $checkpoints, $rounds / $block, 'all checkpoints publish intact records';
cmp_ok $samples, '>=', 100, 'successful reads while the writer advances through its blocks';
is $bad, 0, 'concurrent reads match every byte of their publication sequence';
is $stress->latest_multi(3),
    join('', map { chr($_ % 251) x $width } $rounds - 2 .. $rounds),
    'final packed window contains the last three complete records';

done_testing;
