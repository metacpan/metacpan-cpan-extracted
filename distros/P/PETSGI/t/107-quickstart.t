use strict;
use warnings;
use Test::More;

# Exercise the code readers actually copy, including its imports.
open my $pod, '<', 'lib/PETSGI/Manual/QuickStart.pod' or die $!;
my $text = do { local $/; <$pod> };
close $pod;
my ($code) = $text =~ /^(  use strict;.*?^  printf .*?;)\r?$/ms;
ok defined($code), 'found the offline example' or BAIL_OUT('missing quick start');
open my $out, '-|', $^X, '-Ilib', '-e', $code or die $!;
my $result = do { local $/; <$out> };
ok close($out), 'offline example exits successfully';
is $result, "HELLO.PRG loads at \$0401\n", 'PET BASIC load address';
done_testing;
