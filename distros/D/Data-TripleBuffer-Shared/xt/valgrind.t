use strict;
use warnings;
use Test::More;
use Config;

plan skip_all => 'set VALGRIND=1 to run' unless $ENV{VALGRIND};
my $valgrind = `which valgrind 2>/dev/null`;
chomp $valgrind;
plan skip_all => 'valgrind not found' unless $valgrind && -x $valgrind;
local $ENV{PERL_DESTRUCT_LEVEL} = 2;
my $run = "$valgrind --trace-children=yes --leak-check=full --error-exitcode=42 "
    . "--errors-for-leak-kinds=definite $Config{perlpath}";
is system('make', 'test', "FULLPERLRUN=$run"), 0, 'Valgrind suite';
done_testing;
