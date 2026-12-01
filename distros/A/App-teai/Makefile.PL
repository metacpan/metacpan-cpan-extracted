use v5.36;
use ExtUtils::MakeMaker;

die "OS unsupported\n" unless $^O eq 'linux';

WriteMakefile(
    NAME             => 'App::teai',
    VERSION_FROM     => 'lib/App/teai.pm',
    ABSTRACT_FROM    => 'lib/App/teai.pm',
    AUTHOR           => 'vividsnow',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.036',
    EXE_FILES        => ['bin/teai'],
    PREREQ_PM        => {
        'Cwd'              => 0,
        'Digest::SHA'      => 0,
        'Exporter'         => 0,
        'File::Path'       => 0,
        'File::Spec'       => 0,
        'IO::Handle'       => 0,
        'Scalar::Util'     => 0,
        'EV'               => 0,
        'EV::Nats'         => '0.09',
        'Cpanel::JSON::XS' => '4.19',
        'MIME::Base64'     => 0,
        'Encode'           => 0,
        'Errno'            => 0,
        'Getopt::Long'     => 0,
        'Fcntl'            => 0,
        'POSIX'            => 0,
        'Time::HiRes'      => 0,
        'Time::Local'      => '1.27',
        'IO::Select'       => 0,
        'IO::Socket::IP'   => 0,
    },
    TEST_REQUIRES    => {
        'Test::More'       => '0.96',
        'File::Temp'       => 0,
        'JSON::PP'         => 0,
        'IO::Socket::INET' => 0,
    },
    META_MERGE       => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/vividsnow/perl5-app-teai.git',
                web  => 'https://github.com/vividsnow/perl5-app-teai',
            },
            bugtracker => { web => 'https://github.com/vividsnow/perl5-app-teai/issues' },
        },
        prereqs     => { runtime => { recommends => { Feersum => '1.509' } } },
        no_index => { directory => [qw(xt eg)] },
    },
);
