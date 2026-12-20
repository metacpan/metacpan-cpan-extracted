use strict;
use warnings;
use Test::More;
use POSIX ();
use Time::HiRes qw(time sleep);

use Data::Buffer::Shared::I64;

my $buf = Data::Buffer::Shared::I64->new_anon(4);

pipe(my $ready_r, my $ready_w) or die "pipe: $!";
pipe(my $go_r, my $go_w) or die "pipe: $!";

my $reader = fork // die "fork: $!";
if (!$reader) {
    close $ready_r; close $go_w;
    $buf->lock_rd;
    syswrite $ready_w, "r";
    sysread $go_r, my $x, 1;
    $buf->lock_rd;
    $buf->unlock_rd;
    $buf->unlock_rd;
    POSIX::_exit(0);
}
close $ready_w; close $go_r;
sysread $ready_r, my $x, 1;

my $writer = fork // die "fork: $!";
if (!$writer) {
    $buf->lock_wr;
    $buf->unlock_wr;
    POSIX::_exit(0);
}

sleep 0.5;
syswrite $go_w, "g";

my $done = 0;
my $deadline = time + 8;
while (time < $deadline) {
    if (waitpid($reader, POSIX::WNOHANG()) == $reader) { $done = 1; last }
    sleep 0.05;
}
unless ($done) { kill 'KILL', $reader; waitpid $reader, 0 }
ok($done, 'nested lock_rd does not deadlock behind a waiting writer');
is($? >> 8, 0, 'reader exited cleanly') if $done;

waitpid $writer, 0;
is($?, 0, 'writer acquired the lock after the reader released');

done_testing;
