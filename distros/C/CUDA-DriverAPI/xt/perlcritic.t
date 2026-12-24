use v5.40;
use FindBin;
use Test::More;

# ./Build test runs xt/ in any git checkout, where the develop prerequisites
# may be missing. Release testing, author testing and CI still require them.
unless (eval { require Test::Perl::Critic; 1 }) {
    die "Test::Perl::Critic is required: $@" if $ENV{RELEASE_TESTING} || $ENV{AUTHOR_TESTING} || $ENV{CI};
    plan skip_all => "Test::Perl::Critic is not installed (a develop prerequisite)";
}
Test::Perl::Critic->import(-profile => "$FindBin::Bin/perlcriticrc");

Test::Perl::Critic::all_critic_ok('lib', 'builder');
