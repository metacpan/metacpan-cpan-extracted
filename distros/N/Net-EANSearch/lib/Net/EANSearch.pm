package Net::EANSearch;

use strict;
use warnings;

use LWP;
use JSON;
use URL::Encode;
use MIME::Base64 qw(decode_base64);

require Exporter;

our @ISA = qw(Exporter);

# Items to export into callers namespace by default. Note: do not export
# names by default without a very good reason. Use EXPORT_OK instead.
# Do not simply export all your public functions/methods/constants.

# This allows declaration	use Net::EANSearch ':all';
# If you do not need this, moving things directly into @EXPORT or @EXPORT_OK
# will save memory.
our %EXPORT_TAGS = ( 'all' => [ qw(
	
) ] );

our @EXPORT_OK = ( @{ $EXPORT_TAGS{'all'} } );

our @EXPORT = qw(
	
);

our $VERSION = '1.25';

our $ALL_LANGUAGES = 99;
our $ENGLISH = 1;
our $DANISH = 2;
our $GERMAN = 3;
our $SPANISH = 4;
our $FINNISH = 5;
our $FRENCH = 6;
our $HUNGARIAN = 7;
our $ITALIAN = 8;
our $JAPANESE = 9;
our $DUTCH = 10;
our $NORWEGIAN = 11;
our $POLISH = 12;
our $PORTUGUESE = 13;
our $SWEDISH = 15;
our $CZECH = 16;
our $CROATIAN = 18;
our $ROMANIAN = 19;
our $BULGARIAN = 20;
our $GREEK = 21;

my $BASE_URI = 'https://api.ean-search.org/api?format=json&token=';
my $MAX_API_TRIES = 3; # retry, eg. on 429 error

sub new {
	my $class = shift;
	my $token = shift;

	my $ua = LWP::UserAgent->new(agent => "perl-eansearch/$VERSION");
	$ua->timeout(30);

	my $self = bless { base_uri => $BASE_URI . $token, ua => $ua, remaining => -1 }, $class;

    return $self;
}

sub barcodeLookup {
	my $self = shift;
	my $ean = shift;
	my $lang = shift || 1;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=barcode-lookup&ean=$ean&language=$lang");
	my $json = _decodeJson($json_str);
	return _first($json);
}

sub isbnLookup {
	my $self = shift;
	my $isbn = shift;
	my $lang = shift || 1;

	$isbn = uc($isbn); # ISBN-10 check digit may be written as 'x'
	$isbn =~ s/[^0-9X]//g; # remove any non-numeric characters (and X for ISBN-10)
	if (length($isbn) == 13) {
		return $self->barcodeLookup($isbn, $lang); # handle ISBN-13 as EAN
	}
	my $json_str = $self->_apiCall($self->{base_uri} . "&op=barcode-lookup&isbn=$isbn&language=$lang");
	my $json = _decodeJson($json_str);
	return _first($json);
}

sub findAsinForEan {
	my $self = shift;
	my $ean = shift;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=asin-for-ean-lookup&ean=$ean");
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return defined($p) ? $p->{asin} : undef;
}

sub findEanForAsin {
	my $self = shift;
	my $asin = shift;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=ean-for-asin-lookup&asin=" . URL::Encode::url_encode_utf8($asin));
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return defined($p) ? $p->{ean} : undef;
}

sub findLccnForEan {
	my $self = shift;
	my $ean = shift;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=lccn-for-ean-lookup&ean=$ean");
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return defined($p) ? $p->{lccn} : undef;
}

sub findEanForLccn {
	my $self = shift;
	my $lccn = shift;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=ean-for-lccn-lookup&lccn=" . URL::Encode::url_encode_utf8($lccn));
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return defined($p) ? $p->{ean} : undef;
}

sub barcodePrefixSearch {
	my $self = shift;
	my $prefix = shift;
	my $lang = shift || 1;
	my $page = shift || 0;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=barcode-prefix-search&page=$page&language=$lang&prefix=$prefix");
	my $json = _decodeJson($json_str);
	return _productList($json);
}

sub productSearch {
	my $self = shift;
	my $kw = shift;
	my $lang = shift || 1;
	my $page = shift || 0;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=product-search&page=$page&language=$lang&name="
		. URL::Encode::url_encode_utf8($kw));
	my $json = _decodeJson($json_str);
	return _productList($json);
}

sub similarProductSearch {
	my $self = shift;
	my $kw = shift;
	my $lang = shift || 1;
	my $page = shift || 0;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=similar-product-search&page=$page&language=$lang&name="
		. URL::Encode::url_encode_utf8($kw));
	my $json = _decodeJson($json_str);
	return _productList($json);
}

sub categorySearch {
	my $self = shift;
	my $category = shift;
	my $kw = shift;
	my $lang = shift || 1;
	my $page = shift || 0;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=category-search&category=$category"
		. "&page=$page&language=$lang&name=" . URL::Encode::url_encode_utf8($kw));
	my $json = _decodeJson($json_str);
	return _productList($json);
}

sub issuingCountry {
	my $self = shift;
	my $ean = shift;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=issuing-country&ean=$ean");
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return defined($p) ? $p->{issuingCountry} : undef;
}

sub barcodeImage {
	my $self = shift;
	my $ean = shift;
	my $width = shift || 102;
	my $height = shift || 50;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=barcode-image&ean=$ean&width=$width&height=$height");
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return (defined($p) && defined($p->{barcode})) ? decode_base64($p->{barcode}) : undef;
}

sub verifyChecksum {
	my $self = shift;
	my $ean = shift;

	my $json_str = $self->_apiCall($self->{base_uri} . "&op=verify-checksum&ean=$ean");
	my $json = _decodeJson($json_str);
	my $p = _first($json);
	return (defined($p) && defined($p->{valid})) ? $p->{valid} + 0 : undef;
}

sub creditsRemaining {
	my $self = shift;

	if ($self->{remaining} < 0) {
		$self->_apiCall($self->{base_uri} . "&op=account-status");
	}
	return $self->{remaining};
}

# decode the API response, returns undef if the API call failed or returned invalid JSON
sub _decodeJson {
	my $json_str = shift;
	return undef if (!defined($json_str));
	my $json = eval { decode_json($json_str) };
	return $json;
}

# first entry of a result array, undef if there is none
sub _first {
	my $json = shift;
	return (ref($json) eq 'ARRAY') ? $json->[0] : undef;
}

# product list of a search result, empty if there is none
sub _productList {
	my $json = shift;
	return () if (ref($json) ne 'HASH' || ref($json->{productlist}) ne 'ARRAY');
	return @{ $json->{productlist} };
}

sub _apiCall {
	my $self = shift;
	my $url = shift;
	my $tries = 0;

	while ($tries < $MAX_API_TRIES) {
		my $response = $self->{ua}->request(HTTP::Request->new(GET => $url));
		$tries++;
		if (!defined($response) || $response->is_error()) {
			if (defined($response) && $response->code == 429 && $tries < $MAX_API_TRIES) { # auto-retry on 429 (too many requests)
				sleep 1;
				next;
			}
			print STDERR 'Network error: ' . (defined($response) ? $response->code : 'unknown') . "\n";
			return undef;
		} else {
			my $credits = $response->header('X-Credits-Remaining');
			$self->{remaining} = (defined($credits) && $credits =~ /^\d+$/) ? $credits : -1;
			return $response->content;
		}
	}
	return undef;
}

1;

__END__

=head1 NAME

Net::EANSearch - Perl module for EAN and ISBN lookup and validation using the API on L<https://www.ean-search.org>

=head1 SYNOPSIS

  use Net::EANSearch;

  my $eansearch = Net::EANSearch->new($API_TOKEN);

  my $product = $eansearch->barcodeLookup('5099750442227');

  my $book = $eansearch->isbnLookup('1119578884');

  my @product_list = $eansearch->productSearch('Bananaboat');


=head1 DESCRIPTION

C<Net::EANSearch> is a class used to search the ean-search.org barcode database by EAN, GTIN, UPC, ISBN or keyword.

=head2 METHODS

=over 4

=item new($token)

Constructs a new C<Net::EANSearch> object, used to send queries.
Set the API token used for all subsequent queries.

=item barcodeLookup($ean [, $language])

Search the database for an EAN barcode.

Optionally, you can specify a preferred language for the result. See appendix B in the manual for all supported language codes.

=item isbnLookup($isbn)

Lookup book data for an ISBN number (ISBN-10 or ISBN-13 format).

=item findAsinForEan($ean)

Lookup the Amazon ASIN for a given EAN number.

=item findEanForAsin($asin)

Lookup the EAN number for a given Amazon ASIN.

=item findLccnForEan($ean)

Lookup the Library of Congress Control Number (LCCN) for a given EAN / ISBN-13 number.

=item findEanForLccn($lccn)

Lookup the EAN number for a given Library of Congress Control Number (LCCN).
Note that there can be multiple different EANs for a given LCCN, so this function will return the first one found.

=item barcodePrefixSearch($prefix [, $language, $page])

Search for all EANs starting with a certain prefix.

Optionally, you can specify a preferred language for the results.

If there are many results, you may need to page through the results to retrieve them all. Page numbers start at 0.

=item productSearch($name [, $language, $page])

Search the database by product name or keyword (exact search, all parts of the query must be found).
If you get no results, you might want to try a similarProductSearch().

Optionally, you can specify a preferred language for the results.

If there are many results, you may need to page through the results to retrieve them all. Page numbers start at 0.

=item similarProductSearch($name [, $language, $page])

Search the database by product name or keyword (find similar products, not all parts of the query must match).
You probably want to try an exact search (productSearch()) before you do a similarProductSearch().

Optionally, you can specify a preferred language for the results.

If there are many results, you may need to page through the results to retrieve them all. Page numbers start at 0.

=item categorySearch($category, $name [, $language, $page])

Search a certain product category for a product name or keyword. See appendix C in the API manual for category numbers.

Optionally, you can specify a preferred language for the results.

If there are many results, you may need to page through the results to retrieve them all. Page numbers start at 0.

=item issuingCountry($ean)

Look up the country where the EAN code was registered. This may or may not be the country where the product was manufactured.

=item barcodeImage($ean [, $width, $height])

Generate a PNG image with the barcode for the EAN number.

=item verifyChecksum($ean)

Verify if the checksum in the EAN number is valid.
See L<why EANs can be invalid|https://www.ean-search.org/blog/invalid-eans.html> for common causes of invalid barcodes.

=item creditsRemaining()

Returns the number of API requests still available for your account in the current payment cycle.
Returns -1 if the number could not be determined.

=back

=head1 HOMEPAGE

The EAN database is hosted at L<https://www.ean-search.org>.

For API keys visit L<https://www.ean-search.org/ean-database-api.html>.

=head1 SEE ALSO

=over 4

=item * L<EAN-Search API introduction|https://www.ean-search.org/ean-api-intro.html> - all API operations, with examples in other languages

=item * L<Why EANs can be invalid|https://www.ean-search.org/blog/invalid-eans.html> - common causes of failed checksum checks, see verifyChecksum()

=item * L<ISBN search|https://www.ean-search.org/isbn-search.html> - look up books by ISBN-10 or ISBN-13 on the website

=item * L<EAN-Search libraries|https://www.ean-search.org/ean-libraries.html> - the same API for Python, Rust, Go, JavaScript and more

=back

=head1 SOURCE

Source repository is at L<https://github.com/eansearch/perl-ean-search>.

=head1 AUTHOR

Relaxed Communications GmbH, E<lt>info@relaxedcommunications.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2025-2026 by Relaxed Communications GmbH, E<lt>info@relaxedcommunications.comE<gt>

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl 5 itself.

=cut

