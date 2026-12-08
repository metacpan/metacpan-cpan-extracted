#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(decode decode_file info);

# Two things in this dist decide what kind of file some bytes are. info reads
# how they begin and then their size. decode reads how they begin and sends
# them to a decoder. They are two pieces of code, and a caller who asks info
# first and decode second must not be told of one kind and given another.
#
# So, over both sets of files, 213 that the decoders are held to and 261 that
# the size reader is held to: the kind info names is the kind the list gives,
# the kind decode draws is the kind the list gives, and wherever both answer
# they give the same width and height.
#
# One difference is known and is held here to the files it is known for. A
# JPEG with something between two of its segments that is no segment is
# stepped over by decode, as the common JPEG library steps over it, and stops
# info, which reads no size from it.

eval { alarm 600 };

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my $too_many = qr/\Amore pixels than were allowed, or no memory for them at /;

# A picture as one string, whatever is in it: a hash by its names in their
# order, a list by its things in theirs, and bytes as they are spelt in hex.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

my @files;
{
    my $dir = 't/data/pictures';
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^#/;
        chomp $line;
        my ($name, $kind, $verdict) = split / /, $line;
        push @files, { set => 'pictures', name => $name, path => "$dir/$name", kind => $kind,
                       drawn => $verdict eq 'drawn' ? 1 : 0, sized => undef };
    }
    close $list;
}
{
    my $dir = 't/data/images';
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read) = split /\t/, $line;
        push @files, { set => 'images', name => $name, path => "$dir/$name", kind => $format,
                       drawn => undef, sized => $read eq 'yes' ? 1 : 0 };
    }
    close $list;
}
is(scalar(grep { $_->{set} eq 'pictures' } @files), 213, 'the 213 pictures the decoders are held to');
is(scalar(grep { $_->{set} eq 'images' } @files), 261, 'and the 261 files the size reader is held to');

my (@info_kind, @decode_kind, @size, @file, @unsized, @undrawn, @other, @no_image);
my (%count, @drawn_unsized, @sized_refused);
for my $file (@files) {
    my $what  = "$file->{set}/$file->{name}";
    my $bytes = slurp($file->{path});
    my $about = info($bytes);
    my ($got, $from_file);
    my $lived = eval { $got = decode($bytes); 1 };
    my $why   = $@;
    my $same  = eval { $from_file = decode_file($file->{path}); 1 };
    my $file_why = $@;

    # What is no kind of image at all is nothing to either of them.
    if ($file->{kind} eq 'unknown') {
        push @no_image, $what if $about || $got || !$lived;
        $count{'no image'}++;
        next;
    }

    # The kind each of them names is the kind the list gives.
    push @info_kind, "$what: info says $about->{format}, the list says $file->{kind}" if $about && $about->{format} ne $file->{kind};
    push @decode_kind, "$what: decode drew a $got->{format}, the list says $file->{kind}" if $got && $got->{format} ne $file->{kind};

    # The lists say which answers there must be.
    push @unsized, "$what: info " . ($about ? 'answers' : 'says nothing') if defined $file->{sized} && !!$about != !!$file->{sized};
    push @undrawn, "$what: decode " . ($got ? 'draws' : 'does not') if defined $file->{drawn} && !!$got != !!$file->{drawn};

    # Nothing is said but pixels, undef, and the words for too many pixels.
    push @other, "$what: decode died: $why" if !$lived && $why !~ $too_many;

    # The file is read as its bytes are.
    if ($lived) {
        push @file, "$what: its file is not read as its bytes are"
            unless $same && (defined $got ? ref $from_file eq 'HASH' && flat($from_file) eq flat($got) : !defined $from_file);
    } else {
        push @file, "$what: its file died otherwise: $file_why" unless !$same && $file_why =~ $too_many;
    }

    # Where both answer, they answer alike.
    if ($about && $got) {
        $count{both}++;
        push @size, "$what: info says $about->{width} by $about->{height}, decode drew $got->{width} by $got->{height}"
            if "$about->{width} $about->{height}" ne "$got->{width} $got->{height}";
    } elsif ($about) {
        $count{'a size and no pixels'}++;
        push @sized_refused, $what;
    } elsif ($got) {
        $count{'pixels and no size'}++;
        push @drawn_unsized, $what;
    } else {
        $count{neither}++;
    }
    $count{'too many pixels'}++ if !$lived;
}

is_deeply(\@info_kind, [], 'the kind info names is the kind the list gives, for every file it tells of');
is_deeply(\@decode_kind, [], 'the kind decode draws is the kind the list gives, for every file it draws');
is_deeply(\@unsized, [], 'info tells of every file the size reader\'s list says has a size, and of no other of them');
is_deeply(\@undrawn, [], 'decode draws every picture the decoders\' list says is drawn, and no other of them');
is_deeply(\@other, [], 'decode says nothing of any of them but pixels, undef, and that there are too many pixels');
is_deeply(\@file, [], 'and every one of them read from its file is what it is read from its bytes');
is_deeply(\@no_image, [], 'what the list calls no image at all is nothing to either');
is_deeply(\@size, [], "wherever both answer, $count{both} files, they give the same width and height");

cmp_ok($count{both}, '>=', 280, 'which is most of them');
cmp_ok($count{'no image'}, '>=', 2, "$count{'no image'} are no image");
cmp_ok($count{neither}, '>=', 50, "$count{neither} are told of by neither");
cmp_ok($count{'too many pixels'}, '>=', 5, "$count{'too many pixels'} claim more pixels than are allowed when no number is given, and are refused for that");

# info reads less than decode does, so it tells of files that decode will
# not draw. All eight pictures that the decoders refuse have a size.
cmp_ok(scalar @sized_refused, '>=', 60, scalar(@sized_refused) . ' have a size and are not drawn: info reads only how a file begins');
is(scalar(grep { m{\Apictures/} } @sized_refused), 8, 'the eight pictures no decoder draws are among them, each with its size');

# And the one way round that it is the other.
is_deeply([ sort @drawn_unsized ], [ sort map { "images/$_" } qw(jpeg-not-ff.jpg jpeg-second-soi.jpg jpeg-stuffed-zero.jpg) ],
    'three files are drawn that info reads no size from, and they are the three known: JPEGs with what is no segment between their segments');

done_testing;
