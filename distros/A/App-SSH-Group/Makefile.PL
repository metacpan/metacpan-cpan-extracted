use 5.008;
use strict;
use warnings;
use ExtUtils::MakeMaker;
my %requires = map { $_ => 0 } qw(IPC::Open2 IO::Select Getopt::Long Time::HiRes Encode Fcntl);
my %tests = ('Test::More'=>0,'File::Temp'=>0);
my %options;
$options{MIN_PERL_VERSION} = '5.008' if eval { ExtUtils::MakeMaker->VERSION(6.48) };
if (eval { ExtUtils::MakeMaker->VERSION(6.64) }) {
    $options{TEST_REQUIRES} = \%tests;
} else {
    %requires = (%requires, %tests);
}
$options{LICENSE} = 'perl' if eval { ExtUtils::MakeMaker->VERSION(6.31) };
if (eval { ExtUtils::MakeMaker->VERSION(6.46) }) {
    my $url = 'https://github.com/kawamurashingo/ssh-group';
    $options{META_MERGE} = {
        resources => { repository => "$url.git", bugtracker => "$url/issues", homepage => $url },
        no_index => { directory => [qw(author)] },
    };
}
WriteMakefile(
    NAME => 'App::SSH::Group',
    VERSION_FROM => 'lib/App/SSH/Group.pm',
    ABSTRACT_FROM => 'lib/App/SSH/Group.pm',
    AUTHOR => 'SHINGO',
    EXE_FILES => ['bin/ssh-group'],
    PREREQ_PM => \%requires,
    %options,
);
