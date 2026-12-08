#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(decode decode_file info metadata metadata_file exif);

# Three things in this dist read what a file says beside its pixels, and
# they must not tell a caller three stories.
#
# decode gives it with the pixels, under meta. metadata gives it with no
# pixel drawn. They are one walk of the file, reached by two doors, and over
# every file of the four lists, wherever decode draws, what it gives under
# meta is what metadata gives. And each of them reads a file as it reads the
# file's bytes.
#
# info gives one thing of it, how a JPEG says it is to be turned, and reads
# that by lines of its own, a byte at a time as the file goes by. exif reads
# the same thing out of the block that metadata finds. Over the 261 files
# the size reader is held to, whenever info has an answer for a JPEG, the
# way exif gives is the way info gives.
#
# One difference is known and is held here to the file it is known for. info
# stops at the picture, and metadata walks the whole file. So an Exif block
# that lies after the frame header is found by metadata and is not looked at
# by info.

eval { alarm 600 };

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# An answer as one string, whatever is in it: a hash by its names in their
# order, a list by its things in theirs, and bytes as they are spelt in hex.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

my $too_many = qr/\Amore pixels than were allowed, or no memory for them at /;

# The files of a list: every line of it that names a file that is here.
sub listed {
    my ($set) = @_;
    my $dir = "t/data/$set";
    my @names;
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#=~]/ || $line !~ /\S/;
        my ($name) = split /\s/, $line;
        push @names, $name if -f "$dir/$name";
    }
    close $list;
    return map { { set => $set, name => $_, path => "$dir/$_" } } @names;
}

my @files = map { listed($_) } qw(pictures pixels images meta);
my %sets;
$sets{ $_->{set} }++ for @files;
is_deeply(\%sets, { pictures => 213, pixels => 183, images => 261, meta => 41 }, 'the files of the four lists: 213, 183, 261 and 41');

# ---- decode and metadata ---------------------------------------------------------

my (@apart, @file_apart, @no_meta, @died, %count);
for my $file (@files) {
    my $what  = "$file->{set}/$file->{name}";
    my $bytes = slurp($file->{path});

    my ($alone, $alone_file, $picture, $picture_file);
    push @died, "$what: metadata died: $@" and next unless eval { $alone = metadata($bytes); $alone_file = metadata_file($file->{path}); 1 };
    push @file_apart, "$what: metadata" if flat($alone) ne flat($alone_file);
    $count{ defined $alone ? %$alone ? 'something said' : 'nothing said' : 'no file of a picture' }++;

    my $lived = eval { $picture = decode($bytes); 1 };
    push @died, "$what: decode died: $@" if !$lived && $@ !~ $too_many;
    next unless $lived;
    push @died, "$what: decode_file died: $@" and next unless eval { $picture_file = decode_file($file->{path}); 1 };
    push @file_apart, "$what: decode" if flat($picture) ne flat($picture_file);

    # What is not drawn has no meta, there being no hash for it to be in.
    # It may be a file of a picture all the same, and say something.
    if (!defined $picture) {
        $count{'said by what is not drawn'}++ if $alone && %$alone;
        next;
    }
    $count{drawn}++;
    push @no_meta, $what and next unless ref $picture->{meta} eq 'HASH';
    push @apart, $what if flat($picture->{meta}) ne flat($alone);
    $count{'drawn, and something said'}++ if %{ $picture->{meta} };
}

is_deeply(\@died, [], 'nothing is said of any of them but an answer, undef, and that there are too many pixels');
is_deeply(\@no_meta, [], "each of the $count{drawn} pictures that decode draws has a hash under meta");
is_deeply(\@apart, [], 'which is what metadata gives for the same bytes');
is_deeply(\@file_apart, [], 'and each of the two reads a file as it reads the bytes of the file');
cmp_ok($count{drawn}, '>=', 500, 'which were most of them');
cmp_ok($count{'drawn, and something said'}, '>=', 60, "$count{'drawn, and something said'} of the pictures that are drawn say something beside their pixels");
cmp_ok($count{'said by what is not drawn'} // 0, '>=', 5, "and $count{'said by what is not drawn'} files that are not drawn say something, which metadata finds and decode has nowhere to put");
cmp_ok($count{'no file of a picture'} // 0, '>=', 2, "$count{'no file of a picture'} are no file of a picture, to either");

# ---- info and exif ------------------------------------------------------------------

{
    my (@differ, @elsewhere, %turned, $asked);
    for my $file (grep { $_->{set} eq 'images' } @files) {
        my $bytes = slurp($file->{path});
        my $about = info($bytes) or next;
        my $meta  = metadata($bytes) or next;
        my $tags  = exif($meta->{exif});
        my $way   = $tags && $tags->{orientation} ? $tags->{orientation} : 0;
        if ($about->{format} ne 'jpeg') {
            # A PNG and a WebP have a place for an Exif block, and info does
            # not look in it: how they are turned is asked of exif.
            push @elsewhere, "$file->{name} $way" if $way;
            next;
        }
        $asked++;
        $turned{$way}++;
        push @differ, "$file->{name}: info says $about->{turned}, exif says $way" if $way != $about->{turned};
    }
    cmp_ok($asked, '>=', 90, "info has an answer for $asked JPEGs of the list");
    is_deeply(\@differ, [ 'jpeg-exif-after-frame.jpg: info says 0, exif says 6' ],
        'and for every one of them exif gives the way it is turned that info gives, but for the one whose Exif block lies after its frame header');
    is(join(' ', sort keys %turned), '0 1 2 3 4 5 6 7 8', 'every way a picture can say it is turned is among them, and not turned');
    cmp_ok($turned{0}, '>=', 30, "$turned{0} of them say nothing of it, many of them with a block that is wrong in one way, which both read as saying nothing");
    is_deeply([ sort @elsewhere ], [ 'png-exif.png 6', 'webp-exif.webp 6' ],
        'a PNG and a WebP of the list say how they are turned in an Exif block, which exif reads and info does not look for');
}

done_testing;
