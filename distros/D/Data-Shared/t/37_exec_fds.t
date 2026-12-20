use strict;
use warnings;
use Test::More;
use Cwd qw(getcwd);
use File::Temp qw(tempfile tempdir);
use Fcntl qw(F_GETFD);
use POSIX ();
use Data::Shared ();
use lib 't/lib';
use Backends qw(have);

subtest 'validates the whole spec before consuming descriptors' => sub {
    my ($fh) = tempfile();
    my $fd = fileno $fh;
    for my $bad (",tail=$fd", "keep=$fd,", "keep=$fd,,tail=$fd", "keep=$fd,keep=$fd",
                 "keep=$fd,bad-name=1", "keep=$fd,also=-1", "keep=$fd,also=1.2",
                 "keep=$fd,also=2147483648", "keep=$fd\n", []) {
        eval { Data::Shared->import_fds($bad) };
        like $@, qr/Data::Shared: import_fds: (?:invalid|duplicate|expected)/, 'rejects malformed spec';
    }
    ok defined fcntl($fh, F_GETFD, 0), 'invalid specs leave descriptors open';
    local $ENV{DATA_SHARED_FDS} = "bad=$fd";
    is_deeply(Data::Shared->import_fds(''), {}, 'an explicit empty spec takes precedence');
};

subtest 'fork and exec hand off a memfd and a file-backed handle' => sub {
    plan skip_all => 'Buffer::Str and Buffer::I64 required' unless have('buffer:str', 'buffer:i64');
    my $buffer = Data::Buffer::Shared::Str->new_memfd('exec_test', 8, 19);
    $buffer->set(1, 'parent');
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/ready";
    my $ready = Data::Buffer::Shared::I64->new($path, 64);
    my $backing = $buffer->fd;
    my $eventfd = $buffer->can('create_eventfd') ? $buffer->create_eventfd : -1;
    my $spec = Data::Shared->export_fds(buffer => $buffer, ready => $ready);
    like $spec, qr/\Abuffer=([0-9]+),ready=([0-9]+)\z/, 'ordered descriptor spec';
    my @fds = $spec =~ /=([0-9]+)/g;
    isnt $fds[0], $backing, 'export owns a distinct descriptor';

    my $code = <<'PERL';
use strict;
use warnings;
use Data::Shared ();
my @fds = $ENV{DATA_SHARED_FDS} =~ /=([0-9]+)/g;
die "original backing fd crossed exec" if -e "/proc/self/fd/$ARGV[0]";
die "eventfd crossed exec" if $ARGV[1] >= 0 && -e "/proc/self/fd/$ARGV[1]";
die "exported descriptor missing" if grep { !-e "/proc/self/fd/$_" } @fds;
my $handles = Data::Shared->import_fds;
die "inherited descriptors still open" if grep { -e "/proc/self/fd/$_" } @fds;
die "wrong buffer contents" unless $handles->{buffer}->get(1) eq 'parent';
$handles->{buffer}->set(1, 'exec worker');
$handles->{ready}->set(7, 1);
PERL
    my $pid = fork();
    if (defined($pid) && !$pid) {
        $ENV{DATA_SHARED_FDS} = $spec;
        exec {$^X} $^X, '-Mblib', '-e', $code, $backing, $eventfd or POSIX::_exit(127);
    }
    POSIX::close($_) for @fds;
    die "fork: $!" unless defined $pid;
    is waitpid($pid, 0), $pid, 'reaped the worker';
    is $?, 0, 'fresh interpreter imported both handles and closed the inherited fds';
    is $buffer->get(1), 'exec worker', 'parent sees the memfd mutation';
    is $ready->get(7), 1, 'parent sees the file-backed mutation';
};

subtest 'descriptor ownership on failure' => sub {
    plan skip_all => 'Buffer::Str and BitSet required' unless have('buffer:str', 'bitset');
    my $memfd = Data::Buffer::Shared::Str->new_memfd('cleanup', 4, 19);
    my $anon = Data::BitSet::Shared->new(undef, 64);
    my @before = glob "/proc/$$/fd/*";
    eval { Data::Shared->export_fds(memfd => $memfd, anon => $anon) };
    like $@, qr/export_fds: 'anon' has no file descriptor or backing path/, 'names the anonymous handle';
    is_deeply [glob "/proc/$$/fd/*"], \@before, 'failed export releases prior duplicates';
    ok -e "/proc/self/fd/" . $memfd->fd, 'failed export preserves the source';

    my $spec = Data::Shared->export_fds(a_first => $memfd, z_closed => $memfd);
    my ($first, $closed) = $spec =~ /=([0-9]+)/g;
    POSIX::close($closed);
    my $next = POSIX::dup($first);
    is $next, $closed, 'a constructor would reuse the later descriptor number';
    POSIX::close($next);
    eval { Data::Shared->import_fds($spec) };
    like $@, qr/import_fds: fd $closed:/, 'a later closed fd cannot be reused by the first constructor';
    ok !-e "/proc/self/fd/$first", 'failed import consumes the other inherited fd';

    my $aliases = Data::Shared->export_fds(first => $memfd);
    ($first) = $aliases =~ /=([0-9]+)/;
    my $handles = Data::Shared->import_fds("$aliases,alias=0$first");
    ok !-e "/proc/self/fd/$first", 'import closes a descriptor listed under two names';
    $handles->{first}->set(0, 'alias test');
    is $handles->{alias}->get(0), 'alias test', 'both aliases survive descriptor cleanup';
};

subtest 'pathname export verifies the live mapping' => sub {
    plan skip_all => 'Buffer::I64 required' unless have('buffer:i64');
    my $dir = tempdir(CLEANUP => 1);
    my $other = tempdir(CLEANUP => 1);
    my $cwd = getcwd();
    chdir $dir or die "chdir $dir: $!";
    my $original = Data::Buffer::Shared::I64->new('buffer', 8);
    $original->set(0, 11);
    my $spec = Data::Shared->export_fds(buffer => $original);
    is(Data::Shared->import_fds($spec)->{buffer}->get(0), 11, 'verifiable relative path works');
    my $absolute = Data::Buffer::Shared::I64->new("$dir/buffer", 8);
    chdir $other or die "chdir $other: $!";
    my $decoy = Data::Buffer::Shared::I64->new('buffer', 8);
    $spec = eval { Data::Shared->export_fds(buffer => $original) };
    like $@, qr/no longer names the mapped segment/, 'refuses a same-class segment after chdir';
    POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;
    rename "$dir/buffer", "$dir/original" or die "rename: $!";
    my $replacement = Data::Buffer::Shared::I64->new("$dir/buffer", 8);
    $spec = eval { Data::Shared->export_fds(buffer => $absolute) };
    like $@, qr/no longer names the mapped segment/, 'refuses replacement at the original absolute path';
    POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;
    chdir $cwd or die "chdir $cwd: $!";
};

subtest 'pathname export can use other native mapping addresses' => sub {
    my $dir = tempdir(CLEANUP => 1);
    SKIP: {
        skip 'Pool required', 1 unless have('pool:i64');
        my $pool = Data::Pool::Shared::I64->new("$dir/pool", 8);
        my $slot = $pool->alloc;
        $pool->set($slot, 42);
        my $spec = Data::Shared->export_fds(pool => $pool);
        is(Data::Shared->import_fds($spec)->{pool}->get($slot), 42, 'Pool data pointer identifies the mapping');
    }
    SKIP: {
        skip 'Struct required', 1 unless have('Data::Struct::Shared');
        my $struct = Data::Struct::Shared->new("$dir/struct", [value => 'u8[2]']);
        $struct->set_bytes('value', 'ab');
        my $spec = Data::Shared->export_fds(struct => $struct);
        is(Data::Shared->import_fds($spec)->{struct}->get_bytes('value'), 'ab', 'Struct array pointer identifies the mapping');
    }
};

subtest 'path-only handles without mapping identity are refused' => sub {
    plan skip_all => 'BitSet required' unless have('bitset');
    my $dir = tempdir(CLEANUP => 1);
    my $cwd = getcwd();
    chdir $dir or die "chdir $dir: $!";
    my $bits = Data::BitSet::Shared->new('bits', 64);
    my $spec = eval { Data::Shared->export_fds(bits => $bits) };
    my $error = $@;
    chdir $cwd or die "chdir $cwd: $!";
    like $error, qr/'bits': cannot verify backing file identity for 'bits'/, 'refuses an unverifiable relative path';
    POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;
};

subtest 'sharded HashMap cannot export its prefix as a plain map' => sub {
    plan skip_all => 'HashMap with new_sharded required'
        unless have('hashmap:ii') && Data::HashMap::Shared::II->can('new_sharded');
    my $dir = tempdir(CLEANUP => 1);
    my $prefix = "$dir/map";
    my $sharded = Data::HashMap::Shared::II->new_sharded($prefix, 1, 32);
    my $decoy = Data::HashMap::Shared::II->new($prefix, 32);
    $sharded->put(1, 11);
    $decoy->put(1, 22);
    my $spec = eval { Data::Shared->export_fds(map => $sharded) };
    like $@, qr/'map' cannot export sharded.*HashMap/, 'refuses even one shard with a valid map at the prefix';
    POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;
    is $sharded->get(1), 11, 'shard remains usable';
    is $decoy->get(1), 22, 'prefix map remains separate';
};

subtest 'SegmentTree export checks reopen requirements' => sub {
    plan skip_all => 'SegmentTree required' unless have('segmenttree');
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/tree";
    my $tree = Data::SegmentTree::Shared->new($path, 8);
    $tree->set(3, 21);
    my $spec = eval { Data::Shared->export_fds(tree => $tree) };
    like $@, qr/'tree' requires a descriptor sealed against resize/, 'refuses a file-backed SegmentTree during export';
    POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;

    {
        open my $file, '+<:raw', $path or die "open $path: $!";
        no warnings qw(redefine once);
        local *Data::SegmentTree::Shared::memfd = sub { fileno $file };
        $spec = eval { Data::Shared->export_fds(tree => $tree) };
        like $@, qr/'tree' requires a descriptor sealed against resize/, 'rejects a descriptor whose seals cannot be read';
        POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;
    }

    my $mem = Data::SegmentTree::Shared->new_memfd('tree', 8);
    $mem->set(3, 42);
    $spec = Data::Shared->export_fds(tree => $mem);
    is(Data::Shared->import_fds($spec)->{tree}->sum(3, 3), 42, 'exports and imports a sealed memfd');

    SKIP: {
        skip 'IO::AIO memfd_create required', 1 unless eval { require IO::AIO; IO::AIO->can('memfd_create') };
        my $unsealed = IO::AIO::memfd_create('unsealed_tree', IO::AIO::MFD_CLOEXEC());
        skip "memfd_create: $!", 1 unless $unsealed;
        open my $image, '<:raw', $path or die "open $path: $!";
        my $bytes = do { local $/; <$image> };
        syswrite($unsealed, $bytes) == length($bytes) or die "write: $!";
        no warnings qw(redefine once);
        local *Data::SegmentTree::Shared::memfd = sub { fileno $unsealed };
        $spec = eval { Data::Shared->export_fds(tree => $tree) };
        like $@, qr/'tree' requires a descriptor sealed against resize/, 'rejects a real unsealed memfd at export';
        POSIX::close($1) if defined $spec && $spec =~ /=(\d+)/;
    }
};

subtest 'read-only handles retain their permissions' => sub {
    plan skip_all => 'BitSet with new_readonly required'
        unless have('bitset') && Data::BitSet::Shared->can('new_readonly');
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/frozen";
    my $bits = Data::BitSet::Shared->new($path, 64);
    $bits->set(7);
    $bits->freeze;
    my $readonly = Data::BitSet::Shared->new_readonly($path);
    eval { Data::Shared->export_fds(bits => $readonly) };
    like $@, qr/export_fds: 'bits' is read-only/, 'export refuses a read-only handle';
    ok $readonly->test(7), 'read-only mapping remains usable';
};

subtest 'ReqRep descriptors identify the server class' => sub {
    plan skip_all => 'ReqRep required' unless have('reqrep');
    require Data::ReqRep::Shared::Client;
    my $server = Data::ReqRep::Shared->new_memfd('reqrep', 32, 16, 64);
    my $client = Data::ReqRep::Shared::Client->new_from_fd($server->memfd);
    is ref(Data::Shared->open_fd($client->memfd)), ref($server), 'the header identifies the segment';
    eval { Data::Shared->export_fds(client => $client) };
    like $@, qr/export_fds: 'client' reopens as Data::ReqRep::Shared, expected Data::ReqRep::Shared::Client/,
        'export refuses a client handle whose role would be lost';
};

done_testing;
