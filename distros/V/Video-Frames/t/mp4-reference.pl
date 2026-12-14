use 5.010;
use strict;
use warnings;

# An MP4 read a second time, in Perl, from the words of the contract: the
# boxes walked and each field found by its place.

package Mp4Reference;

# Eight bytes at a place, as a whole number. A perl whose whole numbers
# are four bytes has no template for it, and there a number is exact up
# to 2**53.
my $eight = eval { my $packed = pack 'Q>', 1; 1 };
sub u64 {
    my ($bytes, $at) = @_;
    my $part = substr $bytes, $at, 8;
    return undef unless defined $part && length $part == 8;
    return unpack 'Q>', $part if $eight;
    my ($high, $low) = unpack 'N N', $part;
    return $high * 2**32 + $low;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    return scalar <$in>;
}

# The boxes that fill a run of bytes: a list of [name, body, place of the
# box in the whole].
sub boxes {
    my ($bytes, $base) = @_;
    my (@found, $at);
    $base //= 0;
    $at = 0;
    while ($at + 8 <= length $bytes) {
        my ($length, $name) = unpack 'N a4', substr $bytes, $at, 8;
        my $head = 8;
        if ($length == 1) {
            my ($high, $low) = unpack 'N N', substr $bytes, $at + 8, 8;
            $length = $high * 4294967296 + $low;
            $head = 16;
        } elsif ($length == 0) {
            $length = length($bytes) - $at;
        }
        die "a box of $length bytes at $at" if $length < $head || $at + $length > length $bytes;
        push @found, [ $name, substr($bytes, $at + $head, $length - $head), $base + $at, $length, $head ];
        $at += $length;
    }
    die 'bytes after the last box' if $at != length $bytes;
    return @found;
}

sub box {
    my ($name, @in) = @_;
    my ($found) = grep { $_->[0] eq $name } @in;
    return $found;
}

# A file as the contract describes it, every field by name.
sub read_file {
    my ($path) = @_;
    my $bytes = slurp($path);
    my @top = boxes($bytes);
    my %f = (top => [ map { $_->[0] } @top ], length => length $bytes);
    my ($ftyp, $moov) = map { box($_, @top) } qw(ftyp moov);
    # The frames are in the last mdat: one of titles may lie before it.
    my $mdat = (grep { $_->[0] eq 'mdat' } @top)[-1];
    @f{qw(brand version brands)} = unpack 'a4 N a*', $ftyp->[1];
    $f{moov_ends} = $moov->[2] + $moov->[3];
    $f{mdat_at}   = $mdat->[2];
    $f{mdat_length} = $mdat->[3];
    my @moov = boxes($moov->[1]);
    $f{moov} = [ map { $_->[0] } @moov ];
    my $mvhd = box('mvhd', @moov)->[1];
    @f{qw(mvhd_version_flags mvhd_made mvhd_changed timescale duration rate volume)} = unpack 'N N N N N N n', $mvhd;
    $f{matrix} = [ unpack 'N9', substr $mvhd, 36, 36 ];
    $f{next_track} = unpack 'N', substr $mvhd, 96, 4;
    my @trak = boxes(box('trak', @moov)->[1]);
    $f{trak} = [ map { $_->[0] } @trak ];
    my $tkhd = box('tkhd', @trak)->[1];
    @f{qw(tkhd_version_flags tkhd_made tkhd_changed track)} = unpack 'N N N N', $tkhd;
    $f{tkhd_duration} = unpack 'N', substr $tkhd, 20, 4;
    @f{qw(shown_width shown_height)} = map { $_ / 65536 } unpack 'N N', substr $tkhd, 76, 8;
    my @mdia = boxes(box('mdia', @trak)->[1]);
    $f{mdia} = [ map { $_->[0] } @mdia ];
    my $mdhd = box('mdhd', @mdia)->[1];
    @f{qw(mdhd_version_flags mdhd_made mdhd_changed media_timescale media_duration language)} = unpack 'N N N N N n', $mdhd;
    my $hdlr = box('hdlr', @mdia)->[1];
    $f{handler} = substr $hdlr, 8, 4;
    $f{handler_name} = substr $hdlr, 24;
    my @minf = boxes(box('minf', @mdia)->[1]);
    $f{minf} = [ map { $_->[0] } @minf ];
    $f{vmhd_flags} = unpack 'N', box('vmhd', @minf)->[1];
    my ($dref) = boxes(box('dinf', @minf)->[1]);
    my ($url) = boxes(substr $dref->[1], 8);
    @f{qw(dref_count url url_flags)} = (unpack('N', substr $dref->[1], 4, 4), $url->[0], unpack 'N', $url->[1]);
    my @stbl = boxes(box('stbl', @minf)->[1]);
    $f{stbl} = [ map { $_->[0] } @stbl ];
    my $stsd = box('stsd', @stbl)->[1];
    $f{stsd_count} = unpack 'N', substr $stsd, 4, 4;
    my ($entry) = boxes(substr $stsd, 8);
    $f{entry} = $entry->[0];
    my $e = $entry->[1];
    @f{qw(data_reference width height horizontal vertical)} = unpack 'x6 n x16 n n N N', $e;
    @f{qw(frame_count compressor depth)} = unpack 'n a32 n', substr $e, 40, 36;
    my @inside = boxes(substr $e, 78);
    $f{entry_holds} = [ map { $_->[0] } @inside ];
    my $avcc = box('avcC', @inside)->[1];
    @f{qw(avcc_version profile compatibility level length_bytes sps_count)} = unpack 'C6', $avcc;
    $f{length_bytes} = ($f{length_bytes} & 3) + 1;
    $f{sps_count} &= 31;
    my $sps_len = unpack 'n', substr $avcc, 6, 2;
    $f{sps} = substr $avcc, 8, $sps_len;
    $f{pps_count} = ord substr $avcc, 8 + $sps_len, 1;
    $f{pps} = substr $avcc, 11 + $sps_len, unpack 'n', substr $avcc, 9 + $sps_len, 2;
    @f{qw(colour_kind primaries transfer matrix_coefficients full_range)} = unpack 'a4 n n n C', box('colr', @inside)->[1];
    $f{pasp} = [ unpack 'N N', box('pasp', @inside)->[1] ];
    $f{stts} = [ unpack 'N*', substr box('stts', @stbl)->[1], 4 ];
    $f{stsc} = [ unpack 'N*', substr box('stsc', @stbl)->[1], 4 ];
    my $stsz = box('stsz', @stbl)->[1];
    @f{qw(one_size count)} = unpack 'N N', substr $stsz, 4, 8;
    $f{sizes} = [ unpack 'N*', substr $stsz, 12 ];
    $f{stco} = [ unpack 'N*', substr box('stco', @stbl)->[1], 4 ];
    # Frame n begins at the one chunk's place plus the lengths before it.
    my $at = $f{stco}[1];
    for my $size (@{ $f{sizes} }) {
        push @{ $f{places} }, $at;
        push @{ $f{frames} }, substr $bytes, $at, $size;
        $at += $size;
    }
    $f{frames_end} = $at;
    return \%f;
}

# The items of a list of tags: each its code, its values as [kind, four
# bytes that are nought, bytes], and for an own name its space and name.
sub ilst_items {
    my ($ilst) = @_;
    my @items;
    for my $box (boxes($ilst)) {
        my ($code, $body) = @$box;
        my (@data, $mean, $name);
        for my $in (boxes($body)) {
            if ($in->[0] eq 'data') {
                my ($type, $locale) = unpack 'N N', $in->[1];
                push @data, [ $type, $locale, substr $in->[1], 8 ];
            } elsif ($in->[0] eq 'mean') {
                $mean = substr $in->[1], 4;
            } elsif ($in->[0] eq 'name') {
                $name = substr $in->[1], 4;
            } else {
                die "a box of $in->[0] in a tag";
            }
        }
        push @items, { code => $code, data => \@data, mean => $mean, name => $name };
    }
    return @items;
}

# What a file says beside its frames, by the words of the contract: the
# boxes at the top, those of moov and of udta, and the list of tags.
sub meta {
    my ($path) = @_;
    my $bytes = slurp($path);
    my @top = boxes($bytes);
    my @moov = boxes(box('moov', @top)->[1]);
    my %m = (top => [ map { $_->[0] } @top ], moov => [ map { $_->[0] } @moov ]);
    # A uuid box at the top is its 16 bytes and what follows them.
    for my $uuid (grep { $_->[0] eq 'uuid' } @top) {
        push @{ $m{uuid} }, [ unpack('H*', substr $uuid->[1], 0, 16), substr($uuid->[1], 16), $uuid->[2] ];
    }
    if (my $meta = box('meta', @moov)) {
        # The meta of keys begins at once with its first box.
        $m{keys_bare} = substr($meta->[1], 4, 4) eq 'hdlr' ? 1 : 0;
        my @meta = boxes($meta->[1]);
        $m{keys_meta} = [ map { $_->[0] } @meta ];
        $m{keys_hdlr} = box('hdlr', @meta)->[1];
        my $keys = box('keys', @meta)->[1];
        @m{qw(keys_flags keys_count)} = unpack 'N N', $keys;
        $m{keys} = [ map { [ $_->[0], $_->[1] ] } boxes(substr $keys, 8) ];
        # A value is named by a number, and is otherwise as a tag is.
        $m{key_values} = [ map { [ unpack('N', $_->{code}), @{ $_->{data}[0] } ] } ilst_items(box('ilst', @meta)->[1]) ];
    }
    if (my $udta = box('udta', @moov)) {
        my @udta = boxes($udta->[1]);
        $m{udta} = [ map { $_->[0] } @udta ];
        if (my $meta = box('meta', @udta)) {
            $m{meta_version_flags} = unpack 'N', $meta->[1];
            my @meta = boxes(substr $meta->[1], 4);
            $m{meta} = [ map { $_->[0] } @meta ];
            $m{hdlr} = box('hdlr', @meta)->[1];
            $m{items} = [ ilst_items(box('ilst', @meta)->[1]) ];
        }
    }
    return \%m;
}

# The fields of the header a list may set, read at either version of the
# three boxes that hold times: by the contract, B11 to B15.
sub head {
    my ($path) = @_;
    my @top = boxes(slurp($path));
    my @moov = boxes(box('moov', @top)->[1]);
    my %h;
    my $mvhd = box('mvhd', @moov)->[1];
    $h{mvhd_version} = ord $mvhd;
    @h{qw(mvhd_made mvhd_changed timescale duration)} = $h{mvhd_version} ? (u64($mvhd, 4), u64($mvhd, 12), unpack('N', substr $mvhd, 20, 4), u64($mvhd, 24)) : unpack('x4 N N N N', $mvhd);
    $h{mvhd_length} = length $mvhd;
    $h{next_track} = unpack 'N', substr $mvhd, -4;
    my @traks = grep { $_->[0] eq 'trak' } @moov;
    $h{tracks} = scalar @traks;
    my @trak = boxes($traks[0][1]);
    $h{trak} = [ map { $_->[0] } @trak ];
    my $tkhd = box('tkhd', @trak)->[1];
    $h{tkhd_version} = ord $tkhd;
    $h{tkhd_flags} = unpack('N', $tkhd) & 0xFFFFFF;
    @h{qw(tkhd_made tkhd_changed track tkhd_duration)} = $h{tkhd_version} ? (u64($tkhd, 4), u64($tkhd, 12), unpack('N', substr $tkhd, 20, 4), u64($tkhd, 28)) : unpack('x4 N N N x4 N', $tkhd);
    my $rest = substr $tkhd, $h{tkhd_version} ? 52 : 40;
    $h{matrix} = [ unpack 'N9', $rest ];
    @h{qw(shown_width shown_height)} = map { $_ / 65536 } unpack 'N N', substr $rest, 36, 8;
    $h{tkhd_length} = length $tkhd;
    my @mdia = boxes(box('mdia', @trak)->[1]);
    my $mdhd = box('mdhd', @mdia)->[1];
    $h{mdhd_version} = ord $mdhd;
    @h{qw(mdhd_made mdhd_changed media_timescale media_duration language)} = $h{mdhd_version} ? (u64($mdhd, 4), u64($mdhd, 12), unpack('N', substr $mdhd, 20, 4), u64($mdhd, 24), unpack('n', substr $mdhd, 32, 2)) : unpack('x4 N N N N n', $mdhd);
    $h{mdhd_length} = length $mdhd;
    $h{language_letters} = join '', map { chr(0x60 + (($h{language} >> $_) & 31)) } 10, 5, 0;
    my $hdlr = box('hdlr', @mdia)->[1];
    $h{handler} = substr $hdlr, 8, 4;
    $h{handler_name} = substr $hdlr, 24;
    return \%h;
}

# The chapters of a file in both forms, by the contract, B18 to B21: the
# list in udta, the box by which the video names their track, and that
# track with every title it holds.
sub chapters {
    my ($path) = @_;
    my $bytes = slurp($path);
    my @top = boxes($bytes);
    my @moov = boxes(box('moov', @top)->[1]);
    my %c = (top => [ map { $_->[0] } @top ], moov => [ map { $_->[0] } @moov ]);
    $c{next_track} = unpack 'N', substr box('mvhd', @moov)->[1], -4;
    my @mdat = grep { $_->[0] eq 'mdat' } @top;
    $c{text_mdat} = [ $mdat[0][2], $mdat[0][3] ] if @mdat > 1;
    my @traks = grep { $_->[0] eq 'trak' } @moov;
    my @video = boxes($traks[0][1]);
    $c{video} = [ map { $_->[0] } @video ];
    if (my $tref = box('tref', @video)) {
        my ($chap) = boxes($tref->[1]);
        $c{tref} = [ $chap->[0], unpack 'N*', $chap->[1] ];
    }
    if (my $udta = box('udta', @moov)) {
        $c{udta} = [ map { $_->[0] } boxes($udta->[1]) ];
        if (my $chpl = box('chpl', boxes($udta->[1]))) {
            my ($version_flags, $reserved, $count) = unpack 'N N C', $chpl->[1];
            my ($at, @list) = (9);
            for (1 .. $count) {
                my ($high, $low, $len) = unpack 'N N C', substr $chpl->[1], $at, 9;
                push @list, [ $high * 4294967296 + $low, substr $chpl->[1], $at + 9, $len ];
                $at += 9 + $len;
            }
            $c{chpl} = { version_flags => $version_flags, reserved => $reserved, count => $count, list => \@list, left => length($chpl->[1]) - $at };
        }
    }
    if (@traks > 1) {
        my @t = boxes($traks[1][1]);
        my %t = (trak => [ map { $_->[0] } @t ]);
        my $tkhd = box('tkhd', @t)->[1];
        my $wide = ord $tkhd;
        $t{flags} = unpack('N', $tkhd) & 0xFFFFFF;
        @t{qw(made changed id duration)} = $wide ? (u64($tkhd, 4), u64($tkhd, 12), unpack('N', substr $tkhd, 20, 4), u64($tkhd, 28)) : unpack('x4 N N N x4 N', $tkhd);
        @t{qw(width height)} = unpack 'N N', substr $tkhd, -8;
        my @mdia = boxes(box('mdia', @t)->[1]);
        $t{mdia} = [ map { $_->[0] } @mdia ];
        my $mdhd = box('mdhd', @mdia)->[1];
        @t{qw(timescale media_duration language)} = $wide ? (unpack('N', substr $mdhd, 20, 4), u64($mdhd, 24), unpack('n', substr $mdhd, 32, 2)) : unpack('x12 N N n', $mdhd);
        my $hdlr = box('hdlr', @mdia)->[1];
        @t{qw(handler handler_name)} = (substr($hdlr, 8, 4), substr $hdlr, 24);
        my @minf = boxes(box('minf', @mdia)->[1]);
        $t{minf} = [ map { $_->[0] } @minf ];
        $t{gmhd} = [ map { [ $_->[0], $_->[1] ] } boxes(box('gmhd', @minf)->[1]) ];
        my @stbl = boxes(box('stbl', @minf)->[1]);
        $t{stbl} = [ map { $_->[0] } @stbl ];
        my $stsd = box('stsd', @stbl)->[1];
        my ($entry) = boxes(substr $stsd, 8);
        @t{qw(stsd_count entry entry_bytes)} = (unpack('N', substr $stsd, 4, 4), $entry->[0], $entry->[1]);
        $t{stts} = [ unpack 'N*', substr box('stts', @stbl)->[1], 4 ];
        $t{stsc} = [ unpack 'N*', substr box('stsc', @stbl)->[1], 4 ];
        my $stsz = box('stsz', @stbl)->[1];
        @t{qw(one_size count)} = unpack 'N N', substr $stsz, 4, 8;
        $t{sizes} = [ unpack 'N*', substr $stsz, 12 ];
        $t{stco} = [ unpack 'N*', substr box('stco', @stbl)->[1], 4 ];
        my $at = $t{stco}[1];
        for my $size (@{ $t{sizes} }) {
            my $sample = substr $bytes, $at, $size;
            my $len = unpack 'n', $sample;
            push @{ $t{titles} }, [ substr($sample, 2, $len), substr $sample, 2 + $len ];
            $at += $size;
        }
        $t{text_ends} = $at;
        $c{track} = \%t;
    }
    return \%c;
}

1;
