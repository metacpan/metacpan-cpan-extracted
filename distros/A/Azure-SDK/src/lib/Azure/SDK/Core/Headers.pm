use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Core::Headers {
    use Carp qw(croak);

    field $headers :param = {};
    field %values;

    ADJUST {
        croak 'Azure::SDK::Core::Headers requires a hashref'
            unless ref $headers eq 'HASH';

        for my $name ( keys $headers->%* ) {
            $self->set($name, $headers->{$name});
        }
    }

    method get ($name) {
        my $stored = $values{ lc $name };
        return undef unless defined $stored;
        return join ', ', $stored->@*;
    }

    method set ($name, $value) {
        croak 'Invalid header name'
            unless defined $name
            && !ref $name
            && $name =~ /\A[!#$%&'*+\-.^_`|~0-9A-Za-z]+\z/;

        my @incoming = ref $value eq 'ARRAY' ? $value->@* : ($value);
        my @normalized;
        for my $header_value (@incoming) {
            $header_value //= '';
            croak "Invalid characters in $name header"
                if $header_value =~ /[\x00-\x08\x0a-\x1f\x7f]/;
            push @normalized, "$header_value";
        }

        $values{ lc $name } = \@normalized;
        return $self;
    }

    method as_hashref () {
        return { map { $_ => $self->get($_) } keys %values };
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Headers - case-insensitive HTTP header collection

=head1 SYNOPSIS

  use Azure::SDK::Core::Headers;

  my $headers = Azure::SDK::Core::Headers->new(
      headers => { 'Content-Type' => 'application/xml' },
  );

  $headers->set( 'x-ms-version' => '2025-11-05' );

  # "application/xml"
  $headers->get('CONTENT-TYPE');

  # "gzip, deflate"
  $headers->set( 'Accept-Encoding' => [ 'gzip', 'deflate' ] )->get('accept-encoding');

=head1 DESCRIPTION

A small collection type used by L<Azure::SDK::Core::Request> and
L<Azure::SDK::Core::Response>. Names are stored lowercased and matched
case-insensitively, because HTTP field names are case-insensitive and Azure is
inconsistent about which case it sends (C<ETag> in a response header,
C<x-ms-request-id> alongside it).

A header may hold several values. They are stored as a list and joined with
C<", "> on retrieval, which is the RFC 9110 rule for combining repeated fields.
Values are always stringified, so a number or an object with overloaded
stringification is stored as the text that will go on the wire.

=head2 Field names and values are validated

C<set> requires a non-empty RFC field-name token, so spaces, separators such as
C<:>, and control characters cannot reach the transport. It also croaks when
any value contains a C0 control character other than horizontal tab, or C<DEL>.
This includes carriage return, line feed, and NUL. Header fields are terminated
by CRLF, so an embedded newline would let a caller inject additional headers or
split the request (CWE-113). The value check covers every value in a list, not
just the first, and both checks run on construction and later assignment.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<headers>

Optional hashref of initial headers. Defaults to an empty hashref. Each pair is
passed through C<set>, so the same validation and normalization apply.

=back

=head1 METHODS

=head2 get

  my $value = $headers->get($name);

Returns the value for C<$name>, matched case-insensitively, or C<undef> when the
header is not present. Multiple values are joined with C<", ">.

=head2 set

  $headers = $headers->set( $name => $value );
  $headers = $headers->set( $name => \@values );

Stores a header, replacing any existing value. Accepts a single value or an
arrayref of values; C<undef> is stored as the empty string. Returns the
collection so calls can be chained. Croaks on a malformed field name or a CR or
LF in any value.

=head2 as_hashref

  my $hash = $headers->as_hashref;

Returns a plain hashref of the lowercased header names and their joined values,
suitable for handing to a transport.

=head1 SEE ALSO

L<Azure::SDK::Core::Request>, L<Azure::SDK::Core::Response>

=cut