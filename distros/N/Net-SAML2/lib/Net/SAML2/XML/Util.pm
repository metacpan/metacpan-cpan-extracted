use strict;
use warnings;
package Net::SAML2::XML::Util;
our $VERSION = '0.90'; # VERSION

use Carp qw(croak);
use XML::LibXML;

# use 'our' on v5.6.0
use vars qw($VERSION @EXPORT_OK %EXPORT_TAGS $DEBUG);

$DEBUG = 0;

# We are exporting functions
use base qw/Exporter/;

# Export list - to allow fine tuning of export table
@EXPORT_OK = qw( no_comments no_saml_in_signature );

# ABSTRACT: XML Util class



sub no_comments {
    my $xml = shift;

    # Remove comments from XML to mitigate XML comment auth bypass
    my $dom = XML::LibXML->load_xml(
        string          => $xml,
        no_network      => 1,
        load_ext_dtd    => 0,
        expand_entities => 0
    );

    for my $comment_node ($dom->findnodes('//comment()')) {
        $comment_node->parentNode->removeChild($comment_node);
    }

    return $dom;
}


sub no_saml_in_signature {
    my $dom = shift;

    my ($node) = $dom->findnodes(
        q{//*[local-name()='Signature'}
      . q{ and namespace-uri()='http://www.w3.org/2000/09/xmldsig#']}
      . q{//*[namespace-uri()='urn:oasis:names:tc:SAML:2.0:assertion'}
      . q{ or namespace-uri()='urn:oasis:names:tc:SAML:2.0:protocol']}
    );
    croak("XSW guard: SAML element <" . $node->nodeName
        . "> found inside a <ds:Signature>")
        if $node;

    return $dom;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::SAML2::XML::Util - XML Util class

=head1 VERSION

version 0.90

=head1 SYNOPSIS

  my $xml = no_comments($xml);
  no_saml_in_signature($xml);

=head1 METHODS

=head2 no_comments( $xml )

Returns the XML passed as plain XML with the comments removed

This is to remediate CVE-2017-11427 XML Comments can allow for
authentication bypass in SAML2 implementations

=head2 no_saml_in_signature( $dom )

Croaks if a SAML element (assertion or protocol namespace) is found
inside a C<< <ds:Signature> >> of the document. Returns the document
otherwise.

The enveloped-signature transform removes the whole Signature before
the signed element is digested, so nothing in a Signature, such as the
content of a C<< <ds:Object> >> or of the C<< <ds:KeyInfo> >>, is
covered by that signature. An Assertion placed there is unsigned, but
sits inside a signed Response (XML signature wrapping). SAML has no use
for SAML elements in a Signature: it requires a single Reference to the
element that contains the Signature.

=head1 AUTHOR

Timothy Legge <timlegge@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Venda Ltd, see the CONTRIBUTORS file for others.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
