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
unlike( slurp('LICENSE'), qr/Artistic/, 'LICENSE has no Artistic License' );

my $pm = slurp('lib/Date/Easter.pm');
my ($section) = $pm =~ /^=head1 LICENSE\s*\n(.*?)^=/ms;
ok( defined $section, 'the module has a LICENSE section' );
like( $section, qr/Apache License, Version 2\.0/, 'the LICENSE section names Apache 2.0' );
like( $section, qr/Copyright 2000-2026 Rich Bowen\./, 'the copyright line is there' );
unlike( $pm, qr/Artistic|same terms as Perl/i, 'the module has no Perl license text' );

like( slurp('Makefile.PL'), qr/'LICENSE'\s*=>\s*'apache_2_0'/,
    'Makefile.PL declares apache_2_0' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/date-easter\.git},
    'Makefile.PL names the git repository' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/date-easter/issues},
    'Makefile.PL names the issue tracker' );

done_testing();
