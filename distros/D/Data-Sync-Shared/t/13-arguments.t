use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::Sync::Shared;

package CountingScalar {
    sub TIESCALAR { my ($class, $value) = @_; bless { value => $value, fetches => 0 }, $class }
    sub FETCH { my $self = shift; $self->{fetches}++; $self->{value} }
    sub STORE { $_[0]{value} = $_[1] }
}

sub fetches_of {
    my ($value, $code) = @_;
    tie my $arg, 'CountingScalar', $value;
    $code->($arg);
    return tied($arg)->{fetches};
}

my $dir = tempdir(CLEANUP => 1);

subtest 'each optional argument is fetched once' => sub {
    my $bar = Data::Sync::Shared::Barrier->new(undef, 2);
    is fetches_of('0', sub { $bar->wait($_[0]) }), 1, 'barrier wait timeout';
    my $sem = Data::Sync::Shared::Semaphore->new(undef, 1, 0);
    is fetches_of('0', sub { $sem->acquire($_[0]) }), 1, 'semaphore acquire timeout';
    is fetches_of('0', sub { $sem->acquire_n(1, $_[0]) }), 1, 'semaphore acquire_n timeout';
    my $cv = Data::Sync::Shared::Condvar->new(undef);
    $cv->lock;
    is fetches_of('0.001', sub { $cv->wait($_[0]) }), 1, 'condvar wait timeout';
    $cv->unlock;
    my $once = Data::Sync::Shared::Once->new(undef);
    $once->enter;
    is fetches_of('0', sub { $once->enter($_[0]) }), 1, 'once enter timeout';
    is fetches_of("$dir/bar", sub { Data::Sync::Shared::Barrier->new($_[0], 2) }), 1,
        'barrier path';
    is fetches_of('384', sub { Data::Sync::Shared::Barrier->new("$dir/bar2", 2, $_[0]) }), 1,
        'barrier mode';
    is fetches_of('0', sub { Data::Sync::Shared::Semaphore->new(undef, 2, $_[0]) }), 1,
        'semaphore initial';
};

subtest 'counts wider than 32 bits are rejected, not truncated' => sub {
    my $wide = 2**32 + 2;
    ok !eval { Data::Sync::Shared::Barrier->new(undef, $wide); 1 }, 'barrier new';
    like $@, qr/parties/, 'barrier new names parties';
    ok !eval { Data::Sync::Shared::Barrier->new_memfd('wide', $wide); 1 }, 'barrier new_memfd';
    ok !eval { Data::Sync::Shared::Semaphore->new(undef, $wide); 1 }, 'semaphore max';
    ok !eval { Data::Sync::Shared::Semaphore->new(undef, 5, $wide); 1 }, 'semaphore initial';
    ok !eval { Data::Sync::Shared::Semaphore->new_memfd('wide', $wide); 1 }, 'semaphore memfd max';

    my $sem = Data::Sync::Shared::Semaphore->new(undef, 4, 4);
    ok !$sem->try_acquire_n(2**32 + 1), 'try_acquire_n beyond 32 bits fails';
    is $sem->value, 4, 'no permits taken';
    $sem = Data::Sync::Shared::Semaphore->new(undef, 4, 0);
    $sem->release(2**32 + 1);
    is $sem->value, 4, 'wide release is capped at max';
};

done_testing;
