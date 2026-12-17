use ExtUtils::MakeMaker;
use strict;
use warnings;

# Check for a C compiler. XS is optional: if unavailable, the pure-Perl
# fallback in HTTP::Promise::Headers::PP is used automatically.
my $has_cc = !$ENV{PERL_HTTP_PROMISE_PP} && eval
{
    require ExtUtils::CBuilder;
    my $b = ExtUtils::CBuilder->new( quiet => 1 );
    $b->have_compiler;
};

sub MY::distsignature
{
    return << 'EOT';
distsignature : distmeta
	$(NOECHO) $(ABSPERLRUN) ./dev/cleanup.pl
	$(NOECHO) cd $(DISTVNAME) && $(ABSPERLRUN) -MExtUtils::Manifest=maniadd -e 'eval { maniadd({q{SIGNATURE} => q{Public-key signature (added by MakeMaker)}}) }' \
	  -e '	  or die "Could not add SIGNATURE to MANIFEST: $${'\''@'\''}"' --
	$(NOECHO) cd $(DISTVNAME) && $(TOUCH) SIGNATURE
	cd $(DISTVNAME) && cpansign -s
EOT
}

# Add inc/ to @INC during testing so stub modules are found.
sub MY::test_via_harness
{
    my( $self, $perl, $tests ) = @_;
    return( qq{\t$perl "-Iinc" "-Iblib/lib" "-Iblib/arch" }
          . qq{"-MExtUtils::Command::MM" "-MTest::Harness" }
          . qq{-e "undef *Test::Harness::Switches; test_harness(0, 'blib/lib', 'blib/arch')" }
          . qq{$tests\n} );
}

sub MY::test_via_script
{
    my( $self, $perl, $tests ) = @_;
    return( qq{\t$perl "-Iinc" "-Iblib/lib" "-Iblib/arch" $tests\n} );
}

my %WriteMakefileArgs = (
    NAME                => 'HTTP::Promise',
    VERSION_FROM        => 'lib/HTTP/Promise.pm',
    ABSTRACT_FROM       => 'lib/HTTP/Promise.pm',
    AUTHOR              => 'Jacques Deguest (jack@deguest.jp)',
    INSTALLDIRS         => ($] < 5.011 ? 'perl' : 'site'),
    PREREQ_PM           => {
        'constant'              => 0,
        'parent'                => 0,
        'strict'                => 0,
        'warnings'              => 0,
        'Cookie'                => 'v0.5.1',
        'CryptX'                => '0.091',
        'Cwd'                   => 0,
        'DateTime::Lite'        => 'v0.11.0',
        'DateTime::Format::Lite' => 'v0.1.3',
        'Encode'                => '3.19',
        'Errno'                 => 0,
        'Fcntl'                 => 0,
        'HTTP::Parser2::XS'     => '0.01',
        'IO::File'              => 0,
        'JSON'                  => '4.10',
        'JSON::XS'              => '4.03',
        'Module::Generic'       => 'v1.9.2',
        'Promise::Me'           => 'v0.6.1',
        'Regexp::Common'        => '2017060201',
        'Scalar::Util'          => '1.63',
        'Socket'                => '2.037',
        # URI::Fast is great, but only supports simple protocols
        # 'URI::Fast'             => '0.55',
        'Symbol'                => 0,
        'Time::HiRes'           => '1.9764',
        'URI'                   => '5.21',
        'URI::Encode::XS'       => '0.11',
        'URI::Escape::XS'       => '0.14',
        'URL::Encode::XS'       => '0.03',
        'Wanted'                => 'v0.1.2',
        'XSLoader'              => 0,
    },
    TEST_REQUIRES =>
    {
        'lib'               => 0,
        'IO::Select'        => '1.55',
        'IO::Socket::INET'  => '1.55',
        'POSIX'             => 0,
        # 'Test::HTTP::MockServer' => 'v0.0.1',
        # 'Test::HTTP::LocalServer' => '0.74',
        # 'HTTP::Daemon'  => '6.14',
        'Test::More'        => '1.302162',
        'Test::Pod'         => '1.52',
        'Test2::IPC'        => '1.302190',
        'Test2::V0'         => '0.000145',
        'utf8'              => 0,
    },
    LICENSE             => 'perl_5',
    MIN_PERL_VERSION    => 'v5.16.0',
    ( $has_cc
        ? (
            XS      => { 'HTTP-Promise.xs' => 'HTTP-Promise.c' },
            OBJECT  => 'HTTP-Promise$(OBJ_EXT)',
        )
        : ( XS => {}, C => [], OBJECT => '' )
    ),
    INC                 => '-I.',
    # Do not recurse into subdirectories (prevents old HTTP-Promise-vX.X.X/ directories from triggering a double execution of Makefile.PL)
    DIR                 => [],
    (MM->can('signature_target') ? (SIGN => 1) : ()),
    dist                => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', DIST_CP => 'cp' },
    clean               => { FILES => 'HTTP-Promise-* HTTP-Promise.c HTTP-Promise$(OBJ_EXT)' },
    ( eval { ExtUtils::MakeMaker->VERSION(6.46) } ? ( META_MERGE => {
        'meta-spec' => { version => 2 },
        dynamic_config => 1,
        no_index       =>
        {
            directory => [ 't', 'inc' ],
        },
        resources => {
        #    homepage    => undef,
            repository  => {
                url         => 'git@gitlab.com:deguest/HTTP-Promise.git',
                web         => 'https://gitlab.com/deguest/HTTP-Promise',
                type        => 'git',
            },
            bugtracker => {
                web         => 'https://gitlab.com/deguest/HTTP-Promise/issues',
            },
        },
    }) : ()),
);

WriteMakefile(%WriteMakefileArgs);
