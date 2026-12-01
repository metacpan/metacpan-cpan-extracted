use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Page;

class Azure::SDK::Storage::Blobs::BlobPage :isa(Azure::SDK::Core::Page) {

    field $container_name :param :reader = undef;
    field $prefix         :param :reader = undef;

    # Alias: the Blob REST API calls this "NextMarker".
    method next_marker () {
        return $self->continuation_token;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Blobs::BlobPage - one page of a Blob listing

=head1 SYNOPSIS

  my $page = $serializer->parse_blob_list($xml);

  for my $item ( @{ $page->items } ) { ... }

  while ( $page->has_more ) {
      $page = $client->list_blobs( marker => $page->next_marker );
  }

=head1 DESCRIPTION

Holds the L<Azure::SDK::Storage::Blobs::BlobItem> objects from one
C<EnumerationResults> response together with the continuation marker.

Subclasses L<Azure::SDK::Core::Page>, which owns C<items>,
C<continuation_token>, C<has_more>, and C<count>. This class adds only the two
fields the Blob listing API echoes back.

=head2 Continuation markers

The marker is opaque and must be round-tripped exactly as received. Azurite
happens to return the last blob name, while Azure returns a base64-like token;
neither form should be interpreted. The raw, decoded marker is what the next
request signs, and the URL builder percent-encodes it separately.

C<< <NextMarker/> >> on the final page is normalized to C<undef> by the parent
class, so C<has_more> is the single check for whether another request is needed.

=head1 CONSTRUCTOR

=head2 new

Named parameters: C<items> (array reference, defaults to empty),
C<continuation_token>, C<container_name>, and C<prefix>.

The constructor parameter is C<continuation_token>, inherited from
L<Azure::SDK::Core::Page>. C<next_marker> is a reader only.

=head1 METHODS

=head2 next_marker

The opaque continuation marker, or C<undef> on the last page. An alias for the
inherited C<continuation_token>, named after the C<NextMarker> element in the
Blob REST API.

=head2 container_name

The container name reported by the service, or C<undef>.

=head2 prefix

The prefix echoed by the service, or C<undef> when no prefix was requested.

=head1 SEE ALSO

L<Azure::SDK::Core::Page>, L<Azure::SDK::Storage::Blobs::BlobItem>,
L<Azure::SDK::Storage::Blobs::Serializer>

=cut
