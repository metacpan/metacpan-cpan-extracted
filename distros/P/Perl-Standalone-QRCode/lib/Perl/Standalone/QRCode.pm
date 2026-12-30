package Perl::Standalone::QRCode v0.0.1;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

our $TRIAL = 0;

use Carp qw(croak);
use Compress::Raw::Zlib qw(crc32 Z_OK);
use Perl::Standalone::Native v0.2.0;

my sub check_bytes ($bytes) {
    croak 'Expected a byte string' if !defined($bytes) || ref($bytes) || utf8::is_utf8($bytes);
}

sub new ($class, $data, @options) {
    check_bytes($data);
    croak 'Expected name/value pairs' if @options % 2;
    my %opt = @options;
    my $ecc = exists $opt{ecc} ? delete $opt{ecc} : 'M';
    croak "Unknown QR option '$_'" for keys %opt;
    croak 'Expected ecc L, M, Q or H' unless defined $ecc && $ecc =~ /\A[LMQH]\z/;

    state $encode = Perl::Standalone::Native->load(__PACKAGE__ . '::Encoder')->function2('qr_encode');
    my $result = $encode->(pack('C', index('LMQH', $ecc)), $data);
    croak "Payload too long for error correction level $ecc" unless defined $result;
    my ($size, $bitmap) = unpack 'Ca*', $result;
    return bless { size => $size, bitmap => $bitmap }, $class;
}

sub size ($self) { $self->{size} }
sub bitmap ($self) { $self->{bitmap} }

my sub decoder () {
    state $lib = Perl::Standalone::Native->load(__PACKAGE__ . '::Decoder');
    return $lib;
}

sub decode ($class, $image) {
    check_bytes($image);
    state $decode = decoder()->function('qr_decode');
    return $decode->($image);
}

sub decode_file ($class, $path) {
    open my $fh, '<:raw', $path or croak "Open $path: $!";
    my $image = '';
    my $limit = 32 * 1024 * 1024;
    while (1) {
        my $n = read $fh, $image, 65536, length $image;
        croak "Read $path: $!" unless defined $n;
        last unless $n;
        return undef if length($image) > $limit;
    }
    return $class->decode($image);
}

sub decode_gray ($class, $pixels, @options) {
    check_bytes($pixels);
    croak 'Expected name/value pairs' if @options % 2;
    my %opt = @options;
    my ($width, $height) = delete @opt{qw(width height)};
    croak "Unknown grayscale option '$_'" for keys %opt;
    croak 'Expected width and height' unless defined $width && defined $height;
    for ($width, $height) {
        return undef unless /\A[0-9]+\z/ && $_ > 0 && $_ <= 8192;
    }
    state $decode = decoder()->function2('qr_decode_gray');
    return $decode->(pack('NN', $width, $height), $pixels);
}

my sub render_options ($self, $terminal, @options) {
    croak("Expected name/value pairs") if @options % 2;
    my %opt = @options;
    my $margin = exists $opt{margin} ? delete $opt{margin} : 4;
    my $scale = $terminal ? 1 : exists $opt{scale} ? delete $opt{scale} : 8;
    my $invert = $terminal && exists $opt{invert} ? delete $opt{invert} : 0;
    croak("Unknown rendering option '$_'") for keys %opt;
    croak("Invalid margin") unless defined $margin && $margin =~ /\A[0-9]+\z/;
    croak("Invalid scale") unless defined $scale && $scale =~ /\A[0-9]+\z/ && $scale > 0;
    croak("Invalid invert") unless defined $invert && $invert =~ /\A[01]\z/;
    my $width = ($self->{size} + 2 * $margin) * $scale;
    croak("Rendered width exceeds 4000") if $width > 4000;
    return ($width, 0 + $scale, 0 + $margin, $invert);
}

my sub module_rows ($self) {
    my $size = $self->{size};
    my $bits = unpack 'b*', $self->{bitmap};
    return map { substr($bits, $_ * $size, $size) } 0 .. $size - 1;
}

my sub raster ($self, $png, $width, $scale, $margin) {
    # PNG uses 1 for white and needs a filter byte at the start of each row.
    # PBM uses 1 for black. Both formats start each row on a byte boundary.
    my $filter = $png ? "\0" : '';
    my $pad = '0' x $margin;
    my $white = ($png ? '1' : '0') x $width;
    my $blank = ($filter . pack('B*', $white)) x ($scale * $margin);
    my $data = $blank;
    for my $row (module_rows($self)) {
        $row = $pad . $row . $pad;
        $row =~ tr/01/10/ if $png;
        $row =~ s/(.)/$1 x $scale/ge if $scale > 1;
        $data .= ($filter . pack('B*', $row)) x $scale;
    }
    return $data . $blank;
}

my sub png_chunk ($type, $data) {
    my $chunk = $type . $data;
    return pack('N', length $data) . $chunk . pack('N', crc32($chunk));
}

sub png ($self, @options) {
    my ($width, $scale, $margin) = render_options($self, 0, @options);
    my $data = raster($self, 1, $width, $scale, $margin);
    my $stream = Compress::Raw::Zlib::Deflate->new(-AppendOutput => 1)
        or die "Cannot initialize PNG compressor";
    my $compressed = '';
    die "Cannot compress PNG" unless $stream->deflate($data, $compressed) == Z_OK
        && $stream->flush($compressed) == Z_OK;
    return "\x89PNG\r\n\x1a\n"
        . png_chunk('IHDR', pack('NNCCCCC', $width, $width, 1, 0, 0, 0, 0))
        . png_chunk('IDAT', $compressed)
        . png_chunk('IEND', '');
}

sub pbm ($self, @options) {
    my ($width, $scale, $margin) = render_options($self, 0, @options);
    return "P4\n$width $width\n" . raster($self, 0, $width, $scale, $margin);
}

sub svg ($self, @options) {
    my ($width, $scale, $margin) = render_options($self, 0, @options);
    my $side = $self->{size} + 2 * $margin;
    my $y = $margin;
    my $path = '';
    for my $row (module_rows($self)) {
        while ($row =~ /1+/g) {
            my $x = $margin + $-[0];
            my $length = $+[0] - $-[0];
            $path .= "M$x ${y}h${length}v1H${x}z";
        }
        $y++;
    }
    return qq{<svg xmlns="http://www.w3.org/2000/svg" width="$width" height="$width" }
        . qq{viewBox="0 0 $side $side" shape-rendering="crispEdges">\n}
        . qq{<rect width="100%" height="100%" fill="#fff"/>\n}
        . qq{<path fill="#000" d="$path"/>\n</svg>\n};
}

sub terminal ($self, @options) {
    my ($width, $scale, $margin, $invert) = render_options($self, 1, @options);
    my @block = (' ', "\x{2584}", "\x{2580}", "\x{2588}");
    @block = reverse @block if $invert;
    my $blank = '0' x $width;
    my $pad = '0' x $margin;
    my @rows = (($blank) x $margin, (map { $pad . $_ . $pad } module_rows($self)),
                ($blank) x ($margin + 1));
    my $text = '';
    for (my $i = 0; $i < @rows; $i += 2) {
        for my $x (0 .. $width - 1) {
            my $index = 2 * substr($rows[$i], $x, 1) + substr($rows[$i + 1], $x, 1);
            $text .= $block[$index];
        }
        $text .= "\n";
    }
    return $text;
}

1;
__END__

=encoding utf-8

=head1 NAME

Perl::Standalone::QRCode - Generate and read QR codes without a compiler

=head1 SYNOPSIS

    use v5.24;
    use Perl::Standalone::QRCode;

    my $qr = Perl::Standalone::QRCode->new('https://github.com/skaji', ecc => 'M');

    open my $fh, '>:raw', 'qr.png' or die $!;
    print {$fh} $qr->png(scale => 8, margin => 4);
    close $fh or die $!;

    my $data = Perl::Standalone::QRCode->decode_file('qr.png');
    say $data if defined $data;

    binmode STDOUT, ':encoding(UTF-8)';
    print $qr->terminal(invert => 1);  # For a dark terminal background

=head1 DESCRIPTION

Perl::Standalone::QRCode generates QR codes as PNG, SVG, PBM or Unicode
text and reads them from PNG, JPEG or raw grayscale pixels. It ships
precompiled code for Linux x86-64 and arm64 (glibc or musl) and macOS
arm64. It requires Perl 5.24 or later and L<Perl::Standalone::Native>.
No separate QR or image libraries are needed.

Payloads and image buffers are byte strings. For text, choose an encoding
explicitly. For example, with C<use Encode qw(encode decode)>:

    my $qr = Perl::Standalone::QRCode->new(encode('UTF-8', $text));
    my $bytes = Perl::Standalone::QRCode->decode($qr->png);
    die "No QR code" unless defined $bytes;
    my $copy = decode('UTF-8', $bytes);

=head1 GENERATING A CODE

=head2 new

    my $qr = Perl::Standalone::QRCode->new($bytes, ecc => 'M');

Encodes a single byte segment. The error correction level C<ecc> is
C<L>, C<M> (default), C<Q> or C<H>, in order of increasing protection.
The maximum payload sizes are 2953, 2331, 1663 and 1273 bytes respectively.
The smallest version that fits is selected automatically. Empty strings
and embedded zero bytes are valid. Invalid options, UTF-8 flagged strings
and oversized payloads raise exceptions.

=head2 png, svg, pbm

    my $png = $qr->png;
    my $svg = $qr->svg(scale => 10);
    my $pbm = $qr->pbm(scale => 1, margin => 0);

Returns a 1-bit grayscale PNG, an SVG document, or a binary PBM (P4).
Use a raw filehandle to write the result. C<scale> is the number of pixels
per module (default 8). C<margin> is the number of white modules on each
side (default 4). Both are integers. The minimum scale is 1 and the
minimum margin is 0. The resulting width is limited to 4000 pixels.
For reliable scanning, keep the four-module margin and use several pixels
per module.

=head2 terminal

    print $qr->terminal(margin => 4, invert => 0);

Returns a Unicode character string ending in a newline. Each character
represents two vertically adjacent modules. Use a UTF-8 output layer and
set C<invert> to 1 for a dark background.

=head2 size, bitmap

    my $size = $qr->size;
    my $black = vec($qr->bitmap, $y * $size + $x, 1);

C<size> is the side length in modules, excluding the margin. C<bitmap>
contains one bit per module, starting at the top left in row-major order,
least significant bit first with no padding between rows. A set bit is black.

=head1 READING A CODE

    my $bytes = Perl::Standalone::QRCode->decode($image);
    my $bytes = Perl::Standalone::QRCode->decode_file($path);
    my $bytes = Perl::Standalone::QRCode->decode_gray(
        $pixels, width => $width, height => $height,
    );

C<decode> detects PNG or JPEG from the bytes. Transparent pixels are
composited onto white. C<decode_file> reads the same formats in raw mode
and throws on file I/O errors. Encoded images are limited to 32 MiB.

C<decode_gray> takes one byte per pixel, from black (0) to white (255),
left to right, top to bottom, with no row padding.

All three methods return the first successfully decoded payload, or
C<undef> if no code can be read. Test with C<defined> because a payload
can be empty or C<"0">. An image may have up to 16,000,000 pixels and
neither dimension may exceed 8192 pixels. A successful scan does not
validate the entire image file.

=head1 FATPACKING

The encoder and decoder load independently. Include the modules for
your targets (C<linux_amd64>, C<linux_arm64> or C<darwin_arm64>) under
C<Perl/Standalone/QRCode/Encoder/> and/or C<Perl/Standalone/QRCode/Decoder/>.
Include the corresponding L<Perl::Standalone::Native> bridge modules
and preserve the license notices in the generated files.

=head1 ARTIFACT ATTESTATIONS

GitHub Artifact Attestations are generated for release tarballs uploaded to CPAN.
See L<https://github.com/skaji/perl-standalone-qrcode/attestations>.

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Shoichi Kaji E<lt>skaji@cpan.orgE<gt>

This library is free software. You can redistribute it and/or modify it
under the same terms as Perl itself.

The bundled images include L<qrcodegen|https://github.com/nayuki/QR-Code-generator>
(MIT), L<quirc|https://github.com/dlbeer/quirc> (ISC) and
L<stb_image|https://github.com/nothings/stb> (MIT or public domain).
See each generated module for the notices.

=cut
