use strict;
use warnings;

use ExtUtils::MakeMaker;

WriteMakefile(
    NAME => 'InternetData',
    VERSION_FROM => 'lib/InternetData.pm',
    ABSTRACT => 'Official Perl client library for the InternetData API',
    AUTHOR => 'Mslm Dev <support@internetdata.io>',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.022',
    PREREQ_PM => {
        # The whole HTTP stack, the JSON codec, the event loop and the promises,
        # from one distribution with no non-core dependencies of its own. Every body
        # is decoded by Mojo::JSON, which a deeply nested one could exhaust before
        # 9.47 (CVE-2026-14803). 9.48 fixes two advisories in the CSRF helpers
        # (CPANSA-Mojolicious-2026-15747, -2026-77568), which this client never
        # calls; the floor still moves past them, as cpanm keeps any installed
        # copy that satisfies it. 9.55 counts a gzipped answer's inflated bytes
        # against max_response_size, where 9.54 counted the compressed ones, so
        # it is what bounds a JSON answer. 9.55 also sends the user name and
        # password of an HTTPS proxy to the server behind it, on every request
        # but the first of a connection, which 9.56 fixes.
        'Mojolicious' => '9.56',
        # Mojolicious makes TLS optional; the default base URL is HTTPS, so we do not.
        'IO::Socket::SSL' => '2.009',
        # The PKCE verifier's random bytes, which core perl has no secure source
        # for. IO::Socket::SSL 2.009 already requires this version.
        'Net::SSLeay' => '1.46',
    },
    # Safe to declare rather than fold into PREREQ_PM: TEST_REQUIRES needs
    # ExtUtils::MakeMaker 6.64, and perl 5.022000 already shipped 7.04_01.
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        keywords => [qw(
            ip-data ip-database asn geolocation mmdb network-data
            ip-intelligence dataset-download
        )],
        resources => {
            homepage => 'https://internetdata.io',
            repository => {
                type => 'git',
                url => 'https://github.com/internetdata/sdk-perl.git',
                web => 'https://github.com/internetdata/sdk-perl',
            },
            bugtracker => {
                web => 'https://github.com/internetdata/sdk-perl/issues',
            },
        },
        no_index => {
            directory => ['t'],
        },
    },
    # t/*.t only: integration/t installs this distribution from CPAN and tests
    # that, so it is neither shipped nor run from here.
    test => { TESTS => 't/*.t' },
    clean => { FILES => 'InternetData-*' },
);
