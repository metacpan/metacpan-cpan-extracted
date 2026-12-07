use v5.36;
use Test::More;
use PXDE::X11;
use MIME::Base64 qw(decode_base64);

# Pure decoder regressions; no X server is required.
sub icon_bytes ($w, $h, $argb) { pack('L*', $w, $h, ($argb) x ($w * $h)) }
my $small = icon_bytes(1, 1, 0x80402010);
my $large = icon_bytes(48, 24, 0xff123456);
my $exact = icon_bytes(24, 24, 0x7fabcdef);
my $icon = PXDE::X11::_decode_icon($small);
is_deeply([$icon->{width}, $icon->{height}], [1, 1], 'small icon not enlarged');
is(unpack('H*', decode_base64($icon->{rgba_base64})), '40201080', 'ARGB to straight RGBA');
$icon = PXDE::X11::_decode_icon($small . $large . $exact);
is_deeply([$icon->{width}, $icon->{height}], [24, 24], 'closest sufficient size selected');
is(unpack('H*', decode_base64($icon->{rgba_base64})), 'abcdef7f' x 576, 'selected pixels');
$icon = PXDE::X11::_decode_icon($large);
is_deeply([$icon->{width}, $icon->{height}], [24, 12], 'aspect ratio preserved');
for my $bad ('', pack('L2', 0, 1), pack('L2', 0xffffffff, 0xffffffff),
    $small . pack('L', 1), substr($small, 0, -1), pack('L2', 2, 2)) {
    is(PXDE::X11::_decode_icon($bad), undef, 'reject malformed icon');
}
done_testing;
