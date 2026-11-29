use strict;
use warnings;
use Test2::V0;
use Test::Alien;
use Alien::FreeType;

alien_ok 'Alien::FreeType';
ok(defined Alien::FreeType->version && length Alien::FreeType->version, 'pkg-config version');
like(Alien::FreeType->install_type, qr/^(system|share)$/, 'installation type');
ok((Alien::FreeType->cflags // '') =~ /\S/, 'compiler flags');
ok((Alien::FreeType->libs // '') =~ /\S/, 'linker flags');
diag 'cflags: ' . (Alien::FreeType->cflags // '');
diag 'libs: ' . (Alien::FreeType->libs // '');
done_testing;
