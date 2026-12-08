use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CppGuess;

sub _probe_sentencepiece {
    my $use_sys = $ENV{PDL_USE_SYSTEM_LIBS};
    if (system('pkg-config', '--exists', 'sentencepiece') == 0) {
        my $cf = `pkg-config --cflags sentencepiece`;
        my $lb = `pkg-config --libs sentencepiece`;
        chomp($cf, $lb);
        return ($cf, $lb, 1) if $? == 0 && length($lb);
    }
    if ($use_sys || -f '/usr/include/sentencepiece_processor.h') {
        for my $inc ('/usr/include', '/usr/local/include') {
            return ('-I' . $inc, '-lsentencepiece', 1) if -f $inc . '/sentencepiece_processor.h';
        }
        die 'PDL_USE_SYSTEM_LIBS set but system SentencePiece header (sentencepiece_processor.h) not found; install libsentencepiece-dev' if $use_sys;
    }
    if (eval { require Alien::SentencePiece; 1 }) {
        return (Alien::SentencePiece->cflags // '', Alien::SentencePiece->libs // '-lsentencepiece', 0);
    }
    warn "NA: SentencePiece C++ library not found via pkg-config, system headers, or Alien::SentencePiece. Install libsentencepiece-dev (Debian/Ubuntu) or Alien::SentencePiece from CPAN.\n";
    exit 0;
}

my ($cflags, $libs, $using_system) = _probe_sentencepiece();
if ($using_system && $libs !~ /-labsl_status\b/ && system('pkg-config', '--exists', 'absl_status') == 0) {
    my $absl_libs = `pkg-config --libs absl_status`;
    chomp $absl_libs if defined $absl_libs;
    $libs .= ' ' . $absl_libs if $? == 0 && length($absl_libs);
}
my $guess    = ExtUtils::CppGuess->new();
my %cpp_opts = $guess->makemaker_options();
$cpp_opts{CCFLAGS} = ($cpp_opts{CCFLAGS} // '') . ' -std=c++17';

WriteMakefile(
    NAME               => 'PDL::ML::Token::SentencePiece',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/ML/Token/SentencePiece.pm',
    ABSTRACT_FROM      => 'lib/PDL/ML/Token/SentencePiece.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        ($using_system ? () : ('Alien::SentencePiece' => '0.011')),
        'ExtUtils::MakeMaker'  => '0',
        'ExtUtils::CppGuess'   => '0.26',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88' },
    PREREQ_PM     => { 'PDL' => '2.080', 'Carp' => '0' },
    %cpp_opts,
    INC           => '-I. ' . $cflags,
    LIBS          => [ $libs ],
    XSOPT         => '-C++',
    clean         => { FILES => 'PDL-ML-Token-SentencePiece-* *.o SentencePiece.bs SentencePiece.c' },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-ML-Token-SentencePiece.git', web => 'https://github.com/PDLPorters/PDL-ML-Token-SentencePiece' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-ML-Token-SentencePiece/issues' },
        },
    },
);
