package Mojo::OAuth2;
$Mojo::OAuth2::VERSION = '0.002';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use Carp;
use Crypt::Digest::SHA256 'sha256';
use MIME::Base64 qw/encode_base64 encode_base64url/;
use Mojo::Parameters;
use Mojo::URL;
use Mojo::UserAgent;
use Mojo::Util qw/encode random_bytes secure_compare term_escape url_escape/;

use Mojo::OAuth2::Authorization;
use Mojo::OAuth2::Error;
use Mojo::OAuth2::Tokens;

my sub pick_auth_method(%options) {
	my %available = map { $_ => 1 } $options{metadata}->token_endpoint_auth_methods_supported;
	my @candidates = qw/client_secret_post client_secret_basic/;
	unshift @candidates, 'plain' if not length $options{client_secret};
	for my $candidate (@candidates) {
		return $candidate if $available{$candidate};
	}
	croak "Can't find supported authentication method";
}

sub new($class, %options) {
	croak "No $_ given" for grep { not defined $options{$_} } qw/metadata client_id/;
    return bless {
        %options{qw/metadata client_id client_secret/},
		ua                 => $options{ua}                 // Mojo::UserAgent->new,
        client_auth_method => $options{client_auth_method} // pick_auth_method(%options),
    }, $class;
}

sub create_authorization_request($self, %options) {
	my $metadata = $self->{metadata};

	my $endpoint = $metadata->authorization_endpoint // croak 'No authorization endpoint defined';
	my $url = Mojo::URL->new($endpoint);

	my $state = encode_base64url(random_bytes(32));
	my $saved = Mojo::Parameters->new(issuer => $metadata->issuer, state => $state);
	my $query = $url->query;
	$query->append(client_id     => $self->{client_id});
	$query->append(response_type => 'code');
	$query->append(state         => $state);

	my $code_verifier = encode_base64url(random_bytes(32));
	$query->append(code_challenge => encode_base64url(sha256($code_verifier)));
	$query->append(code_challenge_method => 'S256');
	$saved->append(code_verifier => $code_verifier);

	for my $name (grep { defined $options{$_} } qw/redirect_uri/) {
		$query->append($name => $options{$name});
		$saved->append($name => $options{$name});
	}
	for my $name (qw/response_mode scope/) {
		$query->append($name => $options{$name}) if defined $options{$name};
	}

	return ($url, $saved->to_string);
}

sub accept_authorization_response($self, $params, $ticket) {
	my $saved = Mojo::Parameters->new($ticket);
	croak 'Invalid ticket' if not defined $saved->param('state');
	croak 'Mismatching issuer in ticket' if $saved->param('issuer') ne $self->{metadata}->issuer;

	if (not length $params->param('state')) {
		croak 'Missing state';
	} elsif (not secure_compare($params->param('state'), $saved->param('state'))) {
		croak 'Invalid state';
	} elsif (defined(my $iss = $params->param('iss'))) {
		croak 'Invalid issuer' if $iss ne $saved->param('issuer');
	} elsif ($self->{metadata}->authorization_response_iss_parameter_supported) {
		croak 'Missing issuer';
	}

	if (my $error = $params->param('error')) {
		return Mojo::OAuth2::Error->new(
			error       => $error,
			description => $params->param('error_description'),
			uri         => $params->param('error_uri'),
		);
	}

	my $code = $params->param('code') // croak 'code is missing';
	return Mojo::OAuth2::Authorization->new(
		client  => $self,
		payload => {
			grant_type    => 'authorization_code',
			code          => $code,
			code_verifier => $saved->param('code_verifier'),
			redirect_uri  => $saved->param('redirect_uri'),
		},
	);
}

my sub form_escape($input) {
	return url_escape(encode('UTF-8', $input))  =~ s/%20/+/gr;
}

sub _get_token_request($self, $payload, %options) {
	my $url = $self->{metadata}->token_endpoint // croak 'No token endpoint defined';
	my %payload = $payload->%*;
	my %headers;
	my $auth_method = $options{client_auth_method} // $self->{client_auth_method};
	if ($auth_method eq 'client_secret_basic') {
		my $auth = join ':', form_escape($self->{client_id}), form_escape($self->{client_secret} // '');
		$headers{Authorization} = 'Basic ' . encode_base64($auth, '');
	} elsif ($auth_method eq 'client_secret_post') {
		$payload{client_id} = $self->{client_id};
		$payload{client_secret} = $self->{client_secret} // '';
	} elsif ($auth_method eq 'none') {
		$payload{client_id} = $self->{client_id};
	} else {
		croak "Unknown authentication method $auth_method";
	}
	return ($url, \%payload, \%headers);
}

sub _response_class($self) {
	return 'Mojo::OAuth2::Tokens';
}

sub _to_tokens($self, $request) {
	my $response = $request->result;
	return $self->_response_class->new(client => $self, value => $response->json) if $response->is_success;
	if (my $json = $response->json) {
		croak 'Could not get token: ' . term_escape($json->{error_description} // $json->{error});
	}
	croak 'Could not get token';
}

sub get_tokens_p($self, $payload, %options) {
	my ($url, $form, $headers) = $self->_get_token_request($payload, %options);
	my $req = $self->{ua}->post_p($url, $headers, form => $form);
	return $req->then(sub ($request) { $self->_to_tokens($request) });
}

sub get_tokens($self, $payload, %options) {
	my ($url, $form, $headers) = $self->_get_token_request($payload, %options);
	my $request = $self->{ua}->post($url, $headers, form => $form);
	return $self->_to_tokens($request);
}

sub client_id($self) {
	return $self->{client_id};
}

sub metadata($self) {
	return $self->{metadata};
}

1;

# ABSTRACT: A safe and simple OAuth2 implementation.

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OAuth2 - A safe and simple OAuth2 implementation.

=head1 VERSION

version 0.002

=head1 SYNOPSIS

 my $metadata = Mojo::OAuth2::Metadata->new_from_discovery($issuer);
 my $client = $metadata->create_client(client_id => 'me');

 my ($url, $ticket) = $client->create_authorization_request(%args);

 ... # Redirect to $url and receive a response

 my $authorization = $client->accept_authorization_response($response, $ticket);
 # delete ticket from store
 $authorization->throw if not $authorization->is_success;
 my $tokens = $authorization->get_tokens;
 my $user_agent = $tokens->ua('https://example.com');
 my $new_tokens = $tokens->refresh;

=head1 DESCRIPTION

This is a module implements an OAuth2 client. It allows for both synchronous and asynchronous usage.

=head1 METHODS

=head2 new

 Mojo::OAuth2->new(metadata => )

This creates a new OAuth2 client.

=over 4

=item metadata

This must be an instance of L<Mojo::OAuth2::Metadata>, or of a subclass thereof (such as L<Mojo::OIDC::Metadata>). Mandatory.

=item client_id

This is the client identifier as agreed with the authorization server. Mandatory.

=item client_secret

The client secret, as agreed with the authorization server. Optional.

=item client_auth_method

The client authentication method used. This must be one of the following values:

=over 4

=item * C<client_secret_basic>

Use a basic authentication header to pass the client ID and secret.

=item * C<client_secret_post>

Use the body to pass the client ID and secret.

=item * C<none>

Use the body to pass the client ID, but no secret.

=back

=item ua

The user agent to be used for fetching tokens.

=back

=head2 create_authorization_request

 my ($url, $ticket) = $client->create_authorization_request(
     redirect_uri => $redirect_uri,
     scope        => 'email',
 );

This creates a new authorization request, it takes the following named arguments:

=over 4

=item C<redirect_uri>

The redirection URI, used to receive a response the response from the authorization server. This should be able receive the response according to the value of the C<response_mode> parameter.

=item C<response_mode>

The desired response mode. If the value is C<query> (the default), the C<redirect_uri> will receive the response as query parameters to a C<GET> request. If the value is C<post_form>, the response will be received as a C<POST> form. Server support can be checked with C<$metadata->response_modes_supported>.

=item C<scope>

The scope of the authorization request, as space separated words. On most servers, this is mandatory.

=back

It returns two values. The first is the URL that the user should be redirected to. The second is the ticket containing information needed later to process the response. B<This ticket MUST be stored securely>, preferably server-side though it can be stored client-side if encrypted (e.g. if you use encrypted cookies).

=head2 accept_authorization_response

 my $authorization = $client->accept_authorization_response($parameters, $ticket);

This receives a response and tries to return an authorization. It will throw an exception on invalid input. On a successful return, one MUST ensure the ticket will not be reused.

The return value from the server will be a L<Mojo::OAuth2::Authorization> on success or a L<Mojo::OAuth2::Error> on authorization failure, this can be checked 

=head2 get_tokens

 my $token = $client->get_tokens($authorization->payload);

Fetch a token from the token endpoint. This is usually used via C<$authorization->get_tokens>.

=head2 get_tokens_p

This is like C<get_token>, but it returns a promise instead.

=head1 ATTRIBUTES

=head2 client_id

The client identifier.

=head2 metadata

The metadata object.

=head1 SECURITY

The authorization flow logic's security is depends on the ticket being secret and unmalleable. One must take care to store it carefully.

=head1 SEE ALSO

L<Mojo::OIDC>.

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
