use strict;
use warnings;
use ExtUtils::MakeMaker;
use lib 'inc';
use CheckCCVersion;
use Config;

check_cc_version ();

my $is_clang = ($Config{cc} =~ /clang/i) || 
               ($Config{ccversion} && $Config{ccversion} =~ /clang/i);
# On FreeBSD $Config{cc} returns "cc".
if ($Config{cc} eq 'cc') {
    my $ccversion = `$Config{cc} --version`;
    if ($ccversion =~ /clang/) {
        $is_clang = 1;
    }
}
my $cc_flags = $Config{ccflags};
if ($is_clang) {
    $cc_flags = $cc_flags . ' -Wno-compound-token-split-by-macro -Wno-macro-redefined ';
}

my $pm = 'lib/Gzip/Libdeflate.pm';
my $pod = 'lib/Gzip/Libdeflate.pod';
my $github = 'github.com/benkasminbullock/gzip-libdeflate';
my $repo = "https://$github";
WriteMakefile (
    NAME => 'Gzip::Libdeflate',
    VERSION_FROM => $pm,
    ABSTRACT_FROM => $pod,
    AUTHOR => 'Ben Bullock <benkasminbullock@gmail.com>',
    LICENSE => 'perl',
    PREREQ_PM => {
	'File::Slurper' => '0.012',
    },
    META_MERGE => {
	'meta-spec' => {
	    version => 2,
	},
        no_index => {
            directory => ['inc'],
        },
        resources => {
            repository => {
		type => 'git',
		url => "git://$github.git",
		web => $repo,
	    },
            bugtracker => {
		web => "$repo/issues",
	    },
        },
    },
    MIN_PERL_VERSION => '5.006001',
    OBJECT => 'Libdeflate.o',
    CCFLAGS => $cc_flags,
);
