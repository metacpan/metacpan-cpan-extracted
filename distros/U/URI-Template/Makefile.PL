BEGIN { push @INC, '.'; }
use inc::Module::Install 1.06;

if ( -e 'MANIFEST.SKIP' ) {
    system( 'pod2text lib/URI/Template.pm > README' );
}

perl_version '5.006';

name 'URI-Template';
# set before all_from, which would otherwise misread the POD's author list
author 'Brian Cassidy <brian.cassidy@gmail.com>';
author 'Ricardo SIGNES <cpan@semiotic.systems>';
all_from 'lib/URI/Template.pm';

requires 'URI';
requires 'URI::Escape';

test_requires 'Test::More';

repository 'http://github.com/bricas/uri-template';

WriteAll;
