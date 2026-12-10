package Dirty;
use File::Temp qw(tempdir);
sub debug { $DB::single = 1; return tempdir() }
1;
