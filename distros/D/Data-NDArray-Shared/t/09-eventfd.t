use strict;
use warnings;
use Test::More;
use Data::NDArray::Shared;
use Fcntl qw(F_GETFL O_NONBLOCK);
use POSIX qw(_exit dup);

my $a = Data::NDArray::Shared->new_memfd(undef, 'u8', 1);
is $a->fileno, -1, 'no eventfd initially';
ok !$a->notify, 'notify without an eventfd is false';
is $a->eventfd_consume, undef, 'consume without an eventfd is undef';

my $fd = $a->eventfd;
cmp_ok $fd, '>=', 0, 'eventfd creates a descriptor';
is $a->eventfd, $fd, 'eventfd reuses the descriptor';
is $a->fileno, $fd, 'fileno returns the eventfd';
open my $io, '<&', $fd or die "dup for select: $!";
ok fcntl($io, F_GETFL, 0) & O_NONBLOCK, 'generated eventfd is nonblocking';
is $a->eventfd_consume, undef, 'empty eventfd is drained without blocking';

my $b = Data::NDArray::Shared->new_from_fd($a->memfd);
is $b->fileno, -1, 'reopening the array does not attach an eventfd';
my $external = dup($fd);
defined $external or die "dup: $!";
$b->eventfd_set($external);
$b->eventfd_set($external);
is $b->fileno, $external, 'reattaching the same fd preserves the descriptor';

my $pid = fork // die "fork: $!";
if (!$pid) {
    _exit(2) unless $b->eventfd == $external;
    $b->set_flat(0, 42);
    _exit(3) unless $a->notify && $b->notify;
    undef $b;
    undef $a;
    _exit(0);
}
my $readable = '';
vec($readable, fileno($io), 1) = 1;
is select($readable, undef, undef, 3), 1, 'child notification makes the eventfd readable';
waitpid($pid, 0);
is $?, 0, 'child used and closed inherited descriptors';
is $a->get_flat(0), 42, 'published data is visible to the parent';
is $a->eventfd_consume, 2, 'both notifications are counted on the shared eventfd';
is $b->eventfd_consume, undef, 'consuming drains the counter through both descriptors';

my $replacement = dup($fd);
defined $replacement or die "dup: $!";
$b->eventfd_set($replacement);
ok !defined readlink("/proc/$$/fd/$external"), 'replacing an owned fd closes it';
ok $b->notify, 'replacement writes to the external eventfd';
$b->eventfd_set(-1);
is $b->fileno, -1, 'negative descriptor detaches the eventfd';
ok !defined readlink("/proc/$$/fd/$replacement"), 'detaching closes the owned descriptor';
is $a->eventfd_consume, 1, 'detaching one descriptor preserves the other';
my $last = dup($fd);
defined $last or die "dup: $!";
$b->eventfd_set($last);
undef $b;
ok !defined readlink("/proc/$$/fd/$last"), 'destruction closes an attached descriptor';
undef $a;
ok !defined readlink("/proc/$$/fd/$fd"), 'destruction closes a created descriptor';

done_testing;
