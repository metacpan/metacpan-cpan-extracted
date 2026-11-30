use strict;
use warnings;
use Test2::V0;
use Test::Alien::CPP;
use Alien::SDL3::Native;

alien_ok 'Alien::SDL3::Native';
like(Alien::SDL3::Native->version, qr/^3\./, 'SDL3 native version');
like(Alien::SDL3::Native->install_type, qr/^(system|share)$/, 'installation type');
ok(defined Alien::SDL3::Native->cflags, 'compiler flags available');
ok((Alien::SDL3::Native->libs // '') =~ /\S/, 'linker flags available');
diag 'cflags: ' . Alien::SDL3::Native->cflags;
diag 'libs: ' . Alien::SDL3::Native->libs;
done_testing;
