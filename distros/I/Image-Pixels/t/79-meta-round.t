#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(decode decode_file encode info metadata exif exif_turned);

# What a picture says beside its pixels, carried from one file to another.
#
# decode gives what a file says with its pixels, and encode writes what a
# picture says with its pixels, so a picture that is read and then written
# says in its new file what it said in its old one, whatever of that the new
# kind can hold. Here every file of t/data/meta is read and written as each
# of the five kinds, and what is read back out of each is held to what went
# in, less what that kind has nowhere for. What each kind holds is set down
# again here, in this test's own words, and not asked of the module.
#
# t/78-meta-write.t takes the files apart to see where each thing was put.
# Here they are only read back, by the reader that t/32-meta.t holds to what
# programs from outside read.

eval { alarm 600 };

my $dir = 't/data/meta';

# An answer as one string, whatever is in it.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

# What is said, shortly, for the name of a test.
sub shortly {
    my ($meta) = @_;
    return join(', ', (grep { exists $meta->{$_} } qw(exif icc xmp)), ($meta->{text} ? @{ $meta->{text} } . ' of text' : ())) || 'nothing';
}

# ---- what each kind holds -------------------------------------------------------

# What a file of a kind says, of what a picture said. A PNG holds all of it.
# A JPEG holds an Exif block and a packet that each fit one segment, a
# profile, and the text that is a comment, as its words alone. A GIF holds a
# profile, a packet, and the comments. A WebP holds all but text. A BMP holds
# nothing.
sub held {
    my ($kind, $meta) = @_;
    my %held;
    my @comments = map { { keyword => 'Comment', text => $_->{text} } } grep { $_->{keyword} eq 'Comment' } @{ $meta->{text} || [] };
    if ($kind eq 'png') {
        %held = %$meta;
    } elsif ($kind eq 'jpeg') {
        $held{exif} = $meta->{exif} if exists $meta->{exif} && length $meta->{exif} <= 65527;
        $held{xmp}  = $meta->{xmp}  if exists $meta->{xmp}  && length $meta->{xmp} <= 65504;
        $held{icc}  = $meta->{icc}  if exists $meta->{icc};
        $held{text} = \@comments if @comments;
    } elsif ($kind eq 'gif') {
        $held{$_}   = $meta->{$_} for grep { exists $meta->{$_} } qw(icc xmp);
        $held{text} = \@comments if @comments;
    } elsif ($kind eq 'webp') {
        $held{$_} = $meta->{$_} for grep { exists $meta->{$_} } qw(exif icc xmp);
    }
    return \%held;
}

my @KINDS = qw(png jpeg gif webp bmp);
my %KEEPS = map { $_ => 1 } qw(png webp bmp);    # the kinds that keep every pixel

my @names;
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#=~]/ || $line !~ /\S/;
        push @names, (split ' ', $line)[0];
    }
    close $list;
}
is(scalar @names, 41, 'forty-one files');

# ---- every file, as every kind ------------------------------------------------------

my (%tried, %lost, @undrawn);
for my $name (@names) {
    my $picture = decode_file("$dir/$name");
    push @undrawn, $name and next unless $picture;
    my $said = $picture->{meta};
    my (@wrong, @pixels, @again);
    for my $kind (@KINDS) {
        my $file = encode($picture, format => $kind);
        my $back = decode($file);
        my $want = held($kind, $said);
        $tried{"$picture->{format} to $kind"}++;
        $lost{$kind}++ if flat($want) ne flat($said);
        push @wrong, "as a $kind it says " . shortly($back->{meta}) . ' where it should say ' . shortly($want) if flat($back->{meta}) ne flat($want);
        push @pixels, $kind if $KEEPS{$kind} && $back->{rgba} ne $picture->{rgba};
        # Written again, from what was read back, it says the same. Where
        # the kind keeps every pixel, it is the same file to the byte.
        my $second = encode($back, format => $kind);
        push @again, "$kind: said again" if flat(decode($second)->{meta}) ne flat($back->{meta});
        push @again, "$kind: other bytes" if $KEEPS{$kind} && $second ne $file;
    }
    is_deeply(\@wrong, [], "$name, which says " . shortly($said) . ', says in each of the five kinds what that kind holds of it');
    is_deeply(\@pixels, [], 'with its pixels kept by the three kinds that keep pixels');
    is_deeply(\@again, [], 'and read back and written again, each says the same again');
}
is_deeply(\@undrawn, [], 'every one of them is a picture that is drawn');
is(scalar(keys %tried), 20, 'a JPEG, a PNG, a GIF and a WebP were each written as all five kinds');
cmp_ok($lost{$_} // 0, '>=', 5, "a $_ had nowhere for something that $lost{$_} of them said") for qw(gif webp bmp);
cmp_ok($lost{jpeg} // 0, '>=', 1, "a JPEG had nowhere for something that $lost{jpeg} of them said: text that is no comment");
is($lost{png} // 0, 0, 'and a PNG had somewhere for all of it');

{
    # And the fifth kind to be read: a BMP says nothing, so what is written
    # from one is its pixels alone.
    my $picture = decode_file('t/data/smoke/smoke.bmp');
    is_deeply($picture->{meta}, {}, 'a BMP says nothing');
    my @other = grep { encode($picture, format => $_) ne encode({ %$picture, meta => undef }, format => $_) } @KINDS;
    is_deeply(\@other, [], 'and is written as each of the five kinds as its pixels alone: twenty-five ways from one kind to another in all');
}

# ---- what a caller does with it ---------------------------------------------------------

{
    my $picture = decode_file("$dir/png-all.png");
    my $said    = $picture->{meta};
    is(shortly($said), 'exif, icc, xmp, 1 of text', 'a picture that says all four');

    is_deeply(decode(encode($picture, format => 'png', meta => {}))->{meta}, {}, 'written with nothing named in the place of what it says, it says nothing');
    is_deeply(decode(encode({ %$picture, meta => {} }, format => 'png'))->{meta}, {}, 'and so it does with what it says taken out of it');
    delete local $picture->{meta}{icc};
    is(shortly(decode(encode($picture, format => 'png'))->{meta}), 'exif, xmp, 1 of text', 'with one thing taken out of what it says, it says the rest');
}
{
    my $picture = decode_file("$dir/png-all.png");
    my $other   = { text => [ { keyword => 'Title', text => 'another thing entirely' } ] };
    is_deeply(decode(encode($picture, format => 'png', meta => $other))->{meta}, $other,
        'what is named is all that is written: it is in the place of what the picture says, and is not added to it');
    is_deeply(decode(encode($picture, format => 'png', meta => { %{ $picture->{meta} }, %$other }))->{meta}{text}, $other->{text},
        'a caller who wants both makes one hash of the two');
    push @{ $picture->{meta}{text} }, { keyword => 'Software', text => 'this test' };
    is_deeply([ map { $_->{keyword} } @{ decode(encode($picture, format => 'png'))->{meta}{text} } ], [ 'Comment', 'Software' ], 'and text added to what a picture says is written after what was there');
    is_deeply(decode(encode($picture, format => 'jpeg'))->{meta}{text}, [ { keyword => 'Comment', text => 'all four in one file' } ],
        'of which a JPEG has the comment, and no word of the rest');
}

{
    # Text that a kind files differently comes back as that kind files it.
    my $picture = decode_file("$dir/png-text.png");
    my ($hello) = grep { $_->{keyword} eq 'Comment' } @{ $picture->{meta}{text} };
    is_deeply($hello, { keyword => 'Comment', text => "\xE3\x81\x93\xE3\x82\x93\xE3\x81\xAB\xE3\x81\xA1\xE3\x81\xAF", language => 'ja', translated => "\xE3\x82\xB3\xE3\x83\xA1\xE3\x83\xB3\xE3\x83\x88" },
        'a comment in a PNG with its language and its keyword translated');
    for my $kind (qw(jpeg gif)) {
        is_deeply(decode(encode($picture, format => $kind))->{meta}{text}, [ { keyword => 'Comment', text => $hello->{text} } ],
            "in a $kind it is its words, which are the same bytes, and the other five pieces of text, filed under other keywords, are not there");
    }
    my $latin = { width => 1, height => 1, rgba => "\1\2\3\xFF", meta => { text => [ { text => "caf\xE9" } ] } };
    is(decode(encode($latin, format => 'jpeg'))->{meta}{text}[0]{text}, "caf\xE9", 'a comment that is not UTF-8 is kept as it is by a JPEG, which does not say what its letters are');
    is(decode(encode($latin, format => 'gif'))->{meta}{text}[0]{text}, "caf\xE9", 'and by a GIF');
    is(decode(encode($latin, format => 'png'))->{meta}{text}[0]{text}, "caf\xC3\xA9", 'and comes back out of a PNG, which took it for Latin-1, as UTF-8');
}

# ---- a picture that is turned -----------------------------------------------------------

{
    # The pixels are never turned. A caller who turns them has then to say
    # so, or the file that is written says to turn them again.
    my $picture = decode_file("$dir/jpeg-exif.jpg");
    is(info(encode($picture, format => 'jpeg'))->{turned}, 6, 'a JPEG that says it is turned 6 says so again when it is read and written');
    my $before = exif($picture->{meta}{exif});
    $picture->{meta}{exif} = exif_turned($picture->{meta}{exif}, 1);
    my $jpeg = encode($picture, format => 'jpeg');
    is(info($jpeg)->{turned}, 1, 'and says 1 once the caller has written that into its Exif block');
    my $after = exif(metadata($jpeg)->{exif});
    is(delete $after->{orientation}, 1, 'which exif reads out of the new file as well');
    delete $before->{orientation};
    is_deeply($after, $before, 'with everything else the block said: when it was taken, where, and with what');
    is(exif(metadata(encode($picture, format => 'png'))->{exif})->{orientation}, 1, 'and a PNG written from it says the same');
    is(exif(metadata(encode($picture, format => 'webp'))->{exif})->{orientation}, 1, 'and a WebP');
}

done_testing;
