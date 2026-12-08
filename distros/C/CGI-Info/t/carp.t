#!perl -w

use strict;
use warnings;

use Carp;
use Test::Carp;
use Test::Most tests => 16;

BEGIN { use_ok('CGI::Info') }

CARP: {
	local $ENV{'GATEWAY_INTERFACE'} = 'CGI/1.1';
	local $ENV{'CGI__INFO__carp_on_warn'} = 1;

	does_carp_that_matches(
		sub {
			local $ENV{'REQUEST_METHOD'} = 'FOO';
			my $i = new_ok('CGI::Info');
			$i->params();
			ok($i->status() == 501);
		},
		qr/^Use/
	);

	does_carp_that_matches(
		sub {
			local $ENV{'REQUEST_METHOD'} = 'POST';

			my $input = 'foo=bar';
			local $ENV{'CONTENT_LENGTH'} = length($input) + 1;	# One more than the length, should error

			open (my $fin, '<', \$input);
			local *STDIN = $fin;

			# A body shorter than CONTENT_LENGTH is refused, not half-processed
			my $i = new_ok('CGI::Info');
			ok(!defined($i->params()), 'truncated body gives no parameters');
			is($i->status(), 400, 'truncated body gives status 400');
			close $fin;

			# Get the warnings that the object has generated
			my @warnings = grep defined, map { ($_->{'level'} eq 'warn') ? $_->{'message'} : undef } @{$i->messages()};
			cmp_ok(join(';', @warnings), 'eq', 'POST failed: the body is shorter than CONTENT_LENGTH (7 of 8 bytes)', 'warnings()');
		},
		qr/^POST failed: the body is shorter than CONTENT_LENGTH/
	);

	does_croak_that_matches(sub { CGI::Info->new({ expect => 'foo' }); }, qr/expect has been deprecated/);

	{
		local $ENV{'REQUEST_METHOD'} = 'POST';
		local $ENV{'CONTENT_TYPE'} = 'Multipart/form-data; boundary=-----xyz';
		my $input = <<'EOF';
-------xyz
Content-Disposition: form-data; name="country"

44
-------xyz
Content-Disposition: form-data; name="datafile"; filename="foo.txt"
Content-Type: text/plain

Bar

-------xyz--
EOF
		local $ENV{'CONTENT_LENGTH'} = length($input);
		if(-w '/') {
			# GitHub actions images run as root
			diag('/ is writeable');
			ok(1);
			ok(1);
		} else {
			does_carp_that_matches(sub { new_ok('CGI::Info')->params(upload_dir => '/') }, qr/ isn't writeable$/);
		}
		does_carp_that_matches(sub { new_ok('CGI::Info')->params(upload_dir => 't/carp.t') }, qr/ isn't a full pathname$/);
		does_carp_that_matches(sub { new_ok('CGI::Info')->params(upload_dir => '/t/carp.t') }, qr/ isn't a directory$/);
		# new_ok('CGI::Info')->params(upload_dir => '/t/carp.t');
	}
}
