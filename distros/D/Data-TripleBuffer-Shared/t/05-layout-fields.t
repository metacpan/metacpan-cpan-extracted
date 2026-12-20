use strict;
use warnings;
use Test::More;
use POSIX qw(sysconf _SC_PAGESIZE);
use Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $layout = [points => 'f32[3,2]', counts => 'u8[1]', count => 'i32'];
my $tb = $class->new(undef, $layout);
is_deeply [$tb->fields], [qw(points counts count)], 'field order';
is_deeply $tb->layout, $layout, 'layout syntax round trips';
is $tb->dtype('points'), 'f32', 'field dtype';
is_deeply [$tb->shape('points')], [3, 2], 'field shape in row-major order';
is_deeply [$tb->shape('count')], [], 'scalar shape is empty';
is $tb->frame_bytes, 132, 'frame size includes inter-field padding';
my $stats = $tb->stats;
is_deeply $stats->{layout}, $layout, 'stats describes the layout';
is_deeply [@$stats{qw(dtype shape itemsize)}], [(undef) x 3], 'stats has no frame-wide element type';
eval { $tb->dtype };
like $@, qr/field name required/, 'dtype needs a field on a layout frame';
eval { $tb->shape };
like $@, qr/field name required/, 'shape needs a field on a layout frame';
eval { $tb->itemsize };
like $@, qr/no single element size/, 'itemsize has no frame-wide answer';

my $slot = $tb->writer_slot;
ok defined $slot, 'claimed a layout slot';
my $base = $tb->ptr($slot);
is $base % 64, 0, 'layout frame alignment';
my @ptrs = map { $tb->ptr($slot, $_) } $tb->fields;
is_deeply [map { $_ - $base } @ptrs], [0, 64, 128], 'every field starts at its aligned offset';
eval { $tb->ptr($slot, 'missing') };
like $@, qr/unknown field 'missing'/, 'unknown field rejected';
is $tb->ptr($slot, undef), $base, 'undef field name addresses the frame';
for my $method (qw(dtype shape)) {
    eval { $tb->$method(undef) };
    like $@, qr/field name required/, "$method with an undef name needs a field";
}
eval { $tb->get($slot, undef) };
like $@, qr/field name required/, 'get needs a defined field name';
eval { $tb->set($slot, undef, 1) };
like $@, qr/field name required/, 'set needs a defined field name';
eval { $tb->as_pdl_alias($slot, undef) };
like $@, qr/field name required/, 'PDL alias with an undef name needs a field';
my $single = $class->new(undef, 'i16', [3, 2]);
is_deeply [$single->dtype(undef), $single->shape(undef)], ['i16', 3, 2],
    'undef field name means the whole single-dtype frame';
eval { $tb->as_pdl_alias($slot) };
like $@, qr/field name required/, 'PDL alias needs a field on a layout frame';
eval { $tb->set($slot, 'points', 'short') };
like $@, qr/expected 24 bytes, got 5/, 'array set requires exact byte size';

my $points = pack('f*', 1 .. 6);
$tb->set($slot, 'points', $points);
$tb->set($slot, 'counts', pack('C', 41));
$tb->set($slot, 'count', -7);
is $tb->get($slot, 'points'), $points, 'array get returns packed bytes on a claim';
is $tb->get($slot, 'counts'), pack('C', 41), 'one-element array still returns bytes';
is $tb->get($slot, 'count'), -7, 'scalar get returns a signed number';
is unpack('P24', pack('J', $ptrs[0])), $points, 'field pointer addresses the array';
is unpack('l', unpack('P4', pack('J', $ptrs[2]))), -7, 'field pointer addresses the scalar';

SKIP: {
    skip 'built without PDL support', 8 unless Data::TripleBuffer::Shared::built_with_pdl();
    require PDL;
    my $alias = $tb->as_pdl_alias($slot, 'points');
    is_deeply [$alias->dims], [2, 3], 'PDL field dimensions are reversed';
    is '' . $alias->type, 'float', 'PDL alias has the field dtype';
    is $alias->at(1, 2), 6, 'PDL sees set on the mapping';
    $alias->set(1, 2, 9.5);
    is $tb->get($slot, 'points'), pack('f*', 1 .. 5, 9.5), 'PDL array update writes through';

    my $scalar = $tb->as_pdl_alias($slot, 'count');
    is_deeply [$scalar->dims], [], 'scalar alias is zero-dimensional';
    is $scalar->nelem, 1, 'scalar alias holds one element';
    is $scalar->at, -7, 'scalar alias sees the field value';
    $scalar .= 23;
    is $tb->get($slot, 'count'), 23, 'PDL scalar update writes through';
}

my $frame = 'x' x $tb->frame_bytes;
substr($frame, 0, 24) = $points;
substr($frame, 64, 1) = pack('C', 42);
substr($frame, 128, 4) = pack('l', 17);
is $tb->write($slot, $frame), length($frame), 'whole write includes padding';
is $tb->publish($slot, 1), 1, 'publish ends the claim for every field';
eval { $tb->get($slot, 'count') };
like $@, qr/not claimed or held/, 'get requires a claim or pin';
eval { $tb->ptr($slot, 'points') };
like $@, qr/not claimed or held/, 'field pointer requires a claim or pin';
my ($pin) = $tb->acquire_latest;
is $tb->read($pin), $frame, 'whole read includes padding';
is $tb->get($pin, 'count'), 17, 'pinned get decodes whole-frame write';
is $tb->ptr($pin, 'count'), $ptrs[2], 'pin addresses the published field';
eval { $tb->set($pin, 'count', 2) };
like $@, qr/not claimed/, 'pin does not allow setting a field';

SKIP: {
    skip 'built without PDL support', 3 unless Data::TripleBuffer::Shared::built_with_pdl();
    {
        my $view = $tb->as_pdl_alias($pin, 'points');
        is $view->at(1, 2), 6, 'pinned PDL alias sees the published field';
        ok $view->is_readonly, 'pinned alias carries the PDL read-only flag';
    }
    $tb->release($pin);
    eval { $tb->as_pdl_alias($slot, 'points') };
    like $@, qr/not claimed or held/, 'field alias requires a claim or pin';
    ($pin) = $tb->acquire_latest;
}
$tb->release($pin);
eval { $tb->set($slot, 'count', 9) };
like $@, qr/not claimed/, 'set rejects an unclaimed slot';

my $large = $class->new(undef, [pad => 'u8[4096]', count => 'u64']);
$slot = $large->writer_slot;
is $large->ptr($slot) % sysconf(_SC_PAGESIZE), 0, 'large layout frame is page-aligned';
is $large->ptr($slot, 'count') - $large->ptr($slot), 4096, 'field offset in a large frame';
$large->abort($slot);

my @types = qw(i8 i16 i32 i64 u8 u16 u32 u64 f32 f64);
my @values = (-128, -32768, -2147483648, -9223372036854775808,
    255, 65535, 4294967295, 18446744073709551615, 1.25, -2.5);
my $numbers = $class->new(undef, [map { ($_ => $_) } @types]);
$slot = $numbers->writer_slot;
$numbers->set($slot, $types[$_], $values[$_]) for 0 .. $#types;
is_deeply [map { $numbers->get($slot, $_) } @types], \@values, 'scalars round trip all numeric dtypes';
$numbers->set($slot, 'u8', 257);
$numbers->set($slot, 'i16', 65535);
is_deeply [$numbers->get($slot, 'u8'), $numbers->get($slot, 'i16')], [1, -1],
    'integers keep the low bits of the field width';
$numbers->abort($slot);

my $byte_name = "\xff" x 255;
my $named = $class->new(undef, [$byte_name => 'u8[1,2,1,1,1,1,1,1]']);
is_deeply [$named->fields], [$byte_name], '255-byte names can contain high bytes';
is_deeply [$named->shape($byte_name)], [1, 2, (1) x 6], 'eight dimensions accepted';
my @max_fields = map { ("field$_" => 'u8') } 1 .. 4096;
my $wide = $class->new(undef, \@max_fields);
is scalar(() = $wide->fields), 4096, '4096 fields accepted';

for my $case (
    [[], qr/name\/type pairs/, 'empty layout'],
    [[one => 'u8', 'two'], qr/name\/type pairs/, 'odd layout'],
    [[@max_fields, extra => 'u8'], qr/name\/type pairs/, 'too many fields'],
    [['' => 'u8'], qr/invalid field name/, 'empty name'],
    [[("a" x 256) => 'u8'], qr/invalid field name/, 'overlong name'],
    [["bad\0name" => 'u8'], qr/invalid field name/, 'embedded NUL'],
    [[one => 'i8', one => 'u8'], qr/duplicate field/, 'duplicate name'],
    [[one => 'str[4]'], qr/str\[N\] is not supported/, 'string type'],
    [[one => 'f16'], qr/invalid type/, 'unknown dtype'],
    [[one => 'u8[]'], qr/invalid type/, 'empty dimension list'],
    [[one => 'u8[0]'], qr/invalid type/, 'zero dimension'],
    [[one => 'u8[01]'], qr/invalid type/, 'leading zero'],
    [[one => 'u8[1, 2]'], qr/invalid type/, 'whitespace in dimensions'],
    [[one => 'u8[1,1,1,1,1,1,1,1,1]'], qr/invalid type/, 'too many dimensions'],
    [[one => 'f64[1099511627776]'], qr/size overflow/, 'overflowing geometry'],
) {
    eval { $class->new(undef, $case->[0]) };
    like $@, $case->[1], $case->[2];
}

done_testing;
