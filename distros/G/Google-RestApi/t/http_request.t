use strict;
use warnings;

# Google::RestApi builds an HTTP::Request for every call. this runs in its own
# process, outside the unit tests, so nothing else has loaded HTTP::Request
# first (the oauth2 client would, via LWP) and hidden a missing 'use'.

use FindBin;
use lib "$FindBin::RealBin/../lib";

use Test::More tests => 2;

use Furl::Response;
use Google::RestApi;

ok $INC{'HTTP/Request.pm'}, 'Google::RestApi loads HTTP::Request itself';

{
  no warnings 'redefine';
  local *Furl::request = sub { Furl::Response->new(1, 200, 'OK', [], '{}'); };
  my $api = Google::RestApi->new(auth => Test::Auth->new);
  ok eval { $api->api(uri => 'https://www.googleapis.com/test'); 1 }, 'api call with non-oauth auth'
    or diag $@;
}

package Test::Auth;

sub new { bless {}, shift; }
sub headers { []; }
sub params { {}; }
