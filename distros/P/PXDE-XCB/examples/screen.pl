use strict;
use warnings;
use PXDE::XCB;
my $x = PXDE::XCB->new(display => $ARGV[0]);
my $s = $x->screen;
printf "Screen %d, root %u, %dx%d pixels, fd %d\n",
    @$s{qw(number root width_in_pixels height_in_pixels)}, $x->file_descriptor;
$x->close;
