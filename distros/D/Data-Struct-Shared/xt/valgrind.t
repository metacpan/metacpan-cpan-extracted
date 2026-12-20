use strict;
use warnings;
use Config;
use Test::More;

plan skip_all => 'set VALGRIND=1 to run' unless $ENV{VALGRIND};
my ($valgrind) = grep { -x $_ } map { "$_/valgrind" } split /:/, $ENV{PATH};
plan skip_all => 'valgrind not found' unless $valgrind;

local $ENV{PERL_DESTRUCT_LEVEL} = 2;
is system($valgrind, '--leak-check=full', '--error-exitcode=42',
          '--errors-for-leak-kinds=definite', $Config{perlpath}, '-Mblib', 'eg/worker.pl'),
    0, 'worker example exits cleanly under Valgrind';

done_testing;
