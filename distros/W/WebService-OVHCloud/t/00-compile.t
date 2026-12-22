use v5.38;
use Test::More;

use_ok $_ for qw(
  WebService::OVHCloud
  WebService::OVHCloud::Error
  WebService::OVHCloud::Transport
  WebService::OVHCloud::Resource::Domain
  WebService::OVHCloud::Resource::DomainZone
);

done_testing;
