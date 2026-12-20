use strict;
use warnings;
use Test::More;
use Config;

plan skip_all => 'set ASAN=1 after building with -fsanitize=address' unless $ENV{ASAN};
my $cc = $Config{cc} || 'cc';
my $asan = `$cc -print-file-name=libasan.so`;
chomp $asan;
plan skip_all => 'libasan not found' unless -f $asan;
is system('env', "LD_PRELOAD=$asan", 'ASAN_OPTIONS=detect_leaks=0', 'make', 'test'),
    0, 'ASan suite';
done_testing;
