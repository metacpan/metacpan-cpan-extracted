use strict;
use warnings;

use Test2::Bundle::More;

use Module::Runtime qw(use_module);
use Data::Dumper;
use HTTP::Request::Common;
use Plack::Test;

use Test::Requires qw/ Dancer2::Serializer::Dumper JSON YAML /;

my $data = {foo => 42};
my $json = JSON::encode_json($data);
my $yaml = YAML::Dump($data);
my $dump = Data::Dumper::Dumper($data);

{

	package Webservice;
	use Dancer2;
	use Dancer2::Plugin::REST;

	setting environment => 'testing';
	set engines => {
		serializer => {
			'Mutable' => {
				enable_dumper => 1,
				mapping => {
					'text/x-data-dumper' => 'Dumper'
				},
			}
		}
	};

	prepare_serializer_for_format;

	get '/'                   => sub {"root"};
	get '/:something.:format' => sub {
		$data;
	};
}

my $plack_test = Plack::Test->create(Webservice->to_app);

my @tests = (
	{   path         => '/foo.dump',
		content_type => qr'text/x-data-dumper',
		response     => $dump
	},
);

subtest $_->{content_type} => \&testcase,
  $_
  for @tests;

done_testing;

sub testcase {
	my $test = shift;

	my $response = $plack_test->request(GET $test->{path});

	like($response->header('Content-Type'),
		$test->{content_type},
		"headers have content_type set to " . $test->{content_type});

	my $todo;

	# see https://github.com/PerlDancer/Dancer2-Plugin-REST/issues/19
	$todo = todo 'in some cases the number 42 is serialized as a string'
	  if $test->{content_type} =~ /json/;

	is $response->content, $test->{response}, '$data has been encoded';
}
