use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::RingBuffer::Shared;

package Counted {
    sub TIESCALAR { my ($class, $value) = @_; bless { value => $value, fetches => 0 }, $class }
    sub FETCH { my $self = shift; $self->{fetches}++; $self->{value} }
}

sub fetches {
    my ($value, $call) = @_;
    my $obj = tie my $arg, 'Counted', $value;
    $call->($arg);
    $obj->{fetches};
}

for my $variant (qw(Int F64)) {
    my $class = "Data::RingBuffer::Shared::$variant";
    my $ring = $class->new(undef, 4);
    $ring->write(1);
    is fetches(0600, sub { $class->new(undef, 4, $_[0]) }), 1, "$variant new fetches the mode once";
    is fetches(undef, sub { $class->new($_[0], 4) }), 1, "$variant new fetches the path once";
    is fetches('ring', sub { $class->new_memfd($_[0], 4) }), 1, "$variant new_memfd fetches the name once";
    is fetches(0, sub { $ring->latest($_[0]) }), 1, "$variant latest fetches the index once";
    is fetches(0.01, sub { $ring->wait_for(1, $_[0]) }), 1, "$variant wait_for fetches the timeout once";
}

SKIP: {
    my $shm = '/dev/shm';
    skip 'maps a sparse 64 GiB ring; set AUTHOR_TESTING', 2 unless $ENV{AUTHOR_TESTING};
    skip 'needs a writable tmpfs at /dev/shm', 2 unless -d $shm && -w _;
    my $dir = tempdir(DIR => $shm, CLEANUP => 1);
    my $path = "$dir/large";
    my $cap = 2**32 + 1;
    my $data_off = 128 + $cap * 8;
    my $total = 128 + $cap * 16;
    open my $fh, '+>:raw', $path or die $!;
    truncate($fh, $total) or skip "cannot size a sparse file: $!", 2;
    my $header = pack('L4Q5', 0x524E4732, 2, 8, 0, $cap, $total, $data_off, 128, 0)
        . "\0" x 8 . pack('Q2', 2**32, 2**32);
    syswrite($fh, $header) == length $header or die $!;
    sysseek($fh, 128, 0) // die $!;
    syswrite($fh, pack('Q', 2)) == 8 or die $!;
    sysseek($fh, $data_off, 0) // die $!;
    syswrite($fh, pack('q', 42)) == 8 or die $!;
    close $fh;
    my $ring = eval { Data::RingBuffer::Shared::Int->new($path, 1) }
        or skip "cannot map a sparse 64 GiB ring: $@", 2;
    is $ring->latest(2**32 - 1), 42, 'latest reaches an index above 32 bits';
    is $ring->latest(2**32), undef, 'latest past the window is undef in a large ring';
}

done_testing;
