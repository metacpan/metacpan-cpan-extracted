package SimpleDNSPlus::Server;

use 5.014;
use strict;
use warnings;

use Carp ();

use SimpleDNSPlus::Error::Invalid;
use SimpleDNSPlus::Error::Unsupported;

our $VERSION = '4.00';

# A warning from here is about the line that called SimpleDNSPlus, not about its insides.
our @CARP_NOT = ('SimpleDNSPlus');

my $FIRST_VERSION = '5.0';
my $FIRST_WITH_V2 = '8.0';
my $NOT_FOUND     = 404;
my %IS_API        = (v1 => 1, v2 => 1);

# Every version answers this with its product version in the Server header, whatever the
# status, and only the versions with the API v. 2 have what it asks for. One request says
# both things the module needs to know. See "Telling the versions apart" in
# docs/api-by-version.md.
my $PROBE_PATH = '/v2/statistics';

# The other place a server says its version: the configuration that the API v. 1 gives, from
# 5.2 to 8.0. Only its first tag is read, so that whatever else answers at this address, a
# page of a proxy for one, is simply a configuration that does not say.
my $CONFIGURATION_PATH    = '/getconfig';
my $CONFIGURATION_VERSION = qr{<config \s [^>]*? \b Version="(\d+(?:[.]\d+)+)"}msx;

sub new {
  my ($class, %args)    = @_;
  my ($api,   $version) = @args{qw(api version)};
  _refuse('api',            "'api' must be 'v1' or 'v2': '$api'") if defined $api && !$IS_API{$api};
  _refuse('server_version', "'server_version' must be a version such as 8.0: '$version'")
    if defined $version && $version !~ /\A\d+(?:[.]\d+)+\z/;
  return bless { transport => $args{transport}, api => $api, stated_version => $version }, $class;
}

sub version {
  my ($self) = @_;
  return $self->{stated_version} // $self->_probe->{version} // $self->_configuration->{version};
}

sub api {
  my ($self) = @_;
  if (!defined $self->{api}) {
    my $has_v2 =
      defined $self->{stated_version} ? $self->at_least($FIRST_WITH_V2) : $self->_probe->{has_v2};
    $self->{api} = $has_v2 ? 'v2' : 'v1';
  }
  return $self->{api};
}

sub at_least {
  my ($self, $wanted) = @_;
  my $version = $self->version;
  return _compared($version, $wanted) >= 0 if defined $version;

  # Not told. What the server did answer still says something: one with the API v. 2 is
  # 8.0 at least, and any is 5.0 at least.
  my $has_v2 = $self->_probe->{has_v2};
  return 1 if _compared($has_v2 ? $FIRST_WITH_V2 : $FIRST_VERSION, $wanted) >= 0;
  $self->_refuse_unknown_version if $has_v2 || $self->_configuration->{is_there};

  # Neither the API v. 2 nor a configuration to read: that is how 5.0 answers.
  $self->_warn_of_assumed_version;
  return 0;
}

# Asked once, and only when something is needed that was not stated.
sub _probe {
  my ($self) = @_;
  return $self->{probe} if $self->{probe};
  my $transport = $self->{transport};
  my $response  = $transport->request(GET => $PROBE_PATH, any_status => 1);
  $transport->throw_for($response) if !$response->is_success && $response->status != $NOT_FOUND;

  my $software = $response->header('Server') // q{};
  my ($version) = $software =~ m{\bSimple-DNS-Plus/(\d+(?:[.]\d+)+)};
  return $self->{probe} = { has_v2 => $response->is_success, version => $version };
}

# Asked once, and only when the Server header did not say the version: something between
# the module and the server has replaced it, as nginx does.
sub _configuration {
  my ($self) = @_;
  return $self->{configuration} if $self->{configuration};
  my $transport = $self->{transport};
  my $response  = $transport->request(GET => $CONFIGURATION_PATH, any_status => 1);
  $transport->throw_for($response) if !$response->is_success && $response->status != $NOT_FOUND;

  my ($version) = $response->is_success ? $response->bytes =~ $CONFIGURATION_VERSION : ();
  return $self->{configuration} = { is_there => $response->is_success, version => $version };
}

# -1, 0 or 1, comparing number by number. A version with fewer numbers is not older for
# that: 8.0 is the same as 8.0.110.0 as far as it goes.
sub _compared {
  my ($version, $other) = @_;
  my @ours   = split /[.]/, $version;
  my @theirs = split /[.]/, $other;
  for my $index (0 .. $#theirs) {
    my $difference = ($ours[$index] // 0) <=> $theirs[$index];
    return $difference if $difference;
  }
  return 0;
}

sub _refuse_unknown_version {
  my ($self) = @_;
  my $url = $self->{transport}->url;
  return SimpleDNSPlus::Error::Unsupported->throw(message =>
        "The answers from $url do not say which version of Simple DNS Plus it is, as they do"
      . q{ unless something in between removes the 'Server' header: say it with 'server_version'});
}

sub _warn_of_assumed_version {
  my ($self) = @_;
  return if $self->{has_warned}++;
  my $url = $self->{transport}->url;
  return Carp::carp("$url does not say which version of Simple DNS Plus it is, in the 'Server'"
      . " header of its answers or with 'getconfig': it is taken for $FIRST_VERSION, the one that"
      . q{ answers like that. Say which it is with 'server_version'});
}

sub _refuse {
  my ($argument, $message) = @_;
  return SimpleDNSPlus::Error::Invalid->throw(message => $message, argument => $argument);
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::Server - What is known about the server: its version and its API

=head1 SYNOPSIS

  my $server = SimpleDNSPlus::Server->new(transport => $transport);

  say $server->version;    # 8.0.110.0
  say $server->api;        # v2
  say 'has zone groups' if $server->at_least('5.2');

=head1 DESCRIPTION

Simple DNS Plus has had two HTTP APIs, and what each can do has changed from version to
version. This object finds out which server L<SimpleDNSPlus> is talking to, so that the
rest of the module can choose how to ask for something. It is used by L<SimpleDNSPlus>
itself, which has methods for what it knows: L<SimpleDNSPlus/server_version> and
L<SimpleDNSPlus/api>.

Nothing is asked of the server until something has to be known, and then it is one request,
C<GET /v2/statistics>, made once. Every version answers it with its product version in the
C<Server> header, and only the versions that have the API v. 2 know what it asks for.
Whatever was stated in L</new> is not asked.

Where that header does not say the version, because a proxy has put its own there, a
second request is made when the version is needed: C<GET /getconfig>, the configuration
that the API v. 1 gives, which says it on 5.2 to 8.0.
L<SimpleDNSPlus/BEHIND A REVERSE PROXY> describes what follows from each answer.

=head1 METHODS

=head2 new

  my $server = SimpleDNSPlus::Server->new(transport => $transport, %stated);

=over

=item transport

The L<SimpleDNSPlus::Transport> that reaches the server.

=item api

C<v1> or C<v2>, to use that API whatever the server has.

=item version

The version of the server, such as C<8.0> or C<8.0.110.0>, to go by that one. With it
nothing is ever asked: the API is v. 2 from 8.0 on, unless C<api> says otherwise.

=back

Dies with a L<SimpleDNSPlus::Error::Invalid> if C<api> or C<version> is not one of those.

=head2 version

The version of the server as it writes it, C<8.0.110.0> or C<9.1.117>, or the one that was
stated. It is C<undef> when the server says it neither in the C<Server> header of its
answers nor in its configuration. That takes a proxy in between that puts its own header
on them, and a server that is 5.0, or 9.1, or 8.0 with its API v. 1 switched off.

=head2 api

C<v1> or C<v2>: the API to use. It is v. 2 on a server that has it, which is every one from
8.0 on, whether or not its compatibility with v. 1 is switched on.

=head2 at_least

  if ($server->at_least('5.2')) { ... }

True when the server's version is that one or a later one. Only the numbers given are
compared: C<8.0.110.0> is at least C<8.0>.

When the version is not known, what the server did answer still decides what it can:

=over

=item *

A server with the API v. 2 is at least 8.0. For anything later it dies with a
L<SimpleDNSPlus::Error::Unsupported> that says to state the version.

=item *

A server with neither the API v. 2 nor a configuration to read is taken for 5.0, which is
the version that answers like that: it is at least 5.0 and nothing later. Going by that
assumption gives a warning, once, that recommends stating the version.

=item *

A server without the API v. 2 whose configuration is there but does not say the version is
at least 5.0, and for anything later it dies in the same way.

=back

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
