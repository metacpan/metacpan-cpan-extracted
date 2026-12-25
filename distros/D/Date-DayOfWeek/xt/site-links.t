use strict;
use warnings;
use Test::More;

# Author test: every outside link in the built site still works. It needs
# the network, so it runs only when the author asks (AUTHOR_TESTING=1 or
# RELEASE_TESTING=1), never from make test.

plan skip_all => 'Set AUTHOR_TESTING=1 to check the outside links'
    unless $ENV{AUTHOR_TESTING} || $ENV{RELEASE_TESTING};

use File::Spec;
use File::Temp qw( tempdir );
use HTTP::Tiny;

my $out = tempdir( CLEANUP => 1 );
system( $^X, '-Ilib', 'tools/build-site', '--out', $out ) == 0 or BAIL_OUT('tools/build-site failed');

my %url;
for my $page ( glob( File::Spec->catfile( $out, '*.html' ) ), glob( File::Spec->catfile( $out, 'traditions', '*.html' ) ) ) {
    open my $fh, '<:utf8', $page or die "$page: $!";
    my $html = do { local $/; <$fh> };
    close $fh;
    for my $u ( $html =~ /href="(https?:[^"]+)"/g ) {
        $u =~ s/&amp;/&/g;
        $url{$u} = 1;
    }
}

my $http = HTTP::Tiny->new( timeout => 20, agent => 'Date-DayOfWeek-link-check' );
for my $u ( sort keys %url ) {
    my $r = $http->head($u);
    $r = $http->get($u) unless $r->{success};
    ok( $r->{success}, "$u is reachable" ) or diag "$r->{status} $r->{reason}";
}

done_testing();
