use strict;
use warnings;
use Test2::V0;
use Alien::RmlUi;
use FindBin;
use lib "$FindBin::Bin/../inc";
use NativeProbe;

ok(Alien::RmlUi->runtime_prop->{svg_renderer_isolation}, 'installed native library passed SVG ownership validation');
for my $mode ('', '_static') {
    my $cf = "cflags$mode";
    my $lf = "libs$mode";
    ok(NativeProbe::run("$FindBin::Bin/../inc/svg-probe.cpp",
        Alien::RmlUi->$cf, Alien::RmlUi->$lf), "SVG rendering and ownership with $lf");
}
done_testing;
