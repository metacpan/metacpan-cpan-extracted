use strict;
use warnings;
use Test::More;

if (!$ENV{AUTHOR_TESTING} && !$ENV{RELEASE_TESTING}) {
    plan skip_all => 'Author tests not required for installation';
}

eval { require Test::Perl::Critic; 1 }
    or plan skip_all => 'Test::Perl::Critic required to run critic tests';

Test::Perl::Critic->import(-profile => '.perlcriticrc');
all_critic_ok('lib');
