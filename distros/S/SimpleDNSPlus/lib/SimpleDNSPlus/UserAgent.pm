package SimpleDNSPlus::UserAgent;

use 5.014;
use strict;
use warnings;

use parent 'LWP::UserAgent';

our $VERSION = '4.00';

# LWP::UserAgent refuses options it does not know, so ours are taken out first.
sub new {
  my ($class, %options) = @_;
  my %server = map { $_ => delete $options{$_} } qw(server username password);
  my $self   = $class->SUPER::new(%options);
  $self->{simplednsplus_server} = \%server;
  return $self;
}

# LWP asks here when a server answers 401. Its own lookup needs the realm to be known
# beforehand, and the user name and password must go to the DNS server only: never to a
# proxy, and never to another host.
sub get_basic_credentials {
  my ($self, $realm, $uri, $is_proxy) = @_;
  my $server = $self->{simplednsplus_server};
  if (!$is_proxy && defined $server->{username} && lc $uri->host_port eq lc $server->{server}) {
    return ($server->{username}, $server->{password} // q{});
  }
  return $self->SUPER::get_basic_credentials($realm, $uri, $is_proxy);
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::UserAgent - The LWP::UserAgent that SimpleDNSPlus talks through

=head1 SYNOPSIS

  my $agent = $dns->user_agent;

  $agent->ssl_opts(SSL_ca_file => 'our-ca.pem');
  $agent->proxy(http => 'http://proxy.example.net:3128');
  $agent->add_handler(request_send => sub { warn $_[0]->as_string; return });

=head1 DESCRIPTION

An L<LWP::UserAgent> with one difference: it answers the server's request for a user name
and password with the ones given to L<SimpleDNSPlus>, whatever authentication the server
is set to (Basic or Digest), and gives them to that server only.

Everything else is L<LWP::UserAgent>, so its methods are the way to set up what this
distribution has no arguments for: certificates, proxies, handlers that log the traffic.

=head1 METHODS

=head2 new

  my $agent = SimpleDNSPlus::UserAgent->new(
    server   => 'dns.example.net:8053',
    username => 'admin',
    password => 'secret',
    timeout  => 60,
  );

Takes the options of L<LWP::UserAgent/new> and three of its own: C<server> is the host and
port the C<username> and C<password> are for. L<SimpleDNSPlus> builds this object itself;
there is rarely a reason to call this.

=head2 get_basic_credentials

Called by L<LWP::UserAgent> when a server answers 401. Returns the user name and password
when the request is going to the server they are for, and otherwise whatever
L<LWP::UserAgent/credentials> holds.

=head1 SEE ALSO

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
