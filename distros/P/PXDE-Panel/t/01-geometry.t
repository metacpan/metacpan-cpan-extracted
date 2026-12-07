use v5.36;
use Test::More;
use PXDE::Panel::Geometry;
my %screen = (width => 1920, screen_height => 1080, height => 36);
my $bottom = PXDE::Panel::Geometry->calculate(%screen, edge => 'bottom');
is_deeply $bottom, { x => 0, y => 1044, width => 1920, height => 36,
    strut => [0,0,0,36,0,0,0,0,0,0,0,1919] }, 'bottom geometry and strut';
my $top = PXDE::Panel::Geometry->calculate(%screen, edge => 'top');
is_deeply $top, { x => 0, y => 0, width => 1920, height => 36,
    strut => [0,0,36,0,0,0,0,0,0,1919,0,0] }, 'top geometry and strut';
for my $bad ({height => 0}, {height => 1080}, {edge => 'left'}, {width => 0}) {
    ok !eval { PXDE::Panel::Geometry->calculate(%screen, edge => 'top', %$bad); 1 },
        'reject invalid geometry';
}
done_testing;
