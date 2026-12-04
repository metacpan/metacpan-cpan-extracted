use ExtUtils::MakeMaker 6.64;
use strict;
use warnings;

WriteMakefile(
    NAME         => 'GO::TermFinder',
    VERSION_FROM => 'lib/GO/TermFinder.pm',
    ABSTRACT     => 'Gene Ontology enrichment analysis and utilities',
    AUTHOR       => 'Gavin Sherlock <gsherloc@stanford.edu>',
    LICENSE      => 'mit',

    PREREQ_PM => {
        'Storable' => 0,
        'GD'       => 0,
        'GraphViz' => 0,
        'CGI'      => 0,
    },

    TEST_REQUIRES => {
        'Test::More' => '0.96',
    },

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',
    },

    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/gsherloc/GO-TermFinder.git',
                web  => 'https://github.com/gsherloc/GO-TermFinder',
            },
            bugtracker => {
                web => 'https://github.com/gsherloc/GO-TermFinder/issues',
            },
        },
    },
);

sub MY::postamble {
    return <<'MAKE_FRAG';

.PHONY: regenerate-swig

regenerate-swig:
	swig -perl -c++ -Inative -outdir lib/GO/TermFinder -o native/Native_wrap.cxx native/Native.i

MAKE_FRAG
}
