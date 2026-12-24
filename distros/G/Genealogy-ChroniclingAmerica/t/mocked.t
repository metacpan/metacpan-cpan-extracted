#!/usr/bin/env perl

# Test the handling of the Library of Congress' JSON without needing the network

use strict;
use warnings;

use CHI;
use HTTP::Response;
use JSON::MaybeXS;
use Test::Mockingbird;
use Test::Most;
use Time::HiRes ();

BEGIN { use_ok('Genealogy::ChroniclingAmerica') }

my $pdf = 'https://tile.loc.gov/storage-services/test/0001.pdf';
my ($searches, $empty_searches, $text, @urls) = (0, 0, 'Mr John Smith of\nIndiana died');

sub json_response
{
	my $data = shift;

	return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/json'], encode_json($data));
}

# A stand-in for LWP::UserAgent
mock 'Local::FakeUA::get' => sub {
	my ($self, $url) = @_;

	$url = "$url";
	push @urls, $url;

	if($url =~ m{/collections/chronicling-america}) {
		$searches++;
		if($empty_searches) {
			$empty_searches--;
			return json_response({ results => [], pagination => {} });
		}
		return json_response({ results => [{ id => 'http://www.loc.gov/resource/sn1/1900-01-01/ed-1/?sp=1' }], pagination => {} });
	}
	if($url =~ /text-service/) {
		return json_response({ '/segment.xml' => { full_text => $text } });
	}
	if($url =~ m{/resource/sn1/}) {
		return json_response({ resource => { fulltext_file => 'https://tile.loc.gov/text-service', pdf => $pdf } });
	}
	return HTTP::Response->new(404, 'Not Found');
};

sub search
{
	return Genealogy::ChroniclingAmerica->new(
		firstname => 'john',
		lastname => 'smith',
		state => 'Indiana',
		min_interval => 0.01,
		ua => bless({}, 'Local::FakeUA'),
		cache => CHI->new(driver => 'Null'),
	);
}

subtest 'Text and PDF come from the resource section' => sub {
	my $ca = search();
	is($ca->{'matches'}, 1, 'One match found');
	is($ca->get_next_entry(), $pdf, 'Returns the PDF');
	ok(!defined($ca->get_next_entry()), 'No more matches');
	ok((grep { /text-service/ } @urls), 'The text was fetched from the text service');
};

subtest 'Items not mentioning the person are skipped' => sub {
	$text = 'Nothing of interest here';
	my $ca = search();
	ok(!defined($ca->get_next_entry()), 'Text without the name is skipped');
	$text = 'Mr John Smith of\nIndiana died';
};

subtest 'An empty search is retried once' => sub {
	($searches, $empty_searches) = (0, 1);
	my $ca = search();
	is($searches, 2, 'Searched twice');
	is($ca->{'matches'}, 1, 'The retry found the match');

	($searches, $empty_searches) = (0, 5);
	$ca = search();
	is($searches, 2, 'Only retries once');
	is($ca->{'matches'}, 0, 'Reports no matches');
	ok(!defined($ca->get_next_entry()), 'Nothing to return');
};

# A second stand-in, whose answers each test chooses
my %web;	# search => results, item => code and data, text => OCR text
mock 'Local::ScriptedUA::get' => sub {
	my ($self, $url) = @_;

	$url = "$url";
	push @urls, $url;

	return json_response({ results => $web{'search'}, pagination => {} }) if($url =~ m{/collections/});
	return json_response({ s => { full_text => $web{'text'} } }) if($url =~ /text-service/);

	my ($code, $body) = $web{'item'}->($url);
	return HTTP::Response->new($code, 'Scripted', ['Content-Type' => 'application/json'], $body);
};

# A working item, unless told otherwise
my $good = encode_json({ resource => { fulltext_file => 'https://tile.loc.gov/text-service', pdf => $pdf } });

sub scripted
{
	my %args = @_;

	@urls = ();
	return Genealogy::ChroniclingAmerica->new(
		firstname => 'John',
		lastname => 'Smith',
		state => 'Indiana',
		min_interval => 0,
		ua => bless({}, 'Local::ScriptedUA'),
		cache => CHI->new(driver => 'Null'),
		%args
	);
}

sub ids
{
	return [ map { { id => "http://www.loc.gov/item/$_/" } } @_ ];
}

subtest 'The search URL is stable and well formed' => sub {
	%web = (search => ids(1), item => sub { return (200, $good) }, text => 'John Smith');
	my $ca = scripted(firstname => ' John ', middlename => 'Q');
	like($urls[0], qr/[?&]qs=John\+Q\+Smith&/, 'Spaces are sent as spaces');
	unlike($urls[0], qr/_date/, 'No empty dates');
	my $first = $urls[0];
	scripted(firstname => ' John ', middlename => 'Q') for 1 .. 5;
	is($urls[0], $first, 'The same URL every time');
	is($ca->{'items'}->[0]->{'id'}, 'http://www.loc.gov/item/1/?fo=json', 'fo=json starts a query string');
};

subtest 'One year searches only that year' => sub {
	%web = (search => ids(1));
	scripted(date_of_death => 1900);
	like($urls[0], qr/end_date=1900-12-31/);
	like($urls[0], qr/start_date=1900-01-01/);
};

subtest 'Line breaks in the text do not hide the name' => sub {
	%web = (search => ids(1), item => sub { return (200, $good) }, text => "Mr John\r\n  Smith");
	is(scripted()->get_next_entry(), $pdf);
};

subtest 'A cached PDF is not given to another person' => sub {
	%web = (search => ids(1), item => sub { return (200, $good) }, text => 'John Smith');
	my $cache = CHI->new(driver => 'Memory', datastore => {});
	is(scripted(cache => $cache)->get_next_entry(), $pdf);
	is(scripted(cache => $cache, firstname => 'Jane', lastname => 'Doe')->get_next_entry(), undef);
};

subtest 'Bad items are skipped' => sub {
	my %bad = (1 => [404, ''], 2 => [200, 'not JSON'], 3 => [200, '[]'], 4 => [200, '{"full_text":"John Smith"}']);
	%web = (search => ids(1 .. 5), text => 'John Smith', item => sub {
		my ($n) = shift =~ m{/item/(\d+)/};
		return $bad{$n} ? @{$bad{$n}} : (200, $good);
	});
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	is(scripted()->get_next_entry(), $pdf, 'Reached the good item');
	is(scalar(@warnings), 1, 'Only the bad JSON warns');
};

subtest 'A server error stops, but the next call carries on' => sub {
	%web = (search => ids(1, 2), text => 'John Smith', item => sub {
		return shift =~ m{/item/1/} ? (503, '') : (200, $good);
	});
	my $ca = scripted();
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	is($ca->get_next_entry(), undef);
	like($warnings[0], qr/API returned error.*503/);
	is($ca->get_next_entry(), $pdf);
};

subtest 'Skipping many items does not recurse' => sub {
	%web = (search => ids(1 .. 150), text => 'Nobody', item => sub { return (200, $good) });
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	is(scripted()->get_next_entry(), undef);
	is_deeply(\@warnings, [], 'No deep recursion warnings');
};

subtest 'A truncated search result warns, without dying' => sub {
	my $guard = mock_scoped 'Local::ScriptedUA::get' => sub {
		return HTTP::Response->new(200, 'OK', ['Content-Type' => 'application/json'], '{"results":[');
	};
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $ca;
	lives_ok { $ca = scripted() };
	is($ca->{'matches'}, 0);
	like($warnings[0], qr/invalid response/);
};

subtest 'The rate limit is shared between objects' => sub {
	%web = (search => ids(1));
	scripted();
	my $before = Time::HiRes::time();
	scripted(min_interval => 0.5);
	cmp_ok(Time::HiRes::time() - $before, '>=', 0.4, 'The second object waited');
	is(scripted()->{'min_interval'}, 0, 'Zero is kept');
};

restore_all();

done_testing();
