use strict;
use warnings;

use FindBin;
use Test::Perl::Critic ( -profile => "$FindBin::Bin/../../.perlcriticrc" );

all_critic_ok('lib');
