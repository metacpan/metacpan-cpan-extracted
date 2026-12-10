use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

sub _probe_xgboost {
    my $use_sys = $ENV{PDL_USE_SYSTEM_LIBS};
    if (system('pkg-config', '--exists', 'xgboost') == 0) {
        my $cf = `pkg-config --cflags xgboost`;
        my $lb = `pkg-config --libs xgboost`;
        chomp($cf, $lb);
        return ($cf, $lb, 1) if $? == 0 && length($lb);
    }
    if ($use_sys || -f '/usr/include/xgboost/c_api.h') {
        for my $inc ('/usr/include', '/usr/local/include') {
            return ('-I' . $inc, '-lxgboost', 1) if -f $inc . '/xgboost/c_api.h';
        }
        die 'PDL_USE_SYSTEM_LIBS set but system XGBoost header (xgboost/c_api.h) not found; install libxgboost-dev' if $use_sys;
    }
    if (eval { require Alien::XGBoost; 1 }) {
        return (Alien::XGBoost->cflags // '', Alien::XGBoost->libs // '-lxgboost', 0);
    }
    warn "NA: XGBoost C library not found via pkg-config, system headers, or Alien::XGBoost. Install libxgboost-dev (Debian/Ubuntu) or Alien::XGBoost from CPAN.\n"; exit 0;
}

my ($cflags, $libs, $using_system) = _probe_xgboost();
my $pdl_inc = PDL::Core::Dev::PDL_INCLUDE();

WriteMakefile(
    NAME               => 'PDL::ML::Engine::XGBoost',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Engine/XGBoost.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Engine/XGBoost.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        ($using_system ? () : ('Alien::XGBoost' => '0.011')),
        'ExtUtils::MakeMaker' => '0',
        'PDL'                 => '2.093',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88', 'PDL::ML' => '0.002' },
    PREREQ_PM     => { 'PDL' => '2.093' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    XSMULTI       => 1,
    LIBS          => [ $libs ],
    clean         => { FILES => 'PDL-ML-Engine-XGBoost-* *.o XGBoost.bs XGBoost.c' },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Engine-XGBoost.git', web => 'https://github.com/PDLPorters/PDL-ML-Engine-XGBoost' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Engine-XGBoost/issues' },
        },
    },
);
