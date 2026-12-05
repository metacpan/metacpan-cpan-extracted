use strict;
use Config;
use Test::More;
use IPC::Open2;

my $inventory = require "./binaries.pl";
my ($major) = split /\./, $inventory->{version};
my $exe = "blib/script/alien-tclsh$major$Config{_exe}";

ok -f $exe, "native executable staged";

my $pid = IPC::Open2::open2 (my $out, my $in, $exe);
print $in "puts [info patchlevel]\nflush stdout\n";
my $version = <$out>;
chomp $version if defined $version;
is $version, $inventory->{version}, "Tcl version via pipe";

print $in "puts [expr {6 * 7}]\nflush stdout\n";
my $answer = <$out>;
chomp $answer if defined $answer;
is $answer, "42", "second command on same pipe";

SKIP: {
   skip "set ALIEN_TCLSH_TEST_TK with a usable display", 1 unless $ENV{ALIEN_TCLSH_TEST_TK};

   print $in 'catch {package require Tk} result; puts $result; flush stdout', "\n";
   my $tk = <$out>;
   chomp $tk if defined $tk;
   is $tk, $inventory->{version}, "Tk version";
}

print $in "exit\n";
close $in;
close $out;
waitpid $pid, 0;
is $?, 0, "shell exits successfully";

done_testing;
