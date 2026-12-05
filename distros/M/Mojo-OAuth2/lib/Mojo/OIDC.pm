package Mojo::OIDC;
$Mojo::OIDC::VERSION = '0.002';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use parent 'Mojo::OAuth2';

use Carp;
use List::Util 1.33 'none';
use MIME::Base64 qw/encode_base64url/;
use Mojo::Parameters;
use Mojo::Util qw/random_bytes secure_compare/;

use Mojo::OIDC::Tokens;

sub create_authorization_request($self, %options) {
	my @scope = split / /, $options{scope} // '';
	unshift @scope, 'openid' if none { $_ eq 'openid' } @scope;
	$options{scope} = join ' ', @scope;
	$options{nonce} = encode_base64url(random_bytes(32)) if not exists $options{nonce};

	my ($url, $ticket) = $self->SUPER::create_authorization_request(%options);

	my $saved = Mojo::Parameters->new($ticket);
	for my $name (qw/nonce max_age/) {
		if (defined $options{$name}) {
			$url->query->append($name => $options{$name});
			$saved->append($name => $options{$name});
		}
	}
	$ticket = $saved->to_string;

	for my $name (qw/prompt display login_hint ui_locales acr_values/) {
		$url->query->append($name => $options{$name}) if defined $options{$name};
	}

	return ($url, $ticket);
}

sub _response_class($self) {
	return 'Mojo::OIDC::Tokens';
}

sub validate_id_token($self, $token, $ticket) {
	my @algs = grep { /^([RPE]S\d+|Ed\d+|ML-DSA-\d+)\z/ } $self->{metadata}->id_token_signing_alg_values_supported(['RS256', 'ES256']);
	my $id_claims = $self->{metadata}->validate_token($token,
		accepted_alg => \@algs,
		audience     => $self->client_id,
	);
	my $saved = Mojo::Parameters->new($ticket);

	if (defined(my $nonce = $saved->param('nonce'))) {
		croak 'Missing nonce' if not defined $id_claims->{nonce};
		croak 'Invalid nonce' if not secure_compare($id_claims->{nonce}, $nonce);
	} elsif (defined $id_claims->{nonce}) {
		croak 'No nonce given in ticket';
	}

	if (defined(my $max_age = $saved->param('max_age'))) {
		croak 'Missing authentication time' if not defined $id_claims->{auth_time} or $id_claims->{auth_time} !~ /^\d+(?:\.\d+)?\z/a;
		croak 'Authentication time too old' if time - $id_claims->{auth_time} > $max_age + 30;
	}

	return $id_claims;
}

1;

# ABSTRACT: A safe and simple OpenID Connect implementation.

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OIDC - A safe and simple OpenID Connect implementation.

=head1 VERSION

version 0.002

=head1 SYNOPSIS

 my $metadata = Mojo::OIDC::Metadata->new_from_discovery($url);
 my $client = $metadata->create_client(client_id => 'me');
 my ($url, $ticket) = $client->create_authorization_request(%args);

 ... # Redirect to $url, and wait for a response

 my $authorization = $client->accept_authorization_response($response, $ticket);
 my $tokens = $authorization->get_tokens;
 my $id_claims = $client->validate_token($tokens->id_token, $ticket);

=head1 DESCRIPTION

This a subclass of L<Mojo::OAuth2>, specialized in interacting with OpenID Connect Identity Providers.

=head1 METHODS

=head2 create_authorization_request

This overrides the create_authorization_request. It will add the following named arguments to its parent:

=over 4

=item C<nonce>

String value used to associate a Client session with an ID Token, and to mitigate replay attacks. The value is passed through unmodified from the Authentication Request to the ID Token.

If no value was given a random value will be generated; this can disabled by passing undef as value.

=item C<prompt>

Space-delimited, case-sensitive list of ASCII string values that specifies whether the Authorization Server prompts the End-User for reauthentication and consent. The defined values are: C<none>, C<login>, C<concent> and C<select_account>.

=item C<max_age>

Maximum Authentication Age. Specifies the allowable elapsed time in seconds since the last time the End-User was actively authenticated by the OP. If the elapsed time is greater than this value, the OP MUST attempt to actively re-authenticate the End-User. When max_age is used, the ID Token returned MUST include an auth_time Claim Value. Note that C<max_age=0> is equivalent to C<prompt=login>.

=item C<display>

ASCII string value that specifies how the Authorization Server displays the authentication and consent user interface pages to the End-User. The defined values are: C<page>, C<popup>, C<touch> and C<wap>.

=item C<ui_locales>

 End-User's preferred languages and scripts for the user interface, represented as a space-separated list of BCP47 [RFC5646] language tag values

=item C<acr_values>

Requested Authentication Context Class Reference values. Space-separated string that specifies the acr values that the Authorization Server is being requested to use for processing this Authentication Request, with the values appearing in order of preference. The Authentication Context Class satisfied by the authentication performed is returned as the acr Claim Value. The acr Claim is requested as a Voluntary Claim by this parameter. 

=item C<login_hint>

Hint to the Authorization Server about the login identifier the End-User might use to log in (if necessary). This hint can be used by an RP if it first asks the End-User for their e-mail address (or other identifier) and then wants to pass that value as a hint to the discovered authorization service. It is RECOMMENDED that the hint value match the value used for discovery.

=item C<id_token_hint>

ID Token previously issued by the Authorization Server being passed as a hint about the End-User's current or past authenticated session with the Client. If the End-User identified by the ID Token is already logged in or is logged in as a result of the request (with the OP possibly evaluating other information beyond the ID Token in this decision), then the Authorization Server returns a positive response; otherwise, it MUST return an error, such as login_required. When possible, an id_token_hint SHOULD be present when prompt=none is used and an invalid_request error MAY be returned if it is not; however, the server SHOULD respond successfully when possible, even if it is not present.

=back

Additionally, it will add the C<openid> scope if it isn't enabled already.

=head2 validate_id_token

 my $id_claim = $client->validate_id_token($id_token, $ticket);

This will validate the ID token, and return its claims on success (or throw an exception otherwise).

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
