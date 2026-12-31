use 5.020;
use strict;
use warnings;

use ExtUtils::MakeMaker;
use lib 'lib';
use Alien::RiceMath::Install ();

# No archive for this platform: say so and end with 0, with no Makefile (CPAN Testers rule).
if (   !length( $ENV{ALIEN_RICEMATH_ARCHIVES} // q{} )
    && !eval { Alien::RiceMath::Install->platform; 1 } )
{
    print "OS unsupported: no ricemath C library archive for $^O\n";
    exit 0;
}

WriteMakefile(
    NAME             => 'Alien::RiceMath',
    VERSION_FROM     => 'lib/Alien/RiceMath.pm',
    ABSTRACT_FROM    => 'lib/Alien/RiceMath.pm',
    AUTHOR           => 'Kevin J. Rice <info@ricemath.com>',
    MIN_PERL_VERSION => '5.020',
    PREREQ_PM        => {
        'Archive::Tar'       => 0,
        'Digest::SHA'        => 0,
        'HTTP::Tiny'         => 0,
        'IO::Compress::Gzip' => 0,
        'IO::Socket::SSL'    => '1.42',
        'Net::SSLeay'        => '1.49',
    },
    TEST_REQUIRES => { 'Test2::V0' => 0 },
    LICENSE       => 'mit',
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        license     => [qw(mit apache_2_0)],
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-beams.git',
                web  => 'https://github.com/ricemath/ricemath-beams',
            },
        },
    },
);

# The install step runs during make. It reads ALIEN_RICEMATH_ARCHIVES or downloads.
sub MY::postamble {
    return <<'MAKE';
pure_all :: alien_install

alien_install :
	$(PERLRUN) -Ilib -MAlien::RiceMath::Install -e 'my @m = Alien::RiceMath::Install->read_manifest(q{share/manifest.tsv}); Alien::RiceMath::Install->install(manifest => \@m, share => q{blib/lib/auto/share/dist/Alien-RiceMath})'
MAKE
}
