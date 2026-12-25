use v5.40;
use Test2::V0;

use FindBin;
use lib "$FindBin::Bin/lib";
use DriverAPITest qw(no_device_reason);
use CUDA::DriverAPI;
use CUDA::DriverAPI::Device;
use CUDA::DriverAPI::Error;
use CUDA::DriverAPI::Kernel;
use CUDA::DriverAPI::Memory;

# Host-side conversion and argument checks. Nothing here needs a device, so it
# never skips: arrays are written into a Perl string used as host memory
# (`_write_array(..., host => 1)`), as t/15_without_gpu.t does.

my %FORMAT = (
    i8  => 'c',
    u8  => 'C',
    i16 => 's',
    u16 => 'S',
    i32 => 'l',
    u32 => 'L',
    i64 => 'q',
    u64 => 'Q',
    f32 => 'f',
    f64 => 'd',
);

# The integer types with the bounds as exact decimal strings.
my %BOUNDS = (
    i8  => [ '-128',                 '127' ],
    u8  => [ '0',                    '255' ],
    i16 => [ '-32768',               '32767' ],
    u16 => [ '0',                    '65535' ],
    i32 => [ '-2147483648',          '2147483647' ],
    u32 => [ '0',                    '4294967295' ],
    i64 => [ '-9223372036854775808', '9223372036854775807' ],
    u64 => [ '0',                    '18446744073709551615' ],
);
my @INT_TYPES = qw(i8 u8 i16 u16 i32 u32 i64 u64);

# Writes @$array as $type into a scratch string and returns the stored bytes,
# or the error message (as a plain string).
sub write_bytes ($array, $type, $rank = 1, $size = 256) {
    my $scratch = "\0" x $size;
    my $ptr     = unpack 'J', pack 'P', $scratch;
    my $ok      = eval { CUDA::DriverAPI::_write_array(undef, $ptr, $size, $array, $type, $rank, 0, 1); 1 };
    return (undef,    $@) unless $ok;
    return ($scratch, undef);
}

subtest 'floats convert numbers like C' => sub {
    my $inf = 9**9**9;
    my $nan = $inf - $inf;
    for my $type (qw(f32 f64)) {
        is CUDA::DriverAPI::Memory::_element_problem($type, 3.7),   undef, "$type takes fractions";
        is CUDA::DriverAPI::Memory::_element_problem($type, 'nan'), undef, "$type takes nan";
        is CUDA::DriverAPI::Memory::_element_problem($type, 'abc'), 'not a number',
            "$type refuses text in a single value";
    }
    my ($bytes) = write_bytes([ 3.7, -0.0, $inf, -$inf ], 'f64');
    is [ unpack 'd4', $bytes ], [ 3.7, 0, $inf, -$inf ], 'f64 values';
    is substr($bytes, 8, 8),    pack('d', -0.0),         'f64 -0.0 keeps its sign bit';
    ($bytes) = write_bytes([$nan], 'f64');
    my ($stored) = unpack 'd', $bytes;
    ok $stored != $stored, 'f64 nan';
    ($bytes)  = write_bytes([$nan], 'f32');
    ($stored) = unpack 'f', $bytes;
    ok $stored != $stored, 'f32 nan';
};

subtest 'every type against pack' => sub {
    for my $type (@INT_TYPES) {
        my ($min, $max) = @{ $BOUNDS{$type} };
        my @values = ($min, $max, 0, 1, int($max / 2), int($max / 3) + 1);
        push @values, int($min / 2) if $min ne '0';
        my ($bytes, $error) = write_bytes([@values], $type);
        is $error, undef, "$type: no error";
        is substr($bytes, 0, @values * length pack $FORMAT{$type}, 0), pack("$FORMAT{$type}*", @values),
            "$type: bytes equal pack";
    }

    my @doubles =
        (0.1, -0.1, 1e308, -1e308, 5e-324, -5e-324, 2.2250738585072014e-308, 1 / 3, 2**-1022, 2**52 + 0.5, 1e-310);
    my ($bytes) = write_bytes([@doubles], 'f64');
    is substr($bytes, 0, 8 * @doubles), pack('d*', @doubles), 'f64 bytes equal pack';

    # f32: the nearest float, ties to even; beyond FLT_MAX infinity, as pack 'f'.
    my $min_sub = 2**-149;
    my $f32     = sub (@v) { my ($b) = write_bytes([@v], 'f32'); [ unpack 'f*', substr($b, 0, 4 * @v) ] };
    is $f32->($min_sub, -$min_sub, $min_sub / 2, $min_sub / 2 * 1.0000001, $min_sub * 1.5, $min_sub * 2.5),
        [ $min_sub, -$min_sub, 0, $min_sub, 2 * $min_sub, 2 * $min_sub ],
        'subnormals: tie to even (0 and 2 ulps), above the half rounds up';
    is $f32->(1 + 2**-24, 1 + 3 * 2**-24, 1 + 2**-24 + 2**-40, 16777217, 16777219),
        [ 1, 1 + 2**-22, 1 + 2**-23, 16777216, 16777220 ],
        'ties to even';
    my $max = 3.4028234663852886e38;
    is $f32->($max, $max + 2**100, -$max - 2**100, 2 * $max),
        [ map { unpack 'f', pack 'f', $_ } $max, $max + 2**100, -$max - 2**100, 2 * $max ],
        'near and beyond FLT_MAX as pack \'f\' gives';
    my ($b) = write_bytes([ -0.0, 0.0 ], 'f32');
    is substr($b, 0, 8),              pack('f2', -0.0, 0.0), 'f32 keeps the sign of zero';
    is unpack('H*', substr $b, 0, 4), '00000080',            'f32 -0.0 bit pattern';
};

subtest 'shapes' => sub {
    my (undef, $e) = write_bytes([ [ 1, 2 ], [3] ], 'i32', 2);
    like $e, qr/\ARow \[1\] has 1 elements, expected 2 at /, 'ragged second row';
    (undef, $e) = write_bytes([ [ 1, 2 ], [ 3, 4, 5 ] ], 'i32', 2);
    like $e, qr/\ARow \[1\] has 3 elements, expected 2 at /, 'longer second row';
    (undef, $e) = write_bytes([ [ 1, 2 ], 5 ], 'i32', 2);
    like $e, qr/\[1\]/, 'a leaf where a row belongs names the index';
    (undef, $e) = write_bytes(5, 'i32');
    like $e, qr/\AExpected an array reference at /, 'not an array';
    (undef, $e) = write_bytes([ [ [ 1, 2 ], [ 3, 4 ] ], [ [ 5, 6 ], [7] ] ], 'i32', 3);
    like $e, qr/\ARow \[1\]\[1\] has 1 elements, expected 2 at /, 'ragged innermost row of rank 3';

    my @sparse;
    $sparse[3] = 9;
    my ($b) = write_bytes(\@sparse, 'i32');
    is [ unpack 'l4', $b ], [ 0, 0, 0, 9 ], 'a sparse array has zeros in the holes';

    my ($b2) = write_bytes([ bless([ 1, 2 ], 'Row'), bless([ 3, 4 ], 'Row') ], 'i32', 2);
    is [ unpack 'l4', $b2 ], [ 1 .. 4 ], 'blessed rows are rows';

    # A tied source converts the same as a plain one.
    {

        package TiedList;
        sub TIEARRAY  { bless { a => [ 4, 5, 6 ] }, shift }
        sub FETCH     { $_[0]{a}[ $_[1] ] }
        sub FETCHSIZE { scalar @{ $_[0]{a} } }
    }
    tie my @tied, 'TiedList';
    my ($b3) = write_bytes(\@tied, 'i16');
    is [ unpack 's3', $b3 ], [ 4, 5, 6 ], 'a tied array';

    # The same element aliased several times.
    my $v = 7;
    my ($b4) = write_bytes([ $v, $v, $v ], 'u8');
    is [ unpack 'C3', $b4 ], [ 7, 7, 7 ], 'one scalar in several places';

    # Empty arrays store nothing.
    my ($b5, $e5) = write_bytes([], 'f32', 1, 0);
    is $e5,                                                                    undef,       'empty array into 0 bytes';
    is CUDA::DriverAPI::_write_array(undef, 0, 0, [ [], [] ], 'f32', 2, 0, 1), [ 2, 0 ],    'dims of [[],[]]';
    is CUDA::DriverAPI::_write_array(undef, 0, 0, [], 'f32', 3, 0, 1),         [ 0, 0, 0 ], 'dims of [] at rank 3';

    my (undef, $e6) = write_bytes([ 1 .. 17 ], 'i32', 1, 64);
    like $e6, qr/\AArray of 68 bytes exceeds the buffer of 64 bytes at /, 'too large for the limit';
    my ($b6, $e7) = write_bytes([ 1 .. 16 ], 'i32', 1, 64);
    is $e7, undef, 'exactly the limit';
};

subtest 'text that is not a number croaks for floats without a warning' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    for my $type (qw(f32 f64)) {
        my $scratch = "\x55" x 16;
        my $ptr     = unpack 'J', pack 'P', $scratch;
        my $ok      = eval {
            use warnings FATAL => 'numeric';
            CUDA::DriverAPI::_write_array(undef, $ptr, 16, [ 1.5, 'abc' ], $type, 1, 0, 1);
            1;
        };
        ok !$ok, "$type: croaks";
        like $@, qr/\AInvalid \Q$type\E element \[1\]: abc \(not a number\) at /, "$type: the message";
        is $scratch, "\x55" x 16, "$type: the target is unchanged";
    }
    is \@warnings, [], 'and nothing warned';
};

subtest 'a croak leaves the target untouched' => sub {
    for my $type ('f32') {
        my $scratch = "\x55" x 64;
        my $ptr     = unpack 'J', pack 'P', $scratch;
        my $rows    = [ [ 1, 2 ], [ 3, 4 ], [ 5, [1] ] ];
        ok !eval { CUDA::DriverAPI::_write_array(undef, $ptr, 64, $rows, $type, 2, 0, 1); 1 }, "$type: croaks at row 2";
        like $@, qr/\AElement \[2\]\[1\] /, "$type: names the index";
        is $scratch, "\x55" x 64, "$type: the target is unchanged";
    }
    my $scratch = "\x55" x 64;
    my $ptr     = unpack 'J', pack 'P', $scratch;
    ok !eval { CUDA::DriverAPI::_write_array(undef, $ptr, 64, [ [ 1, 2 ], [3] ], 'i32', 2, 0, 1); 1 }, 'ragged croaks';
    is $scratch, "\x55" x 64, 'ragged: the target is unchanged';
};

subtest 'read_array round trip and into after a croak' => sub {
    my $scratch = "\0" x 96;
    my $ptr     = unpack 'J', pack 'P', $scratch;
    for my $type (@INT_TYPES, 'f32', 'f64') {
        my $values = [ [ 1, 2, 3 ], [ 4, 5, 6 ] ];
        CUDA::DriverAPI::_write_array(undef, $ptr, 96, $values, $type, 2, 0, 1);
        is CUDA::DriverAPI::_read_array(undef, $ptr, 96, $type, [ 2, 3 ], undef, 0, 1), $values,
            "$type: 2x3 round trip";
    }
    my @min = map { $BOUNDS{$_}[0] } @INT_TYPES;
    my @max = map { $BOUNDS{$_}[1] } @INT_TYPES;
    for my $i (0 .. $#INT_TYPES) {
        my $type = $INT_TYPES[$i];
        CUDA::DriverAPI::_write_array(undef, $ptr, 96, [ $min[$i], $max[$i] ], $type, 1, 0, 1);
        my $back = CUDA::DriverAPI::_read_array(undef, $ptr, 96, $type, [2], undef, 0, 1);
        is [ map { "$_" } @$back ], [ $min[$i], $max[$i] ], "$type: bounds round trip";
    }

    CUDA::DriverAPI::_write_array(undef, $ptr, 96, [ 1 .. 6 ], 'i32', 1, 0, 1);
    my $into = [ [ 9, 9 ], [ 9, 9 ] ];
    ok !eval { CUDA::DriverAPI::_read_array(undef, $ptr, 24, 'i32', [ 3, 3 ], $into, 0, 1); 1 },
        'reading more than the buffer holds croaks';
    like $@, qr/\AArray of 36 bytes exceeds the buffer of 24 bytes at /, 'message';
    is $into, [ [ 9, 9 ], [ 9, 9 ] ], 'into is unchanged after the croak';
    ok !eval { CUDA::DriverAPI::_read_array(undef, $ptr, 96, 'i32', [ 2, 2 ], 'x', 0, 1); 1 },
        'a non-array into croaks';
    like $@, qr/\Ainto must be an array reference at /, 'message';
    my $ok = CUDA::DriverAPI::_read_array(undef, $ptr, 96, 'i32', [ 2, 3 ], $into, 0, 1);
    is $ok, [ [ 1, 2, 3 ], [ 4, 5, 6 ] ], 'into is resized and filled';
    ok $ok == $into, 'and returned';
};

subtest '_pack_element' => sub {
    my $pack = sub ($type, $value) { CUDA::DriverAPI::Memory::_pack_element($type, $value) };
    is $pack->(i8  => -128),                   pack('c', -128),                   'i8 min';
    is $pack->(u8  =>  255),                   pack('C',  255),                   'u8 max';
    is $pack->(i64 => '-9223372036854775808'), pack('q', '-9223372036854775808'), 'i64 min as text';
    is $pack->(u64 => '18446744073709551615'), pack('Q', '18446744073709551615'), 'u64 max as text';
    is $pack->(f32 => 0.1),                    pack('f', 0.1),                    'f32';
    like dies { $pack->(u8 => 256) },    qr/\AInvalid u8 value: 256 \(outside 0\.\.255\) at /, 'u8 256';
    like dies { $pack->(u8 => -1) },     qr/\AInvalid u8 value: -1 \(negative\) at /,          'u8 -1';
    like dies { $pack->(i32 => 1.5) },   qr/\AInvalid i32 value: 1\.5 \(not an integer\) at /, 'fraction';
    like dies { $pack->(u64 => -1) },    qr/\(negative\)/,                                     'u64 -1';
    like dies { $pack->(x32 => 1) },     qr/\AUnknown element type: x32 at /,                  'unknown type';
    like dies { $pack->(undef, 1) },     qr/\AUnknown element type: undef at /,                'undef type';
    like dies { $pack->(i32 => undef) }, qr/\AInvalid i32 value: undef \(not a number\) at /,  'undef value';
};

subtest '_check_range' => sub {
    my $buffer = bless { size => 100 }, 'CUDA::DriverAPI::Memory';
    my $check  = sub { CUDA::DriverAPI::Memory::_check_range($buffer, @_) };
    is dies   { $check->(0,   100) }, undef, 'whole buffer';
    is dies   { $check->(100, 0) },   undef, 'empty range at the end';
    is dies   { $check->(99,  1) },   undef, 'last byte';
    like dies { $check->(100, 1) }, qr/\ARange 100\.\.101 is outside the buffer of 100 bytes at /, 'one past the end';
    like dies { $check->(101, 0) }, qr/\ARange 101\.\.101 is outside the buffer of 100 bytes at /,
        'offset past the end';
    for my $big ('9007199254740993', '9223372036854775808', '18446744073709551615', '18446744073709551616') {
        like dies { $check->($big, 0) },    qr/outside the buffer of 100 bytes|Invalid offset/, "offset $big";
        like dies { $check->(0,    $big) }, qr/outside the buffer of 100 bytes|Invalid offset/, "size $big";
        like dies { $check->($big, $big) }, qr/outside the buffer of 100 bytes|Invalid offset/, "offset and size $big";
    }

    # Near 2**64 the sum of offset and size must not wrap into the buffer.
    like dies { $check->('18446744073709551615', 1) }, qr/outside the buffer of 100 bytes/,
        'offset + size beyond 2**64';
    like dies { $check->('9223372036854775808', '9223372036854775808') }, qr/outside the buffer of 100 bytes/,
        'two halves of 2**64';

    # A wrapped buffer may be as large as 2**64 - 1 bytes, where floating
    # point sums lose the last byte.
    my $huge       = bless { size => '18446744073709551615' }, 'CUDA::DriverAPI::Memory';
    my $huge_check = sub { CUDA::DriverAPI::Memory::_check_range($huge, @_) };
    is dies { $huge_check->('18446744073709551614', 1) }, undef, 'the last byte of a 2**64 - 1 byte buffer';
    like dies { $huge_check->('18446744073709551615', 1) }, qr/outside the buffer of 18446744073709551615 bytes/,
        'one past the end of a 2**64 - 1 byte buffer';
    like dies { $huge_check->('9007199254740993', '18446744073709551000') }, qr/outside the buffer/,
        'a sum beyond 2**64 - 1';
    is dies { $huge_check->('9007199254740993', '9007199254740993') }, undef, 'odd sums beyond 2**53';
    for my $bad ('-1', '1.5', 'abc', '', '1e3', ' 1', "1\n", '+1') {
        like dies { $check->($bad, 0) }, qr/\AInvalid offset or size: \Q$bad\E at /, "offset '$bad'";
    }
};

subtest 'Device::_size' => sub {
    my $size = sub ($v) { CUDA::DriverAPI::Device::_size($v, 'buffer size') };
    is $size->('18446744073709551615'),    '18446744073709551615', '2**64-1 passes';
    is $size->('007'),                     '7',                    'leading zeros go';
    is $size->('0'),                       '0',                    'zero';
    is $size->('000'),                     '0',                    'zeros';
    is $size->(5),                         '5',                    'a number';
    is $size->('00018446744073709551615'), '18446744073709551615', '2**64-1 with leading zeros';
    for my $bad ('18446744073709551616', '99999999999999999999', '1e3', '-1', '1.5', '', ' 1', "1\n", '+1', 'abc',
        2**64, undef)
    {
        my $shown = $bad // 'undef';
        like dies { $size->($bad) }, qr/\AInvalid buffer size: \Q$shown\E at /, "'$shown' croaks";
    }
};

subtest 'Kernel::_config' => sub {
    my $config = sub (%args) { CUDA::DriverAPI::Kernel::_config({%args}) };
    is $config->(grid => 1,            block => 1), [ 1, 1, 1, 1, 1, 1, 0 ], 'numbers';
    is $config->(grid => [ 2, 3 ],     block => [ 4, 5, 6 ], shared => 7), [ 2, 3, 1, 4, 5, 6, 7 ], 'lists, shared';
    is $config->(grid => '4294967295', block => 1, shared => '4294967295'), [ 4294967295, 1, 1, 1, 1, 1, 4294967295 ],
        'largest values';
    like dies { $config->(grid => 0,            block => 1) }, qr/\AInvalid grid size: 0 at /,           'grid 0';
    like dies { $config->(grid => 1,            block => 0) }, qr/\AInvalid block size: 0 at /,          'block 0';
    like dies { $config->(grid => [ 1, 0 ],     block => 1) }, qr/\AInvalid grid size: 0 at /,           'grid y 0';
    like dies { $config->(grid => '4294967296', block => 1) }, qr/\AInvalid grid size: 4294967296 at /,  'grid 2**32';
    like dies { $config->(grid => 1, block => '4294967296') }, qr/\AInvalid block size: 4294967296 at /, 'block 2**32';
    like dies { $config->(grid => '1e3', block => 1) },        qr/\AInvalid grid size: 1e3 at /,         'grid 1e3';
    is $config->(grid => 1e3, block => 1), [ 1000, 1, 1, 1, 1, 1, 0 ], 'a number 1e3 is 1000';
    like dies { $config->(grid => [ 1, 1, 1, 1 ], block => 1) }, qr/\Agrid must have 1 to 3 sizes at /,  '4 grid dims';
    like dies { $config->(grid => 1, block => [ 1, 1, 1, 1 ]) }, qr/\Ablock must have 1 to 3 sizes at /, '4 block dims';
    like dies { $config->(grid => [], block => 1) },             qr/\Agrid must have 1 to 3 sizes at /,  'no grid dims';
    like dies { $config->(grid => {}, block => 1) }, qr/\Agrid must be a number or an array reference at /,
        'grid => {}';
    like dies {
        $config->(grid => 1, block => sub { 1 })
    }, qr/\Ablock must be a number or an array reference at /, 'block => code';
    like dies { $config->(grid  => [undef], block => 1) }, qr/\AInvalid grid size: undef at /, 'undef dim';
    like dies { $config->(block => 1) },                   qr/\Agrid is required at /,         'no grid';
    like dies { $config->(grid  => 1) },                   qr/\Ablock is required at /,        'no block';
    like dies { $config->(grid  => 1, block => 1, shared => '4294967296') },
        qr/\AInvalid shared memory size: 4294967296 at /, 'shared 2**32';
    like dies { $config->(grid => 1, block => 1, shared => -1) }, qr/\AInvalid shared memory size: -1 at /, 'shared -1';
    like dies { $config->(grid => 1, block => 1, shared => '1e3') }, qr/\AInvalid shared memory size: 1e3 at /,
        'shared 1e3';
    like dies { $config->(grid => 1, block => 1, stream => 1) }, qr/\AUnknown launch option: stream at /,
        'unknown option';
    is CUDA::DriverAPI::Kernel::_config({ grid => 1, block => 1, stream => 1 }, 'stream'), [ 1, 1, 1, 1, 1, 1, 0 ],
        'allowed option';
};

subtest '_pack_value without a buffer' => sub {
    my $pack = sub ($type, $value) { CUDA::DriverAPI::Kernel::_pack_value(undef, 'k', 2, $type, $value) };
    is $pack->(ptr => '18446744073709551615'), pack('Q', '18446744073709551615'), 'ptr 2**64-1';
    is $pack->(ptr => 4096),                   pack('Q', 4096),                   'ptr number';
    is $pack->(ptr => '0'),                    pack('Q', 0),                      'ptr 0';
    for my $bad ('18446744073709551616', -1, '1e3', 'abc', undef, [1], '') {
        like dies { $pack->(ptr => $bad) }, qr/\AArgument 2 of k must be a buffer or a device pointer at /,
            'ptr ' . ($bad // 'undef');
    }
    is $pack->(bytes => "ab\0c"), "ab\0c", 'bytes keep NUL';
    like dies { $pack->(bytes => undef) },      qr/\AArgument 2 of k must be a packed string at /, 'bytes undef';
    like dies { $pack->(bytes => [1]) },        qr/\AArgument 2 of k must be a packed string at /, 'bytes ref';
    like dies { $pack->(bytes => "\x{263A}") }, qr/\AArgument 2 of k must be a byte string at /,   'bytes wide char';
    is $pack->(bytes => "\x{e9}"), "\xe9", 'bytes latin-1';
    is $pack->(i32 => -5),    pack('l', -5),  'i32';
    is $pack->(u8  => '255'), pack('C', 255), 'u8';
    is $pack->(f32 => '0.1'), pack('f', 0.1), 'f32';
    like dies { $pack->(i32 => 'x') },   qr/\AArgument 2 of k must be a i32 value, got x \(not a number\) at /, 'text';
    like dies { $pack->(u16 => 65536) }, qr/\(outside 0\.\.65535\)/,                                            'range';
    like dies { $pack->(u32 => -1) },    qr/\(negative\)/,       'negative';
    like dies { $pack->(i32 => 2.5) },   qr/\(not an integer\)/, 'fraction (never truncated for arguments)';
};

subtest 'Error accessors' => sub {
    my $e = dies {
        CUDA::DriverAPI::Error::_throw(
            'NVRTC', 'CompileProgram', 6, 'NVRTC_ERROR_COMPILATION',
            'compilation error',
            "line 1: error\n\n"
        )
    };
    isa_ok $e, ['CUDA::DriverAPI::Error'];
    is $e->kind,        'NVRTC',                   'kind';
    is $e->call,        'CompileProgram',          'call';
    is $e->code,        6,                         'code';
    is $e->name,        'NVRTC_ERROR_COMPILATION', 'name';
    is $e->description, 'compilation error',       'description';
    is $e->log,         "line 1: error\n\n",       'log keeps what the compiler said';
    like $e->message,
        qr/\ANVRTC error at CompileProgram: NVRTC_ERROR_COMPILATION \(6\): compilation error\nline 1: error\z/,
        'message trims trailing newlines';
    like "$e", qr/\Q@{[ $e->message ]}\E at \S+ line \d+\.\n\z/, 'stringifies with the location';
    ok !!$e, 'is true';

    my $plain =
        dies { CUDA::DriverAPI::Error::_throw('CUDA', 'MemAlloc', 2, 'CUDA_ERROR_OUT_OF_MEMORY', undef, undef) };
    is $plain->description, undef, 'no description';
    is $plain->log,         undef, 'no log';
    like $plain->message, qr/\ACUDA error at MemAlloc: CUDA_ERROR_OUT_OF_MEMORY \(2\)\z/, 'message without description';
};

subtest 'GPU tests skip only when there is no driver or device' => sub {
    my $throw = sub ($name) {
        return sub { CUDA::DriverAPI::Error::_throw('CUDA', 'Init', 1, $name, undef, undef) };
    };
    is no_device_reason(sub { 1 }), undef, 'a working device does not skip';
    for my $name (
        qw(CUDA_ERROR_NO_DEVICE CUDA_ERROR_NOT_INITIALIZED CUDA_ERROR_INSUFFICIENT_DRIVER
        CUDA_ERROR_SYSTEM_DRIVER_MISMATCH CUDA_ERROR_COMPAT_NOT_SUPPORTED_ON_DEVICE CUDA_ERROR_STUB_LIBRARY)
        )
    {
        like no_device_reason($throw->($name)), qr/\ACUDA device is not available: CUDA error at Init: \Q$name\E/,
            "$name skips";
    }
    like no_device_reason(sub { die "CUDA driver not found: libcuda.so.1: cannot open shared object file\n" }),
        qr/\ACUDA device is not available: CUDA driver not found: libcuda/, 'a missing libcuda skips';
    for my $name (qw(CUDA_ERROR_OUT_OF_MEMORY CUDA_ERROR_INVALID_DEVICE CUDA_ERROR_UNKNOWN)) {
        my $e = dies { no_device_reason($throw->($name)) };
        isa_ok $e, ['CUDA::DriverAPI::Error'], "$name is not a reason to skip";
        is $e->name, $name, "the error is passed on ($name)";
    }
    like no_device_reason(sub { die "CUDA driver too old: version 11000, CUDA 12.0 or later is required\n" }),
        qr/\ACUDA device is not available: CUDA driver too old/, 'an old driver skips (installs must not fail)';
    like dies {
        no_device_reason(sub { die "something else\n" })
    }, qr/\Asomething else/, 'any other error fails';
};

subtest 'byte data refuses references' => sub {
    {

        package Stringy;
        use overload '""' => sub { 'abcd' }, fallback => 1;
    }
    is CUDA::DriverAPI::_byte_length('abc'),               3, 'a string';
    is CUDA::DriverAPI::_byte_length(12345),               5, 'a number is its text';
    is CUDA::DriverAPI::_byte_length(bless [], 'Stringy'), 4, 'an object with stringification stays accepted';
    for my $ref ([1], {}, \'x', sub { 1 }, \\1, bless([], 'Plain')) {
        my $shown = ref $ref;
        like dies { CUDA::DriverAPI::_byte_length($ref) }, qr/\AData must be a byte string, not a reference at /,
            "_byte_length of a $shown";
    }
    like dies { CUDA::DriverAPI::_byte_length("\x{263a}") }, qr/Wide character/, 'wide characters still croak';

    my $scratch = "\0" x 8;
    my $ptr     = unpack 'J', pack 'P', $scratch;
    CUDA::DriverAPI::_host_write($ptr, bless([], 'Stringy'), 8);
    is substr($scratch, 0, 4), 'abcd', '_host_write copies the text of an object';
    like dies { CUDA::DriverAPI::_host_write($ptr, [1], 8) }, qr/\AData must be a byte string, not a reference at /,
        '_host_write refuses [1]';
    like dies { CUDA::DriverAPI::_transfer_h2d(undef, [1], 4096, 8, 0) },
        qr/\AData must be a byte string, not a reference at /,
        '_transfer_h2d refuses [1]';
    is substr($scratch, 4), "\0" x 4, 'nothing else was written';
    like dies { CUDA::DriverAPI::_link(undef, [ [ 1, [1], 'k.ptx', 0 ] ]) },
        qr/\AData must be a byte string, not a reference at /, 'link input refuses [1]';
};

subtest 'NUL bytes are refused before they truncate a C string' => sub {
    my $arch = ['--gpu-architecture=compute_75'];
    my $src  = 'extern "C" __global__ void k() {}';
    like dies { CUDA::DriverAPI::_compile("$src\0garbage", 'k.cu', $arch, []) },
        qr/\AThe source cannot contain a NUL byte at /, 'source';
    like dies { CUDA::DriverAPI::_compile($src, "k\0.cu", $arch, []) }, qr/\AThe name cannot contain a NUL byte at /,
        'name';
    like dies { CUDA::DriverAPI::_compile($src, 'k.cu', [ @$arch, "--std=c++17\0x" ], []) },
        qr/\AAn option cannot contain a NUL byte at /, 'option';
    like dies { CUDA::DriverAPI::_compile($src, 'k.cu', $arch, ["k\0"]) },
        qr/\AA name expression cannot contain a NUL byte at /, 'name expression';
    my ($ptx) = CUDA::DriverAPI::_compile($src, 'k.cu', $arch, []);
    like $ptx, qr/\.entry k/, 'without NUL it compiles';

    # A PTX image with a NUL would be cut there; a binary image keeps its NULs.
    like dies { CUDA::DriverAPI::_load_library_data(undef, ".version 8.0\0.target sm_75\n") },
        qr/\AThe image is PTX text with a NUL byte at offset 12 at /, 'PTX text with a NUL';

    # Without a device the driver call fails; with one the library loads
    # (lazily). Either way the NUL check must not refuse it.
    my $terminated = dies { CUDA::DriverAPI::_load_library_data(0, ".version 8.0\n\0") };
    unlike $terminated // '', qr/The image is PTX text/, 'a NUL as the last byte is only the terminator';
    like dies { CUDA::DriverAPI::_load_library_data(undef, ".version 8.0\0\n\0") },
        qr/\AThe image is PTX text with a NUL byte at offset 12 at /, 'a NUL before the last byte';
    like dies { CUDA::DriverAPI::_load_library_data(undef, "\t\r\n// x\n.version 8.0\0.target sm_75\n") },
        qr/\AThe image is PTX text with a NUL byte at offset 20 at /, 'PTX after leading whitespace';
    my $padded = dies { CUDA::DriverAPI::_load_library_data(0, ".version 8.0\n\0\0\0\0") };
    unlike $padded // '', qr/The image is PTX text/, 'NUL padding at the end is not refused';
    like dies { CUDA::DriverAPI::_load_library_data(undef, [1]) },
        qr/\AData must be a byte string, not a reference at /, 'image reference';
};

subtest 'NVRTC without a device' => sub {
    my $arch = ['--gpu-architecture=compute_75'];
    my $e    = dies { CUDA::DriverAPI::_compile('extern "C" __global__ void k( { }', 'bad.cu', $arch, []) };
    isa_ok $e, ['CUDA::DriverAPI::Error'];
    is $e->kind, 'NVRTC',                   'kind';
    is $e->name, 'NVRTC_ERROR_COMPILATION', 'name';
    like $e->log, qr/bad\.cu\(1\)/, 'the log names the file and line';
    like $e->log, qr/error/,        'and says what is wrong';

    $e = dies { CUDA::DriverAPI::_compile('extern "C" __global__ void k() {}', 'k.cu', ['--no-such-option'], []) };
    isa_ok $e, ['CUDA::DriverAPI::Error'];
    is $e->kind, 'NVRTC', 'a bad option is an NVRTC error';

    # Non-ASCII source: in a comment and in a string, as bytes and as characters.
    my $bytes = "// caf\xc3\xa9 \xe2\x98\xba\nextern \"C\" __global__ void k() { const char *s = \"\xc3\xa9\"; }\n";
    my ($ptx) = CUDA::DriverAPI::_compile($bytes, 'u.cu', $arch, []);
    like $ptx, qr/\.entry k\b|\.visible \.entry k\b/, 'UTF-8 bytes compile';
    my $chars = "// caf\x{e9} \x{263a}\nextern \"C\" __global__ void k() {}\n";
    ($ptx) = CUDA::DriverAPI::_compile($chars, 'u.cu', $arch, []);
    like $ptx, qr/\.entry k\b|\.visible \.entry k\b/, 'a character string compiles';
};

done_testing;
