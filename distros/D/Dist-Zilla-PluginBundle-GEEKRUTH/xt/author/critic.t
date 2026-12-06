#!perl

use strict;
use warnings;

use Test::Perl::Critic %{+{
  "-profile" => "perlcritic.rc",
}};
all_critic_ok(@{[
  "lib/Dist/Zilla/MintingProfile/GEEKRUTH.pm",
  "lib/Dist/Zilla/PluginBundle/GEEKRUTH.pm",
]});
