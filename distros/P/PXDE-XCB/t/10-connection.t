use strict;
use warnings;
use Test::More;
use Config;
use POSIX ();
use lib 't';
use Server;
use PXDE::XCB;
my $server = Server->start;
my $c = PXDE::XCB->new(display => $server->display);
is($c->has_error, 0, 'healthy connection');
ok($c->file_descriptor >= 0, 'fd');
is($c->screen->{width_in_pixels}, 800, 'screen width');
is($c->screen->{height_in_pixels}, 600, 'screen height');
ok($c->screen->{root}, 'root');
my $s = $c->screen;
$s->{root} = 0;
ok($c->screen->{root}, 'screen is an owned copy');
my $second = PXDE::XCB->new(display => $server->display . '.1');
is($second->screen->{number}, 1, 'selected second screen');
is($second->screen->{width_in_pixels}, 640, 'second screen width');
$second->close;
eval { PXDE::XCB->new(display => $server->display . '.9') };
like($@, qr/Cannot connect|screen/, 'invalid screen rejected');
ok($c->flush > 0, 'flush');
my $pid = fork();
die $! unless defined $pid;
if (!$pid) {
    eval { $c->file_descriptor };
    my $ok = $@ =~ /after fork/;
    eval { $c->close };
    $ok &&= $@ =~ /after fork/;
    undef $c; # child cleanup must not damage the parent's socket
    my $own = PXDE::XCB->new(display => $server->display);
    $ok &&= !$own->has_error;
    $own->close;
    POSIX::_exit($ok ? 0 : 1);
}
waitpid $pid, 0;
is($?, 0, 'fork rejects inherited use; independent connection works');
is($c->has_error, 0, 'parent connection survives child cleanup');
SKIP: {
    skip 'Perl has no ithreads', 2 unless $Config{useithreads};
    require threads;
    my $display = $server->display;
    my $thread = threads->create(sub {
        my $inherited;
        eval { $c->file_descriptor; $inherited = 1 };
        my $fresh = PXDE::XCB->new(display => $display);
        return [!$inherited, !$fresh->has_error];
    });
    my $result = $thread->join;
    ok($result->[0], 'ithread cannot use parent connection');
    ok($result->[1], 'ithread can create its own connection');
}
$c->close;
$c->close;
pass('idempotent close');
for my $method (qw(file_descriptor screen flush has_error)) {
    eval { $c->$method };
    like($@, qr/closed/, "$method rejects closed connection");
}
my @before = glob '/proc/self/fd/*';
for (1..100) {
    my $tmp = PXDE::XCB->new(display => $server->display);
    $_ % 2 ? $tmp->close : undef;
    eval { die "exception while owning connection\n" };
}
my @after = glob '/proc/self/fd/*';
is(scalar @after, scalar @before, 'connection cycles do not leak fds');
my $lost = PXDE::XCB->new(display => $server->display);
$server->stop;
$lost->flush;
# XCB may need a read to notice EOF; connection setup on a dead server fails.
eval { PXDE::XCB->new(display => $server->display) };
like($@, qr/Cannot connect/, 'stopped server rejected');
$lost->close;
done_testing;
