package Browser::OAuth2;

use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use Browser::Open 'open_browser';
use Carp;
use Digest::SHA 'sha256';
use MIME::Base64 qw/encode_base64 encode_base64url/;
use Mojo::Server::Daemon;
use Mojo::URL;
use Mojo::UserAgent;
use Mojo::Util qw/encode random_bytes term_escape url_escape xml_escape/;

use Mojo::OAuth2::Metadata;

my $ua = Mojo::UserAgent->new;

sub new($class, $client) {
    return bless { client => $client }, $class;
}

sub _metadata_class($class) {
	return 'Mojo::OAuth2::Metadata';
}

sub new_from_discovery($class, $target_base, %options) {
	my $metadata = $class->_metadata_class->new_from_discovery($target_base);
	my $client = $metadata->create_client(%options{'client_id', 'client_secret', 'client_auth_method'});
	return $class->new($client);
}

sub new_from_config($class, $config, %options) {
	my $metadata = $class->_metadata_class->new_from_config($config);
	my $client = $metadata->create_client(%options{'client_id', 'client_secret', 'client_auth_method'});
	return $class->new($client);
}

sub get_authorization($self, %options) {
	my $ioloop = Mojo::IOLoop->new;
	my $daemon = Mojo::Server::Daemon->new(ioloop => $ioloop, listen => ['http://localhost:0'], silent => 1);
	$daemon->start;

	my ($port) = $daemon->ports->@*;
	my $redirect_uri = "http://localhost:$port/auth/callback";

	my ($full_target, $ticket) = $self->{client}->create_authorization_request(%options, redirect_uri => $redirect_uri);

	my ($response, $exception);
	$daemon->on(request => sub ($daemon, $tx) {
		my $request = $tx->req;
		if ($request->url->path eq '/auth/callback') {
			my $parameters = $request->method eq 'POST' ? Mojo::Parameters->new($request->body) : $request->url->query;
			eval {
				$response = $self->{client}->accept_authorization_response($parameters, $ticket);

				if ($response->is_success) {
					$tx->res->code(200);
					$tx->res->headers->content_type($options{message_type}) if $options{message_type};
					$tx->res->body($options{message} // 'Authorization token received, you can close this now');
					$tx->on(finish => sub { $ioloop->stop });
					$tx->resume;
				} else {
					$tx->res->code(400);
					$tx->res->body(xml_escape($response->to_string));
					$exception = term_escape($response->to_string);
					$tx->on(finish => sub { $ioloop->stop });
					$tx->resume;
				}
				1;
			} or do {
				$tx->res->code(400);
				$tx->res->body('Invalid response: ' . xml_escape($@));
				$tx->resume;
			};
		} else {
			$tx->res->code(400);
			$tx->resume;
		}
	});

	my $timeout = $options{timeout} // 60;
	my $timer = $ioloop->timer($timeout, sub {
		$exception = 'Timeout';
		$ioloop->stop;
	});

	my $ok = open_browser($full_target);
	say "Could not open browser: please open $full_target manually" if not defined $ok or $ok != 0;

	$ioloop->start;
	$ioloop->remove($timer);
	croak $exception if $exception;
	croak 'No authorization code received' unless defined $response;

    return wantarray ? ($response, $ticket) : $response;
}

1;

__END__

=pod

=encoding utf-8

=head1 NAME

Browser::OAuth2 - Get an OIDC token for a CLI application

=head1 SYNOPSIS

 my $oauth2 = Browser::OAuth2->new_from_discovery($url, client_id => 'me');
 my ($authorization, $ticket) = $oauth2->get_authorization(scope => 'email');
 my $tokens = $authorization->get_tokens;

=head1 DESCRIPTION

This module will open a browser for you to log into some OAuth2 resource server, and will temporarily run a webserver on localhost to receive the redirect with the results from your browser.

=head1 METHODS

=head2 new

 my $oauth2 = Browser::OAuth2->new(client => $oauth2_client);

Create a new Browser::OAuth2 object from an existing L<Mojo::OAuth2> client.

=head2 new_from_discovery

 my $oauth2 = Browser::OAuth2->new_from_discovery($url, client_id => 'me');

Create a new Browser::OAuth2 object using the metadata available at C<$url>. It takes the following named arguments:

=over 4

=item client_id

The client identifier, this argument is mandatory.

=item client_secret

The client secret. This argument is optional.

=item client_auth_method

The client authentication method.

=back

=head2 new_from_config

 my $oidc = Browser::OAuth2->new($config);

This creates a new C<Browser::OAuth2> object. This uses a OAuth2 metadata configuration instead of fetching it. It takes the same named arguments as C<new_from_config>.

=head2 get_authorization

 my ($authorization, $ticket) = $oauth2->get_authorization(%options);

This fetches an authorization using the browser, or throws an exception on failure. It's named arguments include: 

=over 4

=item scope

This list will be the scopes of the request. C<'openid'> is automatically added to this list so does not need to be given.

=item nonce

The nonce used in the request. If none if given one will be generated automatically.

=item message

The message that will be shown to the user in the browser on completion.

=item message_type

The content type of the message e.g. C<text/plain> or C<text/html>.

=back

It's return value will be a L<Mojo::OAuth2::Authorization> object, on any error it will throw an exception.
