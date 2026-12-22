package WebService::OVHCloud;
$WebService::OVHCloud::VERSION = '0.001';
use v5.38;
use Object::Pad;

# ABSTRACT: OVHcloud API client built with Mojo::UserAgent and Object::Pad
# VERSION

use WebService::OVHCloud::Transport;
use WebService::OVHCloud::Resource::Domain;
use WebService::OVHCloud::Resource::DomainZone;

class WebService::OVHCloud 0.001;

our %ENDPOINTS = (
    'ovh-eu'        => 'https://eu.api.ovh.com/1.0',
    'ovh-ca'        => 'https://ca.api.ovh.com/1.0',
    'ovh-us'        => 'https://api.us.ovhcloud.com/1.0',
    'kimsufi-eu'    => 'https://eu.api.kimsufi.com/1.0',
    'kimsufi-ca'    => 'https://ca.api.kimsufi.com/1.0',
    'soyoustart-eu' => 'https://eu.api.soyoustart.com/1.0',
    'soyoustart-ca' => 'https://ca.api.soyoustart.com/1.0',
);

field $endpoint           :param = 'ovh-eu';
field $application_key    :param;
field $application_secret :param = undef;
field $consumer_key       :param = undef;
field $ua                 :param = undef;
field $t      :reader(transport);
field $domain :reader;
field $zone   :reader;

BUILD {
    my $url = $ENDPOINTS{$endpoint} // $endpoint;
    die "WebService::OVHCloud: unknown endpoint '$endpoint'\n" unless $url =~ m{^https?://};
    # The consumer key travels in a header: plain HTTP is only for local tests
    die "WebService::OVHCloud: endpoint must use https (http is only allowed for localhost)\n"
        unless $url =~ m{^https://} || $url =~ m{^http://(?:localhost|127\.0\.0\.1|\[::1\])(?::\d+)?(?:/|$)};
    $t = WebService::OVHCloud::Transport->new(
        endpoint           => $url,
        application_key    => $application_key,
        application_secret => $application_secret,
        consumer_key       => $consumer_key,
        ($ua ? (ua => $ua) : ()),
    );
    $domain = WebService::OVHCloud::Resource::Domain->new(t => $t);
    $zone   = WebService::OVHCloud::Resource::DomainZone->new(t => $t);
}

# Raw calls for anything without a resource class yet
method get    ($path, %q) { $t->request(GET    => $path, (%q ? (query => \%q) : ())) }
method post   ($path, $j = undef) { $t->request(POST   => $path, (defined $j ? (json => $j) : ())) }
method put    ($path, $j = undef) { $t->request(PUT    => $path, (defined $j ? (json => $j) : ())) }
method delete ($path)     { $t->request(DELETE => $path) }

method me                 { $self->get('/me') }
method current_credential { $self->get('/auth/currentCredential') }

# Ask OVH for a new consumer key. Returns { consumerKey, validationUrl, state }.
# The user must open validationUrl and log in before the key works.
#   $ovh->request_credentials(
#       access_rules => [ { method => 'GET', path => '/domain/*' } ],
#       redirection  => 'https://example.com/done',
#   );
method request_credentials (%a) {
    my $rules = $a{access_rules} or die "access_rules required\n";
    for my $r (@$rules) {
        die "access rule without path for $r->{method}\n" unless length($r->{path} // '');
    }
    my $res = $t->request(POST => '/auth/credential', unsigned => 1, json => {
        accessRules => $rules,
        ($a{redirection} ? (redirection => $a{redirection}) : ()),
    });
    $t->set_consumer_key($res->{consumerKey});
    return $res;
}

1;

__END__

=head1 NAME

WebService::OVHCloud - OVHcloud API client built with Mojo::UserAgent and Object::Pad

=head1 SYNOPSIS

  use WebService::OVHCloud;

  my $ovh = WebService::OVHCloud->new(
      endpoint           => 'ovh-eu',
      application_key    => $ENV{OVH_APP_KEY},
      application_secret => $ENV{OVH_APP_SECRET},
      consumer_key       => $ENV{OVH_CONSUMER_KEY},
  );

  say $ovh->me->{nichandle};
  say for @{ $ovh->domain->list };
  print $ovh->zone->export('example.com');

  # Anything else, raw:
  my $vps = $ovh->get('/vps');

=head1 DESCRIPTION

A small, modern client for the OVHcloud REST API. Requests are signed as
OVH requires, and the clock offset is taken from C</auth/time>. This is an
unofficial client, not affiliated with OVHcloud.

=head1 ENDPOINTS

C<ovh-eu> (default), C<ovh-ca>, C<ovh-us>, C<kimsufi-eu>, C<kimsufi-ca>,
C<soyoustart-eu>, C<soyoustart-ca>, or a full base URL. A base URL must use
C<https>; plain C<http> is accepted only for localhost.

=head1 GETTING KEYS

Create an application at L<https://eu.api.ovh.com/createApp/>, then call
L</request_credentials> or use L<https://eu.api.ovh.com/createToken/>.
Every access rule needs a path, e.g. C</domain/*>. A rule without one
grants nothing.

=head1 METHODS

=head2 new

Takes C<application_key> (required), C<application_secret>, C<consumer_key>,
C<endpoint> and C<ua> (a L<Mojo::UserAgent> to use instead of the default).
The secret and the consumer key are required for signed calls, that is,
everything except L</request_credentials>.

=head2 get

  my $data = $ovh->get('/domain/zone/example.com/record', fieldType => 'MX');

Signed GET. Extra arguments become the query string. Like all raw calls, it
returns the decoded JSON, or C<undef> if the response is empty. Paths are
used as given, so escape any special characters in them.

=head2 post

  $ovh->post($path, \%data);

Signed POST with an optional JSON body.

=head2 put

  $ovh->put($path, \%data);

Signed PUT with an optional JSON body.

=head2 delete

  $ovh->delete($path);

Signed DELETE.

=head2 me

Account details, from C</me>.

=head2 current_credential

Details of the credential in use, from C</auth/currentCredential>.

=head2 request_credentials

  my $res = $ovh->request_credentials(
      access_rules => [ { method => 'GET', path => '/domain/*' } ],
      redirection  => 'https://example.com/done',
  );
  say $res->{validationUrl};

Asks for a new consumer key and uses it from then on. Returns a hashref with
C<consumerKey>, C<validationUrl> and C<state>. The key does not work until
the user opens C<validationUrl> and logs in. C<redirection> is optional.

=head2 domain

The L<WebService::OVHCloud::Resource::Domain> object.

=head2 zone

The L<WebService::OVHCloud::Resource::DomainZone> object.

=head2 transport

The L<WebService::OVHCloud::Transport> object.

=head1 ERRORS

Failed calls throw a L<WebService::OVHCloud::Error>, both for HTTP errors and
for network errors. Incorrect usage, such as an unknown endpoint or missing
keys, dies with a plain string.

=head1 AUTHOR

SeHarrys <listas@nurmol.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by SeHarrys.

This is free software, licensed under The Artistic License 2.0 (GPL Compatible).

=cut
