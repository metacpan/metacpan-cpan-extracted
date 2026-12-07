package PXDE::Panel::Geometry;
use v5.36;
use Carp qw(croak);

# EWMH struts are measured from the root edges, not monitor edges.
# The initial panel spans the entire X screen.
sub calculate ($class, %arg) {
    my ($w, $h, $height, $edge) = @arg{qw(width screen_height height edge)};
    croak 'Invalid screen dimensions' unless
        defined($w) && defined($h) && $w =~ /\A[1-9][0-9]*\z/ &&
        $h =~ /\A[1-9][0-9]*\z/;
    croak 'Invalid panel height' unless defined($height) &&
        $height =~ /\A[1-9][0-9]*\z/ && $height < $h;
    croak 'Edge must be top or bottom' unless
        defined($edge) && ($edge eq 'top' || $edge eq 'bottom');
    my @strut = (0) x 12;
    my $y = 0;
    if ($edge eq 'top') {
        @strut[2, 8, 9] = ($height, 0, $w - 1);
    } else {
        $y = $h - $height;
        @strut[3, 10, 11] = ($height, 0, $w - 1);
    }
    return { x => 0, y => $y, width => $w, height => $height,
        strut => \@strut };
}
1;
