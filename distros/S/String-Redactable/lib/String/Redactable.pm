use v5.20;
use utf8;

package String::Redactable;
use experimental qw(signatures);
use warnings::register;

use Carp qw(carp);
use Encode ();

our $VERSION = '1.089';

=encoding utf8

=head1 NAME

String::Redactable - A string that automatically redacts itself

=head1 SYNOPSIS

	use String::Redactable;

	my $string = String::Redactable->new( $sensitive_text );

	say $string;                 # '<redacted data>'
	say $string->to_str_unsafe;  # unredacted text

=head1 DESCRIPTION

C<String::Redactable> tries to prevent you from accidentally exposing
a sensitive string, such as a password, in a larger string, such as a
log message or data dump.

When you carelessly use this as a simple string, you get back the
literal string C<< <redacted data> >>. To get the actual string, you call
C<to_str_unsafe>:

	$password->to_str_unsafe;

This is not designed to completely protect the sensitive data from
prying eyes. This is simply the UTF-8 encoded version of the value that
is XOR-ed by an object-specific key that is not stored with the object.
All of that is undone by C<to_str_unsafe>.

Beyond that, this module uses L<overload> and other tricks to prevent
the actual string from showing up in output and other strings.

=head2 Notes on serializers

C<String::Redactable> objects resist serialization to the best of
their ability. At worst, the serialization shows the internal string
for the object, which does not expose the key used to XOR the UTF-8
encoded string.

Since the XOR keys are not stored in the object (and those keys are
removed when the object goes out of scope), these values cannot be
serialized and re-inflated. But, that's what you want.

=over 4

=item * L<Data::Dumper> - shows the XOR-ed string. This module can't use
C<$Data::Dumper::Freezer> because that's a global setting that belongs to
the program.

=item * L<Storable> - C<freeze> stores the placeholder. C<thaw> and
C<dclone> die because there is nothing to restore.

=item * JSON modules - this supports C<TO_JSON>, so you get the
placeholder if you enable C<convert_blessed>. Otherwise, most of them die
when they see an object.

=item * L<YAML::XS> - shows the XOR-ed string.

=back

Copies from something like L<Clone>, and objects that you use in another
thread, don't have the key. For those, C<to_str_unsafe> warns and returns
nothing.

=head2 Operators

Call C<to_str_unsafe> before you compare anything. The object itself does
not know how to compare its string:

=over 4

=item * Boolean - always true, even if the string is C<0>.

=item * Comparisons - always false, with a warning. This includes C<ne> and
C<!=>, so this never dies, even for the wrong password:

	die if $password ne $input;  # WRONG

The sorting operators, C<cmp> and C<< <=> >>, return C<undef> and warn.

=item * Numbers - the numeric value is 0, but arithmetic such as
C<$string + 5> dies.

=item * File tests - always false.

=back

=head2 Warnings

When warnings are enabled, using the object as a string or comparing it
warns you about it. To turn that off:

	no warnings qw(String::Redactable);

=head2 Methods

=over 4

=cut

use overload
	q("") => sub { $_[0]->placeholder },
	'0+'  => sub { 0 },
	'bool' => sub { 1 },
	'-X'  => sub { () },

	map { $_ => sub { _no_comparison() } } qw(
		<=> cmp
		== != < <= > >=
		lt le gt ge eq ne
		~~
		)
	;

my %keys = ();

my $new_key = sub ($length) {
	# The key must be longer than the encoded string. Use whole blocks
	# of 512 and any byte, so neither the size nor the content of the
	# stored string gives away the length of the secret.
	my $size = 512 * ( 1 + int( $length / 512 ) );
	join '', map { chr int rand 256 } 1 .. $size;
	};

sub _no_comparison () {
	carp "Comparing a redactable string is always false. Use to_str_unsafe"
		if warnings::enabled();
	return;
	}

=item new( STRING [, HASHREF] )

Creates an object that hides that string by XOR-ing it with another string that
is not stored in the object, and is not a package variable.

This does not mean that the original string can't be recovered in other ways if
someone wanted to try hard enough, but it keeps you from unintentionally dumping
it into output where it shouldn't be.

If STRING is undefined or has zero length, this warns and returns the empty
list.

The optional HASHREF can have a C<key> to use instead of a random one. It
must be at least as long as the UTF-8 encoded STRING. If it's shorter, this
warns and returns the empty list. A longer key may show up at the end of the
object's internal string, so don't use a key that is itself a secret.

=cut

sub new ($class, $string, $opts={}) {
	unless( length $string ) {
		carp sprintf "Argument to %s::new is zero length", __PACKAGE__;
		return;
		}

	my $encoded = Encode::encode( 'UTF-8', $string );
	my $key = $opts->{'key'} // $new_key->( length $encoded );

	if( length $key < length $encoded ) {
		carp sprintf "Key for %s::new is shorter than the encoded string", __PACKAGE__;
		return;
		}

	my $hidden = ($encoded ^ $key);
	my $self = bless \$hidden, $class;
	{ local $SIG{__WARN__} = sub {}; $keys{overload::StrVal($self)} = [ $key, length $encoded ] };
	$self;
	}

sub DESTROY ($self) {
	local $SIG{__WARN__} = sub {};
	delete $keys{overload::StrVal($self)};
	}

=item placeholder

The value that is substituted for the actual string.

=cut

sub placeholder ( $class ) {
	state $rc = require Carp;
	Carp::carp(
		"Possible unintended interpolation of a redactable string",
		) if warnings::enabled();
	'<redacted data>'
	}

=item STORABLE_freeze

Redact strings used in L<Storable>.

=cut

sub STORABLE_freeze ($self, $cloning) {
	$self->placeholder;
	}

=item TO_JSON

Redact the string in serializers that respect C<TO_JSON>.

=cut

sub TO_JSON {
	$_[0]->placeholder;
	}

=item to_str_unsafe

Returns the string that you are trying to hide. If the object has no key,
this warns and returns nothing. See L</Notes on serializers>.

=cut

sub to_str_unsafe ($self) {
	unless( exists $keys{overload::StrVal($self)} ) {
		carp "No key for this redactable string. Was it cloned or used in another thread?";
		return;
		}

	local $SIG{__WARN__} = sub {};
	my( $key, $length ) = @{ $keys{overload::StrVal($self)} };
	my $encoded = substr( $$self ^ $key, 0, $length );
	Encode::decode( 'UTF-8', $encoded );
	}

=back

=head1 SEE ALSO

L<Tie::String::Redactable>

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
