use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX ();
use Fcntl ();
use Data::HashMap::Shared::II;
use Data::HashMap::Shared::SS;

# The croaks carry strerror in the process's locale, and "$!" is always English.
$ENV{LC_ALL} = 'C';
POSIX::setlocale(POSIX::LC_ALL(), 'C');

# Only tmpfs reliably shows SPARSE=0's full allocation in st_blocks: a
# compressing filesystem stores the no-fallocate fallback's zero bytes as holes.

plan skip_all => 'Linux only' unless $^O eq 'linux';
plan skip_all => 'no writable /dev/shm' unless -d '/dev/shm' && -w '/dev/shm';
my $dir = tempdir(DIR => '/dev/shm', CLEANUP => 1);

sub allocated { (stat $_[0])[12] * 512 }
sub open_fds  { opendir my $d, '/proc/self/fd' or return -1; scalar grep !/^\./, readdir $d }
sub zero_file { my ($p, $size) = @_; open my $fh, '>', $p or die "$p: $!"; truncate $fh, $size or die $!; close $fh }

Data::HashMap::Shared::SS->new("$dir/sparse", 1000);
my $size = -s "$dir/sparse";
cmp_ok allocated("$dir/sparse"), '<', $size / 2, 'by default the segment is sparse';

my $memfd = Data::HashMap::Shared::SS->new_memfd('sparse', 1000);
my $mf = '/proc/self/fd/' . $memfd->memfd;
cmp_ok allocated($mf), '<', (-s $mf) / 2, 'so is a memfd';

# a file an interrupted create left behind: all zero and full size
zero_file("$dir/left", $size);
my $adopted = Data::HashMap::Shared::SS->new("$dir/left", 1000);
ok $adopted->put(k => 'v'), 'a file left by an interrupted create is recreated';
cmp_ok allocated("$dir/left"), '<', $size / 2, '...without allocating it to check that it is blank';

{
    local $ENV{DATA_HASHMAP_SHARED_SPARSE} = 0;

    my $m = Data::HashMap::Shared::SS->new("$dir/full", 1000);
    cmp_ok allocated("$dir/full"), '>=', -s "$dir/full", 'SPARSE=0 allocates every block';
    ok $m->put(k => 'v') && $m->get('k') eq 'v', 'the reserved map works';

    my $rm = Data::HashMap::Shared::SS->new_memfd('full', 1000);
    my $rf = '/proc/self/fd/' . $rm->memfd;
    cmp_ok allocated($rf), '>=', -s $rf, '...and every block of a memfd';

    zero_file("$dir/left2", $size);
    Data::HashMap::Shared::SS->new("$dir/left2", 1000);
    cmp_ok allocated("$dir/left2"), '>=', $size, '...and of a recreated interrupted create';

    my $fds = open_fds();
    my $set = Data::HashMap::Shared::II->new_sharded("$dir/set", 4, 1000);
    my @short = grep { allocated("$dir/set.$_") < -s "$dir/set.$_" } 0 .. 3;
    is "@short", '', 'every shard of a new set is allocated';
    is open_fds(), $fds, 'the shard descriptors held during creation are closed';

    # a shard still locked by its creator would block this attach forever
    my $pid = fork // die "fork: $!";
    unless ($pid) {
        alarm 10;
        my $again = Data::HashMap::Shared::II->new_sharded("$dir/set", 4, 1000);
        POSIX::_exit($again->put(1, 1) ? 0 : 1);
    }
    waitpid $pid, 0;
    is $?, 0, 'another process attaches the set: its shard locks were released';
    is $set->get(1), 1, '...and writes to it';

    # one descriptor per created shard: a low limit refuses the set
    my $child = "$dir/emfile.pl";
    open my $fh, '>', $child or die $!;
    print $fh 'use Data::HashMap::Shared::II; ',
        'print eval { Data::HashMap::Shared::II->new_sharded($ARGV[0], 64, 100) } ? "created" : $@;';
    close $fh;
    my $emfile = do { local $! = POSIX::EMFILE(); "$!" };
    open my $run, '-|', 'sh', '-c', 'ulimit -n 24 && exec "$@" 2>&1', 'sh',
        $^X, (map "-I$_", @INC), $child, "$dir/em" or die "sh: $!";
    my $out = do { local $/; <$run> };
    close $run;
    like $out, qr/\Q$emfile\E/, 'SPARSE=0 new_sharded past ulimit -n croaks';
    my @made = glob "$dir/em.*";
    cmp_ok scalar @made, '>', 1, '...after creating some of the shards';
    my @kept = grep { allocated($_) > 0 } @made;
    is "@kept", '', '...and leaves those empty';
}
my $em = Data::HashMap::Shared::II->new_sharded("$dir/em", 64, 100);
ok $em->put(1, 1), 'and the set is created afresh by the next open';

# SPARSE=0 new_sharded still dies on SIGTERM while it waits for a shard's lock.
sub term_while_waiting {
    my ($prefix, $contended) = @_;
    open my $lock, '>>', $contended or die "$contended: $!";
    flock $lock, Fcntl::LOCK_EX() or die "flock: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $lock;
        local $ENV{DATA_HASHMAP_SHARED_SPARSE} = 0;
        Data::HashMap::Shared::II->new_sharded($prefix, 2, 100);
        POSIX::_exit(0);
    }
    my $waiting = 0;
    for (1 .. 500) {
        open my $locks, '<', '/proc/locks' or last;
        if (grep /-> FLOCK\s+ADVISORY\s+WRITE\s+$pid\s/, <$locks>) { $waiting = 1; last }
        select undef, undef, undef, 0.01;
    }
    kill 'TERM', $pid;
    my $gone = 0;
    for (1 .. 100) {
        if (waitpid($pid, POSIX::WNOHANG()) == $pid) { $gone = 1; last }
        select undef, undef, undef, 0.05;
    }
    my $status = $?;
    unless ($gone) { kill 'KILL', $pid; waitpid $pid, 0 }
    close $lock;
    return $waiting && $gone && ($status & 127) == POSIX::SIGTERM();
}
SKIP: {
    skip 'no /proc/locks', 2 unless -r '/proc/locks';
    ok term_while_waiting("$dir/contended", "$dir/contended.0"),
        'SPARSE=0 new_sharded waiting for its first shard dies on SIGTERM';
    {
        local $ENV{DATA_HASHMAP_SHARED_SPARSE} = 0;
        Data::HashMap::Shared::II->new_sharded("$dir/reopen", 2, 100);
    }
    ok term_while_waiting("$dir/reopen", "$dir/reopen.1"),
        '... and so does a reopen waiting for a later shard';
}

done_testing;
