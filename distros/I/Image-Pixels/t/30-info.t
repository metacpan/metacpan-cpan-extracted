#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(info);

# info is held to t/data/images: 261 small files, a few dozen of them written
# by real tools and the rest made by an edit, and manifest.txt, which says
# what each must be read as. The labels were written from the contract and
# never from the reader. tools/image-corpus.pl made them all.

eval { alarm 900 };

# A second reading of the same rules, in Perl, written from the contract and
# not from the code under test.
my $judge = do './t/size-reference.pl'
    or die 'cannot load t/size-reference.pl: ' . ($@ || $!);

my $dir = 't/data/images';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# What info says, in a line: width, height, format and turning. Or that it
# says nothing.
sub seen {
    my ($bytes) = @_;
    my $about = info($bytes);
    return 'nothing' unless defined $about;
    return 'not a hash' unless ref $about eq 'HASH' && join(' ', sort keys %$about) eq 'format height turned width';
    return join ' ', @{$about}{qw(width height format turned)};
}

# What the reference says, in the same words. It names the kind a file looks
# like even where no size is read. info does not: it answers undef.
sub judged {
    my ($bytes) = @_;
    my $said = $judge->($bytes);
    return $said->{read} ? join(' ', @{$said}{qw(width height format orientation)}) : 'nothing';
}

# ---- the corpus --------------------------------------------------------- #

my (@files, %formats, %tally, %turned);
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $origin, $format, $read, $width, $height, $orientation, $rule) = split /\t/, $line;
        push @files, {
            name => $name, origin => $origin, format => $format, read => $read eq 'yes',
            want => $read eq 'yes' ? "$width $height $format $orientation" : 'nothing', rule => $rule,
        };
        $formats{$format}{ $read eq 'yes' ? 'read' : 'unread' }++;
        $tally{$origin}++;
        $turned{$orientation}++ if $read eq 'yes';
    }
    close $list;
}

is(scalar @files, 261, 'the corpus is there: 261 files');
{
    opendir my $handle, $dir or die "cannot read $dir: $!";
    my @there = sort grep { -f "$dir/$_" && $_ ne 'manifest.txt' } readdir $handle;
    closedir $handle;
    is_deeply(\@there, [ sort map { $_->{name} } @files ], 'and they are the files the list names, no more and no fewer');
}
for my $format (qw(png jpeg gif bmp webp)) {
    cmp_ok($formats{$format}{read} || 0, '>=', 3, "at least three $format files whose size is read");
    cmp_ok($formats{$format}{unread} || 0, '>=', 2, "and at least two it is not read from");
}
cmp_ok($formats{unknown}{unread} || 0, '>=', 2, 'and files that are no image at all');
cmp_ok($tally{tool} || 0, '>=', 25, 'a good part of it written by real tools');
is(join(' ', sort keys %turned), '0 1 2 3 4 5 6 7 8', 'every way a picture can say it is turned is among them, and not turned');

{
    my (@label, @size, @cut, @starved);
    my ($cuts, $asked) = (0, 0);
    for my $file (@files) {
        my $name  = $file->{name};
        my $bytes = slurp("$dir/$name");
        $file->{bytes} = $bytes;

        push @label, "$name: the reference says " . judged($bytes) if judged($bytes) ne $file->{want};
        push @size,  "$name: " . seen($bytes) if seen($bytes) ne $file->{want};

        # A file that stops anywhere is read as the reference reads what
        # there is of it: the size, once the bytes that hold it are all
        # there, and nothing before that.
        my $last = length $bytes;
        for my $kept (grep { $_ <= 400 || $_ % 97 == 0 } 0 .. $last - 1) {
            my $part = substr $bytes, 0, $kept;
            $cuts++;
            next if seen($part) eq judged($part);
            push @cut, "$name cut to $kept: " . seen($part);
            last;
        }

        # info makes room for nothing. With an allocator that gives nothing
        # it answers as it does with one that gives.
        Image::Pixels::_allocator_hook(0);
        my $without = seen($bytes);
        $asked += Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        push @starved, "$name: $without" if $without ne $file->{want};
    }
    is_deeply(\@label, [], 'the reference reads every file as its label says');
    is_deeply(\@size,  [], 'info gives the size, format and turning the label says of every file, or nothing where it says none is read');
    is_deeply(\@cut,   [], "every file cut short, at $cuts places in all, is read as the reference reads what is left of it");
    is_deeply(\@starved, [], 'with no memory to be had every file is read as it is with');
    is($asked, 0, 'since none is asked for');
}

# ---- only the beginning ---------------------------------------------------- #

{
    # The size of every kind but a JPEG is in its first 32 bytes, and what
    # follows them is not looked at: it may be anything.
    my (@short, @junk, $tried);
    for my $file (grep { $_->{read} && $_->{format} ne 'jpeg' } @files) {
        my $head = substr $file->{bytes}, 0, 32;
        $tried++;
        push @short, "$file->{name}: " . seen($head) if seen($head) ne $file->{want};
        push @junk, "$file->{name}: " . seen($head . "\xFF" x 1000) if seen($head . "\xFF" x 1000) ne $file->{want};
    }
    cmp_ok($tried, '>=', 60, "there are $tried files that are not JPEGs and have a size");
    is_deeply(\@short, [], 'each gives it from its first 32 bytes');
    is_deeply(\@junk,  [], 'and from those with anything at all after them');

    # A JPEG keeps its size behind whatever comes before its picture. Once
    # that has been read, what follows is not looked at either.
    my (@jpeg, $jpegs);
    for my $file (grep { $_->{read} && $_->{format} eq 'jpeg' } @files) {
        my $bytes = $file->{bytes};
        my $need  = length $bytes;
        $need-- while $need > 0 && seen(substr $bytes, 0, $need - 1) eq $file->{want};
        $jpegs++;
        push @jpeg, "$file->{name}: " . seen(substr($bytes, 0, $need) . "\x00" x 1000)
            if seen(substr($bytes, 0, $need) . "\x00" x 1000) ne $file->{want};
    }
    cmp_ok($jpegs, '>=', 60, "and $jpegs JPEGs that have one");
    is_deeply(\@jpeg, [], 'each gives it from as much as holds it, with anything at all after that');
}

# ---- a frame header a long way in ---------------------------------------- #

{
    my ($plain) = grep { $_->{read} && $_->{format} eq 'jpeg' && $_->{want} =~ / 0\z/ } @files;
    my $bytes   = $plain->{bytes};
    my $comment = "\xFF\xFE" . pack('n', 65535) . ('c' x 65533);
    my $far     = substr($bytes, 0, 2) . $comment x 5 . substr($bytes, 2);
    cmp_ok(length $far, '>', 5 * 65535, 'a JPEG with five full comment segments before its frame header');
    is(seen($far), $plain->{want}, 'is read all the same, 300 KiB in');
    is(judged($far), $plain->{want}, 'and the reference agrees');
    is(seen(substr $far, 0, 5 * 65537), 'nothing', 'the first 300 KiB of it alone say nothing: the size is behind them');

    my $filler = "\xFF\xE5\x00\x02" x 5000;
    my $many   = substr($bytes, 0, 2) . $filler . substr($bytes, 2);
    is(seen($many), $plain->{want}, 'and it is read behind five thousand empty segments');
    is(judged($many), $plain->{want}, 'as the reference reads it');

    # A great deal after the size costs nothing, since it is not read.
    my $heavy = $bytes . ("\0" x (32 * 1024 * 1024));
    is(seen($heavy), $plain->{want}, 'and with 32 MiB behind it');
}

# ---- every byte of a header, every value --------------------------------- #

{
    # The smallest file a tool wrote of each kind there is. A file cut down
    # to the least the reader needs is no use here: change a byte of it and
    # it is too short for whatever it has become. A BMP is two kinds by the
    # size of its header, and a WebP three by its first chunk.
    my (%picked, @differ, $read, $unread, $tried);
    for my $file (sort { length $a->{bytes} <=> length $b->{bytes} } grep { $_->{read} && $_->{origin} eq 'tool' } @files) {
        my $bytes = $file->{bytes};
        my $kind  = $file->{format} . ($file->{want} =~ / 0\z/ ? '' : ' turned');
        $kind .= unpack('V', substr $bytes, 14, 4) == 12 ? ' old' : ' new' if $file->{format} eq 'bmp';
        $kind .= ' ' . substr($bytes, 12, 4) if $file->{format} eq 'webp';
        next if $picked{$kind}++;
        my $span  = length $bytes < 200 ? length $bytes : 200;
        for my $at (0 .. $span - 1) {
            for my $value (0 .. 255) {
                my $changed = $bytes;
                substr($changed, $at, 1) = chr $value;
                my $ours = seen($changed);
                $tried++;
                $ours eq 'nothing' ? $unread++ : $read++;
                next if $ours eq judged($changed);
                push @differ, "$file->{name} byte $at set to $value: $ours";
                last;
            }
        }
    }
    is_deeply([ grep { !$picked{$_} } 'png', 'jpeg', 'jpeg turned', 'gif', 'bmp old', 'bmp new', 'webp VP8 ', 'webp VP8L', 'webp VP8X' ], [],
        'a file of each format: a turned JPEG, a BMP of each header, a WebP of each chunk');
    is_deeply(\@differ, [], "every one of their first 200 bytes set to every value, $tried in all, reads as the reference reads it");
    cmp_ok($read, '>', 10_000, "many of those still give a size ($read)");
    cmp_ok($unread, '>', 1_000, "and many do not ($unread), so both answers were tested");
}

# ---- by hand -------------------------------------------------------------- #

is(seen(''), 'nothing', 'no bytes at all are nothing with no size');
is(seen('no image'), 'nothing', 'nor is something that is no image');
is_deeply([ info('no image') ], [undef], 'and in a list that is one undef');

{
    my $png = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 16777216, 1);
    is(seen($png), '16777216 1 png 0', 'a side of 16777216 is the longest there is');
    substr($png, 16, 4) = pack 'N', 16777217;
    is(seen($png), 'nothing', 'and one more is not read');
    is(judged($png), 'nothing', 'as the reference has it');
    substr($png, 16, 8) = pack 'N N', 1, 0;
    is(seen($png), 'nothing', 'nor is a side of nothing');
    substr($png, 16, 8) = pack 'N N', 1, 1;
    is(seen($png), '1 1 png 0', 'though one by one is a picture');
}

{
    my $first  = info($files[0]{bytes});
    my $second = info($files[0]{bytes});
    isnt($first, $second, 'two askings are answered with two hashes');
    $first->{width} = 0;
    $first->{more}  = 1;
    is(seen($files[0]{bytes}), $files[0]{want}, 'and what is done to one is not done to the next');
    my @odd = grep { ref $_ || /\D/ } @{$second}{qw(width height turned)};
    is_deeply(\@odd, [], 'the sides and the turning are whole numbers');
    ok(!ref $second->{format} && !utf8::is_utf8($second->{format}), 'and the format is a plain word');
}

done_testing;
