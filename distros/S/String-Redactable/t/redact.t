use v5.20;
use utf8;
use open qw(:std :utf8);

use Test::More;
use Data::Dumper;

use String::Redactable; # for its warnings category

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
	require Carp;
	my $obj = $class->new('1234');
	my $trace;
	local $SIG{__DIE__} = sub { $trace = Carp::longmess( @_ ) };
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
		'<=>'  => sub { $obj <=> 1234 },
		'cmp'  => sub { $obj cmp '1234' },
		'sort' => sub { my @sorted = sort $obj, '1234' },
		'reversed eq'    => sub { '1234' eq $obj },
		'itself'         => sub { $obj eq $obj },
		'with no warnings' => sub { no warnings; $obj eq '1234' },
		);
	foreach my $op ( sort keys %comparisons ) {
		undef $trace;
		ok ! eval { $comparisons{$op}->(); 1 }, "$op dies";
		like $@, qr/\ACan't compare a redactable string\N+redact\.t line \d+\.$/, "$op error says why and where";
		like $trace, qr/_no_comparison\("<redacted data>"/, "$op trace has the placeholder";
		unlike "$@$trace", qr/\b1234\b/, "$op does not show the values";
		}
	};

subtest 'numbers' => sub {
	require Tie::String::Redactable;
	my $obj = $class->new('4711');
	tie my $tied, 'Tie::String::Redactable', '4711';
	my @array = ( 'first', 'second' );
	my %uses = (
		'int'         => sub { int $obj },
		'int tied'    => sub { int $tied },
		'sprintf'     => sub { sprintf '%d', $obj },
		'array index' => sub { $array[$obj] },
		'repeat'      => sub { 'a' x $obj },
		'range'       => sub { my @range = 1 .. $obj },
		'no warnings' => sub { no warnings; int $obj },
		);
	foreach my $name ( sort keys %uses ) {
		ok ! eval { $uses{$name}->(); 1 }, "$name dies";
		like $@, qr/\ACan't use a redactable string as a number\N+redact\.t line \d+\.$/, "$name error says why and where";
		unlike $@, qr/4711/, "$name error does not show the secret";
		}

	ok ! eval { my $sum = $obj + 5; 1 }, 'addition dies';
	unlike $@, qr/4711/, 'addition error does not show the secret';
	ok $obj ? 1 : 0, 'the object is still true';
	};

subtest 'fatal warnings' => sub {
	my $obj = $class->new('hunter2');
	my $re = qr/\APossible unintended interpolation\N+redact\.t line \d+\.$/;
	{
	use warnings FATAL => 'String::Redactable';
	my %uses = (
		'interpolation' => sub { "x$obj" },
		'regex'         => sub { 'x' =~ /\Q$obj/ },
		'lc'            => sub { lc $obj },
		'hash key'      => sub { my %hash = ( $obj => 1 ) },
		);
	foreach my $name ( sort keys %uses ) {
		ok ! eval { $uses{$name}->(); 1 }, "$name dies";
		like $@, $re, "$name error says why and where";
		}

	ok ! eval { $class->new(''); 1 }, 'new with an empty string dies';
	like $@, qr/is zero length/, 'new error says why';
	}

	{
	use warnings FATAL => 'all';
	ok ! eval { my $string = "x$obj"; 1 }, 'interpolation dies for FATAL all';
	like $@, $re, 'error says why and where';

	no warnings 'String::Redactable';
	is eval { "x$obj" }, 'x<redacted data>', 'no warnings turns it off';
	}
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

subtest 'Storable' => sub {
	require Storable;
	my $obj = $class->new('abcdef');

	my $frozen = Storable::freeze($obj);
	like $frozen, qr/<redacted data>/, 'freeze stores the placeholder';
	unlike $frozen, qr/abcdef/, 'secret does not show up in the frozen string';

	my %restore = (
		'thaw'   => sub { Storable::thaw($frozen) },
		'dclone' => sub { Storable::dclone($obj) },
		);
	foreach my $name ( sort keys %restore ) {
		ok ! eval { $restore{$name}->(); 1 }, "$name dies";
		like $@, qr/No STORABLE_thaw defined/, "$name says why";
		}

	is $obj->to_str_unsafe, 'abcdef', 'the original still works';
	};

subtest 'other serializers' => sub {
	my $obj = $class->new('abcdef');
	foreach my $method ( qw(FREEZE TO_CBOR _data_printer) ) {
		is $obj->$method(), '<redacted data>', "$method returns the placeholder";
		}

	# use the real modules if they are installed
	my $data = { string => $obj };
	my %dump = (
		'CBOR::XS'         => sub { CBOR::XS::encode_cbor($data) },
		'Cpanel::JSON::XS' => sub { Cpanel::JSON::XS->new->allow_tags->encode($data) },
		'Data::Printer'    => sub { Data::Printer::np( $data, colored => 0 ) },
		'JSON::XS'         => sub { JSON::XS->new->allow_tags->encode($data) },
		'Sereal::Encoder'  => sub { Sereal::Encoder->new( { freeze_callbacks => 1 } )->encode($data) },
		);
	foreach my $module ( sort keys %dump ) {
		SKIP: {
			skip "$module is not installed", 2 unless eval "require $module; 1";
			my $dump = $dump{$module}->();
			like $dump, qr/<redacted data>/, "$module has the placeholder";
			unlike $dump, qr/abcdef/, "$module does not show the secret";
			}
		}
	};

subtest 'serializer hooks do not warn' => sub {
	use warnings;
	require JSON;
	my $obj = $class->new('abcdef');
	my %hooks = (
		'JSON' => sub { JSON->new->convert_blessed->allow_nonref->encode($obj) },
		map { my $hook = $_; $hook => sub { $obj->$hook(0) } }
			qw(STORABLE_freeze TO_JSON FREEZE TO_CBOR _data_printer)
		);
	foreach my $name ( sort keys %hooks ) {
		undef $warnings;
		like $hooks{$name}->(), qr/\A"?<redacted data>"?\z/, "$name gives the placeholder";
		ok ! defined $warnings, "$name does not warn" or diag $warnings;
		}

	use warnings FATAL => 'all';
	foreach my $hook ( qw(STORABLE_freeze TO_JSON FREEZE TO_CBOR _data_printer) ) {
		is eval { $obj->$hook(0) }, '<redacted data>', "$hook does not die for fatal warnings";
		}
	like eval { JSON->new->convert_blessed->encode([$obj]) }, qr/<redacted data>/, 'JSON does not die for fatal warnings';
	};

subtest 'trailing NULs' => sub {
	foreach my $secret ( "ab\0", "\0\0", "\0ab\0\0" ) {
		my $label = join ' ', map { sprintf '%02x', ord } split //, $secret;
		is $class->new($secret)->to_str_unsafe, $secret, "<$label> round trips";
		}
	};

subtest 'surrogates' => sub {
	undef $warnings;
	my $obj = $class->new( "abc\x{D83D}\x{DC2A}def" );
	like $warnings, qr/\AArgument to \S+ has surrogates/, 'saw warning about surrogates';
	unlike $warnings, qr/abc|def/, 'warning does not show the secret';
	is $obj->to_str_unsafe, "abc\x{FFFD}\x{FFFD}def", 'surrogates are replaced';

	undef $warnings;
	$class->new( "\x{1F42A}" );
	ok ! defined $warnings, 'no warning for a character above U+FFFF';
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

subtest 'key does not come from rand' => sub {
	my @objects = map { srand(137); $class->new('abcdef') } 1 .. 2;
	isnt ${ $objects[0] }, ${ $objects[1] }, 'the same seed gives different keys';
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
