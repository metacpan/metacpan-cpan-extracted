package Browser::OIDC;

use 5.020;
use warnings;
use experimental qw/signatures postderef lexical_subs/;

use parent 'Browser::OAuth2';

use Mojo::OIDC::Metadata;

our $VERSION = '0.006';

sub _metadata_class($class) {
	return 'Mojo::OIDC::Metadata';
}

1;

__END__

=pod

=encoding utf-8

=head1 NAME

Browser::OIDC - Get an OIDC token for a CLI application

=head1 SYNOPSIS

 my $oidc = Browser::OIDC->new_from_discovery($base_url, client_id => 'me');
 my ($token, $ticket) = $oidc->get_authorization(scope => 'email');
 my $tokens = $authorization->get_tokens;
 $tokens->validate_id_token($ticket);

=head1 DESCRIPTION

This module will open a browser for you to log into some OIDC metadata, and will temporarily run a webserver on localhost to receive the redirect with the results from your browser.

=head1 METHODS

=head2 new_from_discovery

 my $oidc = Browser::OIDC->new($base_url);

This creates a new C<Browser::OIDC> object. This will fetch the configuration for the given C<$base_url>. It's named arguments include:

=over 4

=item client_id

The client identifier. Mandatory.

=item client_secret

The client secret, if any.

=back

=head2 new_from_config

 my $oidc = Browser::OIDC->new($config);

This creates a new C<Browser::OIDC> object. This use a OIDC discovery configuration instead of fetching it. It takes the same named arguments as C<new_from_config>.

=head2 get_authorization

This override takes the following additional arguments:

=over 4

=item display

ASCII string value that specifies how the Authorization Server displays the authentication and consent user interface pages to the End-User. The defined values are: C<page>, C<popup>, C<touch>, and C<wap>.

=item prompt

Case-sensitive list of ASCII string values that specifies whether the Authorization Server prompts the End-User for reauthentication and consent. The defined values are: C<none>, C<login>, C<consent>, and C<select_account>.

=item max_age

Maximum Authentication Age. Specifies the allowable elapsed time in seconds since the last time the End-User was actively authenticated by the OP. Note that C<max_age=0> is equivalent to C<prompt=login>.

=item login_hint

Hint to the Authorization Server about the login identifier the End-User might use to log in (if necessary).

=back

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Leon Timmermans.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.
