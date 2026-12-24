use v5.20;

package Tie::String::Redactable;
use warnings;
use experimental qw(signatures);
use parent qw(Tie::Scalar);
use String::Redactable;

our $VERSION = '1.089';

# warnings::enabled and carp should look at the user's code, not FETCH
our @CARP_NOT = qw(String::Redactable);

sub TIESCALAR ($class, $string) {
	local $SIG{__WARN__} = sub {};
	my $self = bless { string => String::Redactable->new($string) }, $class;
	}

sub FETCH ($self) {
	String::Redactable->placeholder;
	}

sub STORE {
	return;
	}

sub to_str_unsafe ($self) {
	return unless defined $self->{'string'};
	$self->{'string'}->to_str_unsafe;
	}

=encoding utf8

=head1 NAME

Tie::String::Redactable - work even harder to redact a string

=head1 SYNOPSIS

	use Tie::String::Redactable;

	my $object = tie my $string, 'Tie::String::Redactable', $secret;

	say $string;  # '<redacted data>'

	$object->to_str_unsafe;
	(tied $string)->to_str_unsafe;

=head1 DESCRIPTION

This is a tied version of L<String::Redactable> that silently ignores
any new value, and you have to go through the tied object to get to the
object that allows you to call the method you need. It's unlikely that
you would inadvertently type out any of that.

Reading the string gives you the placeholder and warns you about it. To
turn that off:

	no warnings qw(String::Redactable);

Since you get the placeholder as a plain string, comparisons use the
placeholder instead of the secret. Call C<to_str_unsafe> before you
compare anything.

=head2 Methods

=over 4

=item * to_str_unsafe

This dispatches to the underlying L<String::Redactable> object. If the
secret was undefined or had zero length, this returns nothing.

=back

=head1 SEE ALSO

L<String::Redactable>

=head1 SOURCE AVAILABILITY

This source is on GitHub:

	https://github.com/briandfoy/string-redactable

=head1 AUTHOR

brian d foy, C<< <briandfoy@pobox.com> >>

=head1 COPYRIGHT AND LICENSE

Copyright © 2025-2026, brian d foy, All Rights Reserved.

You may redistribute this under the terms of the Artistic License 2.0.

=cut

__PACKAGE__;
