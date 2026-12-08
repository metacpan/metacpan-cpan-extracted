package Mojo::OAuth2::Error;
$Mojo::OAuth2::Error::VERSION = '0.003';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use Carp;
use Mojo::Util 'term_escape';
use overload '""' => sub ($self, @) { term_escape($self->to_string) };

sub new ($class, %options) {
	croak 'No error given' if not defined $options{error};
	return bless { %options{qw/error description uri/} }, $class;
}

for my $name (qw/error description uri/) {
	my $sub = sub($self) { return $self->{$name} };
	no strict 'refs';
	*{$name} = $sub;
}

sub is_success($self) {
	return !!0
}

sub to_string($self) {
	return $self->{description} // $self->{error};
}

sub throw($self) {
	croak term_escape($self->to_string);
}

1;

# ABSTRACT: A OAuth2 authorization error

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OAuth2::Error - A OAuth2 authorization error

=head1 VERSION

version 0.003

=head1 SYNOPSIS

 my $authorization = $client->accept_authorization_response($response, $ticket);
 $authorization->throw if not $authorization->is_success;

=head1 DESCRIPTION

A OAuth2 Error represents an error response from an authorization request.

=head1 METHODS

=head2 is_success

This always returns false.

=head2 to_string

This returns the description, or the error code if no description is present.

=head2 throw

This will throw the stringified object.

=head1 ATTRIBUTES

=head2 error

This returns the error value.

=head2 description

This returns the error description, or undef if none is defined.

=head2 uri

This returns the error url, or undef if none is defined.

=for Pod::Coverage new

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
