use v5.36;
use PXDE::IconTheme;
my ($name, $theme, $size, $scale) = @ARGV;
die "Usage: perl examples/lookup.pl ICON [THEME [SIZE [SCALE]]]\n" unless defined $name;
my $icons = PXDE::IconTheme->new(theme => $theme // 'hicolor');
say $icons->lookup($name, size => $size // 32, scale => $scale // 1) // 'No icon found';
