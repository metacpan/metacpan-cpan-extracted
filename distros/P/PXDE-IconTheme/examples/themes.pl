use v5.36;
use PXDE::IconTheme;
my $icons = PXDE::IconTheme->new;
for my $id ($icons->themes) {
    my $info = $icons->theme_info($id);
    say "$id: $info->{name}" unless $info->{hidden};
}
