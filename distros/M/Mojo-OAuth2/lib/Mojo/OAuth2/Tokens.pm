package Mojo::OAuth2::Tokens;
$Mojo::OAuth2::Tokens::VERSION = '0.002';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use Carp;
use List::Util 1.45 qw/any uniq/;
use Mojo::URL;
use Mojo::UserAgent;
use Mojo::Util 'term_escape';

sub new($class, %options) {
	return bless {
		client => $options{client},
		value  => $options{value},
	}, $class;
}

for my $name (qw/id_token access_token refresh_token expires_in token_type scope/) {
	my $sub = sub($self) { return $self->{value}{$name} };
	no strict 'refs';
	*{$name} = $sub;
}

my sub origin_of($url, $strict = !!0) {
	croak 'Host undefined' if $strict and not length $url->host;
	my $origin = Mojo::URL->new;
	$origin->scheme($url->scheme // 'https');
	$origin->host($url->host // '');
	my $port = $url->port // ($origin->scheme eq 'https' ? 443 : 80);
	$origin->port($port);
	return lc $origin->to_string;
}

sub ua($self, @hosts) {
	croak 'Incomplete access token' if not defined $self->{value}{token_type} or not defined $self->{value}{access_token};
	croak 'Invalid access token' if $self->{value}{access_token} =~ m{[^A-Za-z0-9\-_.~!#\$&'()*+,/:;=?@[\] ]};
	croak 'No host given' if not @hosts;
	my @origin_of_hosts = uniq map { origin_of(Mojo::URL->new($_), 1) } @hosts;
	my $ua = Mojo::UserAgent->new;
	if (lc $self->{value}{token_type} eq 'bearer') {
		my $authorization = "Bearer $self->{value}{access_token}";
		$ua->on(start => sub ($ua, $tx) {
			return if $tx->req->method eq 'CONNECT';
			my $origin = origin_of($tx->req->url);
			$tx->req->headers->header(Authorization => $authorization) if any { $origin eq $_ } @origin_of_hosts;
		});
		return $ua;
	} else {
		croak 'Unknown token type ' . term_escape($self->{value}{token_type});
	}
}

sub refresh($self) {
	my $refresh_token = $self->{value}{refresh_token} // croak 'No refresh token available';
	return $self->{client}->get_tokens({
		grant_type    => 'refresh_token',
		refresh_token => $refresh_token,
	});
}

sub refresh_p($self) {
	my $refresh_token = $self->{value}{refresh_token} // croak 'No refresh token available';
	return $self->{client}->get_tokens_p({
		grant_type    => 'refresh_token',
		refresh_token => $refresh_token,
	});
}

1;

# ABSTRACT: An OAuth2 token response

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OAuth2::Tokens - An OAuth2 token response

=head1 VERSION

version 0.002

=head1 SYNOPSIS

 my $tokens = $authorization->get_tokens;
 my $ua = $tokens->ua('https://example.com/');

=head1 DESCRIPTION

This represents an OAuth2 token response, containing some subset of an access token, an ID token, and refresh token.

=head1 METHODS

=head2 ua

 my $ua = $tokens->ua($origin);

=head2 refresh

 my $new_tokens = $tokens->refresh;

This fetches a new set of tokens.

=head2 refresh_p

 my $new_tokens = await $tokens->refresh_p;

Like C<refresh>, but returns a L<promise|Mojo::Promise> to the result instead of waiting for the result.

=head1 ATTRIBUTES

=head2 access_token

Get the access token, usually you want to use C<ua> instead.

=head2 id_token

The raw ID token.

=head2 refresh_token

Get the refresh token, usually you want to call C<refresh> instead.

=head2 expires_in

A hint when the access token will expire.

=head2 token_type

The type of token, typically C<bearer>.

=head2 scope

The scope of the token. This will usually be empty

=for Pod::Coverage new

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
