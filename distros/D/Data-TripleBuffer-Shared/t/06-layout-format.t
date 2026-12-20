use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/frames";
my $layout = [positions => 'f32[3,2]', colour => 'u8[4]', count => 'i32'];
my $writer = $class->new($path, $layout, slots => 5, keep => 2, mode => 0640);
is((stat $path)[2] & 0777, 0640, 'layout file uses the requested mode');
my $slot = $writer->writer_slot;
my $base = $writer->ptr($slot);
my @offsets = map { $writer->ptr($slot, $_) - $base } $writer->fields;
my $points = pack('f*', 1 .. 6);
$writer->set($slot, 'positions', $points);
$writer->set($slot, 'colour', pack('C*', 10, 20, 30, 255));
$writer->set($slot, 'count', 3);
$writer->publish($slot, 12);

open my $fh, '+<:raw', $path or die "open $path: $!";
my @reopened = (
    ['fd', $class->new_from_fd(fileno $fh)],
    ['path with stored geometry', $class->new($path, undef, notify => 1)],
    ['path with matching layout', $class->new($path, $layout, slots => 5, keep => 2)],
);
for my $entry (@reopened) {
    my ($label, $tb) = @$entry;
    is_deeply [$tb->fields], [qw(positions colour count)], "$label field names";
    is_deeply $tb->layout, $layout, "$label layout";
    is_deeply [$tb->slots, $tb->keep, $tb->frame_bytes], [5, 2, 132], "$label geometry";
    my ($pin, $seq, $ts) = $tb->acquire_latest;
    is_deeply [$pin, $seq, $ts], [$slot, 1, 12], "$label publication";
    my $frame = $tb->ptr($pin);
    is_deeply [map { $tb->ptr($pin, $_) - $frame } $tb->fields], \@offsets, "$label field offsets";
    is $tb->get($pin, 'positions'), $points, "$label field bytes";
    $tb->release($pin);
}

eval { $class->new($path, [positions => 'f32[2,3]', @$layout[2 .. 5]], slots => 5, keep => 2) };
like $@, qr/geometry mismatch/, 'same byte size with different shape is rejected';
eval { $class->new($path, [@$layout[2 .. 5], @$layout[0 .. 1]], slots => 5, keep => 2) };
like $@, qr/geometry mismatch/, 'field order must match';
eval { $class->new($path, 'u8', [132], slots => 5, keep => 2) };
like $@, qr/geometry mismatch/, 'single dtype cannot match a layout frame';
eval { $class->new($path, undef, keep => 1) };
like $@, qr/geometry mismatch/, 'explicit keep must match stored value';
eval { $class->new("$dir/absent", undef) };
like $@, qr/open/, 'attach requires an existing path';
ok !-e "$dir/absent", 'attach does not create an empty file';
my $default_path = "$dir/default";
my $default = $class->new($default_path, $layout);
is_deeply $class->new($default_path, $layout)->layout, $default->layout,
    'same layout reopens a file created with default options';

my $mem = $class->new_memfd(undef, $layout, slots => 4, keep => 2, notify => 1);
my $attached = $class->new_from_fd($mem->memfd);
is_deeply $attached->layout, $layout, 'memfd attachment restores the layout';
my $memslot = $mem->writer_slot;
$mem->set($memslot, 'count', 21);
$mem->eventfd;
$mem->publish($memslot, 1);
is $mem->eventfd_consume, 1, 'layout memfd publish notifies';
my ($mempin) = $attached->acquire_latest;
is $attached->get($mempin, 'count'), 21, 'memfd attachment reads a field from the original mapping';
$attached->release($mempin);

my $old_path = "$dir/single";
my $single = $class->new($old_path, 'i32', [2], slots => 4, keep => 2);
my $old_slot = $single->writer_slot;
my $old_bytes = pack('l*', 4, -5);
$single->write($old_slot, $old_bytes);
$single->publish($old_slot, 1);
open my $old_fh, '+<:raw', $old_path or die "open $old_path: $!";
my $old_image = image($old_fh);
is length $old_image, 17920, 'version 1 file size matches release 0.01';
is substr($old_image, 0, 96), pack('L<6Q<9', 0x46425554, 1, 3, 1, 4, 2, 2, (0) x 7, 17920),
    'single dtype writes the release 0.01 version 1 header';
is substr($old_image, 144, 112), "\0" x 112, 'version 1 leaves the 0.01 reserved bytes zero';
is_deeply [unpack 'Q<d<', substr($old_image, 256 + 16 * $old_slot, 16)], [1, 1],
    'version 1 frame record at the 0.01 offset';
is substr($old_image, 17664 + 64 * $old_slot, 8), $old_bytes, 'version 1 payload at the 0.01 offset';
for my $old ($class->new($old_path, undef), $class->new_from_fd(fileno $old_fh)) {
    is_deeply [$old->dtype, $old->shape, $old->slots, $old->keep], ['i32', 2, 4, 2],
        'version 1 geometry restored';
    is $old->layout, undef, 'single dtype has no layout';
    is_deeply [$old->fields], [], 'single dtype has no fields';
    my ($pin) = $old->acquire_latest;
    is $old->read($pin), $old_bytes, 'version 1 payload is readable';
    $old->release($pin);
}

my $image = image($fh);
my $version = unpack('L<', substr($image, 4, 4));
is $version, 2, 'layout frames write version 2';

my $table = 256 + 16 * (64 + 1024);
my $entry = 344;
my $patch_path = "$dir/patched";
for my $case (
    [$table + $entry + 64, pack('Q<', 0), qr/invalid field offset/, 'overlapping field'],
    [$table + $entry + 64, pack('Q<', 192), qr/invalid field offset/, 'offset past frame'],
    [$table + 72, pack('Q<', 25), qr/invalid field offset or size/, 'incorrect field byte count'],
    [$table, pack('Q<', 2**63), qr/shape or frame size overflow/, 'huge dimension'],
    [$table + 339, pack('C', 255), qr/invalid field descriptor/, 'invalid field dimension count'],
    [$table + 338, pack('C', 255), qr/invalid field descriptor/, 'invalid dtype'],
    [$table + 80, "\0", qr/invalid field descriptor/, 'invalid name'],
    [$table + $entry + 80, 'positions' . "\0" x 247 . pack('S<', 9),
        qr/duplicate field/, 'duplicate name'],
    [144, pack('Q<', 133), qr/invalid triple buffer size/, 'incorrect frame size'],
    [152, pack('L<', 4097), qr/invalid field table size/, 'excessive field count'],
) {
    my ($offset, $bytes, $error, $label) = @$case;
    my $bad = $image;
    substr($bad, $offset, length($bytes)) = $bytes;
    my $patched = write_image($patch_path, $bad);
    eval { $class->new_from_fd(fileno $patched) };
    like $@, $error, "$label rejected on fd attach";
    eval { $class->new($patch_path, undef) };
    like $@, $error, "$label rejected on path attach";
}

my $truncated = substr $image, 0, $table + 2 * $entry + 1;
substr($truncated, 88, 8) = pack('Q<', length $truncated);
my $patched = write_image($patch_path, $truncated);
eval { $class->new_from_fd(fileno $patched) };
like $@, qr/invalid field table size/, 'table extending past mapping rejected';
CORE::close($patched) or die "close: $!";

my $partial_path = "$dir/partial";
my $partial = $image;
substr($partial, 0, 4) = pack('L<', 0);
substr($partial, $table, $entry) = "\xff" x $entry;
my $partial_fh = write_image($partial_path, $partial);
eval { $class->new($partial_path, undef) };
like $@, qr/layout required to initialize/, 'zero magic requires geometry for recovery';
my $recovered = $class->new($partial_path, $layout, slots => 5, keep => 2);
is $recovered->seq, 0, 'zero-magic layout is reinitialized';
my $recovery_attach = $class->new_from_fd(fileno $partial_fh);
is_deeply $recovery_attach->layout, $layout, 'recovery replaced the incomplete field table';

sysseek($fh, $table, 0) == $table or die "seek table: $!";
my $trash = "\xff" x ($entry * 3);
syswrite($fh, $trash) == length($trash) or die "overwrite table: $!";
eval { $class->new_from_fd(fileno $fh) };
like $@, qr/invalid field descriptor/, 'future attach rejects the overwritten table';
sysseek($fh, 144, 0) == 144 or die "seek layout metadata: $!";
syswrite($fh, "\xff" x 12) == 12 or die "overwrite layout metadata: $!";
my $cached = $reopened[0][1];
is_deeply $cached->layout, $layout, 'attached layout is cached';
is $cached->frame_bytes, 132, 'attached frame byte count is cached';
my ($pin) = $cached->acquire_latest;
is $cached->get($pin, 'positions'), $points, 'field byte length is cached';
is $cached->ptr($pin, 'count') - $cached->ptr($pin), $offsets[2], 'field offset is cached';
is $cached->get($pin, 'count'), 3, 'field dtype is cached';
$cached->release($pin);
open my $ro, '<:raw', $partial_path or die "open read-only: $!";
eval { $class->new_from_fd(fileno $ro) };
like $@, qr/mmap/, 'layout attachment still requires a writable descriptor';

done_testing;

sub image {
    my ($in) = @_;
    local $/;
    return scalar <$in>;
}

sub write_image {
    my ($name, $contents) = @_;
    open my $out, '+>:raw', $name or die "open $name: $!";
    syswrite($out, $contents) == length($contents) or die "write $name: $!";
    return $out;
}
