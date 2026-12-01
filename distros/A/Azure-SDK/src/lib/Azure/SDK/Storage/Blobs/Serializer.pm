use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Blobs::Serializer {
    use Carp qw(croak);
    use bytes ();
    use XML::LibXML ();
    use Azure::SDK::Storage::Blobs::BlobItem;
    use Azure::SDK::Storage::Blobs::BlobPage;
    use Azure::SDK::Storage::Blobs::Uri;

    # Bounds parser memory on a hostile or corrupted body (CWE-770, CWE-409).
    use constant DEFAULT_MAX_BYTES => 8 * 1024 * 1024;

    field $max_bytes :param :reader = DEFAULT_MAX_BYTES;

    field $parser = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Blobs::Serializer max_bytes must be a positive integer'
            unless defined $max_bytes && $max_bytes =~ /\A[0-9]+\z/ && $max_bytes > 0;

        $parser = XML::LibXML->new(
            # No network fetches, no external DTD, no entity expansion
            # (CWE-611, CWE-776).
            no_network      => 1,
            load_ext_dtd    => 0,
            expand_entities => 0,
            huge            => 0,
            recover         => 0,
            no_blanks       => 1,
        );
        $parser->set_option( ext_ent_handler => sub {
            croak 'Refusing to resolve an external entity in a Blob response';
        } );
    }

    method parse_blob_list ($xml) {
        my $document = $self->_parse($xml);
        my ($root)   = $document->findnodes('/*[local-name()="EnumerationResults"]');

        croak 'Blob listing response is not an EnumerationResults document'
            unless $root;

        my @items;
        for my $node ( $root->findnodes('.//*[local-name()="Blobs"]/*[local-name()="Blob"]') ) {
            push @items, Azure::SDK::Storage::Blobs::BlobItem->new(
                name           => _blob_name($node),
                etag           => _child_text( $node, 'Etag' ),
                last_modified  => _child_text( $node, 'Last-Modified' ),
                content_length => _child_text( $node, 'Content-Length' ),
                content_type   => _child_text( $node, 'Content-Type' ),
            );
        }

        return Azure::SDK::Storage::Blobs::BlobPage->new(
            items              => \@items,
            continuation_token => _child_text( $root, 'NextMarker' ),
            container_name     => $root->hasAttribute('ContainerName')
                ? $root->getAttribute('ContainerName')
                : undef,
            prefix => _child_text( $root, 'Prefix' ),
        );
    }

    # Returns undef, not a croak, when the body is not an error envelope: an
    # empty body is a normal outcome the caller handles via the status code.
    method parse_error ($xml) {
        return undef unless defined $xml && $xml =~ /\S/;
        return undef if bytes::length($xml) > $max_bytes;

        my $document = eval { $self->_parse($xml) } or return undef;

        my ($root) = $document->findnodes('/*[local-name()="Error"]');
        return undef unless $root;

        my $code    = _child_text( $root, 'Code' );
        my $message = _child_text( $root, 'Message' );
        return undef unless defined $code || defined $message;

        return {
            code    => $code,
            message => $message,
        };
    }

    method _parse ($xml) {
        croak 'Blob response body is empty'
            unless defined $xml && length $xml;

        # bytes::length, not length: length counts characters, so a decoded body
        # could carry several times this many octets while appearing to fit.
        croak 'Blob response body exceeds ' . $max_bytes . ' bytes'
            if bytes::length($xml) > $max_bytes;

        my $document = $parser->load_xml( string => $xml );

        # A Blob response never carries a DTD, so rejecting one outright removes
        # the entity-expansion class rather than relying only on parser options.
        croak 'Blob response body must not contain a document type declaration'
            if defined $document->internalSubset || defined $document->externalSubset;

        return $document;
    }

    # Decodes through the URI builder's strict decoder, not a local copy: a name
    # read here is fed straight into the next request, so a malformed escape
    # accepted now would be re-encoded into a request for a different blob.
    sub _blob_name ($node) {
        my ($name_node) = $node->findnodes('./*[local-name()="Name"]');
        return undef unless $name_node;

        my $value = $name_node->textContent;
        return $value
            unless $name_node->hasAttribute('Encoded')
            && lc $name_node->getAttribute('Encoded') eq 'true';

        return Azure::SDK::Storage::Blobs::Uri->decode_component($value);
    }

    sub _child_text ( $node, $name ) {
        my ($child) = $node->findnodes( './/*[local-name()="' . $name . '"]' );
        return undef unless $child;

        my $text = $child->textContent;
        return length $text ? $text : undef;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Blobs::Serializer - parse Azure Blob XML payloads

=head1 SYNOPSIS

  use Azure::SDK::Storage::Blobs::Serializer;

  my $serializer = Azure::SDK::Storage::Blobs::Serializer->new;

  my $page  = $serializer->parse_blob_list($list_xml);
  my $error = $serializer->parse_error($error_xml);

=head1 DESCRIPTION

Parses the two XML payloads the Blob service returns: the C<EnumerationResults>
document of a container listing, and the C<Error> envelope of a failed request.

Parsing is namespace-agnostic (C<local-name()> XPath), so the client keeps
working if the service starts emitting a default namespace.

=head2 Parser hardening

Response bodies are untrusted input, so the parser is configured to resolve
nothing outside the body itself:

=over 4

=item *

C<no_network> and C<load_ext_dtd> are disabled, and an C<ext_ent_handler> that
throws is installed, so no external entity or DTD can be fetched (CWE-611).

=item *

C<expand_entities> is disabled and C<huge> is off, so entity-expansion blowups
are not possible (CWE-776).

=item *

A parsed document that carries any document type declaration is rejected
outright. A Blob response never has one, so this removes the attack class rather
than relying on parser flags alone.

=item *

Bodies larger than C<max_bytes> (8 MiB by default) are rejected before parsing,
so a hostile or corrupted response cannot drive unbounded memory use (CWE-770).
The limit is measured in bytes rather than Perl characters, so an already-decoded
body cannot exceed it while appearing to fit.

=item *

Blob names flagged C<Encoded="true"> are decoded through
L<Azure::SDK::Storage::Blobs::Uri/decode_component>, which rejects incomplete
percent-escapes and invalid UTF-8. A name is read from one response and fed
straight into the next request, so a malformed name accepted here would be
re-encoded into a well-formed request for a different blob.

=back

=head1 CONSTRUCTOR

=head2 new

Named parameter C<max_bytes>, a positive integer that defaults to 8 MiB.

=head1 METHODS

=head2 parse_blob_list

  my $page = $serializer->parse_blob_list($xml);

Returns an L<Azure::SDK::Storage::Blobs::BlobPage>. Blob names flagged with
C<Encoded="true"> are percent-decoded and treated as UTF-8. Croaks when the
document is not an C<EnumerationResults> payload.

=head2 parse_error

  my $error = $serializer->parse_error($xml);

Returns a hash reference with C<code> and C<message>, or C<undef> when the body
is absent or is not an C<Error> envelope. Returning C<undef> rather than croaking
is deliberate: Azurite answers some failures (for example a listing that contains
a blob name it cannot serialize) with HTTP 500 and an empty body, and the caller
must still be able to raise a useful error from the status code and the
C<x-ms-error-code> header.

The returned C<message> is raw server text. It contains newlines in practice, so
route it through L<Azure::SDK::Core::Error> before logging it.

=head1 SEE ALSO

L<Azure::SDK::Storage::Blobs::BlobPage>, L<Azure::SDK::Storage::Blobs::BlobItem>,
L<Azure::SDK::Core::Error>

=cut
