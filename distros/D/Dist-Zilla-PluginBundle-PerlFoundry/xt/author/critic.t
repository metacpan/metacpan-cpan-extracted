#!perl

use strict;
use warnings;

use Test::Perl::Critic %{+{
  "-profile" => "perlcriticrc",
}};
all_critic_ok(@{[
  "lib/Dist/Zilla/MintingProfile/PerlFoundry.pm",
  "lib/Dist/Zilla/PluginBundle/PerlFoundry.pm",
]});
