use strict;
use warnings;

use ExtUtils::MakeMaker ();
use List::Util qw(all);
use Test::More;
use version ();

if ( my $skip_reason = skip_reason_for_cpan_changes() ) {
    plan skip_all => $skip_reason;
} else {
    plan tests => 2;
}

my @releases = CPAN::Changes->load('Changes')->releases;

# Most important to users first
my @categories = qw(Incompatible Added Changed Fixed Internal);

subtest 'every change is under a category heading' => sub {
    plan tests => scalar @releases;

    my %is_category = map { $_ => 1 } @categories;

    for my $release (@releases) {
        my @groups         = $release->groups;
        my $is_categorized = @groups && all { $is_category{$_} } @groups;

        # CPAN::Changes files a change with no heading under ''
        ok( $is_categorized, $release->version . ' has every change under a category' )
            or diag 'Headings found: ', join( ' ', map { $_ eq '' ? '(none)' : "[$_]" } @groups ), "\n",
            'Put each change under one of: ', join( ' ', map {"[$_]"} @categories );
    }
};

my ($newest_version) = sort { version->parse($b) <=> version->parse($a) } map { $_->version } @releases;
is( $newest_version, MM->parse_version('lib/Data/Dig/XS.pm'), "the newest version in Changes is Data::Dig::XS's \$VERSION" )
    or diag 'Bump $VERSION and add a Changes entry for it in the same pull request.';

# CI sets AUTHOR_TESTING, so a missing CPAN::Changes fails there
sub skip_reason_for_cpan_changes {
    my $loaded = eval { require CPAN::Changes; 1 };
    die "CPAN::Changes is not installed, and AUTHOR_TESTING is set: $@"
        if !$loaded && $ENV{AUTHOR_TESTING};

    my $skip_reason = $loaded ? '' : 'CPAN::Changes is not installed';

    return $skip_reason;
}
