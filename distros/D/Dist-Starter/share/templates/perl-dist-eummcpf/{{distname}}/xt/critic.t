use File::Spec::Functions qw( catfile updir );

use Test2::V1 -pragmas;

use Test2::Require::ReleaseTesting;
use Test2::Require::Module 'Test::Perl::Critic';

use Test::Perl::Critic -profile => catfile( updir(), '.perlcriticrc' );

all_critic_ok 'Makefile.PL', 'MY.pm', 't', 'lib', grep { -d } qw( xt bin script )
