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
unlike( slurp('README'), qr/same terms as Perl/, 'README no longer says "same terms as Perl"' );

for my $file ( sort glob 'lib/Date/*.pm lib/Date/DayOfWeek/*.pm' ) {
    my $pm = slurp($file);
    my ($section) = $pm =~ /^=head1 LICENSE\s*\n(.*?)^=/ms;
    ok( defined $section, "$file has a LICENSE section" );
    like( $section || '', qr/Apache License, Version 2\.0/, "$file names Apache 2.0" );
    like( $section || '', qr/Copyright 2001-2026 Rich Bowen\./, "$file has the copyright line" );
    unlike( $pm, qr/Artistic|same terms as Perl/i, "$file has no Artistic or Perl terms" );
}

like( slurp('Makefile.PL'), qr/'LICENSE'\s*=>\s*'apache_2_0'/,
    'Makefile.PL declares apache_2_0' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/date-dayofweek\.git},
    'Makefile.PL names the git repository' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/date-dayofweek/issues},
    'Makefile.PL names the issue tracker' );

done_testing();
