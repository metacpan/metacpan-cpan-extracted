use v5.40;
use Test2::V0;

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;

my $no_device = no_device_reason();
skip_all $no_device if defined $no_device;

my $dev = CUDA::DriverAPI->device;

subtest 'round trip of rank 1, 2 and 3' => sub {
    my $vector = [ 1 .. 5 ];
    my $matrix = [
        map {
            my $r = $_;
            [ map { $r * 10 + $_ } 0 .. 3 ]
        } 0 .. 2
    ];
    my $cube = [
        map {
            my $i = $_;
            [
                map {
                    my $j = $_;
                    [ map { $i * 100 + $j * 10 + $_ } 0 .. 1 ]
                } 0 .. 2
            ]
        } 0 .. 3
    ];

    for my $case ([ $vector, 1, [5] ], [ $matrix, 2, [ 3, 4 ] ], [ $cube, 3, [ 4, 3, 2 ] ]) {
        my ($array, $rank, $dims) = @$case;
        my $buffer = $dev->buffer(size => 4 * 24);

        is $buffer->write_array($array, type => 'i32', rank => $rank), $dims,  "rank $rank dims";
        is $buffer->read_array(type => 'i32', dims => $dims),          $array, "rank $rank values";
    }
};

subtest 'element types' => sub {
    my %cases = (
        i8  => [ -128,                     127 ],
        u8  => [  0,                       255 ],
        i16 => [ -32768,                   32767 ],
        u16 => [  0,                       65535 ],
        i32 => [ -2**31,                   2**31 - 1 ],
        u32 => [ 0,                        2**32 - 1 ],
        i64 => [ -9223372036854775807 - 1, 9223372036854775807 ],
        u64 => [  0,                       ~0 ],
        f32 => [ -1.5,                      0.25 ],
        f64 => [  0.1,                     -1e300 ],
    );
    for my $type (sort keys %cases) {
        my $buffer = $dev->buffer(size => 16);
        $buffer->write_array($cases{$type}, type => $type);
        is $buffer->read_array(type => $type, dims => [2]), $cases{$type}, $type;
    }

    my $buffer = $dev->buffer(size => 16);
    $buffer->write_array([ 1.5, -2.5 ], type => 'f32');
    is $buffer->read(size => 8), pack('f*', 1.5, -2.5), 'same bytes as pack';
};

subtest 'undef counts as 0, strings are numified' => sub {
    my $buffer = $dev->buffer(size => 16);
    $buffer->write_array([ undef, '2', 3.0, undef ], type => 'i32');
    is $buffer->read_array(type => 'i32', dims => [4]), [ 0, 2, 3, 0 ];
};

subtest 'out-of-range floats become infinities, like pack' => sub {

    # pack 'f' turns anything beyond FLT_MAX into infinity, even values a
    # C cast would round down to FLT_MAX.
    my @values = (1e300, -1e300, 3.4028235e38, -3.4028235e38, 3.4028234e38);
    my $buffer = $dev->buffer(size => 4 * @values);
    $buffer->write_array(\@values, type => 'f32');
    is $buffer->read, pack('f*', @values);
};

{
    # A tied scalar whose FETCH runs arbitrary code.
    package Tied::Hook;
    sub TIESCALAR ($class, $value, $hook) { return bless { value => $value, hook => $hook }, $class }
    sub FETCH     ($self)                 { $self->{hook}->(); return $self->{value} }
}

subtest 'tied elements are read once, and may not change the array' => sub {
    my $buffer = $dev->buffer(size => 12);
    my $reads  = 0;
    my @row    = (1, undef, 3);
    tie $row[1], 'Tied::Hook', 2, sub { $reads++ };
    $buffer->write_array(\@row, type => 'i32');
    is $buffer->read_array(type => 'i32', dims => [3]), [ 1, 2, 3 ];
    is $reads, 1, 'FETCH ran once';

    my @shrinking = (1, undef, 3);
    tie $shrinking[1], 'Tied::Hook', 2, sub { splice @shrinking, 1 };
    like dies { $buffer->write_array(\@shrinking, type => 'i32') }, qr/changed while it was being converted/;

    # Text that is not a number croaks, for every type, before anything can
    # warn (a __WARN__ handler is Perl code and could change the row).
    my $wide = $dev->buffer(size => 24);    # three f64
    for my $type (qw(i32 f32 f64)) {
        my @refused = ('1', 'abc', '3');
        use warnings;
        my $warned;
        local $SIG{__WARN__} = sub { $warned++; @refused = () };
        like dies { $wide->write_array(\@refused, type => $type) },
            qr/Invalid \Q$type\E element \[1\]: abc \(not a number\)/,
            "a non-numeric string croaks ($type)";
        ok !$warned, 'before anything warns';
    }

    my $square = $dev->buffer(size => 16);
    my @rows   = ([ 1, undef ], [ 3, 4 ]);
    tie $rows[0][1], 'Tied::Hook', 2, sub { @rows = () };
    like dies { $square->write_array(\@rows, type => 'i32', rank => 2) }, qr/changed while it was being converted/,
        'the parent array emptied by a nested element';
};

subtest 'invalid input' => sub {
    my $buffer = $dev->buffer(size => 64);

    like dies { $buffer->write_array([ [ 1, 2 ], [3] ], type => 'f32', rank => 2) },
        qr/Row \[1\] has 1 elements, expected 2/;
    like dies { $buffer->write_array([ [ [1], [2] ], [ [3], [ 4, 5 ] ] ], type => 'f32', rank => 3) },
        qr/Row \[1\]\[1\] has 2 elements, expected 1/;
    like dies { $buffer->write_array([ [ 1, 2 ], 3 ], type => 'f32', rank => 2) },
        qr/Element \[1\] is not an array reference/;
    like dies { $buffer->write_array([ 1, 2 ], type => 'f32', rank => 2) }, qr/Element \[0\] is not an array reference/;
    like dies { $buffer->write_array([ [ 1, [2] ] ], type => 'f32', rank => 2) },
        qr/Element \[0\]\[1\] is a reference, not a number/;
    like dies { $buffer->write_array({}, type => 'f32') },             qr/Expected an array reference/;
    like dies { $buffer->write_array([1], type => 'f16') },            qr/Unknown array element type: f16/;
    like dies { $buffer->write_array([1]) },                           qr/type is required/;
    like dies { $buffer->write_array([1], type => 'f32', rank => 4) }, qr/Invalid rank: 4/;
    like dies { $buffer->write_array([ (0) x 17 ], type => 'f32') },
        qr/Array of 68 bytes exceeds the buffer of 64 bytes/;

    like dies { $buffer->read_array(type => 'f32', dims => [17]) },
        qr/Array of 68 bytes exceeds the buffer of 64 bytes/;
    like dies { $buffer->read_array(type => 'f32', dims => [ 4, 4, 1, 1 ]) },
        qr/dims must be an array reference of 1 to 3 sizes/;
    like dies { $buffer->read_array(type => 'f32', dims => [-1]) },            qr/Invalid dimension: -1/;
    like dies { $buffer->read_array(type => 'f32') },                          qr/dims is required/;
    like dies { $buffer->read_array(type => 'x', dims => [1]) },               qr/Unknown array element type: x/;
    like dies { $buffer->read_array(type => 'f32', dims => [1], into => {}) }, qr/into must be an array reference/;
};

subtest 'element values are checked like fill and kernel arguments' => sub {
    my $buffer  = $dev->buffer(size => 64);
    my @refused = (
        [ i8  => [ 1, 300 ],               qr/Invalid i8 element \[1\]: 300 \(outside -128\.\.127\)/ ],
        [ u8  => [-1],                     qr/Invalid u8 element \[0\]: -1 \(negative\)/ ],
        [ i16 => [1.5],                    qr/Invalid i16 element \[0\]: 1\.5 \(not an integer\)/ ],
        [ u32 => [4294967296],             qr/outside 0\.\.4294967295/ ],
        [ i32 => ['abc'],                  qr/Invalid i32 element \[0\]: abc \(not a number\)/ ],
        [ f32 => ['1x'],                   qr/Invalid f32 element \[0\]: 1x \(not a number\)/ ],
        [ f64 => [''],                     qr/Invalid f64 element \[0\]:  \(not a number\)/ ],
        [ i32 => [ 9**9**9 ],              qr/not an integer/ ],
        [ i64 => ['9223372036854775808'],  qr/outside -9223372036854775808\.\.9223372036854775807/ ],
        [ i64 => ['-9223372036854775809'], qr/outside -9223372036854775808\.\.9223372036854775807/ ],
        [ u64 => ['18446744073709551616'], qr/outside 0\.\.18446744073709551615/ ],
    );
    for my $case (@refused) {
        my ($type, $values, $error) = @$case;
        like dies { $buffer->write_array($values, type => $type) }, $error, "$type @$values";
    }
    like dies { $buffer->write_array([ [ 1, 2 ], [ 3, 999 ] ], type => 'i8', rank => 2) },
        qr/Invalid i8 element \[1\]\[1\]: 999/, 'the index of a nested element';

    $buffer->write_array([ 1.0, '1e2', ' 7 ', undef, '-0' ], type => 'i8');
    is $buffer->read_array(type => 'i8', dims => [5]), [ 1, 100, 7, 0, 0 ], 'integral numbers in any notation';
    $buffer->write_array([ '9223372036854775807', '-9223372036854775808' ], type => 'i64');
    is $buffer->read_array(type => 'i64', dims => [2]), [ '9223372036854775807', '-9223372036854775808' ],
        'the full i64 range';
    $buffer->write_array(['18446744073709551615'], type => 'u64');
    is $buffer->read_array(type => 'u64', dims => [1]), ['18446744073709551615'], 'and u64';
    $buffer->write_array([ 1e300, -0.5 ], type => 'f32');
    is $buffer->read_array(type => 'f32', dims => [2]), [ 9**9**9, -0.5 ], 'floats beyond f32 become infinite';
};

subtest 'byte data is a string' => sub {
    my $buffer = $dev->buffer(size => 16);
    like dies { $buffer->write([ 1, 2 ]) },          qr/Byte data must be a string, not a reference \(ARRAY\)/;
    like dies { $dev->buffer(data => { a => 1 }) },  qr/Byte data must be a string, not a reference \(HASH\)/;
    like dies { $dev->host_buffer(data => \'x') },   qr/Byte data must be a string, not a reference \(SCALAR\)/;
    like dies { $buffer->write(bless {}, 'Plain') }, qr/not a reference \(Plain\)/, 'an object without stringification';

    package Stringy {
        use overload '""' => sub { 'text' }, fallback => 1;
    }
    ok lives { $buffer->write(bless {}, 'Stringy') }, 'objects that stringify are taken';
    is $buffer->read(size => 4), 'text';
};

subtest 'empty arrays' => sub {
    my $buffer = $dev->buffer(size => 4);
    is $buffer->write_array([], type => 'f32', rank => 2), [ 0, 0 ];
    is $buffer->read_array(type => 'f32', dims => [ 0, 3 ]), [];
    is $buffer->read_array(type => 'f32', dims => [ 2, 0 ]), [ [], [] ];
};

subtest 'read_array into an existing array' => sub {
    my $buffer = $dev->buffer(size => 4 * 6);
    $buffer->write_array([ [ 1, 2, 3 ], [ 4, 5, 6 ] ], type => 'f32', rank => 2);

    my $row0   = [ 9, 9, 9, 9 ];
    my $target = [ $row0, undef, ['extra'] ];
    my $result = $buffer->read_array(type => 'f32', dims => [ 2, 3 ], into => $target);

    ref_is $result,      $target, 'returns the given reference';
    ref_is $target->[0], $row0,   'existing rows are reused';
    is $target, [ [ 1, 2, 3 ], [ 4, 5, 6 ] ], 'resized to the shape';

    like dies { $buffer->read_array(type => 'f32', dims => [ 2, 3 ], into => [ 1, 2 ]) },
        qr/Element \[0\] is not an array reference/;

    # A tied array sees the rows it gets, through STORE.
    require Tie::Array;
    tie my @tied, 'Tie::StdArray';
    $buffer->read_array(type => 'f32', dims => [ 2, 3 ], into => \@tied);
    is [@tied], [ [ 1, 2, 3 ], [ 4, 5, 6 ] ], 'tied target';
};

subtest 'works with kernels' => sub {
    my $program = $dev->compile(<<'CUDA');
extern "C" __global__ void twice(float *data, int n)
{
    int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) data[i] *= 2;
}
CUDA
    my $buffer = $dev->buffer(size => 4 * 6);
    my $dims   = $buffer->write_array([ [ 1, 2, 3 ], [ 4, 5, 6 ] ], type => 'f32', rank => 2);
    $program->kernel('twice')->launch(grid => 1, block => 32, args => [ $buffer, [ i32 => 6 ] ]);
    is $buffer->read_array(type => 'f32', dims => $dims), [ [ 2, 4, 6 ], [ 8, 10, 12 ] ];
};

done_testing;
