use v5.36;
use Test::More;
use FindBin;
use File::Spec;

# README.md must be what maint/pod2readme.pl makes of lib/Steriol.pm.
my $root = File::Spec->catdir($FindBin::Bin, File::Spec->updir);
chdir $root or die "$root: $!";
-e 'maint/pod2readme.pl' or plan skip_all => 'maint/pod2readme.pl is not here';
require './maint/pod2readme.pl';
open my $fh, '<:encoding(UTF-8)', 'README.md' or die "README.md: $!";
my $have = do { local $/; <$fh> };
is($have, main::readme_text(), 'README.md is in sync with the POD of lib/Steriol.pm');
done_testing;
