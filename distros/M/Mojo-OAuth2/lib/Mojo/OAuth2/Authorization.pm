package Mojo::OAuth2::Authorization;
$Mojo::OAuth2::Authorization::VERSION = '0.003';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

sub new($class, %options) {
	return bless {
		%options{qw/client payload/}
	}, $class;
}

sub is_success($self) {
	return !!1;
}

sub payload($self) {
	return { $self->{payload}->%* };
}

sub get_tokens($self, %options) {
	return $self->{client}->get_tokens($self->{payload}, %options);
}

sub get_tokens_p($self, %options) {
	return $self->{client}->get_tokens_p($self->{payload}, %options);
}

1;

# ABSTRACT: An OAuth2 authorization

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OAuth2::Authorization - An OAuth2 authorization

=head1 VERSION

version 0.003

=head1 SYNOPSIS

 my $authorization = $client->accept_authorization_response($response, $ticket);
 return if not $authorization->is_success;
 my $tokens = $authorization->get_tokens;

=head1 DESCRIPTION

An instance represents a succesfull authorization response. It is currently only used to retrieve the actual tokens.

=head1 METHODS

=head2 is_success

 $authorization->is_success;

This always returns true.

=head2 get_tokens

 $authorization->get_tokens;

This will fetch the tokens from the token endpoint.

=head2 get_tokens_p

This will do the same thing as C<get_tokens>, but return a promise instead of waiting for the result.

=head1 ATTRIBUTES

=head2 payload

The payload that's sent to the token endpoint.

=for Pod::Coverage new

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
