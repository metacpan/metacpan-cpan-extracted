use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile tempdir);
use Fcntl qw(O_RDWR SEEK_CUR SEEK_SET);
use Data::Shared ();

my %args = (
    bloomfilter       => [128, 0.01],
    'buffer:str'      => [32, 19],
    countingbloomfilter => [128, 0.01],
    countminsketch    => [0.01, 0.01],
    ddsketch          => [0.01, 128],
    'deque:str'       => [32, 19],
    fenwick2d         => [4, 4],
    graph             => [32, 64],
    hiertimingwheel   => [16, 4, 32],
    hyperloglog       => [8],
    kdtree            => [2, 32],
    log               => [4096],
    ndarray           => ['f64', 2, 3],
    pool              => [32, 8],
    'pool:str'        => [32, 19],
    reqrep            => [32, 16, 64],
    'reqrep:int'      => [32, 16],
    spatialhash       => [32, 0, 1.0],
    'stack:str'       => [32, 19],
    'sync:rwlock'     => [],
    'sync:condvar'    => [],
    'sync:once'       => [],
    timingwheel       => [32, 32],
    'topk:decayed'    => [16, 32, 60],
    'Data::Struct::Shared'       => [[value => 'i32']],
    'Data::TripleBuffer::Shared' => ['f32', [2, 3]],
);

my @specs = ('Data::Struct::Shared', 'Data::TripleBuffer::Shared');
my $registry = Data::Shared->registry;
for my $key (sort keys %$registry) {
    push @specs, $key, map { lc "$key:$_" } sort keys %{ $registry->{$key}{variants} // {} };
}
my %exercised;
my $ran = 0;
for my $spec (@specs) {
    my $target = Data::Shared::Registry::resolve_spec($spec);
    my $class = $target->{class};
    my $ctor = $target->{ctor} =~ /\Anew_.+/ ? "$target->{ctor}_memfd" : 'new_memfd';
    my $args = $args{$spec} // [32];
    next if $exercised{join "\0", $class, $ctor}++;
    subtest $spec => sub {
        my $loaded = eval { Data::Shared::Storage::_load($target); 1 };
        plan skip_all => "backend unavailable: $@" unless $loaded;
        plan skip_all => "$class has no $ctor" unless $class->can($ctor);
        my $handle = eval { $class->$ctor('fd_test', @$args) };
        ok $handle, 'created a memfd handle' or do { diag $@; return };
        my $get_fd = $handle->can('memfd') || $handle->can('fd');
        ok $get_fd, 'exposes its backing descriptor' or return;
        my $fd = $handle->$get_fd();
        cmp_ok $fd, '>=', 0, 'descriptor available';
        my $opened = eval { Data::Shared->open_fd($fd) };
        is ref($opened), ref($handle), 'opened as the original class' or do { diag $@; return };
        $ran++;
    };
}
diag "memfd constructors reopened: $ran";

subtest 'recognizes an installed backend without new_from_fd' => sub {
    my $loaded = eval { Data::Shared::Storage::_load(Data::Shared::Registry::resolve_spec('perfecthash')); 1 };
    plan skip_all => "backend unavailable: $@" unless $loaded;
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/ids";
    Data::PerfectHash::Shared->build_int($path, [1, 2, 3]);
    sysopen my $fh, $path, O_RDWR or die "open $path: $!";
    sysseek($fh, 3, SEEK_SET) or die "seek: $!";
    eval { Data::Shared->open_fd(fileno $fh) };
    like $@, qr/open_fd: Data::PerfectHash::Shared has no new_from_fd/, 'names the unsupported backend';
    is sysseek($fh, 0, SEEK_CUR), 3, 'pread leaves the descriptor offset unchanged';
};

subtest 'rejects invalid descriptors and headers' => sub {
    for my $bad (undef, -1, '1.5', '1e2', '2147483648', []) {
        eval { Data::Shared->open_fd($bad) };
        like $@, qr/expected a non-negative integer file descriptor/, 'rejects invalid descriptor number';
    }
    my ($fh) = tempfile();
    eval { Data::Shared->open_fd(fileno $fh) };
    like $@, qr/short header/, 'rejects an empty file';
    syswrite($fh, 'junk') == 4 or die "write: $!";
    eval { Data::Shared->open_fd(fileno $fh) };
    like $@, qr/unknown magic 0x[0-9a-f]{8}/, 'reports an unknown magic';
};

subtest 'variant selection requires a complete, recognized field' => sub {
    my $target = Data::Shared::Registry::resolve_spec('buffer:str');
    my $loaded = eval { Data::Shared::Storage::_load($target); 1 };
    plan skip_all => "backend unavailable: $@" unless $loaded && $target->{class}->can('new_memfd');
    my $buffer = $target->{class}->new_memfd('header', 8, 19);
    open my $source, '<&', $buffer->fd or die "dup: $!";
    sysread($source, my $header, 12) == 12 or die "read: $!";
    my ($fh) = tempfile();
    syswrite($fh, substr($header, 0, 8)) == 8 or die "write: $!";
    eval { Data::Shared->open_fd(fileno $fh) };
    like $@, qr/short header for buffer on fd/, 'requires the variant field before dispatch';
    syswrite($fh, pack('L', 0xffffffff)) == 4 or die "write: $!";
    eval { Data::Shared->open_fd(fileno $fh) };
    like $@, qr/unknown buffer variant 4294967295/, 'rejects an out-of-range variant';
    sysseek($fh, 0, SEEK_SET) == 0 or die "seek: $!";
    syswrite($fh, $header) == 12 or die "write: $!";
    eval { Data::Shared->open_fd(fileno $fh) };
    like $@, qr/short header for buffer:Str on fd/, 'requires Buffer::Str width before dispatch';
};

done_testing;
