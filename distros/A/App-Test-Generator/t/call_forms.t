#!/usr/bin/env perl

use strict;
use warnings;

# How a generated harness calls a routine: no surplus argument for a fixed
# signature, positions for get_params('x', \@_), rows built by position, and
# a constructor called without the optional objects a fixture cannot provide.
# Each was found by fuzzing HTML::D3, App::GHGen, TimeZone::TimeZoneDB,
# Database::BI or Schema::Validator.

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Run3 qw(run3);
use Test::Most;
use YAML::XS ();

use App::Test::Generator;
use App::Test::Generator::SchemaExtractor;

my $tmpdir = tempdir(CLEANUP => 1);
my $lib_dir = File::Spec->catdir($tmpdir, 'lib');
my $schema_dir = File::Spec->catdir($tmpdir, 'schema');
my $work_dir = File::Spec->catdir($tmpdir, 'work');
make_path($lib_dir, $schema_dir, $work_dir);
unshift @INC, $lib_dir;

my $module_file = File::Spec->catfile($lib_dir, 'CallForms.pm');
open(my $fh, '>', $module_file) or die "$module_file: $!";
print {$fh} <<'MODULE';
package CallForms;

use strict;
use warnings;

use Carp qw(croak);
use Params::Get;
use Params::Validate::Strict qw(validate_strict);
use Scalar::Util qw(looks_like_number);

my $TAG = qr{\A[a-z]+\z};

=head2 new

=head4 Input

    {
        key   => { type => 'string' },
        cache => { type => 'object', optional => 1 },
    }

=cut

sub new
{
	my $class = shift;
	my $params = Params::Get::get_params(undef, \@_) || {};

	my $key = $params->{key} or croak('key is required');
	croak('cache has no get method') if(defined($params->{cache}) && !eval { $params->{cache}->can('get') });

	return bless { %{$params}, key => $key }, $class;
}

=head2 key_length

Returns the length of the key.

=cut

sub key_length
{
	my $self = shift;

	return length($self->{key});
}

=head2 fetch

=cut

sub fetch
{
	my $self = shift;

	return $self->_download('https://example.com/');
}

# $self->{ua}->get is reached only through this helper
sub _download
{
	my ($self, $url) = @_;

	$self->{reply} = $self->{ua}->get($url) unless($self->{reply});
	return $self->{reply};
}

=head2 pair

=cut

sub pair
{
	my ($self, $left, $right) = @_;

	return "$left$right";
}

=head2 refresh

=cut

sub refresh
{
	my $self = shift;

	$self->_download($self->{url}) if($self->{url});
	if($self->{mirror}) {
		$self->{ua}->get($self->{mirror});
	}
	for my $url (@{$self->{urls} || []}) {
		$self->{ua}->get($url);
	}
	$self->{page} //= 'cached';
	$self->{page} //= $self->_download($self->{url});
	$self->_lookup($self->{host});
	return 1;
}

sub _lookup
{
	my ($self, $host) = @_;

	return unless($host);
	return $self->{ua}->get("https://$host/");
}

=head2 ask

=cut

sub ask
{
	my ($self, $question) = @_;

	print $question;
	my $answer = <STDIN>;
	return $answer;
}

=head2 chart

=head4 Input

    {
        data   => { type => 'arrayref' },
        opts   => { type => 'hashref', optional => 1 },
        colour => { type => 'string', memberof => [ 'red', 'blue' ], optional => 1 },
    }

    Each element of C<$data> is C<[ Str, Num|undef ]>.

=cut

sub chart
{
	my $self = shift;
	my $raw = Params::Get::get_params('data', \@_) // {};

	croak('data must be an array of arrays') unless(ref($raw->{data}) eq 'ARRAY');
	my $opts = { %{$raw} };
	delete $opts->{data};
	croak('unknown colour') unless(($opts->{colour} // 'red') =~ /\A(?:red|blue)\z/);
	for my $row (@{$raw->{data}}) {
		croak('each row must be an array reference') unless(ref($row) eq 'ARRAY');
		croak('each value must be a number') unless(looks_like_number($row->[1]));
	}
	return 'svg';
}

=head2 tagged

=cut

sub tagged
{
	my $self = shift;
	my $params = validate_strict({
		args => Params::Get::get_params(undef, \@_) || {},
		schema => {
			width => { type => 'integer', minimum => 1, optional => 1 },
			tag => { type => 'string', matches => $TAG, optional => 1 },
		}
	});

	return 1;
}

1;
MODULE
close $fh;

my $signature_file = File::Spec->catfile($lib_dir, 'CallSignature.pm');
open($fh, '>', $signature_file) or die "$signature_file: $!";
print {$fh} <<'MODULE';
package CallSignature;

use strict;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

=head2 repeat_text($text, $count)

Pass C<\%options> to C<configure> instead.

=head4 Input

    {
        text  => { type => 'string' },
        count => { type => 'integer', optional => 1, min => 1, max => 5 },
    }

=cut

sub repeat_text($text, $count = 1) {
	return $text x $count;
}

=head2 usage_of

=cut

sub usage_of($files) {
	my $total = 0;
	for my $file (@$files) {
		$total += scalar(keys %{LoadFile($file)});
	}
	return $total;
}

=head2 tail_of

=cut

sub tail_of($text, $size = length(join(',', @{[1, 2]})), @rest) {
	return $text;
}

=head2 ids

=cut

sub ids($steps) {
	my @ids;
	for my $step (@$steps) {
		push @ids, $step->{id};
	}
	return scalar(@ids);
}

1;
MODULE
close $fh;

my %schemas;
for my $file ($module_file, $signature_file) {
	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $file, output_dir => $schema_dir);
	%schemas = (%schemas, %{$extractor->extract_all()});
}

# Generate the harness of one routine and run it.  Returns its source, its
# output and its exit status.
sub harness
{
	my $name = $_[0];

	my $test_file = File::Spec->catfile($tmpdir, "$name.t");
	App::Test::Generator->generate(File::Spec->catfile($schema_dir, "$name.yml"), $test_file);
	open(my $in, '<', $test_file) or die "$test_file: $!";
	my $source = do { local $/; <$in> };
	close $in;

	# A harness deletes the new files it finds in its directory
	my $output;
	my $driver = 'chdir(shift) or die; my $t = shift; do $t; die $@ if $@;';
	run3([$^X, (map { "-I$_" } map { File::Spec->rel2abs($_) } grep { !ref } @INC), '-e', $driver, $work_dir, $test_file], \undef, \$output, \$output);
	return ($source, $output, $? >> 8);
}

sub harness_passes
{
	my $name = $_[0];

	my ($source, $output, $status) = harness($name);
	is($status, 0, "the generated harness for $name passes") or diag(substr($output, 0, 2000));
	return ($source, $output);
}

subtest 'a constructor is tested without its optional object' => sub {
	my $new = $schemas{new};

	ok(!$new->{skip}, 'it is not skipped');
	ok($new->{input}{cache}{_omit}, 'the object is marked as not passed');
	is($new->{input}{key}{optional}, 0, '$params->{key} or croak makes the key required');
	is($new->{input}{key}{min}, 1, 'and rejects an empty one');

	my (undef, $output) = harness_passes('new');
	unlike($output, qr/'cache'/, 'no case passes the object');
	like($output, qr/ok \d+ - .*new\('key'/, 'and does call new');

	is_deeply($schemas{key_length}{new}, { key => 'test' }, 'an instance method gets an object built without it');
	harness_passes('key_length');
};

subtest 'a required object, or one only guessed to be optional, still skips' => sub {
	my %input = (
		required => { type => 'object', optional => 0, _source => 'input_spec' },
		guessed => { type => 'object', optional => 1, _source => 'code' },
		mockable => { type => 'object', optional => 1, _source => 'input_spec', can => 'get' },
	);
	for my $name (sort keys %input) {
		my $schema = { input => { $name => $input{$name} } };
		is_deeply([ App::Test::Generator::SchemaExtractor::_omit_optional_live_objects($schema) ], [], "$name is passed");
		my $reason = App::Test::Generator::SchemaExtractor::_constructor_needs_live_dependencies($schema);
		is(defined($reason) ? 1 : 0, ($name eq 'mockable') ? 0 : 1, "$name: skipped only when it cannot be mocked");
	}
};

subtest 'routines that reach the network or read STDIN are skipped' => sub {
	like($schemas{fetch}{skip}, qr/network request/, 'a request made through a private helper');
	ok(!$schemas{refresh}{skip}, 'but not one made only if the object was given URLs');
	like($schemas{ask}{skip}, qr/STDIN/, 'an answer typed at STDIN');
	is($schemas{ask}{input}{question}{type}, 'string', 'print $question; does not make it a file handle');
	ok(!$schemas{key_length}{skip}, 'another method of the class is not skipped');
};

subtest 'get_params with a reference to @_ is called by position' => sub {
	my $input = $schemas{chart}{input};

	is($input->{data}{position}, 0, 'the value comes first');
	is($input->{opts}{position}, 1, 'and the options hashref second');
	is_deeply([ sort keys %{$input} ], [ 'data', 'opts' ], 'an option is not an argument');
	is_deeply($input->{data}{schema}, { type => 'arrayref', schema => [ { type => 'string' }, { type => 'number' } ] },
		'the documented row is described by position');

	my ($source) = harness_passes('chart');
	like($source, qr/test_extra_argument'?\s*=>\s*'?0/, 'no third argument is passed');
};

subtest 'a surplus argument is passed by default' => sub {
	ok(!exists($schemas{pair}{config}{test_extra_argument}), 'the extractor leaves the default alone');
	my ($source, $output) = harness_passes('pair');
	like($source, qr/test_extra_argument'?\s*=>\s*'?1/, 'which is on');
	like($output, qr/with extra argument/, 'and the case is run');
};

subtest 'an option listed beside the options hashref becomes part of it' => sub {
	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $module_file);
	my %pod = map { $_ => { _source => 'input_spec' } } qw(data opts colour);
	my $input = {
		data => { type => 'arrayref' },
		opts => { type => 'hashref', optional => 1 },
		colour => { type => 'string', optional => 1, memberof => [ 'red', 'blue' ], _source => 'input_spec' },
	};
	my $code = q{my $raw = Params::Get::get_params('data', \@_); my $c = $opts->{colour};};

	ok($extractor->_position_get_params_input($input, \%pod, $code), 'the arguments have positions');
	is_deeply($input->{opts}{schema}, { colour => { type => 'string', optional => 1, memberof => [ 'red', 'blue' ] } },
		'with its type and its values');

	$input = { data => { type => 'arrayref' }, opts => { type => 'hashref' }, colour => { type => 'string' } };
	ok(!$extractor->_position_get_params_input($input, \%pod, q{get_params('data', \@_)}),
		'a name that the code does not read from the hashref leaves the call alone');
	ok(!defined($input->{data}{position}), 'and gets no positions');

	$input = { data => { type => 'arrayref' } };
	ok(!$extractor->_position_get_params_input($input, \%pod, q{get_params('data', @_)}),
		'get_params with a plain @_ takes named arguments');
};

subtest 'validator constraints written with minimum and a constant' => sub {
	my $input = $schemas{tagged}{input};

	is($input->{width}{min}, 1, 'minimum is min');
	ok(!exists($input->{width}{minimum}), 'under one name');
	like('abc', qr/$input->{tag}{matches}/, 'the pattern in $TAG is read');
	unlike('A1', qr/$input->{tag}{matches}/, 'and is the one in the module');
	harness_passes('tagged');
};

subtest 'an argument the code insists on' => sub {
	my $extractor = App::Test::Generator::SchemaExtractor->new(input_file => $module_file);
	my $field = qr/\A\$args\{key\}\z/;

	ok($extractor->_has_required_guard('sub f { my %args = @_; my $key = $args{key} or croak "no key"; }', $field),
		'... or croak');
	ok(!$extractor->_has_required_guard('sub f { my %args = @_; my $key = $args{key} || $args{id} or croak "no key"; }', $field),
		'one of two alternatives is not required');
	ok(!$extractor->_has_required_guard('sub f { my %args = @_; if($args{id}) { my $key = $args{key} or croak "no key"; } }', $field),
		'nor is one that only a branch insists on');
	ok(!$extractor->_has_required_guard('sub f { my %args = @_; my $db = $args{_db} or croak "no db"; }', qr/_db/),
		'nor is a private one, which no caller can be expected to give');
};

subtest 'fixed signatures' => sub {
	my $fixed = \&App::Test::Generator::SchemaExtractor::_has_fixed_arity;

	ok($fixed->('sub f($x, $y = 1) { }'), 'scalars only');
	ok($fixed->('sub f($x, $y = join(",", @z), $o = { %d }) { }'), 'an array inside a default is not a slurpy');
	ok(!$fixed->('sub f($x, @rest) { }'), '@rest');
	ok(!$fixed->('sub f($x, %) { }'), 'an unnamed slurpy');
	ok(!$fixed->('sub f($$) { }'), 'a prototype is not a signature');
	ok(!$fixed->('sub f { my ($x) = @_; }'), 'no signature');

	SKIP: {
		skip('signatures need perl 5.20', 7) if($] < 5.020);

		is_deeply([ sort keys %{$schemas{repeat_text}{input}} ], [ 'count', 'text' ],
			'a name mentioned in prose is not an argument of a documented signature');
		my ($source) = harness_passes('repeat_text');
		like($source, qr/test_extra_argument'?\s*=>\s*'?0/, 'the surplus argument is turned off');

		like($schemas{usage_of}{skip}, qr/existing input file/, 'a list of files to parse is a precondition');
		is($schemas{ids}{input}{steps}{type}, 'arrayref', '@$steps makes an arrayref');
		is_deeply($schemas{ids}{input}{steps}{schema}, { type => 'hashref' }, 'whose elements are hashrefs');
		harness_passes('ids');
	}
};

subtest 'a row schema is checked' => sub {
	my $check = \&App::Test::Generator::_validate_element_spec;

	lives_ok { $check->({ type => 'arrayref', schema => [ { type => 'string' }, 'number' ] }, 'rows', 1) } 'a list of types';
	throws_ok { $check->({ type => 'arrayref', schema => [] }, 'rows', 1) } qr/at least one element/, 'an empty list';
	throws_ok { $check->([ { type => 'nonsense' } ], 'rows', 1) } qr/Invalid element type/, 'an unknown type';
};

# A second module, whose constructor can ask a server unless told not to
my $online_file = File::Spec->catfile($lib_dir, 'OnlineForms.pm');
open($fh, '>', $online_file) or die "$online_file: $!";
print {$fh} <<'MODULE';
package OnlineForms;

use strict;
use warnings;

use Carp qw(croak);
use Params::Get;
use Params::Validate::Strict qw(validate_strict);

my %LEVELS = (country => { zoom => 3 }, county => { zoom => 8 });
my $DECIMALS = 3;

=head2 new

=head4 Input

    online     => boolean,          # optional; may the server be asked (default: 1)
    online_max => positive integer, # optional
    level      => string,           # optional
    ranks      => hashref,          # optional

=cut

sub new
{
	my $class = shift;
	my $args = validate_strict(
		schema => {
			online => { type => 'scalar', optional => 1, default => 1 },
			online_max => { type => 'scalar', optional => 1, default => undef },
			level => { type => 'string', optional => 1, default => 'county' },
			ranks => { type => 'hashref', optional => 1, default => undef },
		},
		input => Params::Get::get_params(undef, \@_) // {},
	);

	my $max = $args->{online_max};
	croak('online_max must be a positive integer') if(defined($max) && !(($max =~ /\A\d+\z/) && ($max > 0)));
	my $level_name = $args->{level} // '';
	my $level = $LEVELS{$level_name}
		or croak "Unknown level '$level_name'";

	return bless { %{$args}, zoom => $level->{zoom}, ranks => $class->check_ranks($args->{ranks} // {}) }, $class;
}

=head2 check_ranks

=head4 Input

  ranks : hashref of { country code => place rank }

=cut

sub check_ranks
{
	my ($class, $ranks) = @_;

	for my $code (keys %{$ranks}) {
		croak "'$code' is not a country code" unless($code =~ /\A[a-z]{2}\z/);
	}
	return $ranks;
}

=head2 resolve

=head4 Input

    \@values => arrayref, required
    region   => string,   # optional

=head4 Output

A hashref.

=cut

sub resolve
{
	my $self = shift;
	my $values = shift;

	croak 'a request was sent' if($self->{online});
	croak 'values must be an arrayref' unless(ref($values) eq 'ARRAY');
	my $params = Params::Get::get_params(undef, \@_) // {};

	return { count => scalar(@{$values}), region => $params->{region}, offline => $self->{online} ? 1 : 0 };
}

=head2 column

=head4 Input

    \@rows  => arrayref of hashrefs, required
    $column => string, required

=cut

sub column
{
	my ($self, $rows, $column) = @_;

	my $found = 0;
	for my $row (@{$rows}) {
		$found = 1 if exists $row->{$column};
	}
	croak "no column '$column'" if(@{$rows} && !$found);
	return scalar(@{$rows});
}

=head2 point

=head4 Input

  key : string

=cut

sub point
{
	my ($self, $key) = @_;

	croak 'not a point' unless defined($key) && $key =~ /\A\d+\.\d{$DECIMALS}\z/;
	return $key;
}

=head2 stamp

=cut

sub stamp
{
	my $self = shift;
	my $params = validate_strict(
		input => Params::Get::get_params('string', \@_),
		schema => { string => { type => 'string', optional => 0 } },
	);

	return length($params->{string}) ? 1 : 0;
}

=head2 agent

=head4 Output

An L<LWP::UserAgent::Throttled>, the same one each time.

=cut

sub agent
{
	my $agent = $_[0]->{agent};
	return $agent;
}

=head2 folder

=cut

sub folder
{
	my ($self, %args) = @_;

	my $dir = $ENV{CALL_FORMS_DIR};
	if(!defined($dir)) {
		croak 'model_dir is required' unless defined $args{model_dir} && length $args{model_dir};
		$dir = $args{model_dir};
	}
	return "$dir/extracts";
}

=head2 save

=cut

sub save
{
	my ($self, $name, $rows) = @_;

	$rows = [] unless ref $rows eq 'ARRAY';
	return (1) unless @{$rows};
	my @all = @{$rows};
	return _write($name, { version => 1, rows => \@all }, 'log');
}

sub _write
{
	my ($name, $data, $what) = @_;

	return (0, "cannot write a $what: no name given") unless defined($name) && length($name);
	return (1);
}

1;
MODULE
close $fh;

App::Test::Generator::SchemaExtractor->new(input_file => $online_file, output_dir => $schema_dir)->extract_all();

# YAML::XS and not the returned schemas, which hold more than is written
sub written { return YAML::XS::LoadFile(File::Spec->catfile($schema_dir, "$_[0].yml")) }

subtest 'options of a constructor that can go online' => sub {
	my $input = written('new')->{input};
	is_deeply([ sort @{$input->{level}{memberof}} ], [ qw(country county) ], 'a value looked up in a file-level hash is one of its keys');
	is($input->{online_max}{type}, 'integer', 'a validated scalar takes its documented type');
	is($input->{online_max}{min}, 1, 'and its documented bound');
	is($input->{online}{_source}, 'input_spec', 'which is not a check of the type');
	ok($input->{ranks}{_omit}, 'a hashref whose keys cannot be generated is not passed');
	harness_passes('new');

	is_deeply(written('resolve')->{new}, { online => 0 }, 'methods are tested offline');
	my ($options) = written('resolve')->{input}{region};
	ok($options->{named}, 'get_params(undef, \@_) after a shift reads named options');
	is(written('resolve')->{output}{type}, 'hashref', 'a ternary inside a returned hashref does not make it a boolean');
	harness_passes('resolve');
};

subtest 'values that depend on something else are not invented' => sub {
	like(written('column')->{skip}, qr/key of the rows/, 'a column has to be in the rows');
	like(written('point')->{skip}, qr/run time/, 'a pattern with a variable in it');
};

subtest 'a lone reference to a scalar is not an error for Params::Get' => sub {
	ok(written('stamp')->{input}{string}{_dereferenced}, 'recorded');
	harness_passes('stamp');
};

subtest 'an empty value refused only inside an if' => sub {
	my $spec = written('folder')->{input}{model_dir};
	ok($spec->{_may_refuse_empty} && !$spec->{_not_empty}, 'is neither expected to die nor to live');
	for my $dir (undef, '/cache') {
		local $ENV{CALL_FORMS_DIR};
		defined($dir) ? ($ENV{CALL_FORMS_DIR} = $dir) : delete $ENV{CALL_FORMS_DIR};
		harness_passes('folder');
	}
};

subtest 'a link to a class in an Output section is an object' => sub {
	is(written('agent')->{output}{type}, 'object');
};

subtest 'a constructor that opens a table in a directory' => sub {
	my $needs = \&App::Test::Generator::SchemaExtractor::_constructor_needs_live_dependencies;
	my %input = map { $_ => { type => 'string', optional => 0 } } qw(directory table);
	like($needs->({ input => \%input }), qr/table file/, 'cannot be built');
	$input{table}{optional} = 1;
	ok(!defined($needs->({ input => \%input })), 'unless it can do without the table');
};

subtest 'key => value in a returned call is not an assignment' => sub {
	is(written('save')->{output}{type}, 'string', 'nor is \@all in its arguments the result');
	harness_passes('save');
};

done_testing();
