use strict;
use warnings;
use POSIX ();
use Test::More;
use Data::Struct::Shared;

my @pids;
local $SIG{ALRM} = sub { kill 'KILL', @pids; die "kill test timed out\n" };
alarm 25;
my @texts = map { "t$_" } 1 .. 32;
my $s = Data::Struct::Shared->new(undef, [
    a => 'i64', (map { $_ => 'str[4096]' } @texts), b => 'i64', n => 'u64',
]);
my @values = map { $_ x 4096 } 0 .. 6;
my ($rounds, $odd, $mixed, $torn, $stuck) = (0, 0, 0, 0, 0);
srand 0x5354;
while ($odd < 4 && $rounds < 200) {
    $rounds++;
    my $done = $s->get('n');
    pipe my $ready, my $ready_write or die $!;
    my $pid = fork() // die "fork: $!";
    if (!$pid) {
        close $ready;
        syswrite($ready_write, 'r') == 1 or POSIX::_exit(1);
        close $ready_write;
        for (my $i = $rounds * 1_000_000;; $i++) {
            my $text = $values[$i % 7];
            $s->set_many(a => $i, (map { $_ => $text } @texts), b => -$i);
            $s->add(n => 1);
        }
    }
    @pids = ($pid);
    close $ready_write;
    sysread($ready, my $token, 1) == 1 or die 'writer did not start';
    select(undef, undef, undef, 0.002 + rand 0.01);
    kill 'KILL', $pid;
    waitpid($pid, 0);
    @pids = ();
    $odd++ if $s->stats->{sequence} & 1;
    my ($a, $b, @got) = $s->snapshot('a', 'b', @texts);
    $mixed++ if $a != -$b || grep { $_ ne $got[0] } @got;
    $torn++ if grep { $_ ne '' && !/\A([0-6])\1{4095}\z/ } @got;
    $torn++ if $s->get('n') > $done && grep { $_ eq '' } @got;
    $s->set_many(a => $rounds, b => -$rounds, map { $_ => '' } @texts);
    my ($ra, $rb, @rest) = $s->snapshot('a', 'b', @texts);
    $stuck++ unless $ra == $rounds && $rb == -$rounds && !grep({ $_ ne '' } @rest)
        && !($s->stats->{sequence} & 1);
}
cmp_ok $odd, '>=', 4, 'writers were killed inside an update';
is $stuck, 0, 'the next writer recovered and repaired the sequence every time';
is $torn, 0, 'strings read after a killed writer are never torn';
cmp_ok $s->get('n'), '>', 0, 'writers made progress before being killed';
diag "$rounds kills, $odd inside an update, $mixed mixed snapshots";
alarm 0;
done_testing;
