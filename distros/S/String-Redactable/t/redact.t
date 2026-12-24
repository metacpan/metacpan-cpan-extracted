use v5.20;
use utf8;
use open qw(:std :utf8);

use Test::More;
use Data::Dumper;

my $class = require './Makefile.PL';

my $warnings;
$SIG{__WARN__} = sub { $warnings = $_[0] };
my $warning_regex = qr/Possible unintended interpolation of a redactable string/;

subtest 'sanity' => sub {
	use_ok $class;
	can_ok $class, qw(new placeholder);
	isa_ok my $obj = $class->new('1234'), $class;

	ok defined $obj->placeholder, 'placeholder is defined';
	ok length $obj->placeholder, 'placeholder has a non-zero length';
	};

subtest 'boolean' => sub {
	use warnings; undef $warnings;
	my $obj = $class->new('0');
	ok $obj, 'object is true, even if the secret is false';
	ok ! defined $warnings, 'boolean context does not warn';
	};

my @strings = (
	[ 'ASCII',    'abcdef' ],
	[ 'Wide',     "Bjork Guðmundsdóttir" ],
	[ 'Emoji',    "🍰🐪🦙🦆" ],
	[ 'Numeric',  12345 ],
	);

foreach my $tuple ( @strings ) {
	my $secret = $tuple->[1];
	my $secret_regex = qr/\Q$secret/;

	subtest $tuple->[0] => sub {
		isa_ok my $s = $class->new($secret), $class;

		subtest 'basic' => sub {
			is length $s->to_str_unsafe, length $secret, "strings are the same length";
			is $s->to_str_unsafe, $secret, 'to_str_unsafe returns the original';
			};

		subtest 'concatenation' => sub {
			use warnings; undef $warnings;
			is '' . $s, $s->placeholder, "substr gets just the placeholder";
			like $warnings, $warning_regex, 'saw warning about interpolation';
			};

		subtest 'dumper' => sub {
			unlike Dumper($s), $secret_regex, "Dumper gets just the placeholder";
			};

		subtest 'interpolate' => sub {
			use warnings; undef $warnings;
			is "$s", $s->placeholder, "interpolation with quotes gets just the placeholder";
			like $warnings, $warning_regex, 'saw warning about interpolation';

			undef $warnings;
			is qq($s), $s->placeholder, "interpolation with qq() gets just the placeholder";
			like $warnings, $warning_regex, 'saw warning about interpolation';

			undef $warnings;
			my $regex = qr/\Q$s/;
			like $warnings, $warning_regex, 'saw warning about interpolation';

			unlike "$regex", $secret_regex, "interpolation in qr// does not expose secret";
			};

		subtest 'sprintf' => sub {
			is sprintf( '%s', $s), $s->placeholder, "sprintf gets just the placeholder";
			};

		subtest 'substr' => sub {
			is substr($s, 0), $s->placeholder, "substr gets just the placeholder";
			};

		subtest 'JSON' => sub {
			require JSON;
			my $data = { string => $s };
			my $json = JSON->new->convert_blessed->encode($data);
			is $json, '{"string":"<redacted data>"}', 'JSON has the placeholder';
			unlike $json, $secret_regex, 'secret does not show up in JSON';
			};

		subtest 'YAML' => sub {
			require YAML::XS;
			my $data = { string => $s };
			my $yaml = YAML::XS::Dump($data);
			unlike $yaml, $secret_regex, 'secret does not show up in YAML';
			};
		};
	}

subtest 'comparisons' => sub {
	use warnings;
	my $obj = $class->new('1234');
	# each of these would be true for the actual string
	my %comparisons = (
		'==' => sub { $obj == 1234 },
		'!=' => sub { $obj != 9999 },
		'<'  => sub { $obj <  9999 },
		'<=' => sub { $obj <= 1234 },
		'>'  => sub { $obj >  1 },
		'>=' => sub { $obj >= 1234 },
		'eq' => sub { $obj eq '1234' },
		'ne' => sub { $obj ne 'x' },
		'lt' => sub { $obj lt '9' },
		'le' => sub { $obj le '1234' },
		'gt' => sub { $obj gt '0' },
		'ge' => sub { $obj ge '1234' },
		);
	foreach my $op ( sort keys %comparisons ) {
		undef $warnings;
		ok ! $comparisons{$op}->(), "$op is false";
		like $warnings, qr/\AComparing a redactable string/, "$op warns";
		unlike $warnings, qr/1234/, "$op warning does not show the secret";
		}

	undef $warnings;
	{ no warnings; my $result = $obj == 1234; }
	ok ! defined $warnings, 'no warnings turns it off';
	};

subtest 'no key' => sub {
	my $obj = $class->new('abcdef');
	# the same thing that Clone::clone does
	my $copy = bless \( my $hidden = $$obj ), ref $obj;

	undef $warnings;
	my @result = $copy->to_str_unsafe;
	is scalar @result, 0, 'to_str_unsafe returns nothing';
	like $warnings, qr/\ANo key for this redactable string/, 'saw warning about the key';

	undef $copy;
	is $obj->to_str_unsafe, 'abcdef', 'the original still works';
	};

subtest 'trailing NULs' => sub {
	foreach my $secret ( "ab\0", "\0\0", "\0ab\0\0" ) {
		my $label = join ' ', map { sprintf '%02x', ord } split //, $secret;
		is $class->new($secret)->to_str_unsafe, $secret, "<$label> round trips";
		}
	};

subtest 'long secrets' => sub {
	require YAML::XS;
	# a random key can give a few '#' by chance, but not a run of them
	foreach my $length ( 511, 512, 513, 1_400, 5_000 ) {
		my $secret = '#' x $length;
		my $s = $class->new($secret);
		is $s->to_str_unsafe, $secret, "$length bytes round trips";
		is length($$s) % 512, 0, "stored size for $length bytes is a multiple of 512";
		unlike Dumper($s), qr/#{4}/, "Dumper does not show the $length bytes";
		unlike YAML::XS::Dump($s), qr/#{4}/, "YAML does not show the $length bytes";
		}
	};

subtest 'warning does not show caller arguments' => sub {
	use warnings;
	my $all = '';
	local $SIG{__WARN__} = sub { $all .= $_[0] };
	my $login = sub {
		my( $user, $raw ) = @_;
		my $s = $class->new($raw);
		my $message = "logging in with $s";
		};
	$login->( 'brian', 'hunter2' );
	like $all, $warning_regex, 'saw warning about interpolation';
	unlike $all, qr/hunter2/, 'warning does not show the secret';
	};

done_testing();
