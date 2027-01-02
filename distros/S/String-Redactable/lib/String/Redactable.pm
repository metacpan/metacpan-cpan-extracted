use v5.20;
use utf8;

package String::Redactable;
use experimental qw(signatures);
use warnings::register;

use Crypt::URandom ();
use Encode ();

our $VERSION = '1.091';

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
when they see an object. With C<allow_tags>, you get a tagged value that has
the placeholder.

=item * L<CBOR::XS> and L<Data::Printer> - show the placeholder.

=item * L<Sereal> - shows the placeholder if you enable C<freeze_callbacks>.
Otherwise, it shows the XOR-ed string.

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

=item * Comparisons - always die, including the sorting operators, C<cmp>
and C<< <=> >>. Any value that these returned could make a check for the
wrong password succeed.

=item * Numbers - always die, such as C<int($string)>, C<$string + 5>, or
using the object as an array index.

=item * File tests - always false.

=back

=head2 Regexes and hashing

Comparisons die, but some things only ask for the string, so this module
can't stop them. They warn you if warnings are enabled, then use the
placeholder:

	$input =~ /\A\Q$password\E\z/;  # WRONG
	sha256_hex( $password );        # WRONG
	lc $input eq lc $password;      # WRONG
	"$input" eq "$password";        # WRONG
	$valid{$password};              # WRONG

Don't use these to check a password. The placeholder isn't a secret, so
anyone can get in by typing it. Also, every password has the same hash, so
one password can match another. Call C<to_str_unsafe> first:

	sha256_hex( $password->to_str_unsafe );

=head2 Warnings

When warnings are enabled, using the object as a string warns you about
it. To turn that off:

	no warnings qw(String::Redactable);

To die instead, which catches mistakes such as those in
L</Regexes and hashing>, make the warnings fatal:

	use warnings FATAL => qw(String::Redactable);

=head2 Methods

=over 4

=cut

use overload
	q("") => sub { $_[0]->placeholder },
	'0+'  => \&_no_number,
	'bool' => sub { 1 },
	'-X'  => sub { () },

	map { $_ => \&_no_comparison } qw(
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
	# Don't use rand: the end of the key shows up in the stored string,
	# and the rest of the key can be worked out from rand's output.
	my $size = 512 * ( 1 + int( $length / 512 ) );
	Crypt::URandom::urandom( $size );
	};

# Say where the user's code is, like carp, but never show a backtrace,
# which can include the secret as an argument.
sub _at_caller ($message) {
	my( $i, $package, $file, $line ) = (0);
	do { ( $package, $file, $line ) = caller $i++ }
		while defined $package and $package =~ /\A(?:Tie::)?String::Redactable(?:::Placeholder)?\z/;
	"$message at $file line $line.\n";
	}

sub _warn ($message) {
	my $text = _at_caller( $message );
	die $text if warnings::fatal_enabled(); # plain warn ignores FATAL
	warn $text;
	}

# Any return value would be the wrong one for some login check, so die.
sub _no_comparison {
	@_ = ('<redacted data>') x @_; # one of these might be a typed password
	die _at_caller( "Can't compare a redactable string. Use to_str_unsafe" );
	}

sub _no_number {
	die _at_caller( "Can't use a redactable string as a number. Use to_str_unsafe" );
	}

=item new( STRING )

Creates an object that hides that string by XOR-ing it with another string that
is not stored in the object, and is not a package variable.

This does not mean that the original string can't be recovered in other ways if
someone wanted to try hard enough, but it keeps you from unintentionally dumping
it into output where it shouldn't be.

Call this as a class method. If you call it as a function, or on an object,
this warns and returns the empty list.

STRING must be a plain scalar. If it's a reference, an object, or a glob,
this warns and returns the empty list. That includes objects that act like
strings, so turn those into strings yourself.

If STRING is undefined or has zero length, this warns and returns the empty
list.

If STRING has surrogates (U+D800 to U+DFFF), this warns, because UTF-8 can't
encode them. C<to_str_unsafe> returns U+FFFD in place of each one.

The same thing happens, but without a warning, to noncharacters (such as
U+FFFE and U+FFFF) and to anything above U+10FFFF. Strings that differ only
in these characters come back the same.

If there isn't exactly one argument, this warns and returns the empty list.

=cut

sub new {
	# Replace @_ before anything can warn or die. If the program's handler
	# adds a stack trace, that would show the secret. Assign to all of @_,
	# because changing an element changes the caller's variable. This can't
	# have a signature because it uses @_. Take references first, because
	# reading a tied argument can warn.
	my $count = @_;
	# A reference to a missing hash or array element creates it, so don't take
	# one for undef. Reading a tied argument here could show it in a trace.
	my $undef = $count == 2 && ! tied $_[1] && ! defined $_[1];
	my( $class, $string ) = $undef ? \( $_[0] ) : \( @_ );
	@_ = ('<redacted data>') x $count;
	( $class, $string ) = map { $_ ? $$_ : undef } $class, $string;

	if( ref $class or ! UNIVERSAL::isa( $class, __PACKAGE__ ) ) {
		# don't show the value, because it might be the secret
		_warn sprintf "%s::new must be called as a class method", __PACKAGE__;
		return;
		}

	$_[0] = $class; # not a secret, so a stack trace can show it

	unless( $count == 2 ) {
		_warn sprintf "%s::new takes exactly one string", __PACKAGE__;
		return;
		}

	unless( ref \$string eq 'SCALAR' ) {
		_warn sprintf "Argument to %s::new is not a plain scalar", __PACKAGE__;
		return;
		}

	unless( length $string ) {
		_warn sprintf "Argument to %s::new is zero length", __PACKAGE__;
		return;
		}

	_warn sprintf "Argument to %s::new has surrogates, which will be replaced", __PACKAGE__
		if $string =~ /[\x{D800}-\x{DFFF}]/;

	my $encoded = Encode::encode( 'UTF-8', $string );
	my $key = $new_key->( length $encoded );
	# XOR leaves anything past the end of the key as plaintext
	die 'The random key is shorter than the string'
		if length( $key // '' ) < length $encoded;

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
	_warn(
		"Possible unintended interpolation of a redactable string",
		) if warnings::enabled();
	'<redacted data>'
	}

=item STORABLE_freeze

Redact strings used in L<Storable>.

=cut

# These hooks redact on purpose, so they don't call placeholder, which warns.
sub STORABLE_freeze ($self, $cloning) {
	'<redacted data>';
	}

=item TO_JSON

Redact the string in serializers that respect C<TO_JSON>.

=cut

sub TO_JSON {
	'<redacted data>';
	}

=item FREEZE

Redact the string in serializers that use the L<Types::Serialiser>
protocol, such as L<Sereal> with C<freeze_callbacks>, and L<JSON::XS> with
C<allow_tags>. There's no C<THAW>, because there is nothing to restore.

=item TO_CBOR

Redact the string in L<CBOR::XS>.

=item _data_printer

Redact the string in L<Data::Printer>.

=cut

sub FREEZE        { '<redacted data>' }
sub TO_CBOR       { '<redacted data>' }
sub _data_printer { '<redacted data>' }

=item to_str_unsafe

Returns the string that you are trying to hide. If the object has no key,
this warns and returns nothing. See L</Notes on serializers>.

=cut

sub to_str_unsafe ($self) {
	unless( exists $keys{overload::StrVal($self)} ) {
		_warn "No key for this redactable string. Was it cloned or used in another thread?";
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

Copyright © 2025-2027, brian d foy, All Rights Reserved.

You may redistribute this under the terms of the Artistic License 2.0.

=cut

__PACKAGE__;
