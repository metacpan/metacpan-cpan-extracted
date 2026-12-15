use 5.008001;
use strict;
use warnings;

use ExtUtils::MakeMaker;

my %args = (
    NAME             => 'Test::CodeAudit',
    AUTHOR           => 'Miller Hall <tmhall@cpan.org>',
    VERSION_FROM     => 'lib/Test/CodeAudit.pm',
    ABSTRACT_FROM    => 'lib/Test/CodeAudit.pm',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.008001',
    PREREQ_PM        => {
        'Carp'           => 0,
        'Encode'         => '2.23',
        'English'        => 0,
        'Exporter::Tiny' => '1.000000',
        'File::Find'     => 0,
        'Path::Tiny'     => '0.079',
        'Test::Builder'  => 0,
        're'             => 0,
    },
    TEST_REQUIRES => {
        'Exporter'              => '5.57',
        'Test::Builder::Tester' => 0,
        'Test::More'            => '0.96',
        'Test::Script'          => '1.29',
        'Test::Tester'          => '0.108',
    },
    # meta-spec 1.4, not 2: older MakeMaker (Perl 5.18's 6.66 and before)
    # drops every prerequisite from MYMETA given meta-spec 2
    META_MERGE => {
        resources => {
            repository => 'https://github.com/tmhall/perl-Test-CodeAudit.git',
            bugtracker => 'https://github.com/tmhall/perl-Test-CodeAudit/issues',
        },
        no_index => { directory => [qw(t xt)] },

        # The prerequisites never vary: the check below only moves the test
        # ones where old MakeMaker can see them
        dynamic_config => 0,
    },
    test => { TESTS => 't/*.t' },
);

# MakeMaker before 6.64 (Perl 5.10's is 6.55) has no TEST_REQUIRES
if ( !eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 } ) {
    my $test_requires = delete $args{TEST_REQUIRES};
    $args{PREREQ_PM} = { %{ $args{PREREQ_PM} }, %$test_requires };
}

WriteMakefile(%args);

package MY;

# lib/.perlcrc configures perlc for this repository; installed, it would
# mark site_perl as a lib directory for every perlc user
sub libscan {
    my ( $self, $path ) = @_;

    return '' if $path =~ m{(?:\A|/)\.perlcrc\z};

    return $self->SUPER::libscan($path);
}
