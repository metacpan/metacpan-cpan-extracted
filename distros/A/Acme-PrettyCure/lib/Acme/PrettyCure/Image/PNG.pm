package Acme::PrettyCure::Image::PNG;
use v5.44;

# A PNG of an image, made here with Compress::Zlib rather than by Imager, for the iTerm2 protocol: the
# same bytes on every system (Imager's PNG support depends on the libpng it was built with), and no
# need for that support at all.

use Compress::Zlib qw(compress crc32);

# PNG of 8-bit RGB rows. $rows is an array of rows, each a string of R G B bytes.
sub encode ($class, $width, $height, $rows) {
    die "PNG: $height rows expected\n" unless @$rows == $height;

    # Each row starts with its filter type: 0, none.
    my $raw = join '', map { "\0" . $_ } @$rows;
    return
          "\x89PNG\r\n\x1a\n"
        . chunk(IHDR => pack('NNCCCCC', $width, $height, 8, 2, 0, 0, 0))
        . chunk(IDAT => compress($raw, 9))
        . chunk(IEND => '');
}

sub chunk ($type, $data) {
    return pack('N', length $data) . $type . $data . pack('N', crc32($type . $data));
}

1;
