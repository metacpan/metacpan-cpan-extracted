#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use Image::Pixels qw(decode metadata metadata_file);

# What a file says beside its pixels, held to a list of what was put there.
#
# The files of t/data/meta each have an Exif block, a colour profile, a
# packet of XMP or text in them, some of them all four. The list beside
# them, manifest.txt, says what a reader must find in each, and what is in
# the list is what tools/meta-corpus.pl put in the file and what the
# programs from outside that read such things read back out of it. Nothing
# in it was ever asked of this module.
#
# metadata reads the bytes of a file and metadata_file a file. Each must find
# in every file what the list has for it, each thing byte for byte, and
# nothing that the list has not.

eval { alarm 300 };

my $dir = 't/data/meta';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub hexed { my ($bytes) = @_; return length $bytes ? unpack('H*', $bytes) : '-' }

# What is in a hash that is none of the names, or is not plain bytes, or is
# not the shape the answer has: a list of what is wrong with it.
sub misshapen {
    my ($meta) = @_;
    return 'not a hash' unless ref $meta eq 'HASH';
    my @wrong = map { "a name that is none of the four: $_" } grep { !/\A(?:exif|icc|xmp|text)\z/ } sort keys %$meta;
    for my $name (grep { exists $meta->{$_} } qw(exif icc xmp)) {
        my $bytes = $meta->{$name};
        push @wrong, "$name is not bytes" if !defined $bytes || ref $bytes || utf8::is_utf8($bytes);
        push @wrong, "$name is there and holds nothing" if defined $bytes && !ref $bytes && !length $bytes;
    }
    return @wrong unless exists $meta->{text};
    return (@wrong, 'text is not a list') unless ref $meta->{text} eq 'ARRAY';
    push @wrong, 'text is a list of nothing' unless @{ $meta->{text} };
    for my $piece (@{ $meta->{text} }) {
        push @wrong, 'a piece of text is not a hash' and next unless ref $piece eq 'HASH';
        push @wrong, map { "a piece of text has a name that is none of its four: $_" } grep { !/\A(?:keyword|text|language|translated)\z/ } sort keys %$piece;
        push @wrong, 'a piece of text has no keyword' unless defined $piece->{keyword} && length $piece->{keyword};
        push @wrong, 'a piece of text has no text' unless defined $piece->{text};
        push @wrong, map { "a piece of text has a $_ of nothing" } grep { exists $piece->{$_} && !length($piece->{$_} // '') } qw(language translated);
        push @wrong, map { "the $_ of a piece of text is not bytes" } grep { ref $piece->{$_} || utf8::is_utf8($piece->{$_} // '') } sort keys %$piece;
    }
    return @wrong;
}

# What a call gives, as the list writes it: a line for each thing found.
# Or undef, or what is wrong with the shape of it, or the words it croaked
# with.
sub said {
    my ($code, @given) = @_;
    my $meta;
    return "died: $@" unless eval { $meta = $code->(@given); 1 };
    return 'undef' unless defined $meta;
    my @wrong = misshapen($meta);
    return join '; ', @wrong if @wrong;
    my $lines = '';
    $lines .= "$_ " . length($meta->{$_}) . ' ' . Digest::SHA::sha256_hex($meta->{$_}) . "\n" for grep { exists $meta->{$_} } qw(exif icc xmp);
    $lines .= 'text ' . join(' ', map { hexed($_ // '') } @{$_}{qw(keyword text language translated)}) . "\n" for @{ $meta->{text} || [] };
    return $lines;
}

# ---- the list -----------------------------------------------------------------

my (@files, @odd);
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#~]/ || $line !~ /\S/;
        chomp $line;
        if ($line =~ /\A= (.+)\z/ && @files) {
            $files[-1]{holds} .= "$1\n";
            next;
        }
        my ($name, $kind, $origin, @more) = split ' ', $line;
        push @odd, $line and next if @more || !defined $origin || $origin !~ /\A(?:tool|crafted)\z/;
        push @files, { name => $name, kind => $kind, origin => $origin, holds => '' };
    }
    close $list;
}
is_deeply(\@odd, [], 'every line of the list is a file, its kind and where it came from, or a thing that file holds');
is(scalar @files, 41, 'forty-one files');
{
    my (%kinds, %origins, %things);
    for my $file (@files) {
        $kinds{ $file->{kind} }++;
        $origins{ $file->{origin} }++;
        $things{$_}++ for $file->{holds} =~ /^(\w+) /mg;
        $things{nothing}++ if $file->{holds} eq '';
    }
    is(join(' ', sort keys %kinds), 'gif jpeg png webp', 'of the four kinds that can say anything beside their pixels');
    cmp_ok($kinds{$_}, '>=', 4, "$kinds{$_} of them are $_") for sort keys %kinds;
    cmp_ok($origins{tool}, '>=', 9, "$origins{tool} were written by a program from outside");
    cmp_ok($things{$_} // 0, '>=', 8, "there are $things{$_} of the kind of thing called $_ among them") for qw(exif icc xmp text);
    cmp_ok($things{nothing} // 0, '>=', 8, "and $things{nothing} files in which nothing must be found");

    opendir my $all, $dir or die "cannot read $dir: $!";
    my @there = sort grep { !/\A\.\.?\z/ && $_ ne 'manifest.txt' } readdir $all;
    closedir $all;
    is_deeply(\@there, [ sort map { $_->{name} } @files ], 'the files that are here are the files of the list');
}

# ---- every file ----------------------------------------------------------------

for my $file (@files) {
    my ($name, $holds) = @$file{qw(name holds)};
    my $bytes = slurp("$dir/$name");
    my $what  = $holds eq '' ? 'nothing' : join ', ', map { my $n = () = $holds =~ /^$_ /mg; $n > 1 ? "$n of $_" : $n ? $_ : () } qw(exif icc xmp text);
    is(said(\&metadata, $bytes), $holds, "$name: what must be found in it is found, and no more: $what");
    is(said(\&metadata_file, "$dir/$name"), $holds, 'and in its file');
}

# ---- what the answer is ----------------------------------------------------------

{
    my $bytes = slurp("$dir/png-all.png");
    my $meta  = metadata($bytes);
    is(join(' ', sort keys %$meta), 'exif icc text xmp', 'a file that says all four gives a hash of four names');
    is(substr($meta->{exif}, 0, 4), "II\x2A\x00", 'its Exif block begins at the byte order mark');
    is(substr($meta->{icc}, 36, 4), 'acsp', 'its profile is a profile');
    like($meta->{xmp}, qr/\A<\?xpacket begin=.*<\?xpacket end="w"\?>\z/s, 'its packet is the packet from end to end');
    is_deeply($meta->{text}, [ { keyword => 'Comment', text => 'all four in one file' } ], 'and its text is a list of pieces, each its keyword and its text');

    my $again = metadata($bytes);
    isnt($again, $meta, 'asked again, it gives another hash');
    $again->{exif} = 'changed';
    push @{ $again->{text} }, 'more';
    is_deeply(metadata($bytes), $meta, 'and what is done to one is nothing to the next');

    is_deeply(metadata(slurp("$dir/png-text.png"))->{text}[3],
        { keyword => 'Comment', text => "\xE3\x81\x93\xE3\x82\x93\xE3\x81\xAB\xE3\x81\xA1\xE3\x81\xAF", language => 'ja', translated => "\xE3\x82\xB3\xE3\x83\xA1\xE3\x83\xB3\xE3\x83\x88" },
        'a piece of text that has a language and its keyword translated has those two as well');
    is(metadata(slurp("$dir/png-text.png"))->{text}[1]{text}, "caf\xC3\xA9 au lait, \xC2\xA9 nobody", 'and text that a PNG keeps as Latin-1 is given as the bytes of UTF-8');
}

# ---- what says nothing, and what is no picture --------------------------------------

{
    my @silent;
    for my $name (qw(smoke.png smoke.jpg smoke.gif smoke.bmp smoke.webp smoke-lossless.webp)) {
        my $path = "t/data/smoke/$name";
        next unless -f $path;
        push @silent, $name;
        is(said(\&metadata, slurp($path)), '', "smoke/$name says nothing beside its pixels: a hash with nothing in it");
    }
    cmp_ok(scalar @silent, '>=', 5, 'which was asked of a small picture of each of the five kinds, a BMP among them');
    is_deeply(metadata(slurp('t/data/smoke/smoke.bmp')), {}, 'a BMP has nowhere to say anything, and is a picture all the same');

    my @not = ('', 'x', 'not a picture', "\x89PNG\r\n\x1a", 'GIF8', "\xFF\xD8", 'RIFF....WEBX', "\0" x 100);
    is_deeply([ grep { said(\&metadata, $_) ne 'undef' } @not ], [], 'bytes that begin as none of the five kinds are undef: no bytes, words, and what only nearly begins as each');
    my @begun = ("\x89PNG\r\n\x1a\n", "\xFF\xD8\xFF", 'GIF89a', 'GIF87a', 'BM', "RIFF\0\0\0\0WEBP");
    is_deeply([ grep { said(\&metadata, $_) ne '' } @begun ], [], 'bytes that begin as one of them and then stop are a file of that kind which says nothing');
}

# ---- a file that is not drawn ---------------------------------------------------------

{
    # What is said beside the pixels is found whether or not there are
    # pixels to be drawn. Each of these is cut off before its picture.
    my @cut = (
        [ 'png-text.png', 'IDAT', 4 ],
        [ 'jpeg-all.jpg', "\xFF\xDB", 0 ],
        [ 'gif-comments.gif', ',', 0 ],
    );
    for my $case (@cut) {
        my ($name, $before, $back) = @$case;
        my $bytes = slurp("$dir/$name");
        my $at    = index($bytes, $before) - $back;
        cmp_ok($at, '>', 20, "$name has its picture after $at bytes") or next;
        my $head = substr $bytes, 0, $at;
        is(decode($head), undef, 'cut off there, it is no picture that is drawn');
        is(said(\&metadata, $head), said(\&metadata, $bytes), 'and says all that it said');
        isnt(said(\&metadata, $head), '', 'which was something');
    }
}

# ---- what it is asked with ---------------------------------------------------------------

{
    my $bytes = slurp("$dir/gif-comments.gif");
    my $long  = $bytes;
    utf8::upgrade($long);
    is(said(\&metadata, $long), said(\&metadata, $bytes), 'bytes held in the longer form are the same bytes');
    like(said(\&metadata, "$bytes\x{263A}"), qr/\Adied: Wide character /, 'a character above 255 is no byte');
    like(said(\&metadata, [$bytes]), qr/\Adied: a reference is not bytes at /, 'and a reference is not bytes');
    like(said(\&metadata_file, "$dir/no-such-file.gif"), qr/\Adied: cannot read \Q$dir\E\/no-such-file\.gif: /, 'a file that is not there is said not to be read, by its name');
    like(said(\&metadata_file, "$dir/gif-comments.gif\0.png"), qr/\Adied: cannot read a path with a zero byte in it at /, 'and a path with a zero byte in it names no file');
}

is(Image::Pixels::_allocator_live(), 0, 'and when all of it is done, nothing of this module\'s is still held');

done_testing;
