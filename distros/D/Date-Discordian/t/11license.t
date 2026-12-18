use strict;
use warnings;
use Test::More;

# The license is stated in three places, and they must agree.
sub slurp {
    my $file = shift;
    open( my $fh, '<', $file ) or die "$file: $!";
    local $/;
    return <$fh>;
}

like( slurp('LICENSE'), qr/Apache License\s+Version 2\.0, January 2004/,
    'LICENSE is the Apache License 2.0' );
unlike( slurp('LICENSE'), qr/Artistic/, 'LICENSE no longer has the Artistic License' );

my $pm = slurp('lib/Date/Discordian.pm');
my ($section) = $pm =~ /^=head1 LICENSE\s*\n(.*?)^=/ms;
ok( defined $section, 'the module has a LICENSE section' );
like( $section, qr/Apache License, Version 2\.0/, 'the LICENSE section names Apache 2.0' );
unlike( $pm, qr/Artistic/, 'the module no longer mentions the Artistic License' );

like( slurp('Makefile.PL'), qr/'LICENSE'\s*=>\s*'apache_2_0'/,
    'Makefile.PL declares apache_2_0' );

# The CPAN page links to the repository and the issue tracker.
like( slurp('Makefile.PL'), qr{github\.com/rbowen/date-discordian\.git},
    'Makefile.PL names the git repository' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/date-discordian/issues},
    'Makefile.PL names the issue tracker' );

done_testing();
