use strict;
use warnings;
use Test::More;
use Config;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

my $dir = Fixture::dist();

my $lddl = '-shared -L/usr/local/lib';

sub args {
    my ($os, $config, @more) = @_;
    local $ExtUtils::Configure::OS = $os;
    local $ExtUtils::Configure::CONFIG = { %Config, lddlflags => $lddl, gccversion => '', %$config };
    return Fixture::in_dir($dir, sub { return ExtUtils::Configure::arguments(NAME => 'File::Raw', @more) });
}

for my $os (qw(linux freebsd openbsd netbsd dragonfly)) {
    is(args($os, {}, exports => 'all')->{LDDLFLAGS}, "$lddl -Wl,--export-dynamic",
        "$os: perl's own link flags and then --export-dynamic");
}

for my $os (qw(MSWin32 cygwin msys)) {
    is(args($os, { gccversion => '8.3.0' }, exports => 'all')->{LDDLFLAGS}, "$lddl -Wl,--export-all-symbols",
        "$os under gcc: --export-all-symbols");
    ok(!exists args($os, { cc => 'cl' }, exports => 'all')->{LDDLFLAGS}, "$os under cl: nothing on the link line");
}

for my $os (qw(darwin solaris haiku)) {
    ok(!exists args($os, {}, exports => 'all')->{LDDLFLAGS}, "$os: nothing on the link line");
}

is(args('linux', {}, exports => { all => 1, soname => 1 })->{LDDLFLAGS},
    "$lddl -Wl,--export-dynamic -Wl,-soname,Raw.so", 'soname names the library after the last word of the module');
is(args('MSWin32', { gccversion => '8.3.0' }, exports => { all => 1, soname => 1, implib => 1 })->{LDDLFLAGS},
    "$lddl -Wl,--export-all-symbols -Wl,--out-implib=blib/arch/auto/File/Raw/libRaw.dll.a",
    'implib writes an import library under blib/arch/auto, and soname is for GNU ld only');
ok(!exists args('linux', {}, exports => { implib => 1 })->{LDDLFLAGS}, 'implib alone writes nothing under GNU ld');

is(args('linux', {}, exports => 'all', LDDLFLAGS => '-mine')->{LDDLFLAGS}, '-mine -Wl,--export-dynamic',
    'an LDDLFLAGS the file gave is kept and comes first');

ok(!exists args('openbsd', {}, exports => { all => 1, os => '!openbsd' })->{LDDLFLAGS}, 'os says where the flags are written: not on openbsd');
is(args('linux', {}, exports => { all => 1, os => '!openbsd' })->{LDDLFLAGS}, "$lddl -Wl,--export-dynamic", 'and still on linux');

ok(!exists args('linux', {})->{LDDLFLAGS}, 'no exports, no LDDLFLAGS');
ok(!exists args('linux', {}, exports => [])->{LDDLFLAGS}, 'nor for an empty list');

done_testing;
