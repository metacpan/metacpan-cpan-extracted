use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::SecretString {
    use Carp qw(croak);
  use Scalar::Util qw(blessed);
    use overload
        '""'   => sub { '[REDACTED]' },
        'bool' => sub { 1 },
    'eq'   => sub { $_[0]->equals($_[1]) },
    'ne'   => sub { !$_[0]->equals($_[1]) },
        fallback => 1;

    field $value :param = undef;

    ADJUST {
        croak 'Azure::SDK::Core::SecretString requires a value'
            unless defined $value;
    }

    method reveal () {
        return $value;
    }

    method equals ($other) {
      return 0
        unless blessed($other)
        && $other->isa('Azure::SDK::Core::SecretString');

      return _constant_time_equals( $value, $other->reveal );
    }

    sub _constant_time_equals ( $left, $right ) {
      my $left_bytes  = $left;
      my $right_bytes = $right;
      utf8::encode($left_bytes);
      utf8::encode($right_bytes);

      my $left_length    = length $left_bytes;
      my $right_length   = length $right_bytes;
      my $maximum_length = $left_length > $right_length ? $left_length : $right_length;
      my $difference     = $left_length ^ $right_length;

      for my $index ( 0 .. $maximum_length - 1 ) {
        my $left_octet = $index < $left_length
          ? ord substr( $left_bytes, $index, 1 )
          : 0;
        my $right_octet = $index < $right_length
          ? ord substr( $right_bytes, $index, 1 )
          : 0;
        $difference |= $left_octet ^ $right_octet;
      }

      return $difference == 0;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::SecretString - opaque wrapper that protects a secret value

=head1 SYNOPSIS

  use Azure::SDK::Core::SecretString;

  my $secret = Azure::SDK::Core::SecretString->new(value => $account_key);

  "$secret";          # '[REDACTED]' — safe to interpolate/log
  $secret->reveal;    # the raw secret — the only way to read it

=head1 DESCRIPTION

C<Azure::SDK::Core::SecretString> holds a sensitive string (an account key, a
bearer token, a shared access signature) and makes reading it an explicit,
greppable act. The raw value is only available through C<reveal>; every other
way of observing the object is redacted:

=over 4

=item *

Stringification (interpolation, C<warn>, log lines) yields C<[REDACTED]>.

=item *

Comparison through C<equals>, C<eq>, or C<ne> compares two wrapped values and
returns only a boolean. Unwrapped strings never compare equal.

=item *

The object is always boolean-true, so truthiness checks behave sensibly without
exposing the secret's length or content.

=item *

The value is stored in a field of a core C<class> object, which C<Data::Dumper>
and similar structure walkers cannot introspect, so a casual C<Dumper($cred)> or
crash dump does not print the secret.

=back

Credential classes wrap their secret fields in a C<SecretString> and call
C<reveal> internally when they need the raw value to sign or authenticate a
request. This gives a single, auditable place to read secrets and a natural home
for future hardening (for example memory zeroization).

=head1 CONSTRUCTOR

=head2 new

  my $secret = Azure::SDK::Core::SecretString->new(value => $raw);

Named parameter C<value> is required and must be defined. Callers are expected to
validate emptiness or format on the raw string before wrapping it.

=head1 METHODS

=head2 reveal

  my $raw = $secret->reveal;

Returns the raw secret value. This is the only method that exposes the secret;
call it only at the point of use.

=head2 equals

  if ($secret->equals($other_secret)) {
      ...
  }

Compares two C<SecretString> values and returns a boolean without returning or
stringifying either raw value. A non-C<SecretString> argument returns false.
The overloaded C<eq> and C<ne> operators delegate to this method.

=head1 SEE ALSO

L<Azure::SDK::Core::Credential>

=cut
