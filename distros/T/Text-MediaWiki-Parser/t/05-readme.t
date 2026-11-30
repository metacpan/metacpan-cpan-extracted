use strict;
use warnings;
use utf8;

use Test::More;
use File::Spec;
use FindBin qw($Bin);

my $readme = File::Spec->catfile( $Bin, '..', 'README.md' );
open my $fh, '<:encoding(UTF-8)', $readme
  or die "cannot read $readme: $!\n";
local $/;
my $markdown = <$fh>;
close $fh;

my @blocks = $markdown =~ /```perl\n(.*?)```/gs;
ok( @blocks >= 5, 'README contains the Perl examples' );

my $program = join "\n", @blocks;
my $ok;
my $output = '';
{
    local $SIG{__WARN__} = sub { };
    local *STDOUT;
    open STDOUT, '>', \$output or die "capture STDOUT: $!\n";
    $ok = eval $program;
}
ok( $ok, 'README Perl examples execute' ) or diag $@;

done_testing();
