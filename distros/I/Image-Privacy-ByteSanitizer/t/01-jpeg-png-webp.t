use 5.014;
use strict;
use warnings;
use Test::More;
use Image::Privacy::ByteSanitizer;

my $san = Image::Privacy::ByteSanitizer->new();

# 1. Construct synthetic JPEG with APP0 JFIF + APP1 Little-Endian EXIF containing GPS IFD (0x8825) & Make (0x010F) + COM + SOS scan data
my $tiff_le = "II" . pack('vV', 42, 8)
    . pack('v', 2) # 2 IFD0 entries
    . pack('vvVV', 0x010F, 2, 5, 38)  # CAMERA_MAKE
    . pack('vvVV', 0x8825, 4, 1, 44)  # GPS_COORDINATES_IFD
    . pack('V', 0) . "Test\x00\x00\x00\x00\x00\x00";
my $app1_payload = "Exif\x00\x00" . $tiff_le;
my $app1 = "\xFF\xE1" . pack('n', length($app1_payload) + 2) . $app1_payload;
my $app0 = "\xFF\xE0" . pack('n', 16) . "JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00";
my $com  = "\xFF\xFE" . pack('n', 8) . "Secret";
my $sos  = "\xFF\xDA" . pack('n', 4) . "\x00\x00" . "\x11\x22\x33\xFF\x00\x44" . "\xFF\xD9";
my $jpeg = "\xFF\xD8" . $app0 . $app1 . $com . $sos;

my $j_rep = $san->inspect_bytes($jpeg);
is($j_rep->{format}, 'JPEG', 'Detects JPEG container');
is($j_rep->{has_gps}, 1, 'Pinpoints GPS IFD tag 0x8825 inside Little-Endian TIFF');
is($j_rep->{privacy_clean}, 0, 'Flags JPEG with EXIF/GPS/COM as not clean');

my $j_clean = $san->sanitize_bytes($jpeg);
my $j_re    = $san->inspect_bytes($j_clean);
is($j_re->{privacy_clean}, 1, 'Sanitized JPEG passes privacy audit cleanly');
is($j_clean, "\xFF\xD8" . $app0 . $sos, 'JPEG sanitization preserves APP0 + SOS entropy bytes bit-for-bit');

# 2. Construct valid PNG with IHDR + tEXt + eXIf + IDAT + IEND and real IEEE 802.3 CRC-32
sub make_png_chunk {
    my ($type, $data) = @_;
    my $crc = Image::Privacy::ByteSanitizer::crc32_ieee($type . $data);
    return pack('Na4', length($data), $type) . $data . pack('N', $crc);
}
my $png_sig  = "\x89PNG\x0D\x0A\x1A\x0A";
my $ihdr     = make_png_chunk('IHDR', pack('NNCCCCC', 1, 1, 8, 2, 0, 0, 0));
my $text_chk = make_png_chunk('tEXt', "Author\x00Confidential Lab");
my $exif_chk = make_png_chunk('eXIf', $tiff_le);
my $idat     = make_png_chunk('IDAT', "\x78\x9C\x63\x60\x00\x00\x00\x02\x00\x01");
my $iend     = make_png_chunk('IEND', '');
my $png      = $png_sig . $ihdr . $text_chk . $exif_chk . $idat . $iend;

my $p_rep = $san->inspect_bytes($png);
is($p_rep->{crc_all_valid}, 1, 'Verifies all PNG IEEE 802.3 CRC-32 checksums');
is(scalar(@{ $p_rep->{privacy_leaks} }), 2, 'Detects tEXt and eXIf chunks in PNG');

my $p_clean = $san->sanitize_bytes($png);
is($san->inspect_bytes($p_clean)->{privacy_clean}, 1, 'Sanitized PNG has 0 leaking chunks');
is($p_clean, $png_sig . $ihdr . $idat . $iend, 'PNG pixel IDAT chunk preserved bit-for-bit');

# 3. Construct RIFF WebP with VP8X (EXIF+XMP flags set = 0x0C) + VP8 + EXIF
my $vp8x_data = pack('C', 0x0C) . ("\x00" x 9);
my $vp8_data  = "\x9D\x01\x2A\x01\x00\x01\x00\x00";
my $w_exif    = "Exif\x00\x00";
my $webp_body = pack('a4V', 'VP8X', 10) . $vp8x_data
              . pack('a4V', 'VP8 ', length($vp8_data)) . $vp8_data
              . pack('a4V', 'EXIF', length($w_exif)) . $w_exif;
my $webp = 'RIFF' . pack('V', 4 + length($webp_body)) . 'WEBP' . $webp_body;

my $w_rep = $san->inspect_bytes($webp);
is($w_rep->{privacy_clean}, 0, 'Detects WebP EXIF chunk');
my $w_clean = $san->sanitize_bytes($webp);
is($san->inspect_bytes($w_clean)->{privacy_clean}, 1, 'Strips WebP EXIF chunk cleanly');
is(unpack('C', substr($w_clean, 20, 1)), 0x00, 'Clears EXIF & XMP feature bits in VP8X header');

done_testing();
