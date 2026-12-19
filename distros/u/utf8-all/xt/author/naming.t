use strict;
use warnings;
use Test::More;

eval "use Test::Perl::Critic; use Perl::Critic::Policy::NamingConventions::Capitalization";
plan skip_all => 'Test::Perl::Critic required for testing naming conventions' if $@;

# Names this distribution exempts, added to the policy's own default exemptions
my %extra_exemptions = (
    package_exemptions    => 'utf8 all',
    subroutine_exemptions => '',
);
my %default = map { ($_->{name} => $_->{default_string} // '') }
    Perl::Critic::Policy::NamingConventions::Capitalization->supported_parameters;
my $profile = "[NamingConventions::Capitalization]\n"
    . join('', map { "$_ = $default{$_} $extra_exemptions{$_}\n" } sort keys %extra_exemptions);

# The in-memory profile keeps the distribution's own Perl::Critic settings out of this check
Test::Perl::Critic->import(
    '-profile'       => \$profile,
    '-single-policy' => 'NamingConventions::Capitalization',
);
all_critic_ok(grep { -d } qw(lib bin script));
