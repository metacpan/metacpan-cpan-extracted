use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure ();

Fixture::compiler_or_skip();

my $dir = Fixture::xs_dist();

Fixture::configure($dir,
    NAME         => 'Some::Dist',
    VERSION_FROM => 'lib/Some/Dist.pm',
    INC          => '-Iinclude',
    objects      => ['src/*.c'],
    clean        => { FILES => 'mine.out' },
);
my $makefile = Fixture::read_file("$dir/Makefile");

is((Fixture::macro($makefile, 'OBJECT'))[0], '$(BASEEXT)$(OBJ_EXT) src/a$(OBJ_EXT) src/b$(OBJ_EXT)',
    "OBJECT is the dist's own object and one for each source");
for my $name (qw(a b)) {
    like($makefile, qr/^src\/$name\$\(OBJ_EXT\) : src\/$name\.c \$\(EUC_HEADERS\)\n\t\$\(CCCMD\) .* src\/$name\.c -o src\/$name\$\(OBJ_EXT\)$/m,
        "src/$name has a rule that depends on every header and writes into src/");
}
like($makefile, qr/mine\.out.*src\/a\$\(OBJ_EXT\) src\/b\$\(OBJ_EXT\)/s, 'both objects are in the clean list, after what the file gave');
is((Fixture::macro($makefile, 'EUC_FILES'))[0], 'include/engine.h src/a.c src/b.c', 'the sources are among the files watched');

Fixture::configure($dir,
    NAME    => 'Some::Dist',
    OBJECT  => 'Dist$(OBJ_EXT) src/a$(OBJ_EXT)',
    objects => ['src/*.c'],
);
is((Fixture::macro(Fixture::read_file("$dir/Makefile"), 'OBJECT'))[0],
    'Dist$(OBJ_EXT) src/a$(OBJ_EXT) src/b$(OBJ_EXT)', 'an OBJECT the file gave is kept and each object is in it once');

Fixture::configure($dir,
    NAME    => 'Some::Dist',
    OBJECT  => [ 'Dist$(OBJ_EXT)', 'src/b$(OBJ_EXT)' ],
    objects => ['src/*.c'],
);
is((Fixture::macro(Fixture::read_file("$dir/Makefile"), 'OBJECT'))[0],
    'Dist$(OBJ_EXT) src/b$(OBJ_EXT) src/a$(OBJ_EXT)', 'an OBJECT given as a list is read the same way');

my $clash = Fixture::xs_dist('dist.c' => "int x;\n");
ok(!eval { Fixture::configure($clash, NAME => 'Some::Dist', objects => ['dist.c']); 1 },
    'two objects that differ only by case are refused');
like($@, qr/Dist\$\(OBJ_EXT\).*differ only by case/, 'and the sentence names them');

done_testing;
