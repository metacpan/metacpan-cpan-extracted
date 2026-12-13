#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use File::Find ();

# This is the engine and the terminal. The web application is a distribution of
# its own that uses this one, and nothing here knows of it.

plan skip_all => 'run from the distribution' unless -d 'include/rt';

my %found;
File::Find::find({ no_chdir => 1, wanted => sub {
    return unless -f && m/\.(?:pm|pod|h|xs)\z|\bbin\b/;
    open my $fh, '<', $_ or die "cannot read $_: $!";
    while (my $line = <$fh>) {
        push @{ $found{$File::Find::name} }, "$.: $line" if $line =~ m/\b(?:Punk|Hyperman|websocket|PSGI)\b/i;
    }
} }, qw/lib include xs bin/);
is_deeply(\%found, {}, 'nothing here knows of a web server');

# The engine's headers include nothing of what draws, and the drawing is reached
# from the binding alone.
for my $file (glob 'include/rt/*.h') {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my @asks = grep { m{^\s*#\s*include\s+"(?!rt/|rt_)} } <$fh>;
    is_deeply(\@asks, [], "$file stands on the engine alone");
}

# And what draws is not the engine's: it has floating point in it, and a vehicle
# is nothing to it.
for my $file (glob 'include/term/*.h') {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my @asks = grep { m/\brt_|^\s*#\s*include\s+"(?!term\/)/ } <$fh>;
    is_deeply(\@asks, [], "$file knows nothing of the engine");
}

# What there is to see stands on the engine, and perl stands on all of them.
for my $file (glob('include/view/*.h'), glob('include/rt/*.h'), glob('include/term/*.h')) {
    open my $fh, '<', $file or die "cannot read $file: $!";
    my @asks = grep { m/\bpTHX|\bSV \*|perl\.h/ } <$fh>;
    is_deeply(\@asks, [], "$file is C without perl");
}

done_testing;
