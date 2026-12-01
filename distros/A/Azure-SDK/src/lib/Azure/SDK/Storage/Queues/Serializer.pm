use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Queues::Serializer {
    use Carp qw(croak);
    use bytes ();
    use XML::LibXML ();
    use Azure::SDK::Storage::Queues::Message;
    use Azure::SDK::Storage::Queues::QueueItem;
    use Azure::SDK::Storage::Queues::QueuePage;

    use constant DEFAULT_MAX_BYTES => 8 * 1024 * 1024;
    use constant MAX_MESSAGE_BYTES => 64 * 1024;

    field $max_bytes :param :reader = DEFAULT_MAX_BYTES;
    field $parser = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Queues::Serializer max_bytes must be a positive integer'
            unless defined $max_bytes && $max_bytes =~ /\A[0-9]+\z/ && $max_bytes > 0;

        $parser = XML::LibXML->new(
            no_network      => 1,
            load_ext_dtd    => 0,
            expand_entities => 0,
            huge            => 0,
            recover         => 0,
            no_blanks       => 1,
        );
        $parser->set_option(ext_ent_handler => sub {
            croak 'Refusing to resolve an external entity in a Queue response';
        });
    }

    method serialize_message ($message_text) {
        croak 'Queue message text is required'
            unless defined $message_text && !ref $message_text;
        utf8::upgrade($message_text);
        croak 'Queue message text contains a character not permitted by XML 1.0'
            if $message_text =~ /[^\x09\x0a\x0d\x20-\x{d7ff}\x{e000}-\x{fffd}\x{10000}-\x{10ffff}]/;

        my $text_bytes = $message_text;
        utf8::encode($text_bytes);
        croak 'Queue message text exceeds ' . MAX_MESSAGE_BYTES . ' bytes'
            if bytes::length($text_bytes) > MAX_MESSAGE_BYTES;

        my $document = XML::LibXML::Document->new('1.0', 'UTF-8');
        my $root = $document->createElement('QueueMessage');
        my $text = $document->createElement('MessageText');
        $text->appendText($message_text);
        $root->appendChild($text);
        $document->setDocumentElement($root);

        my $xml = $document->toString(0);
        utf8::encode($xml) if utf8::is_utf8($xml);
        return $xml;
    }

    method parse_queue_list ($xml) {
        my $document = $self->_parse($xml);
        my ($root) = $document->findnodes('/*[local-name()="EnumerationResults"]');
        croak 'Queue listing response is not an EnumerationResults document'
            unless $root;

        my @items;
        for my $node ($root->findnodes('./*[local-name()="Queues"]/*[local-name()="Queue"]')) {
            push @items, Azure::SDK::Storage::Queues::QueueItem->new(
                name     => _required_child_text($node, 'Name'),
                metadata => _metadata($node),
            );
        }

        return Azure::SDK::Storage::Queues::QueuePage->new(
            items              => \@items,
            continuation_token => _child_text($root, 'NextMarker'),
            service_endpoint   => $root->hasAttribute('ServiceEndpoint')
                ? $root->getAttribute('ServiceEndpoint')
                : undef,
            prefix => _child_text($root, 'Prefix'),
        );
    }

    method parse_messages ($xml) {
        my $document = $self->_parse($xml);
        my ($root) = $document->findnodes('/*[local-name()="QueueMessagesList"]');
        croak 'Queue messages response is not a QueueMessagesList document'
            unless $root;

        my @messages;
        for my $node ($root->findnodes('./*[local-name()="QueueMessage"]')) {
            push @messages, Azure::SDK::Storage::Queues::Message->new(
                message_id        => _required_child_text($node, 'MessageId'),
                message_text      => _child_text($node, 'MessageText', 1),
                pop_receipt       => _child_text($node, 'PopReceipt'),
                insertion_time    => _child_text($node, 'InsertionTime'),
                expiration_time   => _child_text($node, 'ExpirationTime'),
                time_next_visible => _child_text($node, 'TimeNextVisible'),
                dequeue_count     => _child_text($node, 'DequeueCount'),
            );
        }
        return \@messages;
    }

    method _parse ($xml) {
        croak 'Queue response body is empty'
            unless defined $xml && length $xml;
        croak 'Queue response body exceeds ' . $max_bytes . ' bytes'
            if bytes::length($xml) > $max_bytes;

        my $document = $parser->load_xml(string => $xml);
        croak 'Queue response body must not contain a document type declaration'
            if defined $document->internalSubset || defined $document->externalSubset;
        return $document;
    }

    sub _metadata ($queue_node) {
        my ($metadata_node) = $queue_node->findnodes('./*[local-name()="Metadata"]');
        return {} unless $metadata_node;

        my %metadata;
        for my $child ($metadata_node->childNodes) {
            next unless $child->nodeType == 1;
            my $name = lc $child->nodeName;
            croak "Queue metadata repeats '$name'"
                if exists $metadata{$name};
            $metadata{$name} = $child->textContent;
        }
        return \%metadata;
    }

    sub _required_child_text ($node, $name) {
        my $value = _child_text($node, $name);
        croak "Queue response is missing required $name"
            unless defined $value;
        return $value;
    }

    sub _child_text ( $node, $name, $preserve_empty = 0 ) {
        my ($child) = $node->findnodes('./*[local-name()="' . $name . '"]');
        return undef unless $child;
        my $text = $child->textContent;
        return $text if $preserve_empty || length $text;
        return undef;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::Serializer - Queue Storage XML serialization

=head1 DESCRIPTION

Serializes UTF-8 Queue messages and parses queue listings and message responses.
Response parsing disables external resources and entity expansion, rejects DTDs,
and enforces an 8 MiB default body bound. Message text is limited to the Queue
service's 64 KiB maximum before XML encoding.

=cut