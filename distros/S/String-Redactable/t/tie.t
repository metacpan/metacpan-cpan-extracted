use v5.20;
use Test::More;
use Data::Dumper;

use String::Redactable;

my $parent_class = require './Makefile.PL';
my $class = 'Tie::' . $parent_class;

subtest 'sanity' => sub {
	use_ok $class;
	can_ok $class, qw(new);

	local $SIG{__WARN__} = sub {};

	my $string = 'abcdef';
	isa_ok my $obj = $class->new('1234'), $class;
	};

subtest 'tie' => sub {
	use warnings;
	my $warnings;
	local $SIG{__WARN__} = sub { $warnings = $_[0] };
	my $warnings_re = qr/\APossible unintended/;

	my $original = 'abcdef';
	my $original_re;
	my $obj;
	my $tied_scalar;

	subtest 'tie' => sub {
		undef $warnings;
		ok ! defined $warnings, 'no warning at start' or diag $warnings;

		$original = 'abcdef';
		$obj = tie $tied_scalar, $class, $original;
		ok ! defined $warnings, 'no warning after tie' or diag $warnings;

		$original_re = qr/$original/;
		};

	subtest 'isa' => sub {
		undef $warnings;
		isa_ok $obj, $class;
		isa_ok tied($tied_scalar), $class;
		ok ! defined $warnings, 'no warning';
		};

	subtest 'interpolation' => sub {
		undef $warnings;
		my $dump = "$tied_scalar";
		like $warnings, $warnings_re, 'got warning';
		unlike $dump, $original_re, 'new string does not have redactable string';
		};

	subtest 'warning location' => sub {
		undef $warnings;
		my $copy = "$tied_scalar"; my $line = __LINE__;
		like $warnings, qr/\Q${\ __FILE__}\E line $line\b/, 'warning names the line that used the string';
		};

	subtest 'warnings disabled' => sub {
		undef $warnings;
		{ no warnings; my $copy = "$tied_scalar"; }
		ok ! defined $warnings, 'no warnings turns it off' or diag $warnings;

		{ no warnings qw(String::Redactable); my $copy = "$tied_scalar"; }
		ok ! defined $warnings, 'turning off just the category works too' or diag $warnings;
		};

	subtest 'dumper' => sub {
		undef $warnings;
		ok ! defined $warnings, 'no warning at start' or diag $warnings;

		# Data::Dumper reads the string, so its version decides if this warns
		my $dump = Data::Dumper::Dumper($tied_scalar);
		unlike $dump, $original_re, 'new string does not have redactable string';

		is tied($tied_scalar)->to_str_unsafe, $original, 'unsafe string has not changed';
		};

	subtest 'data structure' => sub {
		undef $warnings;
		ok ! defined $warnings, 'no warning at start' or diag $warnings;

		require JSON;
		my $data = { password => $tied_scalar };
		ok ! defined $warnings, 'no warning for a copy' or diag $warnings;

		is( JSON->new->convert_blessed->encode($data), '{"password":"<redacted data>"}', 'JSON has the placeholder' );
		undef $warnings;
		my $message = "password is $data->{password}";
		like $warnings, $warnings_re, 'got warning for using the copy';
		unlike $message, $original_re, 'the copy does not have the redactable string';
		};

	subtest 'unsafe' => sub {
		undef $warnings;
		ok ! defined $warnings, 'no warning at start' or diag $warnings;

		my $unsafe = tied($tied_scalar)->to_str_unsafe;

		is $unsafe, $original, 'the unsafe string is the same as the original';

		my $obj = tied($tied_scalar);
		};
	};

subtest 'comparisons' => sub {
	tie my $string, $class, 'hunter2';
	my $copy = $string;
	my %comparisons = (
		'eq'          => sub { $string eq 'hunter2' },
		'ne'          => sub { 'wrong' ne $string },
		'placeholder' => sub { '<redacted data>' eq $string },
		'=='          => sub { $string == 1 },
		'cmp'         => sub { $string cmp 'hunter2' },
		'itself'      => sub { $string eq $string },
		'copy'        => sub { $copy eq '<redacted data>' },
		'no warnings' => sub { no warnings; $string eq 'hunter2' },
		);
	foreach my $name ( sort keys %comparisons ) {
		ok ! eval { $comparisons{$name}->(); 1 }, "$name dies";
		like $@, qr/\ACan't compare a redactable string\N+tie\.t line \d+\.$/, "$name error says why and where";
		}
	};

subtest 'missing elements' => sub {
	my( %hash, @array );
	my $obj = $class->new( $hash{password} );
	isa_ok $obj, $class;
	is $obj->to_str_unsafe, undef, 'there is no string for a missing key';
	ok ! exists $hash{password}, 'new does not add the key';

	$class->new( $array[3] );
	is scalar @array, 0, 'new does not extend the array';

	tie my $string, $class, $hash{password};
	ok ! exists $hash{password}, 'tie does not add the key';
	};

subtest 'fatal warnings' => sub {
	use warnings FATAL => 'String::Redactable';
	tie my $string, $class, 'hunter2';
	ok ! eval { my $copy = "x$string"; 1 }, 'interpolation dies';
	like $@, qr/\APossible unintended interpolation\N+tie\.t line \d+\.$/, 'interpolation error says why and where';
	ok ! eval { $string = 'new'; 1 }, 'assignment dies';
	like $@, qr/\AIgnoring assignment\N+tie\.t line \d+\.$/, 'assignment error says why and where';
	};

subtest 'value from reading' => sub {
	tie my $string, $class, 'hunter2';
	my $copy = $string;
	is $$copy, '<redacted data>', 'the object has only the placeholder';

	ok ! eval { $string->to_str_unsafe; 1 }, 'to_str_unsafe on the string dies';
	like $@, qr/\ACall to_str_unsafe on the tied object\N+tie\.t line \d+\.$/, 'error says what to do';
	is tied($string)->to_str_unsafe, 'hunter2', 'to_str_unsafe on the tied object works';

	my $warnings;
	local $SIG{__WARN__} = sub { $warnings = $_[0] };
	my @result = $parent_class->new( $string );
	is scalar @result, 0, 'new does not wrap a redacted string';
	like $warnings, qr/is not a plain scalar/, 'new warns about it';
	};

subtest 'no secret' => sub {
	no warnings;
	foreach my $tuple ( [ 'empty', '' ], [ 'undef', undef ] ) {
		my( $label, $secret ) = @$tuple;
		my $obj = tie my $string, $class, $secret;
		is eval { "$string" }, $parent_class->placeholder, "$label: reading gives the placeholder";
		my @unsafe = eval { $obj->to_str_unsafe };
		is $@, '', "$label: to_str_unsafe does not die";
		is scalar @unsafe, 0, "$label: to_str_unsafe returns nothing";
		}
	};

subtest 'assignment' => sub {
	require Carp;
	use warnings;
	my( $warnings, $trace );
	local $SIG{__WARN__} = sub { $warnings = $_[0]; $trace = Carp::longmess( @_ ) };
	tie my $string, $class, 'abcdef';
	my $new = 'hunter2';

	$string = $new; my $line = __LINE__;
	like $warnings, qr/\AIgnoring assignment to \N+tie\.t line $line\.$/, 'saw warning with the right line';
	like $trace, qr/STORE\("<redacted data>", "<redacted data>"\)/, 'the trace has the placeholders';
	unlike $trace, qr/hunter2/, 'the trace does not show the new value';
	is tied($string)->to_str_unsafe, 'abcdef', 'the secret does not change';
	is $new, 'hunter2', 'the source variable does not change';

	undef $warnings;
	{ no warnings qw(String::Redactable); $string = $new; }
	ok ! defined $warnings, 'no warnings turns it off';
	};

subtest 'wrong number of arguments' => sub {
	require Carp;
	my $trace;
	local $SIG{__DIE__} = sub { $trace = Carp::longmess( @_ ) };
	my %calls = (
		'extra string' => sub { tie my $string, $class, 'hunter2', 'abcd' },
		'extra hash'   => sub { tie my $string, $class, 'hunter2', { key => 'abcd' } },
		'no string'    => sub { tie my $string, $class },
		);
	foreach my $name ( sort keys %calls ) {
		undef $trace;
		ok ! eval { $calls{$name}->(); 1 }, "$name: tie dies";
		like $@, qr/takes exactly one string at \S+tie\.t line \d+\.$/, "$name: error says why and where";
		like $trace, qr/TIESCALAR\("<redacted data>"/, "$name: the trace has the placeholder";
		unlike $trace, qr/hunter2|abcd/, "$name: the trace does not show the arguments";
		}
	};

{
	package Local::Noisy;
	sub TIESCALAR { bless {}, shift }
	sub FETCH     { warn "reading a tied variable\n"; 'abcd' }
}

subtest 'stack traces from handlers' => sub {
	require Carp;
	tie my $noisy, 'Local::Noisy';
	my $trace;
	local $SIG{__WARN__} = sub { $trace .= Carp::longmess( @_ ) };
	local $SIG{__DIE__}  = sub { $trace .= Carp::longmess( @_ ) };
	my %calls = (
		'tie, tied last'      => sub { tie my $string, $class, 'hunter2', $noisy },
		'tie, tied first'     => sub { tie my $string, $class, $noisy, 'hunter2' },
		'new, extra string'   => sub { $class->new( 'hunter2', 'abcd' ) },
		'new, tied last'      => sub { $class->new( 'hunter2', $noisy ) },
		'new, no random data' => sub {
			no warnings qw(redefine);
			local *Crypt::URandom::urandom = sub { die "No random data\n" };
			$class->new( 'hunter2' );
			},
		);
	foreach my $name ( sort keys %calls ) {
		$trace = '';
		ok ! eval { $calls{$name}->(); 1 }, "$name: dies";
		like $trace, qr/TIESCALAR\("<redacted data>"/, "$name: the trace has the placeholder";
		unlike $trace, qr/hunter2/, "$name: the trace does not show the secret";
		}
	};

done_testing();
