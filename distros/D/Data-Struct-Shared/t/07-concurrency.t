use strict;
use warnings;
use POSIX ();
use Test::More;
use Data::Struct::Shared;

local $SIG{ALRM} = sub { die "concurrency test timed out\n" };
alarm 12;
my $s = Data::Struct::Shared->new(undef, [a => 'i64', b => 'i64', tag => 'str[1024]', n => 'u64']);
$s->set_many(a => 0, b => 0, tag => '0' x 1000);
pipe my $gate, my $start or die $!;
my @pids;
for my $writer (1 .. 2) {
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        close $start;
        POSIX::_exit(1) unless sysread($gate, my $byte, 1) == 1;
        for my $i (1 .. 1500) {
            my $a = $writer * 10_000 + $i;
            my $tag = ($a % 10) x 1000;
            $s->set_many(a => $a, b => -$a, tag => $tag);
            $s->add(n => 1);
        }
        POSIX::_exit(0);
    }
    push @pids, $pid;
}
close $gate;
is syswrite($start, 'xx'), 2, 'start two inherited-handle writers';
close $start;
my ($coherent, %seen, %status) = (1);
while ($coherent && keys %status < @pids) {
    for (1 .. 100) {
        my ($a, $b, $tag) = $s->snapshot(qw(a b tag));
        $seen{$a} = 1;
        if ($b != -$a || $tag ne (($a % 10) x 1000)) {
            diag "torn snapshot at a=$a, b=$b";
            $coherent = 0;
            last;
        }
    }
    for my $pid (grep { !exists $status{$_} } @pids) {
        $status{$pid} = $? if waitpid($pid, POSIX::WNOHANG()) == $pid;
    }
}
ok $coherent, 'snapshots stay consistent while two processes publish';
cmp_ok scalar(keys %seen), '>', 1, 'snapshots overlapped the writers';
for my $pid (@pids) {
    $status{$pid} = waitpid($pid, 0) == $pid ? $? : -1 unless exists $status{$pid};
    is $status{$pid}, 0, 'writer exited successfully';
}
is $s->get('n'), 3000, 'concurrent atomic add loses no increments';
is $s->generation, 6001, 'each concurrent mutation advanced generation once';
cmp_ok $s->get('a'), '>', 0, 'snapshot holds a published worker value';
alarm 0;
done_testing;
