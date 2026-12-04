package Mojo::OIDC::Tokens;
$Mojo::OIDC::Tokens::VERSION = '0.001';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use parent 'Mojo::OAuth2::Tokens';

sub validate_id_token($self, $ticket) {
	return $self->{client}->validate_id_token($self->id_token, $ticket);
}

1;

# ABSTRACT: An OIDC token response

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OIDC::Tokens - An OIDC token response

=head1 VERSION

version 0.001

=head1 SYNOPSIS

 my ($url, $ticket) = $client->create_authorization_request(%args);
 ... # Redirect and receive a response
 my $authorization = $client->accept_authorization_response($response, $ticket);
 my $tokens = $authorization->get_tokens;
 my $id_claims = $tokens->validate_id_token($ticket);

=head1 DESCRIPTION

This represents an OAuth2 token response, containing some subset of an access token, an ID token, and refresh token. It inherits most of its methods from C<Mojo::OAuth2::Tokens>, but adds one more of its own.

=head1 METHODS

=head2 validate_id_token

 my $id_claims = $tokens->validate_id_token($ticket);

This will validate the ID token in the token response, and returns the set of claims if successful.

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
