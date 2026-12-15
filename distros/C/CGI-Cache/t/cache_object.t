use strict;
use warnings;

use Test::More tests => 4;

use CGI::Cache;

#-----------------------------------------------------------------------------------------------------------------------

# The smallest cache that setup() accepts: get, set, remove and clear, like CHI and Cache::Cache
{
  package Test::HashCache;

  sub new { return bless {}, shift }
  sub get { return $_[0]{$_[1]} }
  sub set { $_[0]{$_[1]} = $_[2]; return }
  sub remove { delete $_[0]{$_[1]}; return }
  sub clear { %{ $_[0] } = (); return }
}

#-----------------------------------------------------------------------------------------------------------------------

my $cache = Test::HashCache->new();

open my $first, '>', \my $first_output or die "Can't open an in-memory file: $!";

CGI::Cache::setup({ cache => $cache, watched_output_handle => $first });
CGI::Cache::set_key('cache object');

ok(CGI::Cache::start(), 'Nothing cached yet');

print $first "Generated\n";

CGI::Cache::stop();

is_deeply([values %$cache], ["Generated\n"], 'Output stored in the given cache');

open my $second, '>', \my $second_output or die "Can't open an in-memory file: $!";

CGI::Cache::setup({ cache => $cache, watched_output_handle => $second });
CGI::Cache::set_key('cache object');

ok(!CGI::Cache::start(), 'Output served from the given cache');
is($second_output, "Generated\n", 'Cached output printed');
