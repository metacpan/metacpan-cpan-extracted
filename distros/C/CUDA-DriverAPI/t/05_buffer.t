use v5.40;
use Test2::V0;
use FindBin;
use File::Spec;

use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $path = File::Spec->catfile($FindBin::Bin, qw/ ptx 03_scalar.ptx /);
my $dev  = CUDA::DriverAPI->device;
my $axpy = $dev->load_file($path)->kernel('kernel_axpy');

subtest 'create from data or size' => sub {
    my $data = $dev->buffer(data => pack('l*', 1 .. 4));
    is $data->size,                   16;
    is [ unpack('l*', $data->read) ], [ 1 .. 4 ];
    is $data->device,                 $dev;

    my $sized = $dev->buffer(size => 32);
    is $sized->size,                       32;
    is $dev->{allocations}{ $sized->ptr }, 32;

    like dies { $dev->buffer },                         qr/Specify exactly one of data or size/;
    like dies { $dev->buffer(data => 'x', size => 1) }, qr/Specify exactly one of data or size/;
    like dies { $dev->buffer(size => 1, align => 1) },  qr/Unknown argument: align/;
    like dies { $dev->buffer(size => '1.5') },          qr/Invalid buffer size: 1.5/;
    like dies { $dev->buffer(size => -1) },             qr/Invalid buffer size: -1/;
    like dies { $dev->buffer(data => "\x{3042}") },     qr/Wide character/;
    is $dev->buffer(size => '00')->size, 0, 'leading zeros';
    is $dev->buffer(size => '007')->size, 7;
};

subtest 'empty buffers' => sub {
    for my $buffer ($dev->buffer(size => 0), $dev->buffer(data => '')) {
        is $buffer->size, 0;
        is $buffer->read, '', 'read';
        ok lives { $buffer->write('') }, 'write';
        ok lives { $buffer->fill(7) },   'fill';
        is $buffer->write_array([], type => 'f32'), [0], 'write_array';
        is $buffer->read_array(type => 'f32', dims => [0]), [], 'read_array';
        is $buffer->read_array(type => 'f32', dims => [ 2, 0 ]), [ [], [] ];
        like dies { $buffer->write('x') },                     qr/outside the buffer of 0 bytes/;
        like dies { $buffer->read(size => 1) },                qr/outside the buffer of 0 bytes/;
        like dies { $buffer->write_array([1], type => 'u8') }, qr/exceeds the buffer of 0 bytes/;
    }

    my $empty = $dev->buffer(size => 0);
    my $ptr   = $empty->ptr;
    ok $empty->free,                      'freed';
    ok !exists $dev->{allocations}{$ptr}, 'and forgotten';
};

subtest 'read and write with offsets' => sub {
    my $buffer = $dev->buffer(size => 8);

    is $buffer->write('abcdefgh'), $buffer, 'write returns the buffer';
    $buffer->write('XY', offset => 3);
    is $buffer->read, 'abcXYfgh';
    is $buffer->read(offset => 6),            'gh';
    is $buffer->read(offset => 2, size => 3), 'cXY';
    is $buffer->read(offset => 8),            '';

    like dies { $buffer->write('123', offset => 6) }, qr/Range 6\.\.9 is outside the buffer of 8 bytes/;
    like dies { $buffer->read(size   => 9) },  qr/Range 0\.\.9 is outside the buffer of 8 bytes/;
    like dies { $buffer->read(offset => 9) },  qr/Range 9\.\.9 is outside the buffer of 8 bytes/;
    like dies { $buffer->read(offset => -1) }, qr/Invalid offset or size: -1/;
};

subtest 'slices share the memory' => sub {
    my $buffer = $dev->buffer(data => 'abcdefgh');
    my $tail   = $buffer->slice(4);
    my $middle = $buffer->slice(2, 4);

    is $tail->size,   4;
    is $tail->ptr,    $buffer->ptr + 4;
    is $tail->read,   'efgh';
    is $middle->read, 'cdef';
    $middle->slice(1, 2)->write('XY');
    is $buffer->read, 'abcXYfgh', 'writes through nested slices';
    $tail->fill(ord 'z');
    is $buffer->read, 'abcXzzzz', 'fill covers only the slice';

    is $buffer->slice(8)->size, 0, 'an empty slice at the end';
    like dies { $buffer->slice(9) },    qr/Offset 9 is outside the buffer of 8 bytes/;
    like dies { $buffer->slice(4, 5) }, qr/Range 4\.\.9 is outside the buffer of 8 bytes/;
    like dies { $buffer->slice(-1) },   qr/Invalid offset: -1/;

    my $view = do {
        my $scoped = $dev->buffer(data => 'kept');
        $scoped->slice(0);
    };
    is $view->read, 'kept', 'a slice keeps its parent alive';

    my $parent = $dev->buffer(data => 'gone');
    my $child  = $parent->slice(0);
    $parent->free;
    like dies { $child->read }, qr/The buffer has already been freed/, 'but not past an explicit free';
    ok !$child->free, 'freeing a slice of freed memory returns false';

    ok $view->free,  'freeing a slice only detaches it';
    ok !$view->free, 'second free is a no-op';
    like dies { $view->read }, qr/The buffer has already been freed/;
};

subtest 'zero-length transfers at the end' => sub {
    my $buffer = $dev->buffer(data => 'abcdefgh');
    my $tail   = $buffer->slice(4);
    my $end    = $buffer->slice(8);
    for my $target ($buffer, $tail, $end) {
        my $size = $target->size;
        ok lives { $target->write('', offset => $size) }, 'write of nothing at the end';
        ok lives { $target->write('') },                  'write of nothing at the start';
        is $target->read(offset => $size, size => 0), '', 'read of 0 bytes at the end';
        is $target->read(offset => $size),            '', 'read from the end';
        is $target->read(size   => 0),                '', 'read of 0 bytes at the start';
        like dies { $target->write('', offset => $size + 1) }, qr/is outside the buffer of $size bytes/,
            'one past the end';
        like dies { $target->read(offset => $size + 1, size => 0) }, qr/is outside the buffer of $size bytes/,
            'read one past the end';
    }
    is $buffer->read, 'abcdefgh', 'nothing changed';

    my $empty = $dev->buffer(size => 0);
    ok lives { $empty->write('', offset => 0) }, 'write of nothing to an empty buffer';
    is $empty->read(offset => 0, size => 0), '', 'read of 0 bytes from an empty buffer';
    like dies { $empty->read(offset => 1, size => 0) }, qr/is outside the buffer of 0 bytes/, 'past an empty buffer';
};

subtest 'slices as kernel arguments' => sub {
    my $n = 8;
    my $x = $dev->buffer(size => 4 * 2 * $n);
    my $y = $dev->buffer(size => 4 * 2 * $n);
    $x->write_array([ 1 .. 2 * $n ], type => 'f32');
    $y->fill;

    $axpy->launch(
        grid  => 1,
        block => 32,
        args  => [ [ f32 => 1 ], $x->slice(4 * $n), $y->slice(4 * $n), [ i32 => $n ] ]
    );
    is $y->read_array(type => 'f32', dims => [ 2 * $n ]), [ (0) x $n, $n + 1 .. 2 * $n ];
};

subtest 'wrapped external memory' => sub {
    my $owner   = $dev->buffer(data => 'external');
    my $wrapped = $dev->wrap_buffer(ptr => $owner->ptr, size => 8);

    is $wrapped->read, 'external';
    $wrapped->write('EXT', offset => 0);
    is $owner->read, 'EXTernal';
    ok $wrapped->free, 'free only detaches';
    is $owner->read, 'EXTernal', 'the memory stays';

    like dies { $dev->wrap_buffer(size => 8) },              qr/ptr is required/;
    like dies { $dev->wrap_buffer(ptr  => 0, size => 8) },   qr/ptr must not be 0/;
    like dies { $dev->wrap_buffer(ptr  => $owner->ptr) },    qr/size is required/;
    like dies { $dev->wrap_buffer(ptr  => 'x', size => 8) }, qr/Invalid pointer: x/;
};

subtest 'freed when it goes out of scope' => sub {
    my $ptr;
    {
        my $buffer = $dev->buffer(size => 64);
        $ptr = $buffer->ptr;
        ok exists $dev->{allocations}{$ptr};
    }
    ok !exists $dev->{allocations}{$ptr};

    my $buffer = $dev->buffer(size => 64);
    ok $buffer->free;
    ok !$buffer->free, 'second free is a no-op';
    like dies { $buffer->read },   qr/The buffer has already been freed/;
    like dies { $buffer->device }, qr/The buffer has already been freed/;
};

subtest 'passed as kernel arguments' => sub {
    my $n = 300;
    my $x = $dev->buffer(data => pack('f*', 1 .. $n));
    my $y = $dev->buffer(data => pack('f*', (2) x $n));

    $axpy->launch(grid => int(($n + 127) / 128), block => 128, args => [ [ f32 => 3 ], $x, $y, [ i32 => $n ] ]);
    is [ unpack('f*', $y->read) ], [ map { 3 * $_ + 2 } 1 .. $n ];
};

subtest 'buffers keep the device alive' => sub {
    my $buffer = do {
        my $scoped = CUDA::DriverAPI->device;
        $scoped->buffer(data => 'still here');
    };
    is $buffer->read, 'still here';
};

subtest 'destroy releases buffers that are still alive' => sub {
    my $scoped = CUDA::DriverAPI->device;
    my $buffer = $scoped->buffer(size => 16);

    my $view    = $buffer->slice(0, 8);
    my $wrapped = $scoped->wrap_buffer(ptr => $buffer->ptr, size => 16);

    ok $scoped->destroy;
    ok !$buffer->free,  'freeing afterwards is a no-op that returns false';
    ok !$view->free,    'for slices too';
    ok !$wrapped->free, 'and wrapped buffers';
};

subtest 'released buffers are refused as kernel arguments' => sub {
    my $freed = $dev->buffer(size => 4);
    $freed->free;
    like dies { $axpy->launch(grid => 1, block => 1, args => [ [ f32 => 1 ], $freed, $freed, [ i32 => 1 ] ]) },
        qr/The buffer has already been freed/;

    my $scoped    = CUDA::DriverAPI->device;
    my $destroyed = $scoped->buffer(size => 4);
    $scoped->destroy;
    like dies { $axpy->launch(grid => 1, block => 1, args => [ [ f32 => 1 ], $destroyed, $destroyed, [ i32 => 1 ] ]) },
        qr/The buffer has already been freed/, 'released by destroy';
};

subtest 'a stale buffer never touches a newer allocation at the same address' => sub {
    my $scoped = CUDA::DriverAPI->device;
    my $stale  = $scoped->buffer(data => 'old!');

    # Release the memory behind the buffer's back, then allocate until the
    # driver hands out the same address again.
    $scoped->_release_allocation($stale->ptr, $stale->{token});
    my @fresh;
    for (1 .. 64) {
        push @fresh, $scoped->buffer(data => 'new!');
        last if $fresh[-1]->ptr == $stale->ptr;
    }
    my ($reused) = grep { $_->ptr == $stale->ptr } @fresh;
    skip_all 'the driver did not reuse the address' unless $reused;

    like dies { $stale->read },       qr/The buffer has already been freed/, 'stale reads are refused';
    like dies { $stale->write('x') }, qr/The buffer has already been freed/, 'stale writes are refused';
    undef $stale;    # DESTROY must not free the reused allocation
    is $reused->read, 'new!', 'the newer buffer is intact';
    ok exists $scoped->{allocations}{ $reused->ptr };
};

subtest 'a stale kernel never runs a newer program' => sub {
    my $scoped = CUDA::DriverAPI->device;
    my $source = qq{extern "C" __global__ void k() {}\n};
    my $stale  = $scoped->compile($source);
    my $kernel = $stale->kernel('k');

    ok $stale->release;
    ok !$stale->release, 'second release is a no-op';
    my $fresh = $scoped->compile($source);
    like dies { $kernel->launch(grid => 1, block => 1) }, qr/The program has already been released/;
    like dies { $stale->kernel('k') },                    qr/The program has already been released/;
    undef $stale;
    undef $kernel;
    ok lives { $fresh->kernel('k')->launch(grid => 1, block => 1); $scoped->synchronize },
        'the newer program still runs';
};

done_testing;
