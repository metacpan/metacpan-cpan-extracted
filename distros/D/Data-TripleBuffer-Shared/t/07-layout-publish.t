use strict;
use warnings;
use Test::More;
use IO::Select;
use POSIX qw(_exit);
use Data::TripleBuffer::Shared;

my $tb = Data::TripleBuffer::Shared->new(
    undef, [vertices => 'f32[8,10]', colours => 'u8[8,4]', count => 'i32'],
    slots => 4, keep => 2,
);
my $steps = 80;
pipe(my $ready_r, my $ready_w) or die "pipe: $!";
pipe(my $go_r, my $go_w) or die "pipe: $!";
my $pid = fork // die "fork: $!";
if (!$pid) {
    alarm 12;
    CORE::close($ready_r);
    CORE::close($go_w);
    my $ok = eval {
        for my $step (1 .. $steps) {
            my $slot = $tb->writer_slot;
            die 'no writer slot' unless defined $slot;
            $tb->set($slot, 'vertices', pack('f*', ($step) x 80));
            send_byte($ready_w, 'S');
            read_byte($go_r) eq 'G' or die 'expected go';
            $tb->set($slot, 'colours', pack('C*', ($step) x 32));
            $tb->set($slot, 'count', $step);
            $tb->publish($slot, $step + 0.5) == $step or die 'wrong sequence';
            send_byte($ready_w, 'P');
            read_byte($go_r) eq 'A' or die 'expected acknowledgement';
        }
        1;
    };
    warn $@ unless $ok;
    _exit($ok ? 0 : 1);
}
CORE::close($ready_w);
CORE::close($go_r);

for my $step (1 .. $steps) {
    read_byte($ready_r) eq 'S' or die 'expected staged frame';
    my @before = $tb->acquire_recent(2);
    my @previous = grep { $_ > 0 } ($step - 1, $step - 2);
    is_deeply [map { $_->[1] } @before], \@previous, "step $step: partial frame stays unpublished";
    send_byte($go_w, 'G');
    read_byte($ready_r) eq 'P' or die 'expected publication';

    my @after = $tb->acquire_recent(2);
    my @expected = grep { $_ > 0 } ($step, $step - 1);
    is_deeply [map { $_->[1] } @after], \@expected, "step $step: retained generations";
    for my $frame (@after, @before) {
        my ($slot, $seq, $time) = @$frame;
        is_deeply [
            $time,
            $tb->get($slot, 'count'),
            $tb->get($slot, 'vertices'),
            $tb->get($slot, 'colours'),
        ], [$seq + 0.5, $seq, pack('f*', ($seq) x 80), pack('C*', ($seq) x 32)],
            "step $step: every field in sequence $seq belongs to that publication";
        $tb->release($slot);
    }
    send_byte($go_w, 'A');
}
waitpid($pid, 0);
is $?, 0, 'forked writer published all the frames';
is $tb->stats->{readers}, 0, 'all reader pins released';

done_testing;

sub read_byte {
    my ($fh) = @_;
    die 'pipe timed out' unless IO::Select->new($fh)->can_read(4);
    sysread($fh, my $byte, 1) == 1 or die "read pipe: $!";
    return $byte;
}

sub send_byte {
    my ($fh, $byte) = @_;
    syswrite($fh, $byte) == 1 or die "write pipe: $!";
}
