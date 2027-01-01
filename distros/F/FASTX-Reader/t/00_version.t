use strict;
use warnings;
use FindBin qw($RealBin);
use Test::More tests => 1;

# Verify that the version declared in lib/FASTX/Reader.pm matches
# the most recent version entry in the Changes file.

my $module_file  = "$RealBin/../lib/FASTX/Reader.pm";
my $changes_file = "$RealBin/../Changes";

open my $fh, '<', $module_file or die "Cannot open $module_file: $!";
my $module_version;
while (<$fh>) {
    if (/^\$FASTX::Reader::VERSION\s*=\s*'([^']+)'/) {
        $module_version = $1;
        last;
    }
}
close $fh;

open my $ch, '<', $changes_file or die "Cannot open $changes_file: $!";
my $changes_version;
while (<$ch>) {
    if (/^(\d+\.\d+[\d.]*)\s/) {
        $changes_version = $1;
        last;
    }
}
close $ch;

is($module_version, $changes_version,
    "Version in Reader.pm (${\($module_version//'undef')}) matches latest Changes entry (${\($changes_version//'undef')})");
