#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# A second reading of the same rules, in Perl, written from the contract and
# not from the code under test.
my $reference = do './t/picture-reference.pl'
    or die 'cannot load t/picture-reference.pl: ' . ($@ || $!);
my $judge = $reference->{image};
my $scratch = File::Temp::tempdir(CLEANUP => 1);

my $dir = 't/data/images';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# The hash of a picture is BLAKE2b with a personalisation of its own.
sub hashed {
    return Crypt::Symmetric::Primitives::BLAKE2b->new(personal => 'piclock image')->add($_[0])->digest;
}

# hash, width, height, format, orientation: as one string without the hash.
sub seen { join ' ', @_[1 .. 4] }

sub judged {
    my ($bytes) = @_;
    my $said = $judge->($bytes);
    return $said->{read}
        ? join ' ', @{$said}{qw(width height format orientation)}
        : "0 0 $said->{format} 0";
}

my $unread = qr/\Athe size of the image could not be read at /;

# ---- the corpus --------------------------------------------------------- #

my (@files, %formats, %tally);
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read, $width, $height, $orientation, $rule) = split /\t/, $line;
        push @files, {
            name => $name, origin => $origin, format => $format, read => $read eq 'yes',
            want => "$width $height $format $orientation", rule => $rule,
        };
        $formats{$format}{ $read eq 'yes' ? 'read' : 'unread' }++;
        $tally{$origin}++;
    }
    close $list;
}

cmp_ok(scalar @files, '>=', 80, 'the corpus is there');
for my $format (qw(png jpeg gif bmp webp)) {
    cmp_ok($formats{$format}{read} || 0, '>=', 3, "at least three $format files whose size is read");
    cmp_ok($formats{$format}{unread} || 0, '>=', 2, "and at least two it is not read from");
}
cmp_ok($formats{unknown}{unread} || 0, '>=', 2, 'and files that are no image at all');
cmp_ok($tally{tool} || 0, '>=', 25, 'a good part of it written by real tools');

{
    my (@label, @size, @hash, @croak, @file, @piece, @each);
    for my $file (@files) {
        my $name  = $file->{name};
        my $bytes = slurp("$dir/$name");
        my @whole = Picture::Lock::_image_chunks($bytes);

        push @label, "$name: the reference says " . judged($bytes) if judged($bytes) ne $file->{want};
        push @size,  "$name: " . seen(@whole) if seen(@whole) ne $file->{want};
        push @hash,  $name if $whole[0] ne hashed($bytes) || $whole[0] ne Picture::Lock::_image_hash($bytes);

        my @sized = eval { Picture::Lock::_image_size($bytes) };
        if ($file->{read}) {
            push @croak, "$name: refused" if "@sized" ne $file->{want};
        }
        else {
            push @croak, "$name: not refused" if @sized || $@ !~ $unread;
        }

        my @disk = Picture::Lock::_image_file("$dir/$name");
        push @file, $name if seen(@disk) ne seen(@whole) || $disk[0] ne $whole[0];

        my $last = length $bytes;
        for my $cut (grep { $_ <= 400 || $_ % 97 == 0 || $_ == $last } 0 .. $last) {
            my @two = Picture::Lock::_image_chunks(substr($bytes, 0, $cut), substr($bytes, $cut));
            next if seen(@two) eq seen(@whole) && $two[0] eq $whole[0];
            push @piece, "$name cut at $cut";
            last;
        }
        next if $last > 2500;
        my @bytewise = Picture::Lock::_image_chunks(split //, $bytes);
        push @each, $name if seen(@bytewise) ne seen(@whole) || $bytewise[0] ne $whole[0];
    }
    is_deeply(\@label, [], 'the reference reads every file as its label says');
    is_deeply(\@size,  [], 'every file gives the size, format and turning its label says, or is not read');
    is_deeply(\@hash,  [], 'the hash of every file is the personalised BLAKE2b of its bytes');
    is_deeply(\@croak, [], 'asked for a size alone, an unread file croaks and a read one does not');
    is_deeply(\@file,  [], 'every file read from disk is the file read from memory');
    is_deeply(\@piece, [], 'every file cut in two anywhere reads as it does whole');
    is_deeply(\@each,  [], 'and so does every small file fed a byte at a time');
}

# ---- a frame header a long way in ---------------------------------------- #

{
    my ($plain) = grep { $_->{read} && $_->{format} eq 'jpeg' && $_->{want} =~ / 0\z/ } @files;
    my $bytes   = slurp("$dir/$plain->{name}");
    my $comment = "\xFF\xFE" . pack('n', 65535) . ('c' x 65533);
    my $far     = substr($bytes, 0, 2) . $comment x 5 . substr($bytes, 2);
    cmp_ok(length $far, '>', 5 * 65535, 'a JPEG with five full comment segments before its frame header');
    is(seen(Picture::Lock::_image_chunks($far)), $plain->{want}, 'is read all the same, 300 KiB in');
    is(judged($far), $plain->{want}, 'and the reference agrees');
    my @pieces = unpack '(a65536)*', $far;
    is(seen(Picture::Lock::_image_chunks(@pieces)), $plain->{want}, 'and so it is in 64 KiB pieces');
    @pieces = unpack '(a4099)*', $far;
    is(seen(Picture::Lock::_image_chunks(@pieces)), $plain->{want}, 'and in pieces of an odd size');

    my $filler = "\xFF\xE5\x00\x02" x 5000;
    my $many   = substr($bytes, 0, 2) . $filler . substr($bytes, 2);
    is(seen(Picture::Lock::_image_chunks($many)), $plain->{want}, 'and behind five thousand empty segments');

    # From a file, where it is longer than the buffer it is read through,
    # and where one byte more than a whole number of buffers is the end.
    for my $case ([ 'far.jpg', $far ], [ 'three-and-one.bin', ('x' x (3 * 65536)) . 'y' ], [ 'two-exactly.bin', 'z' x (2 * 65536) ]) {
        my ($name, $whole) = @$case;
        open my $out, '>:raw', "$scratch/$name" or die "cannot write $scratch/$name: $!";
        print {$out} $whole;
        close $out or die "cannot write $scratch/$name: $!";
        my @disk   = Picture::Lock::_image_file("$scratch/$name");
        my @memory = Picture::Lock::_image_chunks($whole);
        is(seen(@disk), seen(@memory), "$name, " . length($whole) . ' bytes read from disk, is the size it is in memory');
        ok($disk[0] eq $memory[0] && $disk[0] eq hashed($whole), 'and its hash is the hash of every byte of it');
    }
}

# ---- every byte of a header, every value --------------------------------- #

{
    # The smallest file a tool wrote of each kind there is. A file cut down
    # to the least the reader needs is no use here: change a byte of it and
    # it is too short for whatever it has become. A BMP is two kinds by the
    # size of its header, and a WebP three by its first chunk.
    my (%picked, @differ, $read, $unread, $tried);
    for my $file (sort { -s "$dir/$a->{name}" <=> -s "$dir/$b->{name}" } grep { $_->{read} && $_->{origin} eq 'tool' } @files) {
        my $bytes = slurp("$dir/$file->{name}");
        my $kind  = $file->{format} . ($file->{want} =~ / 0\z/ ? '' : ' turned');
        $kind .= unpack('V', substr $bytes, 14, 4) == 12 ? ' old' : ' new' if $file->{format} eq 'bmp';
        $kind .= ' ' . substr($bytes, 12, 4) if $file->{format} eq 'webp';
        next if $picked{$kind}++;
        my $span  = length $bytes < 200 ? length $bytes : 200;
        for my $at (0 .. $span - 1) {
            for my $value (0 .. 255) {
                my $changed = $bytes;
                substr($changed, $at, 1) = chr $value;
                my $ours = seen(Picture::Lock::_image_chunks($changed));
                $tried++;
                $ours =~ /\A0 0 / ? $unread++ : $read++;
                next if $ours eq judged($changed);
                push @differ, "$file->{name} byte $at set to $value: $ours";
                last;
            }
        }
    }
    is_deeply([ grep { !$picked{$_} } 'png', 'jpeg', 'jpeg turned', 'gif', 'bmp old', 'bmp new', 'webp VP8 ', 'webp VP8L', 'webp VP8X' ], [],
        'a file of each format: a turned JPEG, a BMP of each header, a WebP of each chunk');
    is_deeply(\@differ, [], "every one of their first 200 bytes set to every value reads as the reference reads it");
    cmp_ok($read, '>', 10_000, "many of those still give a size ($read)");
    cmp_ok($unread, '>', 1_000, "and many do not ($unread), so both answers were tested");
}

# ---- by hand -------------------------------------------------------------- #

is(seen(Picture::Lock::_image_chunks()), '0 0 unknown 0', 'no bytes at all are an unknown thing with no size');
is(seen(Picture::Lock::_image_chunks('', '', '')), '0 0 unknown 0', 'and so are three empty pieces');
is(unpack('H*', Picture::Lock::_image_hash('')), unpack('H*', hashed('')), 'which still has a hash');
isnt(unpack('H*', Picture::Lock::_image_hash('abc')), unpack('H*', Crypt::Symmetric::Primitives::blake2b('abc')),
    'the hash of a picture is not the hash a checksum tool prints for it');
is(unpack('H*', Picture::Lock::_image_hash('abc')),
    '1ae3dc2486aa19468914a7698868675ccd89c06196acbc31456a407a99bc05d1f50c8cb951986e949133695eb757a16919c5f9b17b60e0fd1cf5a283bbcbd9da',
    'it is BLAKE2b personalised for a picture, as another library works it out');
is(length Picture::Lock::_image_hash('abc'), 64, 'a hash is 64 bytes');

{
    # The hash is of every byte: one byte changed anywhere is another hash,
    # in the header and after it alike.
    my ($small) = sort { -s "$dir/$a->{name}" <=> -s "$dir/$b->{name}" } grep { $_->{read} && $_->{format} eq 'png' && $_->{origin} eq 'tool' } @files;
    my $bytes = slurp("$dir/$small->{name}");
    my %hashes = (Picture::Lock::_image_hash($bytes) => 1);
    for my $at (0 .. length($bytes) - 1) {
        my $changed = $bytes;
        substr($changed, $at, 1) = chr(ord(substr $bytes, $at, 1) ^ 1);
        $hashes{ Picture::Lock::_image_hash($changed) }++;
    }
    is(scalar keys %hashes, 1 + length $bytes, "one bit changed in any of the " . length($bytes) . " bytes of $small->{name} is another hash each time");
}
ok(!utf8::is_utf8(Picture::Lock::_image_hash('abc')), 'of bytes');

{
    my $png = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 16777216, 1);
    is(seen(Picture::Lock::_image_chunks($png)), '16777216 1 png 0', 'a side of 16777216 is the longest there is');
    substr($png, 16, 4) = pack 'N', 16777217;
    is(seen(Picture::Lock::_image_chunks($png)), '0 0 png 0', 'and one more is not read');
    is(judged($png), '0 0 png 0', 'as the reference has it');
}

my @refusals = (
    [ sub { Picture::Lock::_image_size('no image') },        $unread,                         'the size of something that is no image' ],
    [ sub { Picture::Lock::_image_size('') },                $unread,                         'the size of nothing' ],
    [ sub { Picture::Lock::_image_size("\x{263a}") },        qr/\AWide character/,            'a wide character where an image should be' ],
    [ sub { Picture::Lock::_image_hash("\x{263a}") },        qr/\AWide character/,            'a wide character to hash' ],
    [ sub { Picture::Lock::_image_file("$dir/no-such-file") }, qr/\Acannot read \Q$dir\E\/no-such-file: /, 'a file that is not there' ],
    [ sub { Picture::Lock::_image_file("$dir/a\0b") },       qr/\Acannot read a path with a zero byte in it/, 'a path with a zero byte in it' ],
);
for my $case (@refusals) {
    my ($code, $pattern, $name) = @$case;
    my $lived = eval { $code->(); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

# ---- what is not a file --------------------------------------------------- #

# A picture is a file with an end. A directory has no bytes, a device may
# have none or may never run out, and a pipe that nobody writes to would hold
# the call for ever. An alarm stands by in case one of them is opened after
# all: the test then fails, where it would have hung. The alarm is left to
# end the test itself. A handler written here would be run only when the call
# came back, and it is there for the call that does not.
{
    my $got = eval { Picture::Lock::_image_file($scratch); 1 } ? 'read' : $@;
    like($got, qr/\Acannot read \Q$scratch\E: /, 'a directory is not read');
  SKIP: {
        skip 'no /dev/zero here, or no way to tell a device from a file', 1
            unless -c '/dev/zero' && Picture::Lock::_image_tells_files();
        local $SIG{ALRM} = 'DEFAULT';
        alarm 20;
        my $endless = eval { Picture::Lock::_image_file('/dev/zero'); 1 } ? 'read' : $@;
        alarm 0;
        like($endless, qr/\Acannot read \/dev\/zero: /, 'a device with no end is not read');
    }
  SKIP: {
        my $pipe = "$scratch/pipe";
        skip 'no named pipes here, or no way to tell one from a file', 1
            unless Picture::Lock::_image_tells_files() && eval { require POSIX; POSIX::mkfifo($pipe, 0600) } && -p $pipe;
        local $SIG{ALRM} = 'DEFAULT';
        alarm 20;
        my $waited = eval { Picture::Lock::_image_file($pipe); 1 } ? 'read' : $@;
        alarm 0;
        like($waited, qr/\Acannot read \Q$pipe\E: /, 'a pipe that nobody writes to is not waited for');
    }

    Picture::Lock::_allocator_hook(0);
    my $none = eval { Picture::Lock::_image_file("$dir/$files[0]{name}"); 1 } ? 'read' : $@;
    my $live = Picture::Lock::_allocator_live();
    Picture::Lock::_allocator_restore();
    like($none, qr/\Aout of memory at /, 'with no memory for its buffer a file is not read');
    is($live, 0, 'and nothing is left allocated');
    is(seen(Picture::Lock::_image_file("$dir/$files[0]{name}")), $files[0]{want}, 'the same file is read when there is');
}

done_testing;
