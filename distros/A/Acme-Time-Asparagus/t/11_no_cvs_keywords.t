use strict;
use warnings;
use Test::More;

# CVS expands these keywords on checkout. They have no place in a git
# repository. The pattern is built from pieces so that this file does
# not match itself.
my $kw  = join '|', qw(Id Date Author Source Log Header Revision RCSfile Name);
my $cvs = qr/\$(?:$kw)(?::[^\$\n]*)?\$|\$(?:$kw):/;

my @files = ( glob('lib/Acme/Time/*.pm'), glob('bin/*'), 'Makefile.PL',
    glob('t/*.t') );
ok( scalar @files, 'found files to check' );

for my $file (@files) {
    open( my $fh, '<', $file ) or die "$file: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    unlike( $text, $cvs, "$file has no CVS keywords" );
}

done_testing();
