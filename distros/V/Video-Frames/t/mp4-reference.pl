use 5.010;
use strict;
use warnings;

# An MP4 read a second time, in Perl, from the words of the contract: the
# boxes walked and each field found by its place.

package Mp4Reference;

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
    my ($ftyp, $moov, $mdat) = map { box($_, @top) } qw(ftyp moov mdat);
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

1;
