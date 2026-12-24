package Genealogy::ChroniclingAmerica;

# The API is described at
# https://libraryofcongress.github.io/data-exploration/loc.gov%20JSON%20API/Chronicling_America/README.html

use warnings;
use strict;

use Carp;
use CHI;
use LWP::UserAgent;
use JSON::MaybeXS;
use Object::Configure;
use Params::Get 0.13;
use Readonly;
use Scalar::Util;
use Time::HiRes qw(time);
use Return::Set 0.02;
use URI;
use URI::QueryParam;

Readonly my $DEFAULT_MIN_INTERVAL => 4;	# Seconds, loc.gov allows 20 requests a minute
Readonly my $PAGE_SIZE => 100;	# Search results requested per page
Readonly my $MAX_PAGES => 12;	# In case the pagination never ends

# CA bundles to hand to LWP, if neither exists LWP finds its own
Readonly my @CA_FILES => (
	'/etc/ssl/certs/ca-certificates.crt',	# Linux
	'/opt/homebrew/etc/ca-certificates/cert.pem',	# MacOS
);

# When loc.gov was last asked for something, shared by all objects
#	because its rate limit applies to the client, not to a search
my $last_request = 0;

=head1 NAME

Genealogy::ChroniclingAmerica - Find URLs for a given person on the Library of Congress Newspaper Records

=head1 VERSION

Version 0.09

=cut

our $VERSION = '0.09';

=head1 SYNOPSIS

    use HTTP::Cache::Transparent;  # be nice
    use Genealogy::ChroniclingAmerica;

    HTTP::Cache::Transparent::init({
	BasePath => '/tmp/cache'
    });
    my $loc = Genealogy::ChroniclingAmerica->new({
	firstname => 'John',
	lastname => 'Smith',
	state => 'Indiana',
	date_of_death => 1862
    });

    while(my $url = $loc->get_next_entry()) {
	print "$url\n";
    }

=head1 DESCRIPTION

The B<Genealogy::ChroniclingAmerica> module allows users to search for historical newspaper records from the B<Chronicling America> archive,
maintained by the Library of Congress.
By providing a person's first name,
last name,
and state,
the module constructs and executes search queries,
retrieving the URLs of PDFs of relevant newspaper pages.
It supports additional filters like date of birth and date of death,
enforces B<rate-limiting> to comply with API request limits,
local caching,
and includes robust error handling and validation.
Ideal for genealogy research,
this module streamlines access to historical newspaper archives with an easy-to-use interface.

=over 4

=item * Rate-Limiting

A minimum interval between successive API calls is enforced to ensure that the API is not overwhelmed and to comply with any request throttling requirements.
The interval is measured across all objects in the process.

Rate-limiting is implemented using L<Time::HiRes>.
A minimum interval between API
calls can be specified via the C<min_interval> parameter in the constructor,
and 0 turns rate-limiting off.
Before making an API call,
the module checks how much time has elapsed since the
last request and,
if necessary,
sleeps for the remaining time.

=item * Timeouts

The Library of Congress is often slow to answer a search.
In December 2026 searches were measured taking between 33 and 43 seconds,
so a timeout of 30 seconds
can give up on a search which would have succeeded.

If you pass your own C<ua>,
give it a timeout of at least 120 seconds.
That is about three times the slowest search measured,
which leaves room for the server to be busier,
without waiting indefinitely when it isn't going to answer.
If you don't pass one,
the module uses the L<LWP::UserAgent> default of 180 seconds,
which is also fine.

A longer timeout costs nothing when the server answers promptly,
but too short a one is expensive:
the search looks like it has no matches,
apart from a C<500 read timeout> warning,
and C<new> waits again when it repeats the search.

If your C<ua> caches responses,
don't let it cache failures,
otherwise one timeout is replayed on every later run.
For example,
with L<LWP::UserAgent::Cached>:

    my $ua = LWP::UserAgent::Cached->new(
	cache_dir => '/tmp/lwp-cache',
	timeout => 120,
	nocache_if => sub { !$_[0]->is_success() },
    );

    my $loc = Genealogy::ChroniclingAmerica->new(
	firstname => 'John',
	lastname => 'Smith',
	state => 'Indiana',
	ua => $ua,
    );

=back

=head1 SUBROUTINES/METHODS

=head2 new

Creates a Genealogy::ChroniclingAmerica object and searches for the person.

It takes three mandatory arguments:

=over 4

=item * C<firstname>

=item * C<lastname>

=item * C<state> - Must be the full name,
not an abbreviation.

=back

Accepts the following optional arguments:

=over 4

=item * C<cache>

A caching object.
If not provided,
an in-memory cache is created with a default expiration of one hour.

=item * C<middlename>

=item * C<date_of_birth>

=item * C<date_of_death>

=item * C<host> - The domain of the site to search, the default is C<www.loc.gov>.

=item * C<ua> - An object that understands the get message,
such as L<LWP::UserAgent::Throttled>.
See "Timeouts" in L</DESCRIPTION> before choosing one.

=item * C<min_interval> - Amount to rate limit.
Defaults to 4 seconds,
in line with L<https://libraryofcongress.github.io/data-exploration/loc.gov%20JSON%20API/Chronicling_America/README.html#rate-limits>

=back

If only one of C<date_of_birth> and C<date_of_death> is given,
only that year is searched.

If a search finds nothing it is repeated once,
since the Library of Congress sometimes answers an identical search inconsistently.

Side effects: makes one or more requests of the Library of Congress,
sleeping as needed to honour C<min_interval>.

=head3 EXAMPLE

    my $loc = Genealogy::ChroniclingAmerica->new(
	firstname => 'Harry',
	middlename => 'James',
	lastname => 'Maxted',
	state => 'District of Columbia',
	date_of_birth => 1943,
	date_of_death => 1943,
    );

=head3 API SPECIFICATION

=head4 INPUT

  {
    firstname => { type => 'string', min => 1, matches => qr/\D/ },
    lastname => { type => 'string', min => 1, matches => qr/\D/ },
    state => { type => 'string', min => 3, matches => qr/^\D+$/ },	# Full name, not an abbreviation
    middlename => { type => 'string', optional => 1 },
    date_of_birth => { type => 'integer', optional => 1 },	# A year
    date_of_death => { type => 'integer', optional => 1 },	# A year
    host => { type => 'string', optional => 1 },
    ua => { type => 'object', can => 'get', optional => 1 },
    cache => { type => 'object', can => ['get', 'set'], optional => 1 },
    min_interval => { type => 'number', optional => 1 },
  }

The constructor croaks if a mandatory argument is missing or invalid.

=head4 OUTPUT

A blessed C<Genealogy::ChroniclingAmerica> object.
Called on an existing object it returns a clone with the new arguments,
without searching again.
Returns undef if called as a function without a class.

=head3 MESSAGES

  Message                           Meaning                             Resolution
  -------                           -------                             ----------
  Firstname is not optional         No firstname was given              Give one
  Lastname is not optional          No lastname was given               Give one
  State is not optional             No state was given                  Give one
  State needs to be the full name   A two letter state was given        Spell it out
  Usage: ... invalid input to new() A name is only digits, or the       Correct the argument
                                    state contains a digit
  URL: STATUS (warning)             The search failed                   Try again later,
                                                                        or lengthen the ua timeout
  URL: invalid response (warning)   The search did not return JSON      Try again later

=head3 FORMAL SPECIFICATION

  [NAME, STATE, YEAR, ITEM]

  New
    firstname?, lastname? : NAME
    state? : STATE
    born?, died? : optional YEAR
    items' : seq ITEM
    index' : N
    ---
    #state? > 2
    items' = search(firstname?, lastname?, state?, born?, died?)
    index' = 0

=head3 PSEUDOCODE

  check the mandatory arguments
  create a user agent and a cache unless they were given
  name := the given names, separated by single spaces
  years := date_of_birth to date_of_death, or the only one given
  items := every page of the search results for name, state and years
  if items is empty then search once more
  return the object

=cut

sub new {
	my $class = shift;

	return unless(defined($class));

	# Handle hash or hashref arguments
	my $params = Params::Get::get_params(undef, \@_) || {};

	if(Scalar::Util::blessed($class)) {
		# If $class is an object, clone it with new arguments
		return bless { %{$class}, %{$params} }, ref($class);
	}

	unless($params->{'firstname'}) {
		Carp::croak('Firstname is not optional');
		return;
	}

	# Fail when the input is just a set of numbers
	if($params->{'firstname'} !~ /\D/) {
		Carp::croak('Usage: ', __PACKAGE__, ": invalid input to new(), $params->{firstname}");
		return;
	}

	unless(defined($params->{'lastname'})) {
		Carp::croak('Lastname is not optional');
		return;
	}

	# Fail when the input is just a set of numbers
	if($params->{'lastname'} !~ /\D/) {
		Carp::croak('Usage: ', __PACKAGE__, ": invalid input to new(), $params->{lastname}");
		return;
	}

	unless($params->{'state'}) {
		Carp::croak('State is not optional');
		return;
	}

	if(length($params->{'state'}) == 2) {
		Carp::croak('State needs to be the full name');
		return;
	}

	# Fail when the input contains a number
	if($params->{'state'} =~ /\d/) {
		Carp::croak('Usage: ', __PACKAGE__, ": invalid input to new(), $params->{state}");
		return;
	}

	$params = Object::Configure::configure($class, $params);

	my $ua = $params->{'ua'};
	if(!defined($ua)) {
		# Never turn off certificate checking, even if no bundle is found here
		my ($ca_file) = grep { -r $_ } @CA_FILES;
		$ua = LWP::UserAgent->new(
			agent => __PACKAGE__ . "/$VERSION",
			($ca_file ? (ssl_opts => { SSL_ca_file => $ca_file, verify_hostname => 1 }) : ())
		);
		$ua->env_proxy(1);
	}

	# Set up caching (default to an in-memory cache if none provided)
	my $cache = $params->{cache} || CHI->new(
		driver => 'Memory',
		global => 1,
		expires_in => '1 hour',
	);

	# Single spaces only, so that the name can be found in the OCR text
	my $name = join(' ', split(' ', join(' ', grep { defined } @{$params}{qw(firstname middlename lastname)})));

	my $self = bless {
		%{$params},
		min_interval => $params->{'min_interval'} // $DEFAULT_MIN_INTERVAL,	# 0 is allowed
		ua => $ua,
		host => $params->{'host'} || 'www.loc.gov',
		path => 'collections/chronicling-america',
		cache => $cache,
		name => $name,
	}, $class;

	my %query_parameters = (
		'fo' => 'json',
		'location_state' => ucfirst(lc($params->{'state'})),
		'ops' => 'PHRASE',
		'qs' => $name,
		'searchType' => 'advanced'
	);
	if($query_parameters{'location_state'} eq 'District of columbia') {
		$query_parameters{'location_state'} = 'District of Columbia';
	}

	# If only one year is known, just scan that year
	my $start = $params->{'date_of_birth'} || $params->{'date_of_death'};
	my $end = $params->{'date_of_death'} || $params->{'date_of_birth'};
	$query_parameters{'start_date'} = "$start-01-01" if($start);
	$query_parameters{'end_date'} = "$end-12-31" if($end);

	# Sorted, so that a caching user agent sees the same URL every time
	my $uri = URI->new("https://$self->{host}/$self->{path}");
	$uri->query_form(map { $_ => $query_parameters{$_} } sort keys %query_parameters);
	my $url = $uri->as_string();

	my $items = _get_items($ua, $url, $self->{'min_interval'});

	# loc.gov sometimes answers an identical search with no results, so try once more
	if(!@{$items}) {
		$items = _get_items($ua, $url, $self->{'min_interval'});
	}

	# Ask for each item as JSON
	foreach my $item(@{$items}) {
		if($item->{'id'} !~ /[?&]fo=json$/) {
			$item->{'id'} .= ($item->{'id'} =~ /\?/ ? '&' : '?') . 'fo=json';
		}
	}

	$self->{'items'} = $items;
	$self->{'index'} = 0;
	$self->{'matches'} = scalar(@{$items});

	return $self;
}

=head2 get_next_entry

Returns the next match as a URL of a PDF of the newspaper page,
or undef when there are no more matches.

Each call may make up to two requests of the Library of Congress:
one for the item and one for the OCR text of its page.
Items whose text doesn't contain the person's name are skipped,
as are items which have gone (HTTP 404),
have no PDF,
or whose details can't be decoded.
Any other HTTP error returns undef,
and a later call carries on with the following item.
Both requests honour C<min_interval>.

The URL is not checked,
the Library of Congress may refuse (HTTP 403) requests for the PDF from some automated clients.

Side effects: advances to the next match, may make requests of the Library of Congress,
and stores the URL in the cache.

=head3 EXAMPLE

    while(my $url = $loc->get_next_entry()) {
	print "$url\n";
    }

=head3 API SPECIFICATION

=head4 INPUT

None, other than the object.

=head4 OUTPUT

  {
    type => 'string',
    min => 5,
    matches => qr/\.pdf$/,	# A URL
    optional => 1,	# undef when no more matches
  }

=head3 MESSAGES

  Message                                  Meaning                        Resolution
  -------                                  -------                        ----------
  get_next_entry: API returned error on    An item could not be fetched   Call again later
  URL: STATUS (warning)
  ERROR: CONTENT (warning)                 An item was not valid JSON,    None needed,
                                           so it was skipped              or report it
  STATUS (fatal)                           The ua returned neither        Check the ua
                                           success nor an error

=head3 FORMAL SPECIFICATION

  GetNextEntry
    items : seq ITEM
    index, index' : N
    name : NAME
    url! : optional URL
    ---
    index <= index' <= #items
    url! defined => name in text(items(index')) and url! = pdf(items(index'))
    url! undefined => index' = #items or the request for items(index') failed

=head3 PSEUDOCODE

  while there are unread items
    take the next item
    if its URL is cached then return it
    fetch the item
    if it has gone, try the next one
    if the fetch failed, warn and return undef
    fetch the OCR text of its page
    if the text contains the name and there is a PDF
      cache and return the PDF's URL
  return undef

=cut

sub get_next_entry
{
	my $self = shift;

	# A loop rather than recursion, since hundreds of items can be skipped in a row
	while($self->{'index'} < $self->{'matches'}) {
		# Retrieve the next entry and increment index
		my $entry = $self->{'items'}->[$self->{'index'}++];

		# The name is part of the key because it decides whether an item matches
		my $cache_key = "loc:$self->{name}:$entry->{id}";
		if(my $cached = $self->{'cache'}->get($cache_key)) {
			return $cached;
		}

		my $resp = _get($self->{'ua'}, $entry->{'id'}, $self->{'min_interval'});

		# Handle error responses
		if($resp->is_error()) {
			next if($resp->code() == 404);	# Only this item has gone
			Carp::carp("get_next_entry: API returned error on $entry->{id}: ", $resp->status_line());
			return;
		}

		unless($resp->is_success()) {
			Carp::croak($resp->status_line());
		}

		my $data;
		eval {
			$data = decode_json($resp->decoded_content())
		};
		if($@) {
			Carp::carp("$@: ", $resp->decoded_content());
			next;
		}
		next if(ref($data) ne 'HASH');

		my $full_text = $data->{'full_text'};
		if(!defined($full_text)) {
			# loc.gov now serves the text from a separate service
			$full_text = $self->_fetch_full_text($data);
		}
		next if(!defined($full_text));

		# Line breaks and runs of spaces in the OCR text mustn't hide the name
		$full_text =~ s/\s+/ /g;
		next if($full_text !~ /\Q$self->{'name'}\E/i);

		if(my $pdf = _pdf_url($data)) {
			$self->{'cache'}->set($cache_key, $pdf);
			return Return::Set::set_return($pdf, { type => 'string', 'min' => 5, matches => qr/\.pdf$/ });
		}
	}
	return;
}

# Purpose:	Find the URL of the PDF in an item's details
# Entry:	$data is the decoded JSON of an item
# Exit:		The URL, or undef if there is none
# Side effects:	None
sub _pdf_url
{
	my $data = shift;

	# The PDF is now given in the 'resource' section
	if(ref($data->{'resource'}) eq 'HASH' && $data->{'resource'}->{'pdf'}) {
		return $data->{'resource'}->{'pdf'};
	}

	# The older layout listed each format of the page
	my ($page) = grep { ref($_) eq 'HASH' && (($_->{'mimetype'} // '') eq 'application/pdf') } @{$data->{'page'} || []};
	return $page ? $page->{'url'} : undef;
}

# Purpose:	Fetch the OCR text of a page from the 'fulltext_file' service
# Entry:	$data is the decoded JSON of an item
# Exit:		The text, or undef on any failure
# Side effects:	May make a request of loc.gov
sub _fetch_full_text
{
	my ($self, $data) = @_;

	my $url = (ref($data->{'resource'}) eq 'HASH' && $data->{'resource'}->{'fulltext_file'}) || $data->{'fulltext_service'};
	return unless($url);

	my $resp = _get($self->{'ua'}, $url, $self->{'min_interval'});
	return unless($resp->is_success());

	my $json;
	eval { $json = decode_json($resp->decoded_content()) };
	return if($@ || ref($json) ne 'HASH');

	# Keyed by segment name
	return join(' ', map { ref($_) eq 'HASH' ? ($_->{'full_text'} // ()) : () } values %{$json});
}

# Purpose:	The only way to make a request, so that all are rate limited
# Entry:	A user agent, a URL and the minimum seconds between requests
# Exit:		The HTTP::Response
# Side effects:	May sleep, and records the time of the request
sub _get
{
	my ($ua, $url, $min_interval) = @_;

	my $wait = $last_request + $min_interval - time();
	Time::HiRes::sleep($wait) if($wait > 0);

	my $response = $ua->get($url);
	$last_request = time();

	return $response;
}

# Purpose:	Run a search, following the pagination.
#		Based on the sample code at
#		https://libraryofcongress.github.io/data-exploration/loc.gov%20JSON%20API/Chronicling_America/ChronAm-download_results.html
# Entry:	A user agent, the URL of a search and the minimum seconds between requests
# Exit:		A reference to the list of matching results, empty or partial on failure
# Side effects:	Makes requests of loc.gov, and warns on failure
sub _get_items
{
	my ($ua, $url, $min_interval) = @_;

	my @items;
	my $pages = 0;

	while(defined($url) && ($pages++ < $MAX_PAGES)) {
		# Set, rather than append, since the next page's URL may already have these
		my $uri = URI->new($url);
		$uri->query_param(fo => 'json');
		$uri->query_param(c => $PAGE_SIZE);
		$uri->query_param(at => 'results,pagination');

		my $response = _get($ua, $uri, $min_interval);

		my $data;
		if($response->is_success() && (($response->header('Content-Type') // '') =~ /json/)) {
			# A truncated reply mustn't kill the caller
			eval { $data = decode_json($response->decoded_content()) };
		}
		if(ref($data) ne 'HASH') {
			Carp::carp($url, ': ', $response->is_success() ? 'invalid response' : $response->status_line());
			last;
		}

		push @items, grep { _is_newspaper($_) } @{$data->{'results'} || []};
		$url = $data->{'pagination'}->{'next'};
	}

	return \@items;
}

# Purpose:	Filter out search results which aren't newspaper pages
# Entry:	One search result
# Exit:		True if it's an item or a resource, and not a collection or web page
# Side effects:	None
sub _is_newspaper
{
	my $result = shift;

	# Links to the catalogue or other platforms are no use
	return (($result->{'id'} // '') =~ m{^https?://www\.loc\.gov/(?:item|resource)/})
		&& !grep { /collection|web page/i } @{$result->{'original_format'} || []};
}

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LIMITATIONS

=over 4

=item * If a middle name is given and no match is found,
the search is not repeated without it.

=item * The name is matched as a phrase anywhere in the text,
so C<Ann Lee> also matches C<Joann Leeds>.
Names split by hyphenation, written surname first, or misread by the OCR are missed.

=item * A failed search looks the same as a search with no matches,
apart from the warning.

=item * C<new> does the whole search, so it can take minutes,
and no more than 12 pages of 100 results are read.

=item * Rate-limiting does not extend across processes,
and it also delays requests answered from a caller's own HTTP cache.

=item * The Library of Congress can take more than 30 seconds to answer,
and the module can't check the timeout of a C<ua> given by the caller.
See "Timeouts" in L</DESCRIPTION>.

=item * The state is not checked against a list of states.

=item * Private routines are private by convention only.

=back

=head1 SEE ALSO

=over 4

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/Genealogy-ChroniclingAmerica/coverage/>

=item * L<https://github.com/nigelhorne/gedcom>

=item * L<https://chroniclingamerica.loc.gov>

=item * L<https://github.com/LibraryOfCongress/data-exploration>

=back

=head1 SUPPORT

This module is provided as-is without any warranty.

Please report any bugs or feature requests to C<bug-genealogy-chroniclingamerica at rt.cpan.org>,
or through the web interface at
L<http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Genealogy-ChroniclingAmerica>.
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

    perldoc Genealogy::ChroniclingAmerica

You can also look for information at:

=over 4

=item * RT: CPAN's request tracker

L<http://rt.cpan.org/NoAuth/Bugs.html?Dist=Genealogy-ChroniclingAmerica>

=item * Search CPAN

L<https://metacpan.org/release/Genealogy-ChroniclingAmerica>

=back

=head1 LICENSE AND COPYRIGHT

Copyright 2018-2026 Nigel Horne.

This program is released under the following licence: GPL2

=cut

1; # End of Genealogy::ChroniclingAmerica
