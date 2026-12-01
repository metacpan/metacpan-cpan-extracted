use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Blobs::BlobItem {
    use Carp qw(croak);

    field $name           :param :reader = undef;
    field $etag           :param :reader = undef;
    field $last_modified  :param :reader = undef;
    field $content_length :param :reader = undef;
    field $content_type   :param :reader = undef;

    field $etag_is_weak :reader = 0;

    ADJUST {
        croak 'Azure::SDK::Storage::Blobs::BlobItem requires a name'
            unless defined $name && length $name;

        ( $etag, $etag_is_weak ) = _normalize_etag($etag);

        if ( defined $content_length ) {
            croak 'Azure::SDK::Storage::Blobs::BlobItem content_length must be numeric'
                unless $content_length =~ /\A[0-9]+\z/;
            $content_length = 0 + $content_length;
        }
    }

    # The service is not self-consistent about quoting: the ETag response header
    # is quoted, the <Etag> listing element is not.
    sub normalize_etag ( $class, $value ) {
        my ($normalized) = _normalize_etag($value);
        return $normalized;
    }

    # Quoting differences collapse, strength does not: RFC 9110 requires a strong
    # comparison for If-Match, so folding W/"tag" into "tag" would let a weak
    # validator be used as a strong precondition.
    sub _normalize_etag ($value) {
        return ( undef, 0 ) unless defined $value && length $value;

        my $normalized = $value;
        $normalized =~ s/\A\s+|\s+\z//g;

        my $weak = $normalized =~ s/\AW\/// ? 1 : 0;

        $normalized =~ s/\A"(.*)"\z/$1/s;

        return length $normalized ? ( $normalized, $weak ) : ( undef, 0 );
    }

    method as_hashref () {
        return {
            name           => $name,
            etag           => $etag,
            etag_is_weak   => $etag_is_weak,
            last_modified  => $last_modified,
            content_length => $content_length,
            content_type   => $content_type,
        };
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Blobs::BlobItem - one entry from a Blob listing

=head1 SYNOPSIS

  for my $item ( @{ $page->items } ) {
      say $item->name, ' ', $item->etag, ' ', $item->content_length;
  }

=head1 DESCRIPTION

A declared value object for one C<< <Blob> >> element of a Blob listing, so
callers do not depend on the wire shape of the XML.

=head2 ETag normalization

The Blob service returns ETags in two different forms. The C<ETag> response
header on an upload or download is quoted:

  etag: "0x1DC96B8AA9DE930"

The C<< <Etag> >> element inside a container listing is not:

  <Etag>0x1DC96B8AA9DE930</Etag>

A consumer that compares a listed ETag against a downloaded ETag would never see
a match. C<BlobItem> therefore normalizes every ETag to its unquoted form, and
exposes C<normalize_etag> so response headers can be normalized the same way.

Validator strength is B<not> folded into that normalization. A weak validator,
C<< W/"0x1DC96B8AA9DE930" >>, cannot satisfy the strong comparison RFC 9110
requires for C<If-Match>. The C<W/> prefix is stripped from C<etag> so value
comparison still works, and the strength is reported separately by
C<etag_is_weak> so a weak validator is never silently promoted into a strong
precondition.

=head1 CONSTRUCTOR

=head2 new

Named parameters: C<name> (required), C<etag>, C<last_modified>,
C<content_length>, and C<content_type>. C<etag> is normalized and
C<content_length> is validated as numeric and coerced to a number.

=head1 METHODS

=head2 name

The blob name, decoded.

=head2 etag

The normalized, unquoted ETag, or C<undef>. The C<W/> prefix of a weak validator
is not part of this value; see C<etag_is_weak>.

=head2 etag_is_weak

True when the ETag arrived as a weak validator. False when it was strong or
absent. Callers building an C<If-Match> precondition must not use an ETag whose
C<etag_is_weak> is true.

=head2 last_modified

The last-modified value exactly as the service returned it (an HTTP date).

=head2 content_length

The blob size in bytes as a number, or C<undef>.

=head2 content_type

The blob content type, or C<undef>.

=head2 normalize_etag

  my $etag = Azure::SDK::Storage::Blobs::BlobItem->normalize_etag($raw);

Class method. Strips surrounding whitespace, a weak-validator C<W/> prefix, and
surrounding double quotes. Returns C<undef> for an empty or undefined value.
Use the C<etag_is_weak> accessor when validator strength matters.

=head2 as_hashref

Returns the fields as a plain hash reference.

=head1 SEE ALSO

L<Azure::SDK::Storage::Blobs::BlobPage>, L<Azure::SDK::Storage::Blobs::Serializer>

=cut
