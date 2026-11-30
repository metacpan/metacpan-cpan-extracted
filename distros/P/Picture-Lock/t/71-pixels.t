#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use Picture::Lock;
use Picture::Lock::Picker ();

# A picture as pixels, so that it can be drawn for a person to click on. The
# decoders are Image::Pixels', reached through the table it hands over when
# Picture::Lock loads, and their own tests are there, with the pictures they
# were written against: those were this dist's until the decoders moved, and
# four of them are kept here for the picker's tests. What is left to test
# here is what this dist must know of them. Its own name for them, _pixels,
# which is what the picker is handed, gives each of the four the pixels its
# line says, in this dist's own words for each answer. And no picture is
# ever drawn at another size than the one clicks are counted on.
plan skip_all => 'Image::Pixels handed over no decoders, and nothing here can be drawn without them'
    unless Picture::Lock::_pixels_here();

my $dir = 't/data/pixels';
my %message = Picture::Lock::_errors();
my ($not_one, $too_large) = @message{qw(PICLOCK_E_IMAGE PICLOCK_E_MEMORY)};

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# What a file is drawn as: its width, height and a digest of its pixels, or
# the words it was refused with.
sub drawn {
    my ($said, $w, $h, $rgba) = Picture::Lock::_pixels(@_);
    return $said if $said ne $message{PICLOCK_OK};
    return 'a picture with pixels of the wrong length' if length($rgba) != $w * $h * 4;
    return join ' ', $w, $h, Digest::SHA::sha256_hex($rgba);
}

# ---- the four that are kept ------------------------------------------------ #

my @kept;
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $kind, $verdict, $width, $height, $digest) = split / /, $line;
        push @kept, { name => $name, want => "$width $height $digest", bytes => slurp("$dir/$name") };
    }
}
is(scalar @kept, 4, 'four pictures are kept, and their list is here');
is(drawn($_->{bytes}), $_->{want}, "$_->{name} is handed to the picker at its size, with the pixels its line says") for @kept;
{
    opendir my $d, $dir or die "cannot read $dir: $!";
    my %named = map { $_->{name} => 1 } @kept;
    is(join(' ', grep { !/\A\.\.?\z/ && $_ ne 'manifest.txt' && !$named{$_} } readdir $d), '', 'and nothing is there that the list does not name');
}

# ---- each answer, in this dist's own words -------------------------------- #

{
    my ($scene) = grep { $_->{name} eq 'jpeg-444.jpg' } @kept;
    my ($w, $h) = split ' ', $scene->{want};
    is(drawn($scene->{bytes}, $w * $h), $scene->{want}, "a picture is drawn when its $w by $h pixels are the most allowed");
    is(drawn($scene->{bytes}, $w * $h - 1), $too_large, 'and is too large, in the words this dist has for that, when one fewer is');
    is(drawn($scene->{bytes}, 0), $too_large, 'and when none are');
    is_deeply([ Picture::Lock::_pixels($_->[1]) ], [$not_one], "$_->[0] is not a picture, in the words this dist has for that, and nothing of it comes back")
        for [ 'nothing', '' ], [ 'text', "a picture this is not\n" ], [ 'the list of the four', slurp("$dir/manifest.txt") ],
            [ 'a picture cut in half', substr($scene->{bytes}, 0, length($scene->{bytes}) / 2) ];
}

# ---- the pictures whose size is read ------------------------------------- #

# The corpus of the reader of sizes (t/data/images) holds files of every kind
# it reads, many of them made to be hard to measure. What is drawn of any of
# them is the size that reader gives, and a click is counted on that size.
# Three of them are drawn and have no size. Each has bytes that are no
# segment between two segments: the decoder steps over them, as the JPEG
# library does, and the reader of sizes stops there. Nothing is shown or
# clicked on by its pixels alone, so it is the reader of sizes that decides
# (t/72-picker.t asks for these three by name).
{
    my $images = 't/data/images';
    open my $list, '<', "$images/manifest.txt" or die "cannot read $images/manifest.txt: $!";
    my (%tally, @differ, @odd, @sizeless);
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read, $width, $height) = split /\t/, $line;
        my $got = drawn(slurp("$images/$name"));
        if ($got eq $not_one || $got eq $too_large) { $tally{ $read eq 'yes' ? 'measured and not drawn' : 'neither' }++; next }
        if ($got !~ /\A(\d+) (\d+) [0-9a-f]{64}\z/) { push @odd, "$name: $got"; next }
        my ($w, $h) = ($1, $2);
        if ($read ne 'yes') { $tally{'drawn and not measured'}++; push @sizeless, $name; next }
        $tally{'measured and drawn'}++;
        push @differ, "$name is ${w}x$h drawn and ${width}x$height measured" if $w != $width || $h != $height;
    }
    is("@odd", '', 'every file of that corpus is refused or drawn whole');
    is(join('; ', @differ), '', 'and every one that is drawn is the size the reader of sizes gives');
    cmp_ok($tally{'measured and drawn'} // 0, '>', 60, 'which is many of them: ' . join(', ', map { "$tally{$_} $_" } sort keys %tally));
    is(join(' ', sort @sizeless), 'jpeg-not-ff.jpg jpeg-second-soi.jpg jpeg-stuffed-zero.jpg',
        'three are drawn and have no size, and no other');
}

# ---- a click on a picture of each kind ------------------------------------- #

# The first picture of each of the five kinds in that corpus that is drawn
# and is not tiny is put before the picker, on a terminal that is not there.
# A press on the cell that shows a pixel, and then on the cell of the nearer
# view that shows it, is a click on that pixel: the size the picker lays the
# picture out by is the size its pixels came in from Image::Pixels.
{
    my $images = 't/data/images';
    my %of_kind;
    open my $list, '<', "$images/manifest.txt" or die "cannot read $images/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read, $width, $height) = split /\t/, $line;
        next if $read ne 'yes' || $of_kind{$format} || $width < 12 || $height < 12 || $width > 4000 || $height > 4000;
        $of_kind{$format} = [ $name, $width, $height ] if drawn(slurp("$images/$name")) =~ /\A$width $height /;
    }
    is(join(' ', sort keys %of_kind), 'bmp gif jpeg png webp', 'that corpus has a picture of each of the five kinds that is drawn');
    for my $kind (sort keys %of_kind) {
        my ($name, $w, $h) = @{ $of_kind{$kind} };
        my ($x, $y) = (int($w / 3), int($h / 2));
        my @whole = ($w, $h, 1, 80, 23);
        my @first = Picture::Lock::Picker::_cell($x, $y, @whole);
        my @nearer = (@whole, Picture::Lock::Picker::_press(@first, @whole), 0, 16);
        my @second = Picture::Lock::Picker::_cell($x, $y, @nearer);
        my $presses = [ map { ("\e[<0;" . ($first[0] + 1) . ';' . ($first[1] + 1) . 'M', "\e[<0;" . ($second[0] + 1) . ';' . ($second[1] + 1) . 'M') } 1 .. 4 ];
        my ($status, $why, $clicks) = Picture::Lock::Picker::_session(image_bytes => slurp("$images/$name"), script => $presses,
            cols => 80, rows => 24, radius => 0, count => 4);
        is(join(' ', $status, map { "$_->[0],$_->[1]" } @$clicks), join(' ', 0, ("$x,$y") x 4),
            "$name, a $kind of $w by $h: four clicks on the pixel $x,$y are that pixel");
    }
}

done_testing;
