use strict;
use warnings;
use ExtUtils::MakeMaker;
use Module::Metadata;

my %provides;
for my $file (
    'lib/Text/MediaWiki/Parser.pm',
    glob('lib/Text/MediaWiki/Parser/*.pm'),
    glob('lib/Text/MediaWiki/Parser/Node/*.pm'),
  )
{
    my $meta = Module::Metadata->new_from_file($file);
    my $name = $meta->name or next;
    $provides{$name} = {
        file    => $file,
        version => '' . $meta->version,
    };
}

WriteMakefile(
    NAME             => 'Text::MediaWiki::Parser',
    VERSION_FROM     => 'lib/Text/MediaWiki/Parser.pm',
    ABSTRACT         => 'Parse MediaWiki wikicode into a navigable node tree',
    AUTHOR           => 'Valerii Dundukov aka chicagoist <le.legioner@gmail.com>',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.036',
    CONFIGURE_REQUIRES => {
        'Module::Metadata' => 0,
    },
    PREREQ_PM        => {
        'Exporter' => 0,
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        provides    => \%provides,
        resources => {
            license => ['https://opensource.org/license/mit'],
            repository => {
                type => 'git',
                url  => 'https://github.com/chicagoist/Text-MediaWiki-Parser.git',
                web  => 'https://github.com/chicagoist/Text-MediaWiki-Parser',
            },
            bugtracker => {
                web => 'https://github.com/chicagoist/Text-MediaWiki-Parser/issues',
            },
        },
    },
);
