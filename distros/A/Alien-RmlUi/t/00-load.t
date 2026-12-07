use strict;
use warnings;
use Test2::V0;
use Test::Alien::CPP;
use Alien::RmlUi;

alien_ok 'Alien::RmlUi';
is(Alien::RmlUi->version, '6.3', 'native library version');
like(Alien::RmlUi->install_type, qr/^(system|share)$/, 'installation type');
my $cflags = Alien::RmlUi->cflags // '';
my $libs   = Alien::RmlUi->libs // '';
ok($cflags =~ /\S/, 'compiler flags');
ok($libs =~ /\S/, 'linker flags');
if ((Alien::RmlUi->runtime_prop->{discovery} // '') eq 'cmake') {
    unlike($libs, qr/--dependency-file|CMakeFiles\//,
        'no temporary CMake probe paths in linker flags');
}
for my $dep (['Alien::FreeType', 'freetype_prefix'], ['Alien::LunaSVG', 'lunasvg_prefix']) {
    my ($module, $key) = @$dep;
    next unless Alien::RmlUi->runtime_prop->{$key};
    (my $file = "$module.pm") =~ s{::}{/}g;
    require $file;
    my $prefix = $module->dist_dir;
    ok(index($cflags, "$prefix/") >= 0, "$module headers follow dependency prefix");
    ok(index($libs, "$prefix/") >= 0, "$module libraries follow dependency prefix");
}
diag 'cflags: ' . $cflags;
diag 'libs: ' . $libs;
done_testing;
