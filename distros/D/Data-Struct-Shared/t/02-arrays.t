use strict;
use warnings;
use POSIX qw(sysconf _SC_PAGESIZE);
use Test::More;
use Data::Struct::Shared;

my @type_value = (
    [i8 => -121], [i16 => -30001], [i32 => -2_000_000_001], [i64 => -9_000_000_001],
    [u8 => 252], [u16 => 65534], [u32 => 4_000_000_001], [u64 => 18446744073709551610],
    [f32 => 1.25], [f64 => -2.625],
);
my @layout = ((map { $_->[0] => $_->[0] . '[2,3]' } @type_value),
              bulk => 'f32[1024]', eight => 'i32[1,1,1,1,1,1,1,2]', only => 'u8');
my $s = Data::Struct::Shared->new(undef, \@layout);
is_deeply $s->layout, \@layout, 'layout preserves every array type and shape';
is_deeply $s->snapshot, { only => 0 }, 'array fields are omitted from snapshot';

for my $pair (@type_value) {
    my ($type, $value) = @$pair;
    is $s->dtype($type), $type, "base type for $type";
    is_deeply [$s->shape($type)], [2, 3], "row-major dimensions for $type";
    is $s->ptr($type) % 64, 0, "cache-line aligned $type array";
    is $s->get_at($type, 1, 2), 0, "zero-initialized $type element";
    $s->set_at($type, 1, 2, $value);
    is $s->get_at($type, 1, 2), $value, "indexed round trip for $type";
    is $s->get_at($type, 1, 1), 0, "adjacent $type element stays zero";
}
is $s->ptr('bulk') % sysconf(_SC_PAGESIZE), 0, '4096-byte array starts at a page boundary';
is unpack('Q', substr($s->get_bytes('u64'), 5 * 8)), $type_value[7][1], 'u64 bytes use native order';

my $gen = $s->generation;
$s->set_bytes('f32', pack('f*', 1 .. 6));
is $s->generation, $gen + 1, 'array bulk copy advances generation once';
is $s->get_at('f32', 1, 0), 4, 'native bytes use row-major element order';
my $copied = $s->get_bytes('f32');
substr($copied, 12, 4, pack('f', 99));
is $s->get_at('f32', 1, 0), 4, 'returned bytes are an independent copy';
is unpack('f', unpack('P4', pack('J', $s->ptr('f32') + 12))), 4, 'ptr exposes live native bytes';
$s->set_at('eight', (0) x 7, 1, 92);
is $s->get_at('eight', (0) x 7, 1), 92, 'eight-dimensional access';
is $s->generation, $gen + 2, 'indexed write advances generation once';

for my $case (
    [sub { $s->get_at('f32', 0) }, qr/expected 2 indices/],
    [sub { $s->set_at('f32', 0, 1) }, qr/expected 2 indices/],
    [sub { $s->get_at('f32', 2, 0) }, qr/out of range/],
    [sub { $s->get_at('f32', 0, 3) }, qr/out of range/],
    [sub { $s->get_at('f32', -1, 0) }, qr/invalid index/],
    [sub { $s->get_at('f32', 1.5, 0) }, qr/invalid index/],
    [sub { $s->get_at('f32', 0, '18446744073709551616') }, qr/invalid index/],
    [sub { $s->set_bytes('f32', 'too short') }, qr/expected 24 bytes/],
    [sub { $s->set_bytes('f32', 'x' x 25) }, qr/expected 24 bytes/],
    [sub { $s->ptr('only') }, qr/scalar field/],
    [sub { $s->shape('only') }, qr/scalar field/],
    [sub { $s->get_bytes('elsewhere') }, qr/unknown field/],
) {
    eval { $case->[0]->() };
    like $@, $case->[1], 'bad array argument croaks';
}
is $s->generation, $gen + 2, 'rejected array writes leave generation intact';

my $only_arrays = Data::Struct::Shared->new(undef, [x => 'u16[2]']);
is_deeply $only_arrays->snapshot, {}, 'array-only record has empty scalar snapshot';

done_testing;
