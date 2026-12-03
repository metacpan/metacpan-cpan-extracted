package Image::Privacy::ByteSanitizer;

use 5.014;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA qw(sha256_hex);

our $VERSION = '1.00';

# Precompute IEEE 802.3 CRC-32 lookup table for ISO/IEC 15948 PNG chunk verification
my @CRC32_TABLE = map {
    my $c = $_;
    for (1 .. 8) {
        $c = ($c & 1) ? (0xEDB88320 ^ ($c >> 1)) : ($c >> 1);
    }
    $c;
} (0 .. 255);

sub crc32_ieee {
    my ($data) = @_;
    my $crc = 0xFFFFFFFF;
    for my $b (unpack('C*', $data)) {
        $crc = $CRC32_TABLE[($crc ^ $b) & 0xFF] ^ ($crc >> 8);
    }
    return ($crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

sub new {
    my ($class, %opts) = @_;
    return bless {
        preserve_icc => $opts{preserve_icc} // 1,
    }, $class;
}

sub detect_format {
    my ($self, $bytes) = @_;
    return 'UNKNOWN' unless defined $bytes && length($bytes) >= 12;
    return 'JPEG' if substr($bytes, 0, 2) eq "\xFF\xD8";
    return 'PNG'  if substr($bytes, 0, 8) eq "\x89PNG\x0D\x0A\x1A\x0A";
    return 'WEBP' if substr($bytes, 0, 4) eq 'RIFF' && substr($bytes, 8, 4) eq 'WEBP';
    return 'UNKNOWN';
}

sub inspect_bytes {
    my ($self, $bytes) = @_;
    croak "Image byte buffer required" unless defined $bytes;
    my $fmt = $self->detect_format($bytes);
    croak "Unsupported image container format '$fmt' (expected JPEG, PNG, or WEBP)"
        if $fmt eq 'UNKNOWN';

    if ($fmt eq 'JPEG') { return _inspect_jpeg($bytes); }
    if ($fmt eq 'PNG')  { return _inspect_png($bytes);  }
    return _inspect_webp($bytes);
}

sub sanitize_bytes {
    my ($self, $bytes) = @_;
    croak "Image byte buffer required" unless defined $bytes;
    my $fmt = $self->detect_format($bytes);
    croak "Unsupported image container format '$fmt'" if $fmt eq 'UNKNOWN';

    if ($fmt eq 'JPEG') { return _sanitize_jpeg($bytes, $self->{preserve_icc}); }
    if ($fmt eq 'PNG')  { return _sanitize_png($bytes,  $self->{preserve_icc}); }
    return _sanitize_webp($bytes, $self->{preserve_icc});
}

sub _inspect_jpeg {
    my ($bytes) = @_;
    my $len = length($bytes);
    my $pos = 2;
    my (@segments, @privacy_leaks);
    my $has_gps = 0;

    while ($pos + 4 <= $len) {
        last if unpack('C', substr($bytes, $pos, 1)) != 0xFF;
        while ($pos < $len && unpack('C', substr($bytes, $pos, 1)) == 0xFF) {
            $pos++;
        }
        last if $pos >= $len;
        my $marker = unpack('C', substr($bytes, $pos, 1));
        $pos++;

        last if $marker == 0xD9; # EOI
        if ($marker == 0xDA) {   # SOS — raw entropy scan data follows
            push @segments, { marker => 'SOS', offset => $pos - 2 };
            last;
        }
        next if ($marker >= 0xD0 && $marker <= 0xD7) || $marker == 0x01;

        last if $pos + 2 > $len;
        my $seg_len = unpack('n', substr($bytes, $pos, 2));
        last if $seg_len < 2 || $pos + $seg_len > $len;
        my $payload = substr($bytes, $pos + 2, $seg_len - 2);

        if ($marker == 0xE1) {
            if (substr($payload, 0, 6) eq "Exif\x00\x00") {
                my $tiff = substr($payload, 6);
                my $exif_info = _parse_tiff_ifd_privacy($tiff);
                $has_gps = 1 if $exif_info->{has_gps_ifd};
                push @privacy_leaks, @{ $exif_info->{leaks} };
                push @segments, { marker => 'APP1:EXIF', size => $seg_len, gps => $exif_info->{has_gps_ifd} };
            }
            elsif (index($payload, 'http://ns.adobe.com/xap/1.0/') == 0) {
                push @privacy_leaks, 'XMP_PACKET';
                push @segments, { marker => 'APP1:XMP', size => $seg_len };
            }
        }
        elsif ($marker == 0xED) {
            push @privacy_leaks, 'IPTC_PHOTOSHOP_APP13';
            push @segments, { marker => 'APP13:IPTC', size => $seg_len };
        }
        elsif ($marker == 0xFE) {
            push @privacy_leaks, 'JPEG_COMMENT';
            push @segments, { marker => 'COM', size => $seg_len };
        }

        $pos += $seg_len;
    }

    return {
        format         => 'JPEG',
        size_bytes     => $len,
        sha256         => sha256_hex($bytes),
        has_gps        => $has_gps,
        privacy_clean  => (@privacy_leaks ? 0 : 1),
        privacy_leaks  => \@privacy_leaks,
        segments       => \@segments,
    };
}

sub _parse_tiff_ifd_privacy {
    my ($tiff) = @_;
    my $tlen = length($tiff);
    return { has_gps_ifd => 0, leaks => ['EXIF_HEADER'] } if $tlen < 8;

    my $endian = substr($tiff, 0, 2);
    my ($u16, $u32) = $endian eq 'II' ? ('v', 'V') : ($endian eq 'MM' ? ('n', 'N') : (undef, undef));
    return { has_gps_ifd => 0, leaks => ['EXIF_MALFORMED_ENDIAN'] } unless defined $u16;

    my $ifd0_off = unpack($u32, substr($tiff, 4, 4));
    return { has_gps_ifd => 0, leaks => ['EXIF_IFD0'] } if $ifd0_off + 2 > $tlen;

    my $num_entries = unpack($u16, substr($tiff, $ifd0_off, 2));
    my $has_gps = 0;
    my @leaks = ('EXIF_IFD0');

    my %SENSITIVE_TAGS = (
        0x010F => 'CAMERA_MAKE',
        0x0110 => 'CAMERA_MODEL',
        0x0131 => 'SOFTWARE_AGENT',
        0x0132 => 'DATETIME_STAMP',
        0x013B => 'ARTIST_AUTHOR',
        0x8298 => 'COPYRIGHT_HOLDER',
        0x8769 => 'EXIF_SUBIFD',
        0x8825 => 'GPS_COORDINATES_IFD',
        0xA430 => 'CAMERA_OWNER_NAME',
        0xA431 => 'BODY_SERIAL_NUMBER',
    );

    for my $i (0 .. $num_entries - 1) {
        my $e_off = $ifd0_off + 2 + ($i * 12);
        last if $e_off + 12 > $tlen;
        my $tag = unpack($u16, substr($tiff, $e_off, 2));
        if (exists $SENSITIVE_TAGS{$tag}) {
            push @leaks, $SENSITIVE_TAGS{$tag};
            $has_gps = 1 if $tag == 0x8825;
        }
    }

    return { has_gps_ifd => $has_gps, leaks => \@leaks };
}

sub _sanitize_jpeg {
    my ($bytes, $preserve_icc) = @_;
    my $len = length($bytes);
    my $out = "\xFF\xD8";
    my $pos = 2;

    while ($pos < $len) {
        if (unpack('C', substr($bytes, $pos, 1)) != 0xFF) {
            $out .= substr($bytes, $pos);
            last;
        }
        my $ff_start = $pos;
        while ($pos < $len && unpack('C', substr($bytes, $pos, 1)) == 0xFF) {
            $pos++;
        }
        last if $pos >= $len;
        my $marker = unpack('C', substr($bytes, $pos, 1));
        $pos++;

        if ($marker == 0xD9) {
            $out .= "\xFF\xD9";
            last;
        }
        if ($marker == 0xDA) { # SOS through end of image preserved bit-for-bit!
            $out .= "\xFF\xDA" . substr($bytes, $pos);
            last;
        }
        if (($marker >= 0xD0 && $marker <= 0xD7) || $marker == 0x01) {
            $out .= pack('CC', 0xFF, $marker);
            next;
        }

        last if $pos + 2 > $len;
        my $seg_len = unpack('n', substr($bytes, $pos, 2));
        last if $seg_len < 2 || $pos + $seg_len > $len;
        my $payload = substr($bytes, $pos + 2, $seg_len - 2);

        my $drop = 0;
        if ($marker == 0xE1 || $marker == 0xED || $marker == 0xFE) {
            # Strip APP1 (EXIF & XMP), APP13 (IPTC), COM (Comments)
            $drop = 1;
        }
        elsif ($marker == 0xE2 && !$preserve_icc && index($payload, "ICC_PROFILE\x00") == 0) {
            $drop = 1;
        }
        elsif ($marker >= 0xE3 && $marker <= 0xEF) {
            # Strip non-essential vendor APPn markers
            $drop = 1;
        }

        if (!$drop) {
            $out .= pack('CC', 0xFF, $marker) . substr($bytes, $pos, $seg_len);
        }
        $pos += $seg_len;
    }

    return $out;
}

sub _inspect_png {
    my ($bytes) = @_;
    my $len = length($bytes);
    my $pos = 8;
    my (@chunks, @leaks);
    my $crc_valid = 1;

    while ($pos + 12 <= $len) {
        my ($clen, $ctype) = unpack('Na4', substr($bytes, $pos, 8));
        last if $pos + 12 + $clen > $len;
        my $cdata = substr($bytes, $pos + 8, $clen);
        my $ccrc  = unpack('N', substr($bytes, $pos + 8 + $clen, 4));
        my $calc  = crc32_ieee($ctype . $cdata);
        $crc_valid = 0 if $ccrc != $calc;

        push @chunks, { type => $ctype, size => $clen, crc_ok => ($ccrc == $calc ? 1 : 0) };
        if ($ctype =~ /^(?:eXIf|tEXt|zTXt|iTXt|tIME)$/) {
            push @leaks, "PNG_CHUNK_$ctype";
        }
        $pos += 12 + $clen;
        last if $ctype eq 'IEND';
    }

    return {
        format        => 'PNG',
        size_bytes    => $len,
        sha256        => sha256_hex($bytes),
        crc_all_valid => $crc_valid,
        privacy_clean => (@leaks ? 0 : 1),
        privacy_leaks => \@leaks,
        chunks        => \@chunks,
    };
}

sub _sanitize_png {
    my ($bytes, $preserve_icc) = @_;
    my $len = length($bytes);
    my $out = substr($bytes, 0, 8);
    my $pos = 8;

    while ($pos + 12 <= $len) {
        my ($clen, $ctype) = unpack('Na4', substr($bytes, $pos, 8));
        last if $pos + 12 + $clen > $len;
        my $drop = ($ctype =~ /^(?:eXIf|tEXt|zTXt|iTXt|tIME)$/) ? 1 : 0;
        $drop = 1 if !$preserve_icc && $ctype eq 'iCCP';

        if (!$drop) {
            $out .= substr($bytes, $pos, 12 + $clen);
        }
        $pos += 12 + $clen;
        last if $ctype eq 'IEND';
    }

    return $out;
}

sub _inspect_webp {
    my ($bytes) = @_;
    my $len = length($bytes);
    my $pos = 12;
    my (@chunks, @leaks);

    while ($pos + 8 <= $len) {
        my ($fourcc, $clen) = unpack('a4V', substr($bytes, $pos, 8));
        my $padded = $clen + ($clen % 2);
        last if $pos + 8 + $clen > $len;
        push @chunks, { fourcc => $fourcc, size => $clen };
        if ($fourcc eq 'EXIF' || $fourcc eq 'XMP ') {
            my $lbl = $fourcc;
            $lbl =~ s/\s+$//;
            push @leaks, "WEBP_$lbl";
        }
        $pos += 8 + $padded;
    }

    return {
        format        => 'WEBP',
        size_bytes    => $len,
        sha256        => sha256_hex($bytes),
        privacy_clean => (@leaks ? 0 : 1),
        privacy_leaks => \@leaks,
        chunks        => \@chunks,
    };
}

sub _sanitize_webp {
    my ($bytes, $preserve_icc) = @_;
    my $len = length($bytes);
    my $pos = 12;
    my $body = '';

    while ($pos + 8 <= $len) {
        my ($fourcc, $clen) = unpack('a4V', substr($bytes, $pos, 8));
        my $padded = $clen + ($clen % 2);
        last if $pos + 8 + $clen > $len;
        my $raw_chunk = substr($bytes, $pos, 8 + ($pos + 8 + $padded <= $len ? $padded : $clen));

        if ($fourcc eq 'EXIF' || $fourcc eq 'XMP ' || (!$preserve_icc && $fourcc eq 'ICCP')) {
            # Drop privacy chunk
        }
        elsif ($fourcc eq 'VP8X' && $clen >= 10) {
            # Clear EXIF (0x08) and XMP (0x04) flags in VP8X feature byte!
            my $vp8x_payload = substr($bytes, $pos + 8, $clen);
            my $flags = unpack('C', substr($vp8x_payload, 0, 1));
            $flags &= ~(0x08 | 0x04);
            $flags &= ~0x20 unless $preserve_icc;
            substr($vp8x_payload, 0, 1, pack('C', $flags));
            $vp8x_payload .= "\x00" if $clen % 2;
            $body .= pack('a4V', 'VP8X', $clen) . $vp8x_payload;
        }
        else {
            $body .= $raw_chunk;
        }
        $pos += 8 + $padded;
    }

    my $riff_size = 4 + length($body);
    return 'RIFF' . pack('V', $riff_size) . 'WEBP' . $body;
}

1;

__END__

=encoding utf8

=head1 NAME

Image::Privacy::ByteSanitizer - Pure-Perl lossless binary EXIF, GPS IFD, XMP, IPTC, and metadata chunk sanitizer for JPEG, PNG, and WebP containers

=head1 SYNOPSIS

    use Image::Privacy::ByteSanitizer;

    my $sanitizer = Image::Privacy::ByteSanitizer->new(preserve_icc => 1);
    my $audit     = $sanitizer->inspect_bytes($raw_image_bytes);

    if (!$audit->{privacy_clean}) {
        warn "Leaked metadata tags: " . join(', ', @{ $audit->{privacy_leaks} }) . "\n";
        my $clean_bytes = $sanitizer->sanitize_bytes($raw_image_bytes);
    }

=head1 DESCRIPTION

C<Image::Privacy::ByteSanitizer> performs forensic inspection and B<zero-recompression>
binary metadata stripping on B<JPEG (ISO/IEC 10918-1)>, B<PNG (ISO/IEC 15948)>, and
B<WebP (RIFF)> streams without altering compressed pixel bitstreams.

=over 4

=item * B<JPEG Marker & TIFF IFD0/GPS Forensics>

Parses Big-Endian (C<MM>) and Little-Endian (C<II>) TIFF IFDs inside C<APP1> to
pinpoint leaked GPS coordinates (tag C<0x8825>), camera serial numbers, author names,
XMP packets, IPTC C<APP13> blocks, and C<COM> segments, excising them while keeping
DCT entropy data untouched.

=item * B<PNG Chunk & IEEE 802.3 CRC-32 Verification>

Validates chunk CRC-32 checksums and removes C<eXIf>, C<tEXt>, C<zTXt>, C<iTXt>, and
C<tIME> ancillary metadata chunks while optionally retaining C<iCCP> color profiles.

=item * B<WebP RIFF Container & VP8X Bitmask Updating>

Removes C<EXIF> and C<XMP > RIFF chunks, clears the corresponding C<VP8X> feature
flags, and updates the 32-bit RIFF container byte length.

=back

=head1 SEE ALSO

=over 4

=item * Interactive browser-based image privacy & conversion utilities: L<https://utilvo.com/image-tools>

=back

=head1 AUTHOR

Islam Ayoub (UTILVO) E<lt>info@utilvo.comE<gt>

=head1 LICENSE AND COPYRIGHT

Copyright (c) 2026 Islam Ayoub / Utilvo.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
