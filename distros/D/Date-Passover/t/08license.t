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

for my $pm ( 'lib/Date/Passover.pm', 'lib/Date/GoldenNumber.pm' ) {
    my $text = slurp($pm);
    my ($section) = $text =~ /^=head1 LICENSE\s*\n(.*?)^=/ms;
    ok( defined $section, "$pm has a LICENSE section" );
    like( $section, qr/Apache License, Version 2\.0/,
        "$pm LICENSE section names Apache 2.0" );
    like( $section, qr/Copyright 2001-2026 Rich Bowen/, "$pm copyright line" );
    unlike( $text, qr/Artistic|same terms as Perl/i,
        "$pm does not mention the old license" );
}

my $mf = slurp('Makefile.PL');
like( $mf, qr/LICENSE\s*=>\s*'apache_2_0'/, 'Makefile.PL declares apache_2_0' );
like( $mf, qr{github\.com/rbowen/date-passover\.git},
    'Makefile.PL names the git repository' );
like( $mf, qr{github\.com/rbowen/date-passover/issues},
    'Makefile.PL names the issue tracker' );

done_testing();
