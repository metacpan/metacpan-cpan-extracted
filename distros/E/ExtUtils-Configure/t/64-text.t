use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

my $lddl = '-shared -fstack-protector';
my $dir  = Fixture::dist('funclist.txt' => "pdfmake_one\npdfmake_two\n");

sub args {
    my ($os, $name, @more) = @_;
    local $ExtUtils::Configure::OS = $os;
    local $ExtUtils::Configure::CONFIG = { %Config, lddlflags => $lddl, gccversion => '8.3.0' };
    return Fixture::in_dir($dir, sub { return ExtUtils::Configure::arguments(NAME => $name, VERSION => '1', @more) });
}

my @proto = qw(object_register_type_xs object_register_type_xs_ex object_get_registered_type);

my @today = (
    [ 'File::Raw', { all => 1, soname => 1, implib => 1, os => '!openbsd' },
      "$lddl -Wl,--export-dynamic -Wl,-soname,Raw.so",
      "$lddl -Wl,--export-all-symbols -Wl,--out-implib=blib/arch/auto/File/Raw/libRaw.dll.a" ],
    [ 'Tie::OrderedHash', { all => 1, soname => 1, implib => 1, os => '!openbsd' },
      "$lddl -Wl,--export-dynamic -Wl,-soname,OrderedHash.so",
      "$lddl -Wl,--export-all-symbols -Wl,--out-implib=blib/arch/auto/Tie/OrderedHash/libOrderedHash.dll.a" ],
    [ 'File::Raw::Archive', { all => 1, soname => 1, implib => 1 },
      "$lddl -Wl,--export-dynamic -Wl,-soname,Archive.so",
      "$lddl -Wl,--export-all-symbols -Wl,--out-implib=blib/arch/auto/File/Raw/Archive/libArchive.dll.a" ],
    [ 'Object::Proto', { all => 1, names => \@proto },
      "$lddl -Wl,--export-dynamic", "$lddl -Wl,--export-all-symbols", \@proto ],
    [ 'PDF::Make', { all => 1, file => 'funclist.txt' },
      "$lddl -Wl,--export-dynamic", "$lddl -Wl,--export-all-symbols", [ 'pdfmake_one', 'pdfmake_two' ] ],
    [ 'Func::Util', 'all',
      "$lddl -Wl,--export-dynamic", "$lddl -Wl,--export-all-symbols" ],
);

for my $dist (@today) {
    my ($name, $exports, $linux, $windows, $funclist) = @$dist;
    my $on_linux = args('linux', $name, exports => $exports);
    is($on_linux->{LDDLFLAGS}, $linux, "$name on linux: LDDLFLAGS is what its Makefile.PL writes today");
    is(args('MSWin32', $name, exports => $exports)->{LDDLFLAGS}, $windows, "$name on MSWin32 under gcc: the same");
    if ($funclist) {
        is_deeply($on_linux->{FUNCLIST}, $funclist, "$name: FUNCLIST");
        is_deeply($on_linux->{DL_FUNCS}, { $name => [] }, "$name: DL_FUNCS");
    }
    else {
        ok(!exists $on_linux->{FUNCLIST}, "$name: no FUNCLIST, as today");
    }
}

for my $name ('File::Raw', 'Tie::OrderedHash') {
    ok(!exists args('openbsd', $name, exports => $today[0][1])->{LDDLFLAGS},
        "$name on openbsd: nothing, as its Makefile.PL leaves openbsd out today");
}

done_testing;
