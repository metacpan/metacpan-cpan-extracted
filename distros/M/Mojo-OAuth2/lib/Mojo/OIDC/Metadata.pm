package Mojo::OIDC::Metadata;
$Mojo::OIDC::Metadata::VERSION = '0.001';
use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use parent 'Mojo::OAuth2::Metadata';

use Carp;
use Sub::Util 'set_subname';

use Mojo::OIDC;

my @scalars = qw/
	claims_parameter_supported
	request_parameter_supported request_uri_parameter_supported require_request_uri_registration
	/;

my @arrays = map { $_ . '_supported' } qw/
	acr_values claim_types claims ui_locales claims_locales backchannel_logout frontchannel_logout
	id_token_signing_alg_values id_token_encryption_alg_values id_token_encryption_enc_values
	userinfo_signing_alg_values userinfo_encryption_alg_values userinfo_encryption_enc_values
	request_object_signing_alg_values request_object_encryption_alg_values request_object_encryption_enc_values
	/;

sub _metadata_url($class, $target_base, %options) {
	my $url = Mojo::URL->new($target_base);
	$url->path->trailing_slash(1)->merge('.well-known/openid-configuration');
	return $url;
}

sub _validate_values($self, $config) {
	croak 'jwks_uri not defined' if not defined $config->{jwks_uri};
	$self->SUPER::_validate_values($config);

	for my $name (@scalars) {
		croak "$name should be a scalar" if defined $config->{$name} && ref $config->{$name};
	}
	for my $name (@arrays) {
		croak "$name should be an array" if defined $config->{$name} && ref $config->{$name} ne 'ARRAY';
	}
}

my %default_for = (
	claims_parameter_supported       => !!0,
	request_parameter_supported      => !!0,
	request_uri_parameter_supported  => !!1,
	require_request_uri_registration => !!0,
);

for my $name (@scalars) {
	my $sub = sub ($self, $default = undef) { return $self->{$name} // $default // $default_for{$name} };
	no strict 'refs';
	*{$name} = set_subname($name, $sub);
}

for my $name (@arrays) {
	my $sub = sub ($self, $default = undef) { return ($self->{config}{$name} // $default // $default_for{$name} // [])->@* };
	no strict 'refs';
	*{$name} = set_subname($name, $sub);
}

sub _client_class {
	return 'Mojo::OIDC';
}

1;

# ABSTRACT: Metadata about an OpenID Connect Identity Provider

__END__

=pod

=encoding UTF-8

=head1 NAME

Mojo::OIDC::Metadata - Metadata about an OpenID Connect Identity Provider

=head1 VERSION

version 0.001

=head1 SYNOPSIS

 my $metadata = Mojo::OIDC::Metadata->new_from_discovery($issuer);
 my $client = $metadata->new_client(client_id => 'me');

=head1 DESCRIPTION

An object of this class contains metadata about an OpenID Connect Identity Provider; this is a subclass of L<Mojo::OAuth2::Metadata>.

It contains all methods and attributes of its parent, and additionally the following attributes:

=head1 ATTRIBUTES

=head2 claims_parameter_supported

=head2 request_parameter_supported

=head2 request_uri_parameter_supported

=head2 require_request_uri_registration

=head2 acr_values_supported

=head2 claim_types_supported

=head2 claims_supported

=head2 claims_locales_supported

=head2 backchannel_logout_supported

=head2 frontchannel_logout_supported

=head2 id_token_signing_alg_values_supported

=head2 id_token_encryption_alg_values_supported

=head2 id_token_encryption_enc_values_supported

=head2 userinfo_signing_alg_values_supported

=head2 userinfo_encryption_alg_values_supported

=head2 userinfo_encryption_enc_values_supported

=head2 request_object_signing_alg_values_supported

=head2 request_object_encryption_alg_values_supported

=head2 request_object_encryption_enc_values_supported

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
