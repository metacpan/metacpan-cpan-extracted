use strict;
use warnings;
use Test::More tests => 3;

use_ok('WebService::IGamingTools');
use_ok('WebService::IGamingTools::Error');
is( $WebService::IGamingTools::VERSION, '0.01', 'version' );
diag("Testing WebService::IGamingTools $WebService::IGamingTools::VERSION, Perl $], $^X");
