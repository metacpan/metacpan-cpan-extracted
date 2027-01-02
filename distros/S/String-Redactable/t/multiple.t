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


subtest 'two' => sub {
	my( $first_raw, $second_raw ) = qw( abcg 137 );
	my $first  = $class->new( $first_raw );
	my $second = $class->new( $second_raw );

	is $first->to_str_unsafe, $first_raw, 'first one roundtrips';
	is $second->to_str_unsafe, $second_raw, 'second one roundtrips';
	};

subtest 'no backtrace' => sub {
	local $Carp::Verbose = 1;
	undef $warnings;
	$class->new( 'hunter2', 'x' ); my $line = __LINE__;
	like $warnings, qr/\A\S+::new takes exactly one string/, 'saw warning about the arguments';
	like $warnings, qr/multiple\.t line $line\.$/, 'warning names the line that called new';
	unlike $warnings, qr/hunter2/, 'warning does not show the secret';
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
		'surrogate'      => sub { $class->new( "hunter2\x{D800}" ) },
		'extra string'   => sub { $class->new( 'abcd', 'hunter2' ) },
		'extra hash'     => sub { $class->new( 'hunter2', { key => 'x' } ) },
		'no random data' => sub {
			no warnings qw(redefine);
			local *Crypt::URandom::urandom = sub { die "No random data\n" };
			$class->new( 'hunter2' );
			},
		'tied last'      => sub { $class->new( 'hunter2', $noisy ) },
		'tied first'     => sub { $class->new( $noisy, 'hunter2' ) },
		'tied function'  => sub { $class->can('new')->( $noisy, 'hunter2' ) },
		'function'       => sub { $class->can('new')->( 'hunter2' ) },
		);
	foreach my $name ( sort keys %calls ) {
		$trace = '';
		eval { $calls{$name}->() };
		like $trace, qr/\Q$class\E::new\((?:"\Q$class\E", )?"<redacted data>"(?:, "<redacted data>")*\)/,
			"$name: the trace has the placeholders";
		unlike $trace, qr/hunter2/, "$name: the trace does not show the secret";
		}

	my $secret = 'hunter2';
	$class->new( $secret );
	is $secret, 'hunter2', 'the caller\'s variable does not change';
	};

subtest 'not enough random data' => sub {
	no warnings qw(redefine);
	my $random;
	local *Crypt::URandom::urandom = sub { $random };
	# the last secret has 6 characters, but 7 bytes
	foreach my $tuple ( [ undef, 'hunter' ], [ '', 'hunter' ], [ 'x' x 5, 'hunter' ], [ 'x' x 6, 'huntér' ] ) {
		( $random, my $secret ) = @$tuple;
		my $label = defined $random ? length($random) . ' bytes' : 'undef';
		ok ! eval { $class->new( $secret ); 1 }, "$label: new dies";
		like $@, qr/\AThe random key is shorter than the string/, "$label: error says why";
		unlike $@, qr/hunt/, "$label: error does not show the secret";
		}

	$random = 'x' x 6;
	is $class->new( 'hunter' )->to_str_unsafe, 'hunter', 'a key of the same length works';
	};

subtest 'wrong number of arguments' => sub {
	my @calls = (
		[],
		[ 'abcd', 'hunter2' ],
		[ 'abcd', undef ],
		[ 'abcd', { key => 'hunter2' } ],
		[ 'abcd', 'hunter2', 1234 ],
		);
	foreach my $arguments ( @calls ) {
		my $label = @$arguments . ' arguments';
		undef $warnings;
		my @result = eval { $class->new( @$arguments ) };
		is $@, '', "$label: new does not die";
		is scalar @result, 0, "$label: new returns the empty list";
		like $warnings, qr/\A\S+::new takes exactly one string/, "$label: saw warning";
		unlike $warnings, qr/hunter2|abcd|1234/, "$label: warning does not show the arguments";
		}
	};

subtest 'not called as a class method' => sub {
	my $new = $class->can('new');
	my @calls = (
		[ 'function with two arguments',   sub { $new->( 'hunter2', 'abcd' ) } ],
		[ 'function with three arguments', sub { $new->( 'hunter2', 'abcd', {} ) } ],
		[ 'undefined class',               sub { $new->( undef, 'abcd' ) } ],
		[ 'object method',                 sub { $class->new( 'hunter2' )->new( 'abcd' ) } ],
		);
	foreach my $call ( @calls ) {
		my( $label, $code ) = @$call;
		undef $warnings;
		my @result = $code->();
		is scalar @result, 0, "$label: new returns the empty list";
		like $warnings, qr/\A\S+::new must be called as a class method/, "$label: saw warning";
		unlike $warnings, qr/hunter2|abcd/, "$label: warning does not show the arguments";
		}

	@Local::Child::ISA = $class;
	isa_ok my $child = Local::Child->new( 'abcd' ), 'Local::Child';
	is $child->to_str_unsafe, 'abcd', 'a subclass still works';
	};

subtest 'not a plain scalar' => sub {
	{ package Local::Stringy; use overload q("") => sub { 'hunter2' x 3 }, fallback => 1; }
	my @values = (
		[ 'redactable object', $class->new( 'hunter2' ) ],
		[ 'stringy object',    bless {}, 'Local::Stringy' ],
		[ 'array reference',   [ 'hunter2' ] ],
		[ 'scalar reference',  \ 'hunter2' ],
		[ 'glob',              *STDOUT ],
		);
	foreach my $value ( @values ) {
		my( $label, $thing ) = @$value;
		my @warnings;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		my @result = $class->new( $thing );
		is scalar @result, 0, "$label: new returns the empty list";
		is scalar @warnings, 1, "$label: one warning";
		like $warnings[0], qr/\AArgument to \S+ is not a plain scalar/, "$label: saw warning";
		unlike $warnings[0], qr/hunter2/, "$label: warning does not show the value";
		}
	};

subtest 'missing elements' => sub {
	my $warnings;
	local $SIG{__WARN__} = sub { $warnings .= $_[0] };

	my( %hash, @array );
	my @result = $class->new( $hash{password} );
	is scalar @result, 0, 'no object for a missing key';
	like $warnings, qr/is zero length/, 'saw warning for a missing key';
	ok ! exists $hash{password}, 'new does not add the key';

	undef $warnings;
	@result = $class->new( $array[3] );
	is scalar @result, 0, 'no object for a missing array element';
	like $warnings, qr/is zero length/, 'saw warning for a missing array element';
	is scalar @array, 0, 'new does not extend the array';
	};

subtest 'tied argument' => sub {
	require Carp;
	package Local::NoisyValue {
		sub TIESCALAR { my $value = $_[1]; bless \$value, $_[0] }
		sub FETCH     { warn "reading\n"; ${ $_[0] } }
		}

	tie my $secret, 'Local::NoisyValue', 'hunter2';
	my $traces = '';
	local $SIG{__WARN__} = sub { };
	my $before = "$secret"; # perl keeps this value, so a trace can show it
	$SIG{__WARN__} = sub { $traces .= Carp::longmess( @_ ) };
	my $obj = $class->new($secret);

	like $traces, qr/::new\("<redacted data>", "<redacted data>"\)/, 'trace has the placeholder';
	unlike $traces, qr/hunter2/, 'trace does not show the secret';
	is $obj->to_str_unsafe, 'hunter2', 'the value round trips';
	};

done_testing();
