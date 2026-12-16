package SimpleDNSPlus;

use 5.014;
use strict;
use warnings;

use SimpleDNSPlus::API::V1;
use SimpleDNSPlus::API::V2;
use SimpleDNSPlus::Arguments;
use SimpleDNSPlus::Error::Unsupported;
use SimpleDNSPlus::Operations;
use SimpleDNSPlus::RecordTypes;
use SimpleDNSPlus::Server;
use SimpleDNSPlus::Transport;

# The operations, which are most of this class's methods, are in these: one for each part of
# the server. They are pieces of this class and not classes to make objects of, and every
# name in them is taken as if it were written here.
use parent qw(
  SimpleDNSPlus::Operations::DNSSEC
  SimpleDNSPlus::Operations::Hosts
  SimpleDNSPlus::Operations::Records
  SimpleDNSPlus::Operations::Server
  SimpleDNSPlus::Operations::ZoneFiles
  SimpleDNSPlus::Operations::ZoneGroups
  SimpleDNSPlus::Operations::ZoneVersions
  SimpleDNSPlus::Operations::Zones
);

our $VERSION = '4.01';

my $CHECK = 'SimpleDNSPlus::Arguments';

my $NOT_ASCII = qr/[^\x00-\x7F]/;

# Before this version a comment keeps only ASCII, like the data of a record on every one.
my $FIRST_WITH_ANY_COMMENT = '6.0';

sub new {
  my ($class, %arguments) = @_;
  my %stated    = (api => delete $arguments{api}, version => delete $arguments{server_version});
  my $transport = SimpleDNSPlus::Transport->new(%arguments);
  my $server    = SimpleDNSPlus::Server->new(transport => $transport, %stated);
  return bless { transport => $transport, server => $server }, $class;
}

sub url            { return $_[0]{transport}->url }
sub user_agent     { return $_[0]{transport}->user_agent }
sub server_version { return $_[0]{server}->version }
sub api            { return $_[0]{server}->api }

sub request {
  my ($self, @request) = @_;
  return $self->{transport}->request(@request);
}

sub supports {
  my ($self, $operation) = @_;
  $CHECK->refuse(
    'operation',
    'Which operation? They are: ' . join ', ',
    SimpleDNSPlus::Operations->names
  ) if !defined $operation;
  $CHECK->refuse('operation', "There is no operation '$operation'")
    if !SimpleDNSPlus::Operations->is_known($operation);

  my $server = $self->{server};
  return 0 if !SimpleDNSPlus::Operations->is_in_api($operation, $server->api);
  my $needed = SimpleDNSPlus::Operations->needed_version($operation, $server->api);
  return 1 if !defined $needed;
  return $server->at_least($needed) ? 1 : 0;
}

# What follows is for the classes of the operations.

# An operation is asked for in the way of the API in use: a class that has "zones" has a
# "_v1_zones" and a "_v2_zones" for it.
sub _perform {
  my ($self, $operation, @arguments) = @_;
  my $server = $self->{server};
  $self->_refuse_other_api($operation)
    if !SimpleDNSPlus::Operations->is_in_api($operation, $server->api);
  if (!$self->supports($operation)) {
    SimpleDNSPlus::Error::Unsupported->throw(
      operation      => $operation,
      server_version => $server->version,
    );
  }
  my $way = join q{_}, q{}, $server->api, $operation;
  return $self->$way(@arguments);
}

sub _v1 {
  my ($self) = @_;
  $self->{v1} = SimpleDNSPlus::API::V1->new(transport => $self->{transport}) if !$self->{v1};
  return $self->{v1};
}

sub _v2 {
  my ($self) = @_;
  $self->{v2} = SimpleDNSPlus::API::V2->new(transport => $self->{transport}) if !$self->{v2};
  return $self->{v2};
}

# For an operation that only the other API has. A server before 8.0 has the API v. 1
# alone, and a later one can be asked through it when the client is told to.
sub _refuse_other_api {
  my ($self, $operation) = @_;
  my $server = $self->{server};
  my %other  = (v1 => 'v. 2', v2 => 'v. 1');
  return SimpleDNSPlus::Error::Unsupported->throw(
    message        => "'$operation' is only in the API $other{ $server->api } of Simple DNS Plus",
    operation      => $operation,
    server_version => $server->version,
  );
}

sub _server_has {
  my ($self, $version) = @_;
  return $self->{server}->at_least($version);
}

# For an argument of an operation that the server has, when the argument is more than this
# server can do.
sub _refuse_unsupported {
  my ($self, $operation, $argument, $needed) = @_;
  return SimpleDNSPlus::Error::Unsupported->throw(
    message        => "'$argument' of '$operation' needs $needed",
    operation      => $operation,
    server_version => $self->{server}->version,
  );
}

# A server answers that all went well for a record that it does not keep as it was sent:
# one of a type its version lacks is dropped, and a character outside ASCII is stored as a
# "?", or takes the record with it when it is in the name. So what a record would lose is
# refused before it is sent. docs/api-by-version.md has what each version was seen to do.
sub _check_records {
  my ($self, $operation, @records) = @_;
  for my $record (@records) {
    my ($name, $type) = ($record->name, $record->type);
    $self->_check_record_type($operation, $type);
    $CHECK->refuse('name',
          "The record name '$name' has characters outside ASCII: "
        . q{an international name is sent in its 'xn--' form})
      if $name =~ $NOT_ASCII;
    $CHECK->refuse('data',
          "The data of the $type record '$name' has characters outside ASCII, which no version of "
        . q{Simple DNS Plus keeps: in a text, their bytes can be written as \\DDD})
      if $record->data =~ $NOT_ASCII;
    $self->_refuse_unsupported(
      $operation,
      'a comment with characters outside ASCII',
      "Simple DNS Plus $FIRST_WITH_ANY_COMMENT"
    ) if ($record->comment // q{}) =~ $NOT_ASCII && !$self->_server_has($FIRST_WITH_ANY_COMMENT);
  }
  return;
}

sub _check_record_type {
  my ($self, $operation, $type) = @_;
  my $first = SimpleDNSPlus::RecordTypes->first_version($type);
  $self->_refuse_unsupported(
    $operation,
    "$type records",
    'a version of Simple DNS Plus that keeps them, and none up to 9.1 was seen to'
  ) if !defined $first;
  $self->_refuse_unsupported($operation, "$type records", "Simple DNS Plus $first")
    if !$self->_server_has($first);
  return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus - Client for the HTTP API of the Simple DNS Plus server

=head1 VERSION

Version 4.01.

=head1 SYNOPSIS

  use SimpleDNSPlus;

  my $dns = SimpleDNSPlus->new(
    url      => 'http://dns.example.net:8053',
    username => 'admin',
    password => 'secret',
  );

  say 'Simple DNS Plus ', $dns->server_version;

  # The same on every version of the server, from 5.0 to 9.1
  for my $zone ($dns->zones(type => 'primary')) {
    say $zone->{Name}, $zone->{Suspended} ? ' (suspended)' : q{};
  }

  $dns->create_zone('example.com');
  $dns->update_zone('example.com', Group => 5);
  $dns->delete_zone('example.com');

  # A zone as a zone file
  my $zone_file = $dns->zone_file('example.org');
  $dns->set_zone_file('example.net', $text);

  # The records of a zone, one by one
  $dns->add_record('example.org', Name => 'www.example.org', Type => 'A', Data => '192.0.2.1');
  $dns->remove_records('example.org', Name => 'old.example.org');
  say "$_->{Name} $_->{Type} $_->{Data}" for $dns->records('example.org');

  # The addresses of a host, whose zone the server finds
  $dns->update_host('home.example.org', '203.0.113.7', ttl => 300);

  # What a version does not have can be asked about first
  $dns->suspend_zone('example.org') if $dns->supports('suspend_zone');

  # What the server is doing, and how it is set up
  my $statistics = $dns->statistics;
  $dns->set_options(DNS_In_MaxTCP => 50) if $dns->supports('set_options');

  # DNSSEC, on a server that has the API v. 2
  $dns->create_dnssec_key('example.org', 'ksk-2026', Type => 'KSK');
  $dns->create_dnssec_key('example.org', 'zsk-2026');
  $dns->sign_zone('example.org', expire => 30);

  # Anything else in the HTTP API, as its documentation writes it
  my $config = $dns->request(GET => '/getconfig')->text;

=head1 DESCRIPTION

Simple DNS Plus is a DNS server for Windows. It can be managed over HTTP, through an API
that has changed with the product: the command style of versions 5.0 to 8.0 (HTTP API v. 1),
which answers in plain text and XML, and the REST and JSON style of versions 8.0 and later
(HTTP API v. 2).

This module offers one interface over both, for every server from 5.0 to 9.1: code written
against one server version keeps working against the others, an operation a server lacks is
translated into what it does have where that is possible, and fails with a clear error
where it is not.

=head2 One vocabulary

The operations, their arguments and what they return are those of the HTTP API v. 2, the
current one, with its own names: a zone is C<< { Name => 'example.com', Type => 'primary' } >>
because that is what C<GET /zones> answers. Whoever knows that API knows what to expect
here, and what the server's documentation says applies as it is. On a server that only has
the API v. 1, the module asks in that API's way and describes the answer in the same
terms.

A value that is true or false in the API is C<1> or C<0> here.

=head2 Which server it is

The module asks the server once, when it first needs to know, and remembers: one request,
C<GET /v2/statistics>, which every version answers with its product version and only those
with the API v. 2 know. From then on it uses the API v. 2 where the server has it and the
API v. 1 where it does not. See L</server_version> and L</api>, and the arguments of L</new>
that state either one in advance.

A server before 8.0 answers that request with C<404 Not Found>, because it has no API
v. 2. That is the answer the module expects from it, and nothing is wrong when the server's
log shows it. With C<server_version> given to L</new> the request is never made.

The version is in the C<Server> header of the answer. Where something between the module
and the server has replaced that header, there is a second way to find out: see
L</BEHIND A REVERSE PROXY>.

L<SimpleDNSPlus::Compatibility> says what works on which version, what the module does
where a version cannot, and what stays different between them. What each version itself
answers is described in F<docs/api-by-version.md> in the repository.

=head1 METHODS

=head2 new

  my $dns = SimpleDNSPlus->new(%arguments);

Builds the client. Nothing is sent to the server until something is asked of it.

=over

=item url

Where the HTTP API of the server is, as set in its options under "URL prefix":
C<http://dns.example.net:8053>, or with C<https>, or with a path after the host when the
server is set up under one. Required.

=item username, password

The user ID and password set in the server's HTTP API options. Both Basic and Digest
authentication work, with nothing to choose here: the server says which one it wants. Leave
them out for a server set to no authentication. See L</AUTHENTICATION AND HTTPS>.

=item timeout

How many seconds to wait for an answer. 60 when not given.

=item server_version

The version of the server, such as C<8.0> or C<6.0.120.0>, when the module should go by
that and not ask. It is the sure way when something between the module and the server, a
reverse proxy for one, replaces the C<Server> header of the answers, which is where the
version is: see L</BEHIND A REVERSE PROXY>.

=item api

C<v1> or C<v2>, to use that API whatever the server has. Without it the API v. 2 is used on
every server that has it.

=back

Dies with a L<SimpleDNSPlus::Error::Invalid> when an argument is missing, wrong or unknown.

An C<https> address needs L<LWP::Protocol::https> installed, and a certificate that can be
checked: see L</AUTHENTICATION AND HTTPS>.

=head2 server_version

  my $version = $dns->server_version;    # 8.0.110.0

The version of Simple DNS Plus on the server, as the server writes it: four numbers up to
8.0, three in 9.1. With C<server_version> given to L</new>, it is that one.

It is C<undef> when the server does not say, which can only happen where something has
replaced the C<Server> header of its answers. L</BEHIND A REVERSE PROXY> describes what the
module does then.

=head2 api

  my $api = $dns->api;    # v2

Which HTTP API the module is using with this server, C<v1> or C<v2>.

=head2 supports

  if ($dns->supports('zone_groups')) { ... }

True when the server has the operation, which is the name of one of the methods that
L</OPERATIONS> lists. A method whose operation the server lacks dies with a
L<SimpleDNSPlus::Error::Unsupported>; asking first avoids that.

Dies with a L<SimpleDNSPlus::Error::Invalid> for a name that is not an operation.

=head2 request

  my $response = $dns->request($method, $path, %options);

  my $response = $dns->request(GET => '/zonelist', query => { listtype => 'xml' });
  my $response = $dns->request(PUT => ['v2', 'zones', $zone], json => { Type => 'Primary' });

Sends one request exactly as it is given and returns the L<SimpleDNSPlus::Response>. This
is the way to reach anything in the HTTP API that this module has no method for. The path
is the one the server's own documentation gives; on a server that has both APIs, the paths
of v. 2 start with C</v2>.

The path, the options (C<query>, C<form>, C<json>, C<text>, C<any_status>) and the errors
are described in L<SimpleDNSPlus::Transport/request>.

=head2 url

The address given to L</new>.

=head2 user_agent

The L<SimpleDNSPlus::UserAgent> that sends the requests. It is an L<LWP::UserAgent>, and
its methods set up what L</new> has no argument for:

  $dns->user_agent->ssl_opts(SSL_ca_file => 'our-ca.pem');

=head1 OPERATIONS

What can be asked of the server. Each operation is a method of this class, and works the
same on every version of the server that has it: L<SimpleDNSPlus::Compatibility> has the
table of which version has which. They are described where they are written, in a class
for each part of the server:

=over

=item L<SimpleDNSPlus::Operations::Zones>

The zones as a whole: C<zones>, C<zone>, C<zone_state>, C<create_zone>, C<update_zone>,
C<delete_zone>, C<suspend_zone> and C<resume_zone>.

=item L<SimpleDNSPlus::Operations::ZoneGroups>

The groups that zones are kept in: C<zone_groups>, C<add_zone_group>, C<rename_zone_group>
and C<remove_zone_group>.

=item L<SimpleDNSPlus::Operations::ZoneFiles>

A zone as a zone file: C<zone_file> and C<set_zone_file>.

=item L<SimpleDNSPlus::Operations::Records>

The records of a zone, one by one: C<records>, C<add_record>, C<replace_records>,
C<remove_records>, C<change_records> and C<set_records>.

=item L<SimpleDNSPlus::Operations::Server>

The server itself: C<statistics> and C<clear_cache> on every version, and from 8.0 on
C<options>, C<set_options>, C<ip_block>, C<set_ip_block>, C<plugins>, C<set_plugins> and
C<plugin_state>.

=item L<SimpleDNSPlus::Operations::DNSSEC>

The DNSSEC keys of a zone and its signing, from 8.0 on: C<dnssec_keys>, C<dnssec_key>,
C<create_dnssec_key>, C<update_dnssec_key>, C<delete_dnssec_key>, C<sign_zone> and
C<dnssec_ds>.

=item L<SimpleDNSPlus::Operations::ZoneVersions>

The versions of a zone that the server has stored, from 6.0 on: C<zone_versions>. The
records and the zone file of one are read with C<records> and C<zone_file>.

=item L<SimpleDNSPlus::Operations::Hosts>

The addresses of one host name, as a dynamic DNS client sets them: C<update_host> and
C<remove_host>.

=back

Those classes are pieces of this one, in files of their own: their methods are called on
the object that L</new> returns, and nowhere else.

Every operation fails in the same ways:

=over

=item *

With a L<SimpleDNSPlus::Error::Unsupported> on a version of the server that does not have
it, and for an argument that asks more than that version can do. L</supports> tells
beforehand.

=item *

With a L<SimpleDNSPlus::Error::Invalid> for arguments that cannot be right, before anything
is sent.

=item *

With the errors of L</request> when the server cannot be reached or refuses.

=back

An operation that changes something returns nothing, but for the few that make something
only the server knows all of, such as the number of a new zone group or a new key, which
return it. On a server with only the API v. 1,
some of them take several requests, which are sent one after the other: when one fails,
what the ones before it did stays done. Each operation says when that is so.

=head1 ERRORS

Every error is an object of L<SimpleDNSPlus::Error> or of one of its subclasses, thrown
with C<die>. Uncaught, it reads as a normal Perl error, at the line of your code that made
the call. Caught, its class says what went wrong:

=over

=item L<SimpleDNSPlus::Error::Invalid>

An argument is missing or cannot be right. Nothing was sent to the server. C<argument> is
the name of the one that was refused.

=item L<SimpleDNSPlus::Error::Unsupported>

The version of the server does not have the operation, or cannot do what one of its
arguments asks. Nothing was sent. C<operation> and C<server_version> say which and where.

=item L<SimpleDNSPlus::Error::HTTP>

The server answered with an error: C<status> is 401 for a wrong user name or password, 404
for a zone or anything else that is not there, and 400 or 406 for a request it refuses.
C<body> is what it said.

=item L<SimpleDNSPlus::Error::Transport>

No answer came: the server could not be reached, did not answer in time, or its
certificate could not be checked.

=item L<SimpleDNSPlus::Error::Parse>

An answer of the server, or a zone file, could not be read.

=back

All of them have C<message>, the text without the file and the line.

  use Scalar::Util qw(blessed);

  my $made = eval { $dns->create_zone('example.com'); 1 };
  if (!$made) {
    my $error = $@;
    die $error if !blessed $error || !$error->isa('SimpleDNSPlus::Error');
    if ($error->isa('SimpleDNSPlus::Error::HTTP')) {
      warn 'The server refused: ', $error->message, "\n";
    }
    elsif ($error->isa('SimpleDNSPlus::Error::Transport')) {
      warn "The server cannot be reached\n";
    }
    else {
      die $error;
    }
  }

=head1 AUTHENTICATION AND HTTPS

=head2 Basic and Digest

Simple DNS Plus 5.0 to 5.2 ask for Basic authentication and have nothing else. From 5.3
on, the options of the server say what it asks for: Basic, Digest, Integrated Windows
authentication, or nothing. The module answers Basic and Digest, whichever the server asks
for, and each was tried on every version that has it.

With Digest the password itself is never sent. With Basic it goes with every request, in a
form that anyone who sees the request can read, unless the address is C<https>.

A server set to Integrated Windows authentication asks for C<Negotiate> or C<NTLM>, which
this module does not do. Every request to it fails with a L<SimpleDNSPlus::Error::HTTP> of
status 401, and its message says what the server asked for.

=head2 HTTPS

Simple DNS Plus 5.3 and later serve the HTTP API over HTTPS when the "URL prefix" in their
options begins with C<https://> and Windows has a certificate bound to that port
(C<netsh http add sslcert>): the server has no setting of its own for the certificate. 5.0
to 5.2 have plain HTTP only. The module was tried over HTTPS against 5.3, 6.0, 8.0 and 9.1.

The certificate of the server is checked, as L<LWP::UserAgent> does. When it is signed by an
authority of your own, or by the server itself, say what to trust:

  $dns->user_agent->ssl_opts(SSL_ca_file => 'our-ca.pem');

A certificate that cannot be checked makes every request fail with a
L<SimpleDNSPlus::Error::Transport> that says C<certificate verify failed>.

=head1 BEHIND A REVERSE PROXY

=head2 The version of the server

A server says its version in the C<Server> header of its answers, and that is where the
module reads it. Some proxies hand that header on, as Apache does. Others replace it with
their own, as nginx does unless its configuration has C<proxy_pass_header Server;>.

When the header does not say, the module asks once for the server's configuration,
C<GET /getconfig>, which says the version on 5.1 to 8.0. Some servers say it in neither
place:

=over

=item A server with the API v. 2: 9.1, and 8.0 with its API v. 1 switched off

L</server_version> is C<undef>. The module knows it is 8.0 at least, which is enough for
everything those servers have in common. An operation that needs to know more dies with a
L<SimpleDNSPlus::Error::Unsupported> that says to state C<server_version>.

=item A server with neither the API v. 2 nor that configuration

That is how 5.0 answers, and the module takes the server for 5.0: what came with later
versions is a L<SimpleDNSPlus::Error::Unsupported>. L</server_version> stays C<undef>,
because it was not read anywhere. The first time the module goes by that assumption it
warns, once for each object, and recommends stating C<server_version>.

=back

With C<server_version> given to L</new>, none of this is asked or assumed.

=head2 Versions 5.0 to 5.2 authenticate the connection, not each request

This is how those versions of Simple DNS Plus behave with any client. It is not
something this module does, and nothing in it can change it. It is written here because
whoever puts such a server behind a proxy needs to know.

Simple DNS Plus 5.0 to 5.2 check the user name and the password of a request, and once
one request on a connection had the right ones, they answer every later request on that
connection: without credentials, or with wrong ones. Versions 5.3 to 9.1 check every
request.

Straight between a client and the server that changes nothing, since the connection is the
client's own. Behind a reverse proxy it does. A proxy that keeps its connections to the
server open, and uses them again for whoever asks next, hands an authenticated connection
to other clients. Apache does that unless told otherwise. With it in front of a 5.0 and of
a 5.2, after a single authenticated request everybody was answered, with no password at
all. A 5.1 was not tried behind it.

If you run one of those versions behind a proxy, do one of these:

=over

=item *

Have the proxy open a new connection to the server for each request. On Apache that is
C<disablereuse=On> on the C<ProxyPass> line, which was tried and closes it.

=item *

Have the proxy itself decide who may reach the API.

=item *

Move to a later version of Simple DNS Plus.

=back

=head1 SEE ALSO

L<SimpleDNSPlus::Compatibility>, for what works on which version of the server.

L<SimpleDNSPlus::ZoneFile> and L<SimpleDNSPlus::Record>, which read and write zone files
with no server at all.

L<SimpleDNSPlus::Error> and L<SimpleDNSPlus::Response>, for what the methods throw and what
L</request> returns.

L<https://simpledns.plus/>, the home of Simple DNS Plus, where the HTTP API itself is
documented.

=head1 SUPPORT

Report problems and ask for features at
L<https://github.com/Zarabozo/SimpleDNSPlus/issues>.

The source is at L<https://github.com/Zarabozo/SimpleDNSPlus>.

=head1 AUTHOR

Francisco Zarabozo <zarabozo@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Francisco Zarabozo.

This is free software; you can redistribute it and/or modify it under the same terms as the
Perl 5 programming language system itself.

Simple DNS Plus is a product of JH Software ApS, which is not involved in this module.

=cut
