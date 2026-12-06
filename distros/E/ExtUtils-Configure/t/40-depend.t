use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $dir = Fixture::xs_dist(
    'xs/a.xs'          => "\n",
    'xs/b.xsh'         => "\n",
    'include/back.c'   => "\n",
    'include/deep/d.h' => "\n",
    'other/o.h'        => "\n",
);

Fixture::configure($dir,
    NAME         => 'Some::Dist',
    VERSION_FROM => 'lib/Some/Dist.pm',
    INC          => '-Iinclude',
    depend       => { 'extra.out' => 'extra.in', 'Dist.c' => 'typemap.mine' },
);
my $makefile = Fixture::read_file("$dir/Makefile");

is((Fixture::macro($makefile, 'EUC_FRAGMENTS'))[0], 'xs/a.xs xs/b.xsh', 'the fragments under xs/');
is((Fixture::macro($makefile, 'EUC_HEADERS'))[0],
    'include/back.c include/deep/d.h include/engine.h',
    'every header under include/, a level down too, and the .c files a unity build includes');
like($makefile, qr/^Dist\.c : \$\(EUC_FRAGMENTS\) typemap\.mine$/m,
    'the .c depends on the fragments, and on what the file said for the same target');
like($makefile, qr/^\$\(O_FILES\) : \$\(EUC_HEADERS\)$/m, 'every object depends on every header');
like($makefile, qr/^extra\.out : extra\.in$/m, 'a depend for another target is still there');

Fixture::configure($dir,
    NAME      => 'Some::Dist',
    OBJECT    => 'Dist$(OBJ_EXT) helper$(OBJ_EXT)',
    headers   => [ 'other/*.h', 'include/engine.h' ],
    fragments => 'xs/*.xs',
);
$makefile = Fixture::read_file("$dir/Makefile");
is((Fixture::macro($makefile, 'EUC_HEADERS'))[0], 'include/engine.h other/o.h', 'headers names other places');
is((Fixture::macro($makefile, 'EUC_FRAGMENTS'))[0], 'xs/a.xs', 'as fragments does');
like($makefile, qr/^Dist\$\(OBJ_EXT\) : \$\(EUC_HEADERS\)$/m, 'each object the file named depends on the headers');
like($makefile, qr/^helper\$\(OBJ_EXT\) : \$\(EUC_HEADERS\)$/m, 'the second as the first');

Fixture::configure($dir,
    NAME         => 'Some::Dist',
    VERSION_FROM => 'lib/Some/Dist.pm',
    XS           => { 'Dist.xs' => 'Dist.c' },
    macro        => { MINE => 'kept' },
);
$makefile = Fixture::read_file("$dir/Makefile");
like($makefile, qr/^Dist\.c : \$\(EUC_FRAGMENTS\)$/m, 'with XS given, the .c it names depends on the fragments');
is((Fixture::macro($makefile, 'MINE'))[0], 'kept', 'a macro the file gave is beside the ones the module adds');
is((Fixture::macro($makefile, 'EUC_VERSION'))[0], '0.01', 'which hold the version the Makefile was written for');

my $pure = Fixture::dist(
    'lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'),
    'include/notes.h'  => "\n",
);
Fixture::configure($pure, NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm');
unlike(Fixture::read_file("$pure/Makefile"), qr/^\s*: \$\(EUC_HEADERS\)/m,
    'a dist with no objects gets no rule with an empty target');

done_testing;
