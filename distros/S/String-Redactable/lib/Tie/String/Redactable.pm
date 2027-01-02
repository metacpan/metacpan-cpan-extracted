use v5.20;

package Tie::String::Redactable;
use warnings;
use experimental qw(signatures);
use parent qw(Tie::Scalar);
use String::Redactable;

our $VERSION = '1.091';

# warnings::enabled should look at the user's code, not FETCH
our @CARP_NOT = qw(String::Redactable);

# Tie::Scalar::new would show the secret in a stack trace. The goto means
# there's no call to this in the trace either.
sub new { goto &TIESCALAR }

sub TIESCALAR {
	# Like String::Redactable::new, replace @_ so a stack trace can't
	# show the secret. This can't have a signature because it uses @_.
	# Take references first, because reading a tied argument can warn.
	my $count = @_;
	# As in String::Redactable::new, don't create a missing hash or array element
	my $undef = $count == 2 && ! tied $_[1] && ! defined $_[1];
	my( $class, $string ) = $undef ? \( $_[0] ) : \( @_ );
	@_ = ('<redacted data>') x $count;
	( $class, $string ) = map { $_ ? $$_ : undef } $class, $string;

	die sprintf "Tying to %s takes exactly one string at %s line %d.\n", __PACKAGE__, (caller)[1,2]
		unless $count == 2;

	local $SIG{__WARN__} = sub {};
	my $self = bless { string => String::Redactable->new($string) }, $class;
	}

# Reading a tied string gives one of these. It never has the secret, but
# unlike a plain string, it can die when you compare it.
package # hide from PAUSE
	Tie::String::Redactable::Placeholder {
	our @ISA = qw(String::Redactable);
	sub to_str_unsafe {
		die String::Redactable::_at_caller( 'Call to_str_unsafe on the tied object, as in tied($string)->to_str_unsafe' );
		}
	}

sub FETCH ($self) {
	bless \( my $placeholder = '<redacted data>' ), 'Tie::String::Redactable::Placeholder';
	}

sub STORE {
	@_ = ('<redacted data>') x @_; # a stack trace would show the new value
	String::Redactable::_warn( 'Ignoring assignment to a tied redactable string' )
		if warnings::enabled( 'String::Redactable' );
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

This is a tied version of L<String::Redactable> that ignores
any new value, and you have to go through the tied object to get to the
object that allows you to call the method you need. It's unlikely that
you would inadvertently type out any of that.

Give C<tie> exactly one string. Anything else dies, without showing the
arguments.

Using the string gives you the placeholder and warns you about it.
Assigning to the string does nothing but warn you. To turn those warnings
off:

	no warnings qw(String::Redactable);

Reading the string gives you an object that has the placeholder but not
the secret. Comparing it dies, just like L<String::Redactable/Operators>.
Call C<to_str_unsafe> on the tied object before you compare anything.
Regexes and hashing don't die, so see
L<String::Redactable/Regexes and hashing> before you check a password.

=head2 Methods

=over 4

=item * new

This does the same thing as C<tie>, but returns the object without tying
a variable.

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

Copyright © 2025-2027, brian d foy, All Rights Reserved.

You may redistribute this under the terms of the Artistic License 2.0.

=cut

__PACKAGE__;
