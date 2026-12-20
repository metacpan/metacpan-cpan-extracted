use strict;
use warnings;
use Test::More;
use Data::NDArray::Shared;
use Config;
use POSIX qw(_exit);

{
    package AliasDims;
    sub TIESCALAR { bless [$_[1]], $_[0] }
    sub FETCH { $_[0][0]->DESTROY; return [1] }
}

if (!Data::NDArray::Shared::built_with_pdl()) {
    my $a = Data::NDArray::Shared->new(undef, 'i32', 1);
    eval { $a->as_pdl_alias };
    like $@, qr/built without PDL/, 'a build without alias support reports it';
    ok !exists $INC{'PDL/Core.pm'}, 'the unavailable alias does not load PDL';
    done_testing;
    exit;
}

SKIP: {
    skip 'Perl built without ithreads', 1 unless $Config{useithreads};
    require threads;
    require Thread::Queue;
    my $gate = Thread::Queue->new;
    my $thread = threads->create(sub {
        my $type = $gate->dequeue_timed(5);
        return [] unless defined($type) && $type >= 0;
        my $unloaded = !exists $INC{'PDL/Core.pm'};
        my $a = Data::NDArray::Shared->new(undef, 'i32', 1)->fill(17);
        my $p = $a->_alias_pdl_create($type, [1]);
        return [$unloaded, exists($INC{'PDL/Core.pm'}), $p->at(0)];
    });
    my $a = Data::NDArray::Shared->new(undef, 'i32', 1);
    my $type = eval { $a->as_pdl_alias->get_datatype };
    $gate->enqueue($type // -1);
    is_deeply $thread->join, [1, 1, 17], 'XS bootstraps PDL in a second interpreter with the Core pointer cached';
}

my $a = Data::NDArray::Shared->new_memfd(undef, 'i32', 2, 3);
my $initial = pack('l<*', 1 .. 6);
my $replacement = pack('l<*', 11 .. 16);
$a->update_from_bytes($initial);
my $p = $a->as_pdl_alias;
is ${ $p->get_dataref }, $initial, 'get_dataref returns the full external byte image';
my $peer = Data::NDArray::Shared->new_from_fd($a->memfd);
$peer->set(0, 1, 97);
is $p->at(1, 0), 97, 'piddle reads a peer update';
is ${ $p->get_dataref }, $initial, 'get_dataref still returns the cached byte image';
is $a->buffer, pack('l<*', 1, 97, 3 .. 6), 'buffer returns current bytes';
$p->set(1, 0, 101);
is $peer->get(0, 1), 101, 'piddle writes still reach shared data after get_dataref';
ok eval { $p->update_data_from($replacement); 1 }, 'update_data_from accepts the full byte image' or diag $@;
is $a->buffer, $replacement, 'update_data_from writes through to the shared array';

my $type = $p->get_datatype;
for my $shape ([7], [5]) {
    eval { $a->_alias_pdl_create($type, $shape) };
    like $@, qr/shape does not match array size/, 'alias shape must match the backing element count';
}
my $bytes = Data::NDArray::Shared->new(undef, 'u8', 6);
eval { $bytes->_alias_pdl_create($type, [6]) };
like $@, qr/dtype mismatch/, 'alias element width must match the shared array';

my $destroyer = fork // die "fork: $!";
if (!$destroyer) {
    my $victim = Data::NDArray::Shared->new(undef, 'i32', 1);
    $victim->freeze;
    tie my $dims, 'AliasDims', $victim;
    eval { $victim->_alias_pdl_create($type, $dims) };
    _exit($@ =~ /object replaced or destroyed during the call/ ? 0 : 2);
}
waitpid($destroyer, 0);
is $?, 0, 'alias creation detects destruction during dimension argument conversion';

my $pid = fork // die "fork: $!";
if (!$pid) {
    alarm 5;
    my $alias = $a->as_pdl_alias;
    _exit(2) unless ${ $alias->get_dataref } eq $replacement;
    $alias->update_data_from($initial);
    _exit(0);
}
waitpid($pid, 0);
is $?, 0, 'child reads and updates the alias byte image';
is $a->buffer, $initial, 'child byte update is visible in the parent mapping';

done_testing;
