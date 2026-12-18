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

like( slurp('Makefile.PL'), qr/LICENSE\s*=>\s*'apache_2_0'/,
    'Makefile.PL declares apache_2_0' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/acme-time-asparagus\.git},
    'Makefile.PL names the git repository' );
like( slurp('Makefile.PL'), qr{github\.com/rbowen/acme-time-asparagus/issues},
    'Makefile.PL names the issue tracker' );

for my $pm ( glob('lib/Acme/Time/*.pm') ) {
    my $text = slurp($pm);
    my ($section) = $text =~ /^=head1 LICENSE\s*\n(.*?)^=/ms;
    ok( defined $section, "$pm has a LICENSE section" );
    like( $section || '', qr/Apache License, Version 2\.0/,
        "$pm names Apache 2.0" );
    unlike( $text, qr/Artistic|same terms as Perl/i,
        "$pm does not mention the old license" );
}

done_testing();
