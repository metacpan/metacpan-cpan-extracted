package App::Test::Generator::SchemaExtractor;

use strict;
use warnings;
use autodie qw(:all);

use App::Test::Generator::Model::Method;
use App::Test::Generator::Analyzer::Complexity;
use App::Test::Generator::Analyzer::Return;
use App::Test::Generator::Analyzer::ReturnMeta;
use App::Test::Generator::Analyzer::SideEffect;
use App::Test::Generator::Provenance qw(
	SOURCE_VALIDATOR SOURCE_INPUT_SPEC SOURCE_POD
	SOURCE_CODE SOURCE_SIGNATURE SOURCE_FIELD
);

use Carp qw(carp croak);
use PPI;
use Pod::Simple::Text;
use File::Basename;
use File::Path qw(make_path);
use Params::Get;
use Safe;
use Scalar::Util qw(looks_like_number refaddr reftype);
use YAML::XS;
use IPC::Open3;
use JSON::MaybeXS qw(encode_json decode_json);
use Readonly;
use Symbol qw(gensym);

# --------------------------------------------------
# Confidence score thresholds for input and output analysis
# --------------------------------------------------
Readonly my $CONFIDENCE_HIGH_THRESHOLD   => 60;
Readonly my $CONFIDENCE_MEDIUM_THRESHOLD => 35;
Readonly my $CONFIDENCE_LOW_THRESHOLD    => 15;

# --------------------------------------------------
# Confidence level label strings
# --------------------------------------------------
Readonly my $LEVEL_HIGH     => 'high';
Readonly my $LEVEL_MEDIUM   => 'medium';
Readonly my $LEVEL_LOW      => 'low';
Readonly my $LEVEL_VERY_LOW => 'very_low';
Readonly my $LEVEL_NONE     => 'none';

# --------------------------------------------------
# Analysis limits
# --------------------------------------------------
Readonly my $DEFAULT_MAX_PARAMETERS     => 20;
Readonly my $DEFAULT_CONFIDENCE_THRESH  => 0.5;
Readonly my $POD_WALK_LIMIT             => 200;
Readonly my $SIGNATURE_TIMEOUT_SECS     => 3;
Readonly my $MEMORY_LIMIT_BYTES         => 50_000_000;

# --------------------------------------------------
# Patterns for rejecting dangerous signature expressions
# in _compile_signature_isolated
# --------------------------------------------------
Readonly my $UNSAFE_KEYWORD_RE => qr/\b(?:system|exec|open|fork|require|do|eval|qx)\b/;
Readonly my $UNSAFE_CHAR_RE    => qr/[`{};]/;

# --------------------------------------------------
# Names a routine gives its class or object, which are never arguments
# --------------------------------------------------
Readonly my $INVOCANT_RE => qr/^(?:self|class|pkg|proto|klass)$/i;

Readonly my $NEEDS_SHAPED_HASH => 'needs a hashref in the shape its POD documents; a generated hash has arbitrary keys';

# --------------------------------------------------
# strict_pod levels — integer values stored internally
# but referred to by name everywhere in code
# --------------------------------------------------
Readonly my $STRICT_POD_OFF   => 0;
Readonly my $STRICT_POD_WARN  => 1;
Readonly my $STRICT_POD_FATAL => 2;

# --------------------------------------------------
# Numeric boundary values for test hint generation
# --------------------------------------------------
Readonly my $INT32_MAX => 2_147_483_647;

# --------------------------------------------------
# Boolean return score thresholds
# --------------------------------------------------
Readonly my $BOOLEAN_SCORE_THRESHOLD => 30;

=encoding utf8

=head1 NAME

App::Test::Generator::SchemaExtractor - Extract test schemas from Perl modules

=head1 VERSION

Version 0.57

=cut

our $VERSION = '0.57';

=head1 SYNOPSIS

Pattern 1: write one schema file for each routine of a module.

    use App::Test::Generator::SchemaExtractor;

    my $extractor = App::Test::Generator::SchemaExtractor->new(
        input_file => 'lib/My/Module.pm',
        output_dir => 'schemas',
    );
    my $schemas = $extractor->extract_all();

    print "Wrote schemas/$_.yml\n" for sort keys %{$schemas};

Then make and run a test from one of the files, in the shell:

    fuzz-harness-generator -r schemas/greet.yml

Pattern 2: look at the schemas in memory.  Nothing is written to disk, so
C<output_dir> is not needed.

    my $schemas = App::Test::Generator::SchemaExtractor->new(
        input_file => 'lib/My/Module.pm',
    )->extract_all(no_write => 1);

    for my $name (sort keys %{$schemas}) {
        my $input = $schemas->{$name}{input} || {};
        print "$name takes: ", join(', ', sort keys %{$input}), "\n";
    }

Pattern 3: find places where the documentation and the code disagree.

    my $extractor = App::Test::Generator::SchemaExtractor->new(
        input_file => 'lib/My/Module.pm',
        strict_pod => 'warn',
    );
    my $schemas = $extractor->extract_all(no_write => 1);

    print $extractor->generate_pod_validation_report($schemas), "\n";

Pattern 4: list the schemas that a person should check first.

    for my $name (sort keys %{$schemas}) {
        print "Please check $name\n" if $schemas->{$name}{_low_confidence};
    }

Pattern 5: handle a file that cannot be read, without stopping the program.

    my $schemas = eval {
        App::Test::Generator::SchemaExtractor->new(input_file => $path)
            ->extract_all(no_write => 1);
    };
    warn "Skipping $path: $@" unless $schemas;

=head1 DESCRIPTION

This module reads the source code of a Perl module and works out how each
of its routines should be called: which arguments it takes, what type each
one has, what limits apply, and what comes back.  It writes the answer for
each routine to a small text file, called a I<schema>.
L<App::Test::Generator> reads a schema and writes a test program from it.

Most people do not need to use this module directly.  The command
C<extract-schemas> does the same job from the shell:

    extract-schemas --output-dir schemas lib/My/Module.pm

Your module is read, not run.  There is one exception, which is off unless
you ask for it: see C<allow_signature_exec> in L</new>.

=head2 Words used in this document

=over 4

=item * B<Schema>

A description of one routine: its arguments, its result, and how to call
it.  In memory it is a Perl hash reference.  On disk it is a YAML file.

=item * B<YAML>

A simple text format for lists and C<name: value> pairs.

=item * B<POD>

Plain Old Documentation: the documentation text inside a Perl file, such as
the text you are reading now.

=item * B<Harness>

The test program that L<App::Test::Generator> makes from a schema.

=item * B<Fuzzing>

Testing a routine with a large number of made-up values.

=item * B<Invocant>

The thing on the left of the arrow in C<< $object->method() >>.  Perl
passes it as the first argument, usually called C<$self> or C<$class>.  It is
never listed in a schema.

=item * B<Position>

The place of an argument in the call, counted from 0 and not counting the
invocant.  In C<< $object->move($x, $y) >>, C<$x> has position 0.

=back

=head2 What you need

=over 4

=item * One Perl source file for each object.  To read a whole distribution,
make one object for each C<.pm> file.

=item * A directory for the schema files, unless you use C<no_write>.  It
is created if it does not exist.

=back

You do not need to have the modules that your file uses installed.

=head2 Where the information comes from

For each argument the extractor looks in several places.  When two places
disagree, the one higher in this list wins:

=over 4

=item 1. A C<=head3 Input> or C<=head4 Input> section in the POD.  See
L</Writing POD that gives good schemas>.

=item 2. A call to a validator in the code, such as
L<Params::Validate::Strict>.

=item 3. Other POD text, such as C<=item CE<lt>$nameE<gt> (string, required)> or
C<$name - string>.

=item 4. The code: the routine's signature, C<field> declarations, checks
such as C<croak unless ref($x) eq 'HASH'>, comparisons, patterns and
defaults.

=back

There is one exception.  If the POD text in item 3 says C<string> and the
code clearly shows another type, the type from the code is used.  C<string>
is often only a loose description.

Each argument has a C<_source> that says where it came from: C<input_spec>,
C<validator>, C<pod>, C<code>, C<signature> or C<field>.  It matters for
testing.  Only C<validator> means that the routine was seen to check the
type, so only then does the harness expect a value of the wrong type to
fail.  An argument from a signature that has a type or a default value is
marked C<pod>.

A limit can come from another place than the argument.
C<_constraint_source> then says where each of C<min>, C<max>, C<memberof>,
C<matches>, C<nomatch> and C<notmemberof> came from.

=head2 Writing POD that gives good schemas

The best way to get a correct schema is to state it in the POD, under a
heading that is the name of the routine:

    =head2 greet

        my $text = $obj->greet($name);

    =head4 Input

        {
            name => { type => 'string', min => 1, max => 20, position => 0 },
        }

    =head4 Output

        { type => 'string' }

    =cut

    sub greet {
        my ($self, $name) = @_;
        return "Hello, $name";
    }

Rules for an Input section:

=over 4

=item * Indent the block, as for any code example in POD.  Text and comment
lines may come before it.

=item * An argument is required, unless it has C<< optional => 1 >>.  If
both C<optional> and C<required> are given, C<optional> is used.

=item * An argument with no C<type> is left open: the extractor does not guess
one.

=item * Give C<position> when the routine is called with a plain list of
values.  Leave it out when the routine is called with C<< name => value >>
pairs.

=item * C<type> may be quoted (C<'integer'>) or a L<Params::Validate>
constant (C<SCALAR>).

=item * A nested C<< schema => { ... } >> describes what is inside a hash
reference or an array reference.

=item * C<can> names the methods an object argument must have: one name, or a
list such as C<< can => [ 'selectall_arrayref', 'columns' ] >>.  The harness
then makes an object that has every one of them.  C<can> and C<semantic> are
copied to the schema.

=item * C<memberof> (a list of quoted values, not C<qw()>) and C<matches>
(a string or a C<qr//>, whose modifiers are kept as C<(?i:...)>) are copied
to the schema too.

=item * A formal Input section is the whole list of arguments.  A
parameter described only in prose elsewhere in the POD (an C<=item> in some
other section, for example) is dropped unless the Input section names it.

=back

The outer brackets of an Output section have a meaning:

    { type => 'hashref' }        one value, a hash reference
    [ ... ]                      one value, an array reference
    ( { type => 'hashref' } )    a list of values

C<type> may be a list of types.  Two or more types, not counting C<undef>,
name no single type: the schema then has no output C<type>, the harness
accepts any value, and the output is optional.  One type and C<undef> keeps
that type and makes the output optional:

    { type => [ 'hashref', 'arrayref', 'string', 'undef' ] }   no type, optional
    { type => [ 'integer', 'undef' ] }                        integer, optional

An Output spec may also give C<< optional => 1 >> (the routine may return
C<undef>) and C<isa>.  C<isa> is kept only when the output type is
C<object>: on any other type L<Return::Set> rejects it.

Without a formal spec, a list of parameters can be written as bullets after a
C<Parameters:> (or C<Arguments:>, C<Inputs:>) line:

    Parameters:

    - C<$file>: an existing file (required)
    - count (integer, optional): how many lines to read
    - lat, lon: the position, in degrees

The words in parentheses, then the description, give the type
(C<hashref>, C<arrayref>, C<object>, C<boolean>, C<integer>, C<number>,
C<string>; C<string> when none is named), C<optional> or C<required>, an
existing file or directory, and a value list ("one of C<a>, C<b> or C<c>").
The list does not give positions: those come from the code.

A routine whose POD says "This is a B<class method>", or whose Input section
documents a C<$class> argument, gets C<invocant: class>: the harness calls it
as C<< Module->routine(...) >>.  A routine other than C<new> whose code
unpacks C<$class>, C<$pkg>, C<$proto> or C<$klass> first is a class method
too, unless its Input section is a positional table (C<id : string>) that
leaves the invocant out.

An argument named C<callback>, C<handler>, C<on_>I<something> and the like is
taken to be a code reference, except an C<on_> name containing C<error>
(C<on_error>): that is usually a policy such as C<croak> or C<undef>, and is
typed C<string>.

=head2 Generated Schema Structure

This is the file that the C<greet> example above gives, if its class has a
C<new> that needs no arguments:

    ---
    config:
      close_stdin: 1
      dedup: 1
      test_empty: 1
      test_non_ascii: 0
      test_nuls: 0
      test_security: 0
      test_undef: 0
    function: greet
    input:
      name:
        _constraint_source:
          max: input_spec
          min: input_spec
        _source: input_spec
        max: 20
        min: 1
        optional: 0
        position: 0
        type: string
    module: My::Module
    new: {}
    output:
      type: string

After this the file has comment lines, which say how to run it and how sure
the extractor is.

The main keys are:

=over 4

=item * C<function> and C<module>

The routine and the package it is in.

=item * C<input>

One entry for each argument.  There is no C<input> key when no arguments
were found.

An argument the routine tests with C<-d> gets C<semantic: directory>, and the
harness passes it a temporary directory.

=item * C<output>

What the routine returns.  It is empty (C<{}>) when nothing could be worked
out.

=item * C<new>

Only for a method that needs an object.  A hash gives the arguments to pass
to C<new>; C<{}> means no arguments.  C<~> (YAML for C<undef>) means that
the object cannot be made automatically, so the routine is not fuzzed.

=item * C<skip>

A sentence that says why the routine cannot be fuzzed, for example because it
sends a network request.  The harness reports the sentence and does no tests.

Among the reasons: the routine parses a file named by an argument, calls
C<exit>, builds the path of a data file itself and opens it, or calls
another routine of the same file that is skipped.

=item * C<config>

Switches for the harness.  They are described in L<App::Test::Generator>.
The extractor adds some of them only when needed: for example
C<test_extra_argument: 0> for a routine that cannot accept an extra argument.

=item * C<relationships>

Rules that join two or more arguments.  See L</RELATIONSHIP DETECTION>.

=back

The hash reference in memory has more keys than the file.  The extra ones
start with C<_>, for example C<_analysis> and C<_notes>.  They explain how
the result was reached, and they can change between versions.

=head2 When an object is needed

A method is given a C<new> key, so that the harness can make an object
first.  To fill it in, the extractor reads the class's own C<new>:

=over 4

=item * Each required argument gets a simple value of its type.

=item * An optional object that the harness cannot imitate, such as a cache,
is left out.

=item * If C<new> has a true-or-false option called C<online>, it is turned
off, so that the tests do not send requests to a server.

=item * If C<new> needs something that cannot be made up, such as a database
connection, its schema gets a C<skip> reason and the methods of the class
get C<new: ~>.

=back

Routines that make objects themselves, such as C<create_*> and C<instance>,
are called without one.

=head2 Confidence Scoring

The extractor says how sure it is about the input and about the output.  The
words come from a score:

    high        60 or more
    medium      35 to 59
    low         15 to 34
    very_low    1 to 14
    none        nothing was found

C<< $schema->{_analysis}{overall_confidence} >> is the worse of the two.
See C<confidence_threshold> in L</new> for how to mark weak schemas.

A low level does not mean that the schema is wrong.  It means that a person
should check it.

=head2 Advanced Type Detection

The extractor also recognises some special kinds of value:

=over 4

=item * L<DateTime> and L<Time::Piece> objects, date strings and UNIX
timestamps

=item * File handles, file names and directories

=item * Code references

=item * Values from a fixed list, checked with a pattern such as
C</^(a|b|c)$/>, a hash lookup, C<grep>, or a chain of C<if>/C<elsif>

=back

=head3 Example Advanced Type Schema

For this method:

    sub process_event {
        my ($self, $timestamp, $status, $callback) = @_;
        croak unless $timestamp > 1000000000;
        croak unless $status =~ /^(active|pending|complete)$/;
        croak unless ref($callback) eq 'CODE';
        $callback->($timestamp, $status);
    }

the C<input> part of the file is:

    input:
      callback:
        _note: CODE reference - provide sub { } in tests
        _source: code
        optional: 1
        position: 2
        type: coderef
      status:
        _note: 'Must be one of: active, pending, complete'
        _source: validator
        enum:
        - active
        - pending
        - complete
        matches: ^(active|pending|complete)$
        optional: 0
        position: 1
        type: string
      timestamp:
        _constraint_source:
          min: code
        _note: UNIX timestamp
        _source: code
        max: 2147483647
        min: 0
        optional: 0
        position: 0
        type: integer

This also shows why a person should check the result.  The code needs a
C<$timestamp> above 1000000000, but the schema has the general limits of a
timestamp.  The callback is in fact required, but the schema says that it is
optional.

=head1 RELATIONSHIP DETECTION

Some routines have rules about which arguments may be used together.  The
extractor finds these rules in C<die>, C<croak> and C<confess> statements, and
in two sentences in the routine's POD (prose, or a comment in a formal Input
spec), and writes them under C<relationships>:

    At least one of C<$id> or C<$name> is required.   # required_group
    latlng or lat+lon required                        # alternatives

A name in such a sentence must be one of the routine's parameters, or the
sentence is ignored.  A name may be written as C<< CE<lt>...E<gt> >>.

=head2 Relationship Types

=over 4

=item * B<mutually_exclusive>

Parameters that cannot be used together.

    die if $file && $content;  # Can't specify both

Generated schema:

    relationships:
      - type: mutually_exclusive
        params: [file, content]
        description: Cannot specify both file and content

=item * B<required_group>

At least one parameter from the group must be specified (OR logic).

    die unless $id || $name;  # Must provide one

Generated schema:

    relationships:
      - type: required_group
        params: [id, name]
        logic: or
        description: Must specify either id or name

=item * B<conditional_requirement>

If one parameter is specified, another becomes required (IF-THEN logic).

    die if $async && !$callback;  # async requires callback

Generated schema:

    relationships:
      - type: conditional_requirement
        if: async
        then_required: callback
        description: When async is specified, callback is required

=item * B<dependency>

One parameter depends on another being present.

    die "Port requires host" if $port && !$host;

Generated schema:

    relationships:
      - type: dependency
        param: port
        requires: host
        description: port requires host to be specified

=item * B<value_constraint>

Specific value requirements between parameters.

    die if $ssl && $port != 443;  # ssl requires port 443

Generated schema:

    relationships:
      - type: value_constraint
        if: ssl
        then: port
        operator: ==
        value: 443
        description: When ssl is specified, port must equal 443

=item * B<value_conditional>

Parameter required when another has a specific value.

    die if $mode eq 'secure' && !$key;

Generated schema:

    relationships:
      - type: value_conditional
        if: mode
        equals: secure
        then_required: key
        description: When mode equals 'secure', key is required

=item * B<alternatives>

One of several sets of parameters must be given in full.  It is read only from
the POD (see above), never from the code.

    latlng or lat+lon required

Generated schema:

    relationships:
      - type: alternatives
        params: [[latlng], [lat, lon]]
        description: Either latlng or both lat and lon is required

The harness fills the first set into every ordinary case, checks that a call
with none of the parameters dies, and calls once with each set on its own.

=back

=head2 Example

For a method like:

    sub connect {
        my ($self, $host, $port, $ssl, $file, $content) = @_;

        die if $file && $content;                    # mutually exclusive
        die unless $host || $file;                   # required group
        die "Port requires host" if $port && !$host; # dependency
        die if $ssl && $port != 443;                 # value constraint

        # ... connection logic
    }

The extractor generates:

    relationships:
      - type: mutually_exclusive
        params: [file, content]
        description: Cannot specify both file and content
      - type: required_group
        params: [host, file]
        logic: or
        description: Must specify either host or file
      - type: dependency
        param: port
        requires: host
        description: port requires host to be specified
      - type: value_constraint
        if: ssl
        then: port
        operator: ==
        value: 443
        description: When ssl is specified, port must equal 443
      - type: mutually_exclusive
        params: [port, ssl]
        description: Cannot specify both port and ssl
      - type: conditional_requirement
        if: port
        then_required: host
        description: When port is specified, host is required

The last two are not useful.  The first of them is wrong: C<$port> and C<$ssl>
can be used together, if C<$port> is 443.  The second says the same as the
C<dependency> rule.  Remove such entries from the YAML file by hand.

=head2 Default Value Extraction

An argument with a default value is optional.  Defaults are found in the
code:

    $param = $param || 'default';
    $param //= 'default';
    $param = defined $param ? $param : 'default';
    $param = 'default' unless defined $param;
    $param = $param || $self->{_default} || 'fallback';   # gives 'fallback'
    $param = {} unless $param;

in a signature (C<sub f($param = 5)>), and in the POD:

    Default: 'value'
    Defaults to: 'value'
    Optional, default: 'value'
    $param - string, default 'value'

When nothing else gives the type, the default is used to guess it:

    $options //= {};     hashref
    $items //= [];       arrayref
    sub f($count = 5)    integer, but only in a signature

In the body of a routine, a plain number such as C<$count //= 42> gives
C<string>, because the routine may accept other text as well.

The value is in C<_default> in memory.  It is not written to the YAML file.

=head2 Context-Aware Return Analysis

The extractor reads the C<return> statements of a routine to find out what it
returns.  If the POD has a C<=head4 Output> section, that section is used
instead.  See L</Writing POD that gives good schemas>.

It can add these keys to C<output>:

=over 4

=item * C<_context_aware>, C<_list_context>, C<_scalar_context>

The routine uses C<wantarray>, so it gives different results in list and in
scalar context:

    return wantarray ? @items : scalar(@items);

=item * C<_returns_self>

The method returns its own object, so that calls can be joined together:
C<< $obj->set_width(5)->set_height(3) >>.  C<type> is then C<object> and
C<isa> is the class.

=item * C<_success_indicator>

The routine always returns 1.

=item * C<_void_context>

Every C<return> is empty, so there is no result to test.  C<type> is then
C<void>.

=item * C<_void_context_hint>

The name of the routine suggests that its result is not important: C<setter>
for C<set_*>, C<mutator> for names such as C<add_*> and C<delete_*>, or
C<logger> for names such as C<log> and C<warn>.  It is only a hint, and it
does not change C<type>.

=item * C<_error_return>

What comes back when something is wrong, for example C<undef> or
C<empty_list>.

=item * C<_error_handling> (in memory only)

The details.  The keys are C<undef_on_error> (C<return undef if ...>),
C<implicit_undef> (C<return if ...>), C<empty_list> (C<return ()>) and
C<exception_handling> (the code uses C<eval>).

=item * C<_success_failure_pattern>

The routine returns a value when it works and C<undef> when it does not.

=back

For example, this method:

    sub fetch_user {
        my ($self, $id) = @_;

        return undef unless $id;
        return undef if $id < 0;

        return $self->{users}{$id};
    }

gives, in memory:

    output => {
        type                     => 'string',
        _error_return            => 'undef',
        _success_failure_pattern => 1,
        _error_handling          => {
            type           => 'string',
            undef_on_error => [ '$id', '$id < 0' ],
        },
    }

The C<string> is a guess: the code does not show what is stored under
C<users>.

=head1 MODERN PERL FEATURES

Newer Perl syntax is recognised automatically.  Your file is only read, so it
can use syntax that is newer than the Perl that runs the extractor.

=head2 Subroutine Signatures (Perl 5.20+)

    sub connect($host, $port = 3306, $database = undef) { ... }

C<$host> is required.  C<$port> and C<$database> are optional because they have
defaults.  C<$port> is an integer because its default is one.

A final C<%options> or C<@rest> becomes an optional argument of type C<hash>
or C<array>.

=head2 Type Constraints in Signatures

    sub calculate($x :Int, $y :Num, $name :Str = "result") { ... }

Perl itself does not accept this syntax.  It is for code that uses a module
which adds it.  These names are known:

    :Int      :Integer    integer
    :Num      :Number     number
    :Str      :String     string
    :Bool     :Boolean    boolean
    :ArrayRef :Array      arrayref
    :HashRef  :Hash       hashref
    :ClassName            object, with isa set to the class

=head2 Subroutine Attributes

    sub total :Returns(Int) :method { ... }

Attributes are recorded in C<< $schema->{_attributes} >>, here as
C<< { Returns => 'Int', method => 1 } >>.  They do not change C<output>.
To set the output type, write a C<=head4 Output> section.

=head2 Postfix Dereferencing (Perl 5.20+)

Use of syntax such as C<< $ref->@* >> is recorded in
C<< $schema->{_modern_features}{postfix_dereferencing} >>.  The keys are
C<array_deref>, C<hash_deref>, C<scalar_deref>, C<code_deref>,
C<array_slice> and C<hash_slice>.

=head2 Field Declarations (Perl 5.38+)

    use feature 'class';

    class DatabaseConnection {
        field $host     :param = 'localhost';
        field $username :param(user);
        field $logger   :param :isa(Log::Any);

        method connect($timeout = 5) { ... }
    }

A field marked C<:param> is an argument of the constructor.  It is added to the
C<input> of the methods of the class, with C<_source: field>.
C<:param(user)> gives it another name, C<:isa(Class)> gives it a class, and
a default makes it optional.  Everything known about the fields is in
C<< $schema->{_fields} >>.

=head1 TEST HINTS

A schema in memory can have a C<_yamltest_hints> key.  It holds values that
are worth testing:

=over 4

=item * C<boundary_values>

Numbers close to a limit.  They come from comparisons in the code, and a
few common ones are added.

=item * C<invalid_inputs>

Values that the routine probably refuses.

=item * C<valid_inputs>

Values taken from examples in the POD.

=item * C<equivalence_classes>

Not used yet.  It is always empty.

=back

For example, this routine:

    sub example {
        my ($x) = @_;
        die "negative" if $x < 0;
        return unless defined($x);
        return $x * 2;
    }

gives:

    _yamltest_hints => {
        boundary_values     => [ -1, 0, 1, 2, 100 ],
        invalid_inputs      => [ 'undef', -1 ],
        valid_inputs        => [],
        equivalence_classes => [],
    }

Note that the first invalid input is the word C<undef>, not the Perl value.

=head1 METHODS

=head2 new

Make an extractor for one Perl source file.

    my $extractor = App::Test::Generator::SchemaExtractor->new(
        input_file => 'lib/My/Module.pm',
        output_dir => 'schemas',
    );

=head3 Arguments

Give them as C<< name => value >> pairs or as one hash reference.  A single
string is taken as C<input_file>.

=over 4

=item * C<input_file>

The Perl file to read.  Required.  It must be an existing file, not a
directory.

=item * C<output_dir>

The directory for the schema files.  It is needed only when files are
written, so you can leave it out if you call C<extract_all> with
C<no_write>.

=item * C<verbose>

If true, print progress messages to standard output.  Default: 0.

=item * C<include_private>

If true, also read routines whose names start with C<_>.  Default: 0.
Routines whose names start with C<_new>, C<_init> or C<_build> are always
read.

=item * C<max_parameters>

A safety limit for strange code: how many arguments of one routine are
studied in detail.  The names of further arguments are still listed.
Default: 20.

=item * C<confidence_threshold>

A number from 0 to 1 that decides which schemas are marked with
C<< _low_confidence => 1 >>.  Default: 0.5.  The overall level is compared
with it:

    0                    nothing is marked
    up to 0.25           none
    up to 0.5            none and very_low
    more than 0.5        none, very_low and low

C<medium> and C<high> are never marked.

=item * C<strict_pod>

What to do when the POD and the code disagree.  Default: 0.

    0, off, none             do not compare them
    1, warn, warning         warn, and continue
    2, fatal, die, error     stop at the first disagreement

Upper and lower case are the same.  A routine with no POD is not checked.

=item * C<allow_signature_exec>

If true, the C<signature_for> declarations of L<Type::Params> are B<run>, in a
separate Perl process, to find the argument types.  Default: 0.

This is the only option that runs code from the file you are reading.  There
are checks that refuse dangerous code, but they cannot catch everything.  Use
it only for files that you trust.

If that process fails, prints something that is not JSON, or takes more
than three seconds (it is then stopped), the types come from the POD and the
code instead, as if the option were off.  With C<verbose> a warning says why.
L<BSD::Resource>, if it is installed, limits the memory the process may use;
without it there is no limit.

=back

=head3 Returns

An C<App::Test::Generator::SchemaExtractor> object.

=head3 Side effects

Checks that the file exists.  The file is not read until you call
L</extract_all>.

=head3 EXAMPLE

    my $extractor = App::Test::Generator::SchemaExtractor->new({
        input_file      => 'lib/My/Module.pm',
        include_private => 1,
        strict_pod      => 'fatal',
    });

=head3 MESSAGES

=over 4

=item C<< Usage: Params::Get->... >>

C<new> was called with no arguments.  Give it an C<input_file>.

=item C<App::Test::Generator::SchemaExtractor: input_file required>

Arguments were given, but C<input_file> was not one of them, or was
C<undef>.

=item C<< App::Test::Generator::SchemaExtractor: Input file 'FILE' does not exist >>

There is no plain file with that name.  Check the spelling, and the
directory that your program runs in.

=item C<< App::Test::Generator::SchemaExtractor: Cannot read input file 'FILE': REASON >>

The file may exist, but a directory on the way to it cannot be searched
(REASON is C<Permission denied>).

=item C<< Invalid value for --strict-pod: 'VALUE' (use off|warn|fatal) >>

C<strict_pod> is not one of the values listed above.  An empty string is
also refused.

=back

=head3 API SPECIFICATION

=head4 input

    {
        input_file           => { type => 'string' },
        output_dir           => { type => 'string',  optional => 1 },
        verbose              => { type => 'boolean', optional => 1 },
        include_private      => { type => 'boolean', optional => 1 },
        max_parameters       => { type => 'integer', optional => 1, min => 0 },
        confidence_threshold => { type => 'number',  optional => 1, min => 0, max => 1 },
        strict_pod           => {
            type     => 'string',
            optional => 1,
            memberof => [ '0', '1', '2', 'off', 'none', 'warn', 'warning', 'fatal', 'die', 'error' ],
        },
        allow_signature_exec => { type => 'boolean', optional => 1 },
    }

=head4 output

    {
        type => 'object',
        isa  => 'App::Test::Generator::SchemaExtractor',
    }

=head4 domains

Tested by F<t/domain.t>.

=over 4

=item * C<input_file>: absent or C<undef> croaks with C<input_file required>.
A name that is not a plain file, including C<''> and a directory, croaks with
C<Input file 'FILE' does not exist>.  Names holding non-ASCII bytes are
accepted.

=item * C<strict_pod>: C<undef> is 0, and the aliases listed above are
accepted in any case.  Anything else, including C<''>, surrounding spaces, a
trailing newline, C<3>, C<01> and C<0.0>, croaks with
C<Invalid value for --strict-pod>.

=back

The mathematical description is in L</FORMAL SPECIFICATION>.

=cut

sub new {
	my $class = shift;

	# Handle hash or hashref arguments
	my $params = Params::Get::get_params('input_file', @_) || {};

	croak(__PACKAGE__, ': input_file required') unless defined $params->{input_file};

	my $self = {
		input_file => $params->{input_file},
		# output_dir is optional — only required if _write_schema will be called.
		# Callers using extract_all(no_write => 1) do not need to supply it.
		output_dir => $params->{output_dir},
		verbose	=> $params->{verbose} // 0,
		include_private => $params->{include_private} // 0,	# include _private methods
		confidence_threshold => $params->{confidence_threshold} // $DEFAULT_CONFIDENCE_THRESH,
		max_parameters       => $params->{max_parameters}       // $DEFAULT_MAX_PARAMETERS,	# safety limit
		strict_pod => _validate_strictness_level($params->{strict_pod}),	# Enable strict POD checking
		allow_signature_exec => $params->{allow_signature_exec} // 0,	# opt-in: execute Type::Params signature_for() exprs from the target module
	};

	# Validate input file exists
	local $! = 0;
	unless (-f $self->{input_file}) {
		croak(__PACKAGE__, ": Cannot read input file '$self->{input_file}': $!") if $!{EACCES};
		croak(__PACKAGE__, ": Input file '$self->{input_file}' does not exist");
	}

	return bless $self, $class;
}

=head2 extract_all

Read the file and make a schema for each of its routines.

    my $schemas = $extractor->extract_all();

=head3 Arguments

=over 4

=item * C<no_write>

If true, no files are written.  You still get all the schemas back.
Default: 0.

=back

=head3 Returns

A hash reference.  The keys are the names of the routines and the values are
the schemas.  It is empty (C<{}>) when the file has no routines.  See
L</Generated Schema Structure>.

=head3 Side effects

Reads the file.  Unless C<no_write> is true, creates C<output_dir> if needed
and writes one file called F<ROUTINE.yml> for each routine.  A file that has
the same name is replaced.

=head3 Notes

Routines whose names start with C<_> are left out, unless you gave
C<include_private> to L</new>.  If a name is used twice in the file, only the
first one is read.

The files are written at the end.  If C<strict_pod> is C<fatal> and a
disagreement is found, no file is written.

=head3 EXAMPLE

    my $schemas = $extractor->extract_all(no_write => 1);

    my $name = $schemas->{greet}{input}{name};
    print "name is a $name->{type}\n";
    print "name is required\n" unless $name->{optional};

=head3 MESSAGES

=over 4

=item C<< Failed to parse FILE >>

L<PPI>, the module that reads Perl code, could not understand the file.  One
cause is a routine or variable name with letters that are not ASCII.

=item C<< App::Test::Generator::SchemaExtractor: output_dir must be provided to new() when writing schema files >>

Give C<output_dir> to C<new>, or call C<< extract_all(no_write => 1) >>.

=item C<< mkdir DIR: REASON >>

C<output_dir> does not exist and could not be created (from L<File::Path>).
No schema is written.

=item C<< Can't open 'FILE' for writing: 'REASON' >>

A schema file could not be written in C<output_dir> (from L<autodie>).  The
schemas written before it are kept.

=item C<< Can't write 'FILE': 'REASON' >>

A schema file was opened but could not be written in full (for example a
full disk).  The schemas written before it are kept.

=item C<< [POD STRICT] POD/Code disagreement in method 'NAME': ... >>

The POD and the code do not agree.  It is a warning or an error, depending on
C<strict_pod>.  Correct whichever one is wrong.

=item C<A getset accessor function can have at most one argument>

A method both reads and stores one value of the object, but more than one
argument was found for it.  Check its POD for names that are not arguments.

=item C<Setter can not return data other than $self>

A method stores a value and returns an object of another class.

=item C<Unsafe signature expression -- rejected to prevent code execution>

C<allow_signature_exec> is on, and a C<signature_for> declaration has code
that is not allowed.  Turn the option off for this file.

=item C<Manually set config-E<gt>properties to 1 in FILE>

A warning.  The POD describes an argument as an email address, a URL or a path.
To have such values generated, set C<properties: 1> under C<config> in the
schema file.

=back

=head3 API SPECIFICATION

=head4 input

    {
        no_write => { type => 'boolean', optional => 1 },
    }

=head4 output

    { type => 'hashref' }

The mathematical description is in L</FORMAL SPECIFICATION>.

=cut

sub extract_all {
	my $self = shift;

	# PPI and the analysers evaluate code; keep the caller's $@
	local $@;
	my $params = Params::Get::get_params(undef, @_) || {};

	$self->_log("Parsing $self->{input_file}...");
	$self->_log('Strict POD mode: ' . (qw(off warn fatal))[$self->{strict_pod}]);

	# $! is not meaningful here — PPI does not set errno on failure
	my $document = _ppi_document($self->{input_file})
		or croak "Failed to parse $self->{input_file}";

	# Store document for later use
	$self->{_document} = $document;

	my $package_name = $self->_extract_package_name($document);
	$self->{_package_name} //= $package_name;
	$self->_log("Package: $package_name");

	my $methods = $self->_find_methods($document);
	$self->_log('Found ' . scalar(@$methods) . ' methods (pre-dedup)');

	my %schemas;
	my %delegates;
	my $ctor_body;
	foreach my $method (@{$methods}) {
		$self->_log("\nAnalyzing method: $method->{name}");

		my $schema = $self->_analyze_method($method);
		$schemas{$method->{name}} = $schema;
		$schema->{'module'} = $package_name;
		$ctor_body = $method->{body} if($method->{name} eq 'new');

		my $target = $self->_delegated_method($method->{body});
		$delegates{$method->{name}} = $target if defined($target);
	}

	# Second pass: enrich instance-method schemas with constructor args so the
	# fuzz harness can build $self automatically.  The new() schema (if present)
	# provides type info; we generate one representative value per required param.
	# Enrichable: new: {} (no-arg ctor) or new: {hash} (with args).
	# Unenrichable (coderef/object params): leave new: as the package-name string
	# so _write_schema still emits new: ~ and self-fuzz.t keeps skipping those.
	# An arrayref of live objects can be stood in for when the constructor's
	# POD names the class the elements must be: see _constructor_object_stubs().
	my $object_stubs = {};
	if (exists $schemas{new}) {
		my ($new_method) = grep { $_->{name} eq 'new' } @{$methods};
		$object_stubs = _constructor_object_stubs(
			$schemas{new},
			$new_method ? $new_method->{pod} : undef,
			$ctor_body,
		);
		$self->_log('  STUB: stood in for ' . join(', ', sort keys %{$object_stubs})) if %{$object_stubs};

		if(%{$object_stubs}) {
			my ($stub) = values %{$object_stubs};
			my $new_input = $schemas{new}{input} // {};
			my $join_column = (ref($new_input->{join_column}) eq 'HASH'
				&& ref($new_input->{join_column}{memberof}) eq 'ARRAY')
				? $new_input->{join_column}{memberof}[0] : undef;
			for my $method_name (keys %schemas) {
				next if $method_name eq 'new';
				my $input = $schemas{$method_name}{input} // {};
				my $attached = 0;
				for my $param (keys %{$input}) {
					my $spec = $input->{$param};
					next unless ref($spec) eq 'HASH' && ($spec->{type} // '') eq 'object';
					my $can = $spec->{can};
					my @can = ref($can) eq 'ARRAY' ? @{$can} : (defined($can) ? ($can) : ());
					next unless grep { $_ eq 'columns' } @can;
					next unless grep { $_ eq 'selectall_arrayref' } @can;
					$spec->{_stub} = $stub;
					$attached = 1;
				}
				next unless $attached && defined($join_column);
				my $jc = $input->{join_column};
				next unless ref($jc) eq 'HASH' && ($jc->{type} // '') eq 'string';
				$jc->{memberof} = [ $join_column ];
				$jc->{_constraint_source}{memberof} = 'fixture';
				$jc->{_fixture} = 1;
				$self->_log("  STUB: $method_name accepts the constructor's stand-in");
			}
		}

		my $ctor_args = $self->_ctor_representative_args($schemas{new});
		if (defined $ctor_args) {
			for my $method_name (keys %schemas) {
				next if $method_name eq 'new';
				my $schema = $schemas{$method_name};
				next unless exists $schema->{new} && defined $schema->{new};
				$schema->{new} = $ctor_args;
				$self->_log("  ENRICH: $method_name new: enriched with ctor args");
			}
		}
	}

	# A constructor that insists on a non-empty arrayref of live objects
	# cannot be built from YAML: no generated array is made of blessed
	# instances whose methods it can call.  Database::Join->new is the case
	# that exposed this.  Recording the precondition on new() itself lets
	# callers skip that constructor and, through the block below, gives the
	# instance methods new: ~ as well.
	if($ctor_body && $schemas{new}
	   && (my $reason = _constructor_requires_live_objects($ctor_body, $schemas{new}))) {
		$schemas{new}{skip} = $reason unless %{$object_stubs};
		$self->_log("  UNBUILDABLE: new: $reason") unless %{$object_stubs};
	}

	# An optional object is simply not passed
	if($ctor_body && $schemas{new}) {
		for my $param (_omit_optional_live_objects($schemas{new})) {
			$self->_log("  OMIT: new: optional object '$param' is not passed");
		}
	}

	# A constructor whose input includes an object it will call methods on,
	# with no can/isa saying how to stand one in, cannot be built from YAML
	# either.  Database::BI::Model::Boundary takes a cache and a user agent,
	# Geocode a geocoder and a cache, DataSource a cache and translations:
	# a generated string is not an object, and the constructors rightly
	# refuse one.  The same applies to a data directory they read files
	# from.  Reporting the precondition on new() also makes every instance
	# method new: ~ below, so the fuzzer skips the whole family rather than
	# failing the object construction at every call.
	if($ctor_body && $schemas{new}
	   && (my $reason = _constructor_needs_live_dependencies($schemas{new}))) {
		# A stand-in for the documented object list makes the constructor
		# buildable: the objects it cannot stand in for are optional, so a
		# call that omits them is valid.
		$schemas{new}{skip} //= $reason unless %{$object_stubs};
		$self->_log("  UNBUILDABLE: new: $reason") unless %{$object_stubs};
	}

	# A constructor can refuse to build the package itself: an abstract base
	# class croaks on direct instantiation, and a constructor that croaks over
	# an argument the extractor cannot supply cannot be built either.  Either
	# way no harness can get a $self, so the instance methods are not fuzzable
	# this way: leaving new: as the package name makes _write_schema emit
	# new: ~, which callers report as skipped rather than failed.
	if($ctor_body && $schemas{new} && _constructor_refuses_direct_instantiation($ctor_body, $schemas{new})) {
		# The class itself cannot be constructed, so its new() is expected to
		# die rather than return an object.
		$schemas{new}{output} = { _STATUS => 'DIES' };
		for my $method_name (keys %schemas) {
			next if($method_name eq 'new');
			my $schema = $schemas{$method_name};
			next unless(exists($schema->{new}) && defined($schema->{new}));
			$schema->{new} = $package_name;
			$self->_log("  UNBUILDABLE: $method_name new: ~ ($package_name refuses to be built)");
		}
	}

	# Third pass: contracts the type inference cannot see in the signature.
	# A routine can document behaviour in its body that changes what the
	# harness may assert: an abstract method always dies, a routine returning
	# a list must be called in list context, one that returns nothing has no
	# output to validate, and a parameter checked against a pattern rejects
	# values outside it.  A routine that reads a file it is given cannot be
	# fuzzed with a synthesized value at all.
	foreach my $method (@{$methods}) {
		my $schema = $schemas{$method->{name}};
		next unless($schema && ref($schema->{output}) eq 'HASH');
		# A comment is prose, not code: an example signature written in one
		# must not change how the routine is called.
		my $body = _strip_comments($method->{body} // '', $method->{node});

		# A routine that takes a variadic list or an argument hash receives its
		# documentation as named arguments: a table row's order is not a call
		# order for it.  Database::Join::aggregate forwards @args to get_params,
		# and calling it positionally tested the argument count instead of the
		# documented keys.  Scalar arguments before the slurpy are positional
		# (`my ($password, %opts) = @_`), and the documentation after them
		# describes the named options passed after those arguments, as
		# Database::BI::Password::hash_password does.
		# A plain positional signature has no slurpy and keeps every
		# position: only the arguments left over after a slurpy are named.
		if(my $unpacked = $self->_slurpy_arguments($body)) {
			my @prefix = @{$unpacked->{positional}};

			# Keep the leading scalars positional (by name where the merge
			# found one, by position otherwise) and say that every remaining
			# documented name is a named option after them.
			my %keep = map { $prefix[$_] => $_ } 0 .. $#prefix;
			for my $param (keys %{ $schema->{input} // {} }) {
				my $spec = $schema->{input}{$param};
				my $pos = exists($keep{$param}) ? delete($keep{$param}) : $spec->{position};
				if(defined($pos) && ($pos < @prefix)) {
					$spec->{position} = $pos;
					delete $spec->{named};
				} else {
					delete $spec->{position};
					$spec->{named} = 1 if @prefix;
				}
			}
		}

		my $pod = $method->{pod} // '';
		# A formal Output spec is sometimes written as an arrayref with a
		# trailing '# returned as a list' note: the note says the values come
		# back as a list, not an arrayref.
		my $formal_output = ($pod =~ /=head4\s+Output\b(.*?)(?==head|\z)/si) ? $1 : '';
		my $explicit_list = ($formal_output =~ /#\s*returned\s+as\s+a\s+list\b/i) ? 1 : 0;
		my $body_returns_list = ($body =~ /\breturn\s+(?:@|grep\b|map\b|sort\b|reverse\b|keys\b|values\b|split\b)/);
		if($body =~ /\bcroak\b[^;\n]*must be implemented by subclass/) {
			$schema->{output}{_STATUS} = 'DIES';
		} elsif($explicit_list || ($body_returns_list && ($pod =~ /\b(?:a\s+)?list\s+of\b|\breturns?\s+(?:a\s+)?list\b/i))) {
			# Called in scalar context a list return yields its count, so the
			# harness has to capture the list.  Only when the POD says the
			# routine returns a list, not an arrayref.
			$schema->{output}{type} = 'array';
		} elsif(($body =~ /\breturn\s*;/) && ($body !~ /\breturn\s+[^\s;]/)) {
			# The routine returns nothing: say so, rather than omitting the
			# type.  'void' is the documented way to describe that (see
			# _detect_void_context), and the harness validates no return
			# value for it.
			$schema->{output}{type} = 'void';
		} elsif($body =~ /\breturn\s+\\?[A-Z]\w*(?:::\w+)+(?:->)?\w*\s*\(/) {
			# Delegated to another package: its result type is not visible here.
			delete $schema->{output}{type};
		}

		# A routine that only croaks is unsupported by design: every call is
		# an error, so the harness expects a death for each one.  Database::Join
			# documents query(), group_by() and execute() that way.
		if(_always_croaks($body)) {
			$schema->{output} = { _STATUS => 'DIES' };
		}

		# A routine that hands a database handle back to its caller, or leaves
		# it on the object's SQLite cache for the next call, holds a
		# descriptor on purpose, so the check that nothing leaked does not
		# apply (the harness reads config 'check_fds').
		if(_keeps_database_handle($body, $method->{pod} // '')) {
			$schema->{_analysis}{side_effects}{keeps_fd} = 1;
		}

		if(my $skip = _requires_input_file($body, $schema->{input})) {
			$schema->{skip} = $skip;
		}
		if($body =~ /(?<![\w:>])(?:CORE::)?exit(?:\s*\(|\s+\d|\s*;|\s*\z)/) {
			$schema->{skip} //= 'exits the process, which a fuzzer cannot capture';
		}
		if(_requires_computed_file($body)) {
			$schema->{skip} //= 'needs an existing data file whose path it computes';
		}
		# A command-line lookup over generated input cannot guarantee that the
		# geocoder finds a row, and croaks when it does not.
		if(($method->{name} eq 'run')
		   && ($body =~ /my\s+\@\w+\s*=\s*[^;]*->geocode\s*\(/s)
		   && ($body =~ /(?:[A-Za-z_]\w*::)*(?:croak|die|confess)\b[^;]*unless\s+\@\w+/s)) {
			$schema->{skip} //= 'looks up a location that generated data does not guarantee and croaks if nothing is found';
		}
		for my $param_name (sort keys %{$schema->{input} // {}}) {
			my $spec = $schema->{input}{$param_name};
			next unless(ref($spec) eq 'HASH');
			my $q = quotemeta($param_name);
			my $access = qr/(?:\$$q\b|\$\w+\s*(?:->)?\s*\{\s*['"]?$q['"]?\s*\})/;
			if($body =~ /-d\s+$access/) {
				$spec->{semantic} = 'directory';
				$spec->{type} //= 'string';
			}
		}

		# A hashref whose POD gives the whole value a shape it must have
		# ("hashref of { country code => place rank }", "the existing model
		# store") is a precondition, not just a type: a generated hash has
		# arbitrary keys, so check_ranks rejects the invented country code
		# and the model-store routines are handed a string where their
		# documented store has a hash.  A hashref option that merely
		# describes what some entries mean (resolve_values' cache) is not
		# this: arbitrary keys are legal there, so it is still fuzzed.
		if(($method->{pod} // '') =~ /(?:HASHREF|hashref)\s+of\s*\{|(?:HASHREF|hashref)[^\n]*\bmodel store\b/i) {
			$schema->{skip} //= $NEEDS_SHAPED_HASH;
		}

		# lookup_point's key has a number of decimals held in a constant, and
		# resolve_column's column must be a key of the rows passed with it
		for my $name (sort keys %{$schema->{input} // {}}) {
			if(grep { !$_->[1] && ($_->[0] =~ m{\$\Q$name\E\s*=~\s*/([^/\n]+)/}) && !_pattern_is_self_contained($1) } $self->_guard_conditions($body)) {
				$schema->{skip} //= "'$name' must match a pattern that is only known at run time";
			} elsif(($body =~ /\$(\w+)\s*=\s*1\s+if\s*\(?\s*exists\s*\(?\s*\$\w+\s*->\s*\{\s*\$\Q$name\E\s*\}/)
			   && ($body =~ /\b(?:croak|die|confess)\b[^;]*!\s*\$\Q$1\E\b/)) {
				$schema->{skip} //= "'$name' must be a key of the rows passed with it";
			}
		}

		# Settings that name a database, a user and a password describe a
		# live server, not a value a fixture can carry: there is no database
		# here to connect to, and the routine croaks when it cannot.
		# DataSource::mariadb_tables documents exactly that settings hash.
		if(($method->{pod} // '') =~ /HASHREF[^\n]*\{[^}]*\bdatabase\b[^}]*\b(?:username|password)\b/i) {
			$schema->{skip} //= 'needs a live database connection, which a fuzzer cannot provide';
		}

		# The harness closes STDIN, and the prompt would corrupt its output
		if($body =~ /=\s*<STDIN>/) {
			$schema->{skip} //= 'reads an answer typed at STDIN, which a fuzzer cannot provide';
		}

		# A method that reads required keys out of a constructor hashref cannot
		# be given a working object: the harness has no schema to put there.
		if(ref($schema->{new}) eq 'HASH' && %{$schema->{new}}) {
			foreach my $param (keys %{$schema->{new}}) {
				my $p = quotemeta($param);
				# Read directly, or through a local copy of the hashref.
				my $reads_keys = ($body =~ /\$self->\{\s*['"]?$p['"]?\s*\}->\{/)
					|| ($body =~ /my\s+\$(\w+)\s*=\s*\$self->\{\s*['"]?$p['"]?\s*\}/ && $body =~ /\$$1->\{/);
				next unless($reads_keys && ($body =~ /\bcroak\b/));
				$schema->{new} = $self->{_package_name} if($self->{_package_name});
				last;
			}
		}

		_next_parameter: foreach my $param_name (keys %{$schema->{input} // {}}) {
			my $spec = $schema->{input}{$param_name};
			next unless(ref($spec) eq 'HASH');
			my $p = quotemeta($param_name);

			if($body =~ /ref\(\s*\$args\{\s*['"]?$p['"]?\s*\}\s*\)\s*(?:ne|eq)\s*['"]CODE['"]/
				|| $body =~ /\$args\{\s*['"]?$p['"]?\s*\}\s*->\s*\(/) {
				$spec->{type} = 'coderef';
				next _next_parameter;
			}

			# The value is checked against a file-level constant set: the module
			# member list is the documented domain, e.g. add_evidence's category.
			if($body =~ /my\s+\$(\w+)\s*=\s*\$args\{\s*['"]?$p['"]?\s*\}/) {
				my $var = $1;
				if($body =~ /[\$%](\w+)\s*\{\s*\$$var\s*\}/) {
					my $const = $1;
					my $source = $self->{_document} ? $self->{_document}->serialize : '';
					if($source =~ /%$const\s*(?:=|=>)\s*.*?qw\s*[\(\{\[]([^\)\}\]]+)[\)\}\]]/s) {
						my @values = split(' ', $1);
						$spec->{memberof} = \@values if(@values);
					}
				}
			}

			# A routine that accepts a value by matching it against patterns and
			# croaks when none of them match is a validator for that parameter:
			# the union of the patterns is the accepted domain, so a value
			# outside it is expected to die.  parse_zone's UTC, local and
			# offset alternatives are three such patterns.
			my @accepted;
			my @partial;
			my @subjects = (
				qr/\$$p\b/,
				qr/\$args\{\s*['"]?$p['"]?\s*\}/,
			);
			foreach my $subject (@subjects) {
				while($body =~ /$subject\s*=~\s*\/([^\/\n]+)\/([a-z]*)/g) {
					my ($pattern, $flags) = ($1, $2);
					my $at = $-[0];
					my $from = rindex($body, ';', $at);
					$from = 0 if($from < 0);
					my $prefix = substr($body, $from, $at - $from);
					# Only a pattern that guards a returned value (or a croak
					# unless it matches) says the value is accepted.  A test
					# used for anything else, such as deciding whether to append
					# a word, describes no domain.  `return X unless match`
					# returns for every value that does NOT match, so there the
					# pattern names a rejection, not an accepted domain.
					my $accepts = $prefix =~ /\breturn\b[^;]*\bunless\b/
						? 0
						: ($prefix =~ /\breturn\b/ || $prefix =~ /\b(?:croak|die|confess)\b[^;]*\bunless\b/);
					if(!$accepts && ($prefix =~ /\bif\s*\([^;{}]*$/)) {
						# A block opened by an if whose condition is the match,
						# e.g. `if (my ($s, $h) = $spec =~ /.../) { return ... }`.
						my $brace = index($body, '{', $+[0]);
						if($brace >= 0) {
							my $close = index($body, "\n\t}", $brace);
							my $block = substr($body, $brace,
								(($close >= 0) ? $close - $brace : 400));
							$accepts = ($block =~ /\breturn\b/) ? 1 : 0;
							# parse_zone's offset block still croaks on +99:00,
							# so a value matching that pattern may yet die and
							# cannot be generated as valid.
							$accepts = 'partial' if($accepts && $block =~ /\b(?:croak|die|confess)\b/);
						}
					}
					next unless($accepts);
					if($accepts eq 'partial') {
						push @partial, $pattern;
						next;
					}
					# A pattern in a croak's own condition names a rejected
					# value, not an accepted one.
					next if($prefix =~ /\b(?:croak|die|confess)\b[^;]*\bif\b/);
					if(!_pattern_is_self_contained($pattern)) {
						$self->_log("  CODE: $param_name matches '$pattern', which depends on run-time variables; not recorded");
						next;
					}
					$pattern = "(?i:$pattern)" if($flags =~ /i/);
					push @accepted, $pattern;
				}
			}

			my $croaks_about_param = 0;
			foreach my $subject (@subjects) {
				next unless($body =~ /\b(?:croak|die|confess)\b[^;]*$subject/s);
				$croaks_about_param = 1;
				last;
			}

			# Only a match that is the croak's own condition guards the value:
			# compile_pattern's `while ($pattern =~ /.../g)` scans for group
			# names after the checks and accepts anything.
			my $pattern;
			_next_subject: foreach my $subject (@subjects) {
				while($body =~ /$subject\s*=~\s*\/([^\/\n]+)\/([a-z]*)/g) {
					my ($candidate, $flags, $at) = ($1, $2, $-[0]);
					my $from = 0;
					for my $separator (';', '{', '}') {
						my $i = rindex($body, $separator, $at);
						$from = $i if($i > $from);
					}
					next unless(substr($body, $from, $at - $from) =~ /\b(?:croak|die|confess)\b[^;]*\bunless\s*\(?\s*\z/);
					$pattern = ($flags =~ /i/) ? "(?i:$candidate)" : $candidate;
					last _next_subject;
				}
			}
			$self->_log("  CODE: $param_name is checked further after matching '$_'; not recorded") for @partial;
			if(@accepted && $croaks_about_param) {
				my %seen;
				@accepted = grep { !$seen{$_}++ } @accepted;
				$spec->{matches} = (@accepted == 1)
					? $accepted[0]
					: join('|', map { "(?:$_)" } @accepted);
				$spec->{_source} = SOURCE_VALIDATOR;
			} elsif(!@partial && defined($pattern) && _pattern_is_self_contained($pattern)
				&& ($body =~ /\bcroak\b[^;\n]*(?:not a valid|invalid)/i)) {
				$spec->{matches} = $pattern;
				$spec->{_source} = SOURCE_VALIDATOR;
			}

			# An arrayref whose elements are each checked against a regex in
			# a loop has that pattern for its element schema.  Blacklist->new
			# reads a list of two-letter country codes this way.
			if(($spec->{type} // '') eq 'arrayref' && !$spec->{schema}
			   && $body =~ /\bfor(?:each)?\s+my\s+\$(\w+)\s*\([^)]*\@\{\s*\$\w+\s*(?:->\s*\{\s*['"]?\Q$param_name\E['"]?\s*\})?\s*\}\s*\)/) {
				my $element = $1;
				my $element_pattern;
				if($body =~ /\b(?:croak|die|confess)\b[^;]*\$$element\s*!~\s*\/([^\/\n]+)\//) {
					$element_pattern = $1;
				} elsif($body =~ /\b(?:croak|die|confess)\b[^;]*\$$element\s*!~\s*\$(\w+)/) {
					$element_pattern = $self->_module_regex_constants()->{$1};
				}
				if(defined($element_pattern) && _pattern_is_self_contained($element_pattern)) {
					$spec->{schema} = { type => 'string', matches => $element_pattern };
					$self->_log("  CODE: $param_name elements match '$element_pattern'");
				}
			}
		}

		# A nested key checked against a module-level hash constant, such as
		# exists $OPS{$op}, takes the constant's keys as its domain.
		for my $param_name (keys %{ $schema->{input} // {} }) {
			my $spec = $schema->{input}{$param_name};
			next unless(ref($spec) eq 'HASH') && ref($spec->{schema}) eq 'HASH';
			for my $key (keys %{$spec->{schema}}) {
				my $element = $spec->{schema}{$key};
				next unless ref($element) eq 'HASH';
				next if(ref($element->{memberof}) eq 'ARRAY' && @{$element->{memberof}});
				# Only a check counts: $seen{$op}++ says nothing about $op.
				for my $hash ($body =~ /(?:\bexists\s*\(?|\bunless\s*\(?|!)\s*\$([A-Za-z_]\w*)\s*\{\s*\$\Q$key\E\s*\}/g) {
					my $values = $self->_module_hash_keys($hash) or next;
					$element->{memberof} = $values;
					last;
				}
			}
		}
	}

	# An optional hashref that new() hands to a routine skipped above because
	# a generated hash has the wrong keys is not passed to new() either.
	if($ctor_body && $schemas{new}) {
		my $input = $schemas{new}{input} // {};
		for my $param (grep { ($input->{$_}{type} // '') eq 'hashref' && $input->{$_}{optional} } sort keys %{$input}) {
			next unless($ctor_body =~ /->\s*(\w+)\s*\(\s*\$\w+\s*(?:->)?\s*\{\s*['"]?\Q$param\E['"]?\s*\}/);
			$input->{$param}{_omit} = 1 if($schemas{$1} && (($schemas{$1}{skip} // '') eq $NEEDS_SHAPED_HASH));
		}
	}

	# A method that calls a sibling which cannot be fuzzed cannot be fuzzed
	# either: table->columns, fetch and fetch_as_hash all call load_data.
	my $changed = 1;
	while($changed) {
		$changed = 0;
		for my $method (@{$methods}) {
			my $name = $method->{name};
			my $schema = $schemas{$name};
			next unless($schema && !$schema->{skip});
			my $body = _strip_comments($method->{body} // '', $method->{node});
			while($body =~ /\$self\s*->\s*(\w+)\s*\(/g) {
				my $called = $1;
				next if($called eq $name);
				my $other = $schemas{$called};
				next unless($other && $other->{skip});
				$schema->{skip} = "calls $called(), which is skipped: $other->{skip}";
				$changed = 1;
				$self->_log("  SKIP: $name calls skipped method $called");
				last;
			}
		}
	}

	# Fuzzing would send thousands of requests to somebody's server, and the
	# result would depend on its replies.
	for my $method_name (_network_methods($document)) {
		next if($method_name eq 'new');
		$schemas{$method_name}{skip} //= 'makes a network request, which a fuzzer must not send' if($schemas{$method_name});
	}

	# A constructor that parses a file it is given cannot be built by the
	# harness either, so its instance methods get new: ~ like any other
	# unbuildable class.
	if($schemas{new} && $schemas{new}{skip}) {
		for my $method_name (keys %schemas) {
			next if($method_name eq 'new');
			my $schema = $schemas{$method_name};
			next unless(exists($schema->{new}) && defined($schema->{new}));
			$schema->{new} = $package_name;
			$self->_log("  UNBUILDABLE: $method_name new: ~ ($package_name constructor is not auto-buildable)");
		}
	}

	# A routine whose whole body is `return $self->other(\@_)` has
	# exactly other()'s input contract. CGI::Info::get_cookie is such a
	# forwarder, and without this it looked like it took no parameters at all,
	# so the harness called it with none and died on the required cookie_name.
	for my $method_name (sort keys %delegates) {
		my $target = $delegates{$method_name};
		next if $method_name eq $target;
		my $target_schema = $schemas{$target};
		next unless $target_schema;

		my $schema = $schemas{$method_name};
		next unless $schema;

		# The forwarded call's result is this routine's result, so the
		# documented output type is the target's too (selectall_hashref is a
		# deprecated alias of selectall_arrayref), whether or not the target
		# takes arguments.
		if(ref($target_schema->{output}) eq 'HASH' && %{$target_schema->{output}}) {
			$schema->{output} = { %{$target_schema->{output}} };
		}

		next unless ref($target_schema->{input}) eq 'HASH'
			&& scalar(keys %{$target_schema->{input}});
		next if ref($schema->{input}) eq 'HASH' && scalar(keys %{$schema->{input}});

		$schema->{input} = {
			map { $_ => { %{$target_schema->{input}{$_}} } } sort keys %{$target_schema->{input}}
		};
		$schema->{_confidence}{input} = {
			'level' => 'medium',
			'factors' => [ "Forwarded to $target()" ]
		};
		push @{$schema->{_notes}}, "input inherited from $target(), which this routine forwards \@_ to";
		$self->_log("  DELEGATE: $method_name input inherited from $target");
	}

	# A multi-package file is analysed as its primary package, but it is not
	# fuzzed: the helper package's routines are deliberately excluded, and
	# the primary package's routines may not be fuzzable without it.  Mark
	# them skipped rather than letting the harness fail on every routine.
	if($self->{_multiple_packages}) {
		for my $method_name (keys %schemas) {
			$schemas{$method_name}{skip} //=
				"multi-package file; only the primary package $package_name is extracted";
		}
	}

	unless ($params->{no_write}) {
		for my $method_name (keys %schemas) {
			$self->_write_schema($method_name, $schemas{$method_name});
		}
	}

	return \%schemas;
}

# --------------------------------------------------
# _delegated_method
#
# Purpose:    Detect a routine whose whole body
#             forwards its arguments to another
#             method of the same object.
#
# Entry:      $code - the subroutine's source text.
#
# Exit:       Returns the name of the method it
#             forwards to, or undef when the routine
#             does anything else.
#
# Side effects: None.
#
# Notes:      Only the bare `return $self->other(\@_)`
#             shape counts. Such a forwarder has
#             exactly the target's input contract,
#             which extract_all() copies so that the
#             harness passes the right arguments
#             (CGI::Info::get_cookie -> cookie).
# --------------------------------------------------
sub _delegated_method {
	my ($self, $code) = @_;

	return unless defined($code);

	(my $body = $code) =~ s/\A\s*sub\s+\w+\s*//;
	$body =~ s/\s+/ /g;

	# A deprecated alias warns first, then forwards; the warning does not
	# change what the routine returns (Database::Join::selectall_hashref).
	return $body =~ /\A\{ (?:my \$self = shift; )?(?:carp\s+(?:'[^']*'|"[^"]*")\s*; )?return \$self->(\w+)\(\s*\\?\@_\s*\); \}\z/ ? $1 : undef;
}

# --------------------------------------------------
# _extract_package_name
#
# Purpose:    Extract the Perl package name from a
#             PPI document, or from the cached value
#             stored at construction time.
#
# Entry:      $document - a PPI::Document, or undef
#                         to use $self->{_document}.
#
# Exit:       Returns the package namespace string,
#             or an empty string if no package
#             statement is found.
#
# Side effects: Stores the package name in
#               $self->{_package_name} if not already
#               set.
#
# Notes:      A file may declare more than one package (a
#             main class plus a small error class).  The
#             first package is the primary one; routines
#             owned by later packages are ignored rather
#             than aborting the extraction.
# --------------------------------------------------
sub _extract_package_name {
	my ($self, $document) = @_;

	if(!defined($document)) {
		$document = $self->{_document};
	}
	my $pkgs = _package_statements($document);
	return '' unless(@$pkgs);
	$self->{_package_name} //= $pkgs->[0]->namespace();
	if(@$pkgs > 1) {
		$self->{_multiple_packages} = 1;
		$self->_log("  Multiple packages; analyzing " . $pkgs->[0]->namespace() . " only");
	}
	return $pkgs->[0]->namespace();
}

# PPI with Perl-Critic/PPI#346 parses perl's class feature: a
# class is a PPI::Statement::Package, a method a PPI::Statement::Sub.  Older
# PPI sees neither, and class/method/field is handled by the regex scan in
# _find_methods.  Leave classes out of the package list so both PPIs give
# the same schemas: otherwise a package plus a class counts as a
# multi-package file and every routine is skipped.
sub _package_statements {
	my $document = $_[0];

	my $pkgs = $document->find('PPI::Statement::Package') || [];
	return [ grep { !_starts_with_word($_, 'class') } @$pkgs ];
}

sub _is_class_method {
	my $sub = $_[0];

	return _starts_with_word($sub, 'method')
		|| (_starts_with_word($sub, 'my') && do {
			my $second = $sub->schild(1);
			$second && $second->isa('PPI::Token::Word') && $second->content eq 'method';
		});
}

sub _starts_with_word {
	my ($stmt, $word) = @_;

	my $first = $stmt->schild(0);
	return $first && $first->isa('PPI::Token::Word') && $first->content eq $word;
}

# True when a node belongs to the primary (first) package of the document.
# PPI nodes carry a location, so each routine belongs to the last package
# declaration at or before its line.  A single-package file trivially passes.
sub _in_primary_package {
	my ($self, $node, $pkgs) = @_;

	return 1 unless($pkgs && @$pkgs > 1);

	my $loc = eval { $node->location };
	return 1 unless(ref($loc) eq 'ARRAY');

	my $owner = $pkgs->[0];
	for my $pkg (@$pkgs) {
		my $pkg_loc = eval { $pkg->location };
		next unless(ref($pkg_loc) eq 'ARRAY');
		last if($pkg_loc->[0] > $loc->[0]);
		$owner = $pkg;
	}

	my $primary = $self->{_package_name} // $pkgs->[0]->namespace();
	return $owner->namespace() eq $primary;
}

# --------------------------------------------------
# _find_methods
#
# Purpose:    Locate all subroutine and method
#             declarations in a PPI document,
#             including Moose-style method modifiers
#             and Perl 5.38 class/method syntax.
#
# Entry:      $document - a PPI::Document.
#
# Exit:       Returns an arrayref of method hashrefs,
#             each containing: name, node, body, pod,
#             type, and optionally modifier, class,
#             and fields keys.
#             Private methods (names beginning with
#             _) are excluded unless include_private
#             was set in new(), except for _new,
#             _init, and _build which are always
#             included.
#
# Side effects: Logs progress and warnings to stdout
#               when verbose is set.
#
# Notes:      Duplicate method names are silently
#             deduplicated — the second occurrence
#             is dropped with a verbose warning.
#             Class/method detection is regex-based
#             and may misbehave on complex code.
# --------------------------------------------------
sub _find_methods {
	my ($self, $document) = @_;

	my $subs = $document->find('PPI::Statement::Sub') || [];
	my $pkgs = _package_statements($document);
	# Only fetch statements that begin with a Moose modifier keyword —
	# fetching ALL PPI::Statement nodes on a large file returns thousands
	# of nodes and then discards nearly all of them in the loop below.
	my $sub_decls = $document->find(sub {
		$_[1]->isa('PPI::Statement')
		&& $_[1]->content =~ /^\s*(?:before|after|around)\b/
	}) || [];

	my @methods;
	foreach my $sub (@$subs) {
		my $name = $sub->name();

		next unless defined $name;	# Skip anonymous routines
		# The class scan below finds methods, with their class's fields
		next if _is_class_method($sub);
		# A file may define helper packages after the main one; their subs
		# are not part of the module under test.
		next unless $self->_in_primary_package($sub, $pkgs);
		next if $name =~ /^(BEGIN|END|DESTROY|AUTOLOAD|CHECK|INIT|UNITCHECK)$/;
		next if $name =~ /::/;		# cross-package sub (e.g. sub DB::DB { })

		# Skip private methods unless explicitly included, or they're special
		if ($name =~ /^_/ && $name !~ /^_(new|init|build)/) {
			next unless $self->{include_private};
		}

		# Get the POD before this sub
		my $pod = $self->_extract_pod_before($sub);

		push @methods, {
			name => $name,
			node => $sub,
			body => $sub->content(),
			pod => $pod,
			type => 'sub',
		};
	}

	# Look for class { method } syntax (Perl 5.38+).  The regex scans the
	# whole document, so it is only safe when there is a single package.
	my $content = $document->content();
	if (@$pkgs <= 1 && $content =~ /\bclass\b/) {
		$self->_log('  Detecting class/method syntax...');
		# Strip POD blocks and line comments before the regex scan so that
		# patterns like  class Name {  inside documentation examples or
		# the comment  # find "class Name {" blocks  don't produce
		# spurious method names (e.g. the keyword 'if').
		(my $code_only = $content) =~ s/^=\w[^\n]*.*?^=cut[^\n]*\n//gms;
		$code_only =~ s/\s*#[^\n]*//g;
		$self->_extract_class_methods($code_only, \@methods);
	}

	# Process method modifiers (Moose)
	foreach my $decl (@$sub_decls) {
		next unless $self->_in_primary_package($decl, $pkgs);
		my $content = $decl->content;
		if ($content =~ /^\s*(before|after|around)\s+['"]?(\w+)['"]?\b/) {
			my ($modifier, $method_name) = ($1, $2);
			my $full_name = "${modifier}_$method_name";

			# Look for the actual sub definition that follows
			my $next_sib = $decl->next_sibling;
			while ($next_sib && !$next_sib->isa('PPI::Statement::Sub')) {
				$next_sib = $next_sib->next_sibling;
			}

			if ($next_sib && $next_sib->isa('PPI::Statement::Sub')) {
				my $pod = $self->_extract_pod_before($decl); # POD might be before modifier
				push @methods, {
					name => $full_name,
					node => $next_sib,
					body => $next_sib->content,
					pod => $pod,
					type => 'modifier',
					original_method => $method_name,
					modifier => $modifier,
				};
				$self->_log("  Found method modifier: $full_name");
			}
		}
	}

	# Prevent silent duplicate method overwrites
	my %seen;
	@methods = grep {
		my $n = $_->{name};
		if ($seen{$n}++) {
			$self->_log("  WARNING: duplicate method '$n' ignored");
			0;
		} else {
			1;
		}
	} @methods;

	return \@methods;
}

# --------------------------------------------------
# _extract_class_methods
#
# Purpose:    Extract method declarations from
#             Perl 5.38 class { method {} } syntax
#             by regex-based scanning of the class
#             body content.
#
# Entry:      $content - full document source string.
#             $methods - arrayref to push discovered
#                        method hashrefs onto
#                        (modified in place).
#
# Exit:       Returns nothing. Appends to $methods.
#
# Side effects: Logs class and method discoveries
#               to stdout when verbose is set.
#
# Notes:      This is experimental — regex-based
#             class body parsing may misbehave on
#             complex or nested class declarations.
#             Class body boundaries are tracked by
#             simple brace counting, which will
#             fail on unbalanced braces in strings
#             or heredocs.
# --------------------------------------------------
sub _extract_class_methods {
	my ($self, $content, $methods) = @_;

	# EXPERIMENTAL: regex-based parsing, may misbehave on complex code

	# Simple pattern: find "class Name {" blocks
	# This won't handle all edge cases but will work for simple classes
	while ($content =~ /class\s+(\w+)\s*\{/g) {
		my $class_name = $1;
		my $start_pos = pos($content);

		# Find the matching closing brace. $start_pos is just after the
		# opening '{' consumed by the regex above, so back up one
		# character to hand the brace itself to extract_bracketed.
		# Pass a copy, never substr($content, ...) itself: extract_bracketed
		# chops the match off the front of its argument, and doing that to a
		# substr lvalue aborts perl 5.43.8 to 5.45.4 (Perl/perl5#24933).
		require Text::Balanced;
		my $rest = substr($content, $start_pos - 1);
		my $extracted = Text::Balanced::extract_bracketed($rest, '{}');

		next unless defined $extracted;	# unbalanced braces, skip class

		pos($content) = $start_pos - 1 + length($extracted);

		my $class_body = substr($extracted, 1, length($extracted) - 2);

		$self->_log("  Found class $class_name");

		# Extract field declarations from class
		my $fields = $self->_extract_field_declarations($class_body);

		# Find methods in the class body
		while ($class_body =~ /method\s+(\w+)\s*(\([^)]*\))?\s*\{/g) {
			my ($method_name, $sig_with_parens) = ($1, $2 || '()');

			# Skip private unless configured
			if ($method_name =~ /^_/ && $method_name !~ /^_(new|init|build)/) {
				next unless $self->{include_private};
			}

			# Reconstruct as sub for analysis
			my $signature = $sig_with_parens;
			$signature =~ s/^\(//;
			$signature =~ s/\)$//;

			# Build a fake sub declaration
			my $fake_sub = "sub $method_name($signature) { }";

			push @$methods, {
				name => $method_name,
				node => undef,
				body => $fake_sub,	# Just the signature for now
				is_stub => 1,
				pod => '',
				type => 'method',
				class => $class_name,
				fields => $fields,
			};

			$self->_log("  Found method $method_name in class $class_name");
		}
	}
}

# --------------------------------------------------
# _extract_pod_before
#
# Purpose:    Collect the POD documentation that
#             appears immediately before a
#             subroutine in the PPI document, by
#             walking backwards through siblings.
#
# Entry:      $sub - a PPI node (typically a
#                    PPI::Statement::Sub).
#
# Exit:       Returns a string containing all POD
#             content found before the sub, with
#             inline parameter comments converted
#             to =item format. Returns an empty
#             string if no POD is found.
#
# Side effects: None.
#
# Notes:      Stops walking backwards on the first
#             non-POD, non-whitespace, non-separator,
#             non-include node encountered.
#             Walking is capped at $POD_WALK_LIMIT
#             steps to prevent runaway processing
#             on pathological documents.
# --------------------------------------------------
sub _extract_pod_before {
	my ($self, $sub) = @_;

	my $name = eval { $sub->can('name') ? $sub->name : undef };
	my $pod = '';
	my $current = $sub->previous_sibling();
	my $skipped_declaration = 0;
	my $steps = 0;

	# Walk backwards collecting POD.
	# Stop after the first pod token so that a =cut before =head1 METHODS
	# prevents class-level POD from being mistaken for method-specific POD.
	while($current && $steps++ < $POD_WALK_LIMIT) {
		if ($current->isa('PPI::Token::Pod')) {
			my $content = $current->content();
			# A file-scoped declaration may sit between a routine's POD and
			# its sub (Mutation::Feedback declares a regex constant there).
			# Accept such a POD block only when it documents this routine.
			if(!$skipped_declaration
			   || (defined($name) && $content =~ /^=head[1-6]\s+\Q$name\E\b/m)) {
				$pod = $content . $pod;
			}
			last;	# Only take the immediately adjacent pod block
		} elsif ($current->isa('PPI::Token::Comment')) {
			# Include comments that might contain parameter info
			my $comment = $current->content();
			if ($comment =~ /#\s*(?:param|arg|input)\s+\$(\w+)\s*:\s*(.+)/i) {
				$pod .= "=item \$$1\n$2\n\n";
			}
		} elsif ($current->isa('PPI::Token::Whitespace') ||
			 $current->isa('PPI::Token::Separator')) {
			# Skip whitespace and separators
		} elsif ($current->isa('PPI::Statement::Include')) {
			# allow 'use strict', 'use warnings' between POD and sub
		} elsif ($current->isa('PPI::Statement::Variable')
			&& $current->content() =~ /\A\s*(?:my|our)\b/
			&& $current->content() !~ /\bsub\b/) {
			# A simple file-scoped declaration: the POD is still this
			# routine's documentation.
			$skipped_declaration = 1;
		} else {
			# Hit non-POD, non-whitespace - stop
			last;
		}
		$current = $current->previous_sibling();
	}

	# A POD token can span several routines (and the module-level sections
	# before the first one).  Keep the section that documents this routine,
	# stopping at the next heading that belongs to another method.  Headings
	# such as SYNOPSIS or NOTES belong to the routine and must be kept.
	if($pod && defined($name) && $pod =~ /^=head([1-6])\s+\Q$name\E\b/m) {
		my ($level, $start) = ($1, $-[0]);
		my $section = substr($pod, $start);

		my $method_names = {};
		if(my $doc = eval { $sub->document }) {
			$method_names = $self->{_pod_method_names}{refaddr($doc)} ||= do {
				my %names;
				my $subs = $doc->find('PPI::Statement::Sub');
				for my $method (@{ $subs || [] }) {
					my $method_name = eval { $method->name };
					$names{$method_name} = 1 if defined($method_name);
				}
				\%names;
			};
		}

		my $cut;
		while($section =~ /^=head([1-6])\s+(.+?)\s*$/mg) {
			my ($heading_level, $title) = ($1, $2);
			next if($-[0] == 0);	# the routine's own heading
			if($heading_level < $level
			   || ($heading_level == $level && $method_names->{$title})) {
				$cut = $-[0];
				last;
			}
		}
		if(defined($cut)) {
			$section = substr($section, 0, $cut);
			$section =~ s/\s+\z//;
		}
		$pod = $section;
	}

	# A helper documented in its own later block rather than above its sub
	# (`=head2 Date normalisation (standalone helper)` followed by
	# `date_normalise($value, $pattern) -> ...`) is documented just the same.
	if(defined($name) && $pod !~ /^=head[1-6]\s+\Q$name\E\b/m) {
		my $named = $self->_pod_section_naming_routine($sub, $name);
		$pod = $named if defined($named) && length($named);
	}

	return $pod;
}

# --------------------------------------------------
# _pod_section_naming_routine
#
# Purpose:    Find a POD section that documents
#             a routine in its own text rather than
#             in its heading.
#
# Entry:      $sub  - the PPI statement for the routine.
#             $name - the routine's name.
#
# Exit:       Returns the section text, from its heading
#             to the next heading at the same or a higher
#             level, or undef when no section names the
#             routine.
#
# Side effects: None.
#
# Notes:      A section counts when a line starts with
#             the routine name and its argument list, which
#             is how these helper blocks show the call.
# --------------------------------------------------
sub _pod_section_naming_routine {
	my ($self, $sub, $name) = @_;

	my $doc = eval { $sub->document } or return undef;
	my $tokens = $doc->find('PPI::Token::Pod') or return undef;

	my $text = join('', map { $_->content . "\n" } @$tokens);

	# Every heading with its offset, so a section runs to the next heading
	# at the same or a higher level.
	my @heads;
	while($text =~ /^=head([1-6])\s+(.+?)\s*$/mg) {
		push @heads, [ $-[0], $1 + 0, $2 ];
	}

	for my $i (0 .. $#heads) {
		my ($start, $level) = @{ $heads[$i] };
		my $end = length($text);
		for my $j ($i + 1 .. $#heads) {
			next unless $heads[$j][1] <= $level;
			$end = $heads[$j][0];
			last;
		}
		my $section = substr($text, $start, $end - $start);

		# The routine's call stands at the top of its section, before any
		# subsection; a passing mention deeper in another section's examples
		# does not make that section its documentation.
		# A section headed with the routine's own name documents it (modules
		# that keep every method's POD in one block after the subs have no
		# room for a synopsis line); otherwise the call line must stand at
		# the top of the section.
		my ($synopsis) = $section =~ /\A(.*?)(?=^=head[3-6]\b|\z)/ms;
		next unless (($heads[$i][2] // '') =~ /\A\Q$name\E\b/)
			|| (defined($synopsis) && $synopsis =~ /^\s*\Q$name\E\s*\(/m);

		$section =~ s/\s+\z//;
		return $section;
	}

	return undef;
}

# --------------------------------------------------
# _pod_documents_file_write
#
# Purpose:    Decide whether a routine's POD documents
#             creating or writing a file as part of
#             its contract, so the generated schema can
#             turn off the harness's leftover-file
#             check for it.
# Entry:      $pod - the routine's raw POD text, or
#                    undef when it has none.
# Exit:       Returns 1 if the SIDE EFFECTS section
#             says a file is created, written,
#             overwritten or updated; 0 otherwise.
# Side effects: None.
# Notes:      Only the SIDE EFFECTS section is examined.
#             A file mentioned while describing an
#             argument or an example is not a
#             documented side effect.
# --------------------------------------------------
sub _pod_documents_file_write {
	my ($self, $pod) = @_;

	return 0 unless defined($pod) && length($pod);

	my ($section) = $pod =~ /^=head[1-4]\s+SIDE\s+EFFECTS\b(.*?)(?=^=head[1-4]\b|\z)/mis;
	return 0 unless defined($section) && length($section);

	my $verb = qr/\b(?:creates?|writes?|rewrites?|overwrites?|updates?)\b[^.\n]*?\bfiles?\b/i;
	my $passive = qr/\bfiles?\b[^.\n]*\b(?:is|are)\s+(?:created|written|rewritten|overwritten|updated)\b/i;
	my $negation = qr/\b(?:no|not|never|nothing|without|cannot)\b|n't\b/i;

	# "Does not write any files" and "Creates no files" document the
	# opposite.  Only a negation in the same clause counts: "creates the
	# file if it does not exist" still writes one.
	while($section =~ /([^.,;:\n]*?)($verb|$passive)/g) {
		return 1 unless "$1$2" =~ $negation;
	}

	return 0;
}

# --------------------------------------------------
# _analyze_method
#
# Purpose:    Perform full multi-source analysis of
#             a single method and produce a complete
#             schema hashref, combining POD analysis,
#             code pattern detection, signature
#             analysis, validator schema extraction,
#             confidence scoring, relationship
#             detection, and modern Perl feature
#             extraction.
#
# Entry:      $method - a method hashref as produced
#                       by _find_methods, containing
#                       at minimum: name, body, pod.
#
# Exit:       Returns a schema hashref containing:
#             function, input, output, _confidence,
#             _analysis, _notes, and optionally:
#             new, accessor, relationships,
#             _yamltest_hints, _attributes,
#             _modern_features, _fields, _model,
#             _low_confidence.
#
# Side effects: Logs progress to stdout when verbose
#               is set. May carp or croak if
#               strict_pod is enabled and POD/code
#               disagreements are found.
#
# Notes:      This is the central analysis entry
#             point — it orchestrates all other
#             analysis helpers and merges their
#             results. The non-invasive reasoning
#             layer (Model::Method, Analyzer::*)
#             runs after the main schema is built
#             and attaches metadata only.
# --------------------------------------------------
sub _analyze_method {
	my ($self, $method) = @_;
	my $code = $method->{body};
	my $pod = $method->{pod};

	# Extract modern features
	my $attributes = $self->_extract_subroutine_attributes($code);
	my $postfix_derefs = $self->_analyze_postfix_dereferencing($code);
	my $fields = $self->_extract_field_declarations($code);

	# If this method came from a class, use those field declarations
	if ($method->{fields} && keys %{$method->{fields}}) {
		$fields = $method->{fields};
	}

	my $schema = {
		function => $method->{name},
		_confidence => {
			'input' => {},
			'output' => {}
		},
		input => {},
		output => {},
		setup => undef,
		transforms => {},
	};

	# Analyze different sources
	my $pod_params = $self->_analyze_pod($pod, $method->{name});
	my $code_params = $self->_analyze_code($code, $method);

	# A POD INPUT section that documents $class describes a class method, so
	# the harness has to pass the class as the invocant rather than as an
	# ordinary first argument.  The code does the same when its first
	# unpacked scalar is named $class, $pkg, $proto or $klass.
	# A positional Input table that leaves out $class is authoritative about
	# the call shape; do not turn its first documented column into a class
	# method just because the code names its first unpacked scalar $class.
	my $positional_input_table = 0;
	if(defined($pod) && ($pod =~ /=head[34]\s+Input\b(.*?)(?==head|\z)/si)) {
		my $input = $1;
		$positional_input_table = 1
			if($input =~ /^\s*\$?\w+\s*(?::\s*|\s+)(?:SCALAR|STRING|STR|INT|INTEGER|NUMBER|NUM|FLOAT|BOOL|BOOLEAN|ARRAY|ARRAYREF|HASH|HASHREF|OBJECT|CODEREF)\b/mi);
	}
	$schema->{invocant} = 'class' if $self->_pod_documents_class_invocant($pod)
		|| ($method->{name} ne 'new' && !$positional_input_table && $self->_code_documents_class_invocant($code));

	# Neither analysis may hand a reference string to the schema as a parameter.
	$self->_sanitize_parameter_names($pod_params, 'POD analysis');
	$self->_sanitize_parameter_names($code_params, 'code analysis');

	# Validate POD/code agreement if strict mode is enabled.
	# Skip when there is no POD at all — strict_pod checks accuracy of
	# existing documentation, not whether every method is documented.
	if ($self->{strict_pod} && $pod) {
		my @validation_errors = $self->_validate_pod_code_agreement(
			$pod_params,
			$code_params,
			$method->{name},
			{
				ignore_self => 1,
				allow_renames => 1,
			}
		);

		if (@validation_errors) {
			my $error_msg = "POD/Code disagreement in method '$method->{name}':\n  " .
				join("\n  ", @validation_errors);

			# Add to schema for reference even if we croak
			$schema->{_pod_validation_errors} = \@validation_errors;

			# Either croak immediately or log based on configuration
			if($self->{strict_pod} == $STRICT_POD_FATAL) {
				croak("[POD STRICT] $error_msg");
			} else {	# 1 = warnings
				carp("[POD STRICT] $error_msg");
				# Continue with analysis, but mark as problematic
				$schema->{_pod_disagreement} = 1;
			}
		}
		$schema->{_strict_pod_level} = $self->{strict_pod};
	}

	my $validator_params = $self->_extract_validator_schema($code);

	if ($validator_params) {
		$schema->{input} = $validator_params->{input};
		# Params::Validate::Strict accepts either spelling
		for my $spec (grep { ref($_) eq 'HASH' } values %{$schema->{input}}) {
			for my $pair ([ minimum => 'min' ], [ maximum => 'max' ]) {
				my ($long, $short) = @{$pair};
				$spec->{$short} //= delete $spec->{$long} if(defined($spec->{$long}));
			}
		}
		$schema->{input_style} = 'hash';
		$schema->{_confidence}{input} = { 'factors' => [ 'Determined from validator' ], 'level' => 'high' };
		$schema->{_analysis}{confidence_factors}{input} = [
			'Input schema extracted from validator'
		];
		# =head4 Input spec overrides take highest priority — apply them on top of
		# the validator schema so authors can tune test constraints (optional,
		# memberof, matches) without altering the runtime validation call.
		for my $name (keys %$pod_params) {
			next unless ($pod_params->{$name}{_source} // '') eq SOURCE_INPUT_SPEC;
			my $pod_p = $pod_params->{$name};
			# The validator does not check an argument it does not list
			$schema->{input}{$name} //= { _source => SOURCE_INPUT_SPEC };
			$schema->{input}{$name}{optional}  = $pod_p->{optional}  if defined $pod_p->{optional};
			$schema->{input}{$name}{optional} //= 0;	# required unless either says otherwise
			$schema->{input}{$name}{memberof}  = $pod_p->{memberof}  if defined $pod_p->{memberof};
			$schema->{input}{$name}{matches}   = $pod_p->{matches}   if defined $pod_p->{matches};
			if(defined($pod_p->{type})) {
				# The validator accepts any scalar, so the type is only documented
				$schema->{input}{$name}{_source} = SOURCE_INPUT_SPEC if(($schema->{input}{$name}{type} // '') eq 'scalar');
				$schema->{input}{$name}{type} = $pod_p->{type};
			}
			$schema->{input}{$name}{min}       = $pod_p->{min}       if defined $pod_p->{min};
			$schema->{input}{$name}{max}       = $pod_p->{max}       if defined $pod_p->{max};
			# A documented element or value shape is structural, not a
			# constraint the validator states.
			$schema->{input}{$name}{schema}    = $pod_p->{schema}    if ref($pod_p->{schema}) eq 'HASH';

			# These constraints are documented, even though the field's
			# _source stays the type-checking marker (SOURCE_VALIDATOR).
			for my $key (qw(min max memberof matches nomatch notmemberof)) {
				next unless defined $pod_p->{$key};
				$schema->{input}{$name}{_constraint_source}{$key} = SOURCE_INPUT_SPEC;
			}
		}

		# Not every validator extractor fills in per-parameter provenance, so
		# stamp the one source value here too.  The harness treats a
		# 'validator' source as proof that the routine checks types; POD and
		# code-derived sources describe intent only.
		$schema->{input}{$_}{_source} //= SOURCE_VALIDATOR for keys %{$schema->{input}};
	} else {
		# Merge field declarations into code_params before merging analyses
		if (keys %$fields) {
			$self->_merge_field_declarations($code_params, $fields);
		}

		# A lone documented input parameter may be the whole argument list
		# under another name; the helper decides from the body and folds the
		# code's facts about that argument onto the documented name.
		$self->_positional_pod_input($pod_params, $code_params, $code);

		# When the formal spec describes every argument of a signature, a name
		# found only in prose ("f(\%options)") is not a further argument.
		if(_has_fixed_arity($code)) {
			my @declared = grep { ($code_params->{$_}{_source} // '') eq SOURCE_SIGNATURE } keys %{$code_params};
			if(@declared && !grep { ($pod_params->{$_}{_source} // '') ne SOURCE_INPUT_SPEC } @declared) {
				delete @{$pod_params}{ grep { ($pod_params->{$_}{_source} // '') ne SOURCE_INPUT_SPEC } keys %{$pod_params} };
			}
		}

		# Merge analyses
		$schema->{input} = $self->_merge_parameter_analyses(
			$pod_params,
			$code_params,
		);
	}

	$schema->{_fixed_arity} = 1
		if($self->_position_get_params_input($schema->{input}, $pod_params, $code) || _has_fixed_arity($code));

	# A validator may leave a parameter optional so the body can explain why
	# it is needed, and any style may refuse an empty arrayref.  The guards
	# in the body still make that parameter required / non-empty.
	my $bare_code = _strip_comments($code, $method->{node});
	for my $name (keys %{ $schema->{input} // {} }) {
		my $spec = $schema->{input}{$name};
		next unless ref($spec) eq 'HASH';
		my $q = quotemeta($name);
		# $self->{name} is the object's state, not the argument called name
		my $field = qr/\$(?!self\b)\w+\s*(?:->)?\s*\{\s*['"]?$q['"]?\s*\}/;
		$self->_resolve_scalar_type($spec, $name, $pod) if(($spec->{type} // '') eq 'scalar');
		$self->_apply_lookup_guard($spec, $name, $bare_code);
		$spec->{optional} = 0 if $self->_has_required_guard($bare_code, qr/\bdefined\s*\(\s*$field\s*\)/);
		# An empty string is false, so a guard on the value itself rejects it.
		# A spec that says optional wins: the guard may follow a return.
		if(!($spec->{optional} && (($spec->{_source} // '') eq SOURCE_INPUT_SPEC))
		   && (($spec->{type} // '') eq 'string') && !defined($spec->{min}) && !defined($spec->{_default})
		   && $self->_has_required_guard($bare_code, qr/\A$field\z/)) {
			$spec->{optional} = 0;
			$spec->{min} = 1;
		}
		if((($spec->{type} // '') eq 'arrayref') && $self->_has_required_guard($bare_code, qr/\@\{\s*$field\s*\}/)) {
			$spec->{min} = 1 if(($spec->{min} // 0) < 1);
			# Under strict the guard itself dies when the argument is absent
			$spec->{optional} = 0 unless(defined($spec->{_default}));
		}
	}

# ----------------------------------------
# Legacy Output Analysis (unchanged)
# ----------------------------------------

$schema->{output} = $self->_analyze_output(
	$method->{pod},
	$bare_code,
	$method->{name}
);


	# Detect accessor methods
	$self->_detect_accessor_methods($method, $schema);

	# Detect if this is an instance method that needs object instantiation
	# Constructors never require object instantiation
	my $needs_object = $self->_needs_object_instantiation($method->{name}, $method->{body}, $method);
	if($method->{name} ne 'new' && $needs_object) {
		$schema->{new} = $needs_object;
		$self->_log("  NEW: Method requires object instantiation: $needs_object");
	}

	# Calculate confidences
	my $input_confidence = $schema->{_confidence}{'input'};
	if(!ref($input_confidence)) {
		$input_confidence = $schema->{_confidence}{'input'} = $self->_calculate_input_confidence($schema->{input});
	}
	my $output_confidence = $schema->{_confidence}{'output'} = $self->_calculate_output_confidence($schema->{output});

	# Add metadata
	$schema->{_notes} = $self->_generate_notes($schema->{input});

	# Add analytics
	$schema->{_analysis} ||= {};
	$schema->{_analysis}{input_confidence} = $input_confidence->{level};
	$schema->{_analysis}{output_confidence} = $output_confidence->{level};
	$schema->{_analysis}{confidence_factors} ||= {};
	$schema->{_analysis}{confidence_factors}{input} ||= $input_confidence->{factors};
	$schema->{_analysis}{confidence_factors}{output} ||= $output_confidence->{factors};

	foreach my $mode('input', 'output') {
		$self->_set_defaults($schema, $mode);
	}

	# Optionally store detailed per-parameter analysis
	if ($input_confidence->{per_parameter}) {
		$schema->{_analysis}{per_parameter_scores} = $input_confidence->{per_parameter};
	}

	# Calculate overall confidence (for backward compatibility)
	my $input_level = $input_confidence->{level};
	my $output_level = $output_confidence->{level};

	my %level_rank = (
		none => 0,
		very_low => 1,
		low => 2,
		medium => 3,
		high => 4
	);

	# Overall is the lower of input and output
	$input_level //= 'none';
	$output_level //= 'none';
	my $overall = $level_rank{$input_level} < $level_rank{$output_level} ? $input_level : $output_level;

	$schema->{_analysis}{overall_confidence} = $overall;

	# Analyze parameter relationships
	my $relationships = $self->_analyze_relationships($method, $schema->{input});
	if ($relationships && @{$relationships}) {
		$schema->{relationships} = $relationships;
		$self->_log("  Found " . scalar(@$relationships) . " parameter relationships");
	}

	# Store modern feature info in schema
	$schema->{_attributes} = $attributes if keys %$attributes;
	$schema->{_modern_features}{postfix_dereferencing} = $postfix_derefs if keys %$postfix_derefs;
	$schema->{_fields} = $fields if keys %$fields;

	# Store class info if this is a class method
	if ($method->{class}) {
		$schema->{_class} = $method->{class};
	}

	my $hints = $self->_extract_test_hints($method, $schema);
	$self->_extract_pod_examples($pod, $hints);

	for my $k (qw(boundary_values invalid_inputs valid_inputs equivalence_classes)) {
		my %seen;
		$hints->{$k} = [
			grep { !$seen{ defined $_ ? $_ : '__undef__' }++ }
			@{ $hints->{$k} }
		];
	}

	# --------------------------------------------------
	# YAML test hints: numeric boundaries
	# --------------------------------------------------
	if ($self->_method_has_numeric_intent($schema)) {
		$schema->{_yamltest_hints} ||= {};

		# Do not override existing hints
		$schema->{_yamltest_hints}{boundary_values} ||= [];

		my %seen = map { (defined $_ ? $_ : '__undef__') => 1 }
			@{ $schema->{_yamltest_hints}{boundary_values} };

		foreach my $v (@{ $self->_numeric_boundary_values }) {
			my $key = defined $v ? $v : '__undef__';
			push @{ $schema->{_yamltest_hints}{boundary_values} }, $v unless $seen{$key}++;
		}

		$self->_log('  HINTS: Added numeric boundary values');
	}

	if (keys %$hints) {
		$schema->{_yamltest_hints} ||= {};
		foreach my $k (keys %$hints) {
			$schema->{_yamltest_hints}{$k} = $hints->{$k}
			unless exists $schema->{_yamltest_hints}{$k};
		}
	}

	if(($level_rank{$overall} < $level_rank{$LEVEL_MEDIUM}) &&
	   ($level_rank{$overall} < ($self->{confidence_threshold} * 4))) {
		$schema->{_low_confidence} = 1
	}

	# ----------------------------------------
	# Non-invasive reasoning layer
	# ----------------------------------------

	my $method_model = App::Test::Generator::Model::Method->new(
		name => $method->{name},
		source => $method->{body},
	);

	my $return_analyzer = App::Test::Generator::Analyzer::Return->new();
	$return_analyzer->analyze($method_model);

	# Let model learn from finalized schema
	if ($schema->{output}) {
		$method_model->absorb_legacy_output($schema->{output});
	}

	$method_model->resolve_return_type();
	$method_model->resolve_classification();
	$method_model->resolve_confidence();

	# Attach only metadata
	$schema->{_model} = {
		classification => $method_model->classification,
		confidence => $method_model->confidence,
	};

	# ----------------------------------------
	# Return Meta Analysis (Non-invasive)
	# ----------------------------------------

	my $meta = App::Test::Generator::Analyzer::ReturnMeta->new();
	my $analysis = $meta->analyze($schema);

	$schema->{_analysis}{stability_score} = $analysis->{stability_score};
	$schema->{_analysis}{consistency_score} = $analysis->{consistency_score};
	$schema->{_analysis}{risk_flags} = $analysis->{risk_flags};

	# ----------------------------------------
	# Side Effect Analysis (Non-invasive)
	# ----------------------------------------

	my $se = App::Test::Generator::Analyzer::SideEffect->new();

	my $effects = $se->analyze($method);

	$schema->{_analysis}{side_effects} = $effects;

	# A routine whose documented side effects include creating or writing a
	# file is doing its job when it leaves that file behind, so the harness's
	# leftover-file check must not report it.  Record the contract here for
	# _write_schema to emit as check_files: 0.
	if($self->_pod_documents_file_write($pod)) {
		$schema->{_analysis}{side_effects}{writes_file} = 1;
	}

	# ----------------------------------------
	# Complexity Analysis (Non-invasive)
	# ----------------------------------------

	my $cx = App::Test::Generator::Analyzer::Complexity->new();
	my $complexity = $cx->analyze($method);

	$schema->{_analysis}{complexity} = $complexity;

	return $schema;
}

# --------------------------------------------------
# _method_has_numeric_intent
#
# Purpose:    Determine whether a method schema
#             has numeric intent — either a numeric
#             output type or at least one required
#             numeric input parameter — to decide
#             whether to add standard numeric
#             boundary hint values.
#
# Entry:      $schema - schema hashref as built by
#                       _analyze_method.
#
# Exit:       Returns 1 if numeric intent is
#             detected, 0 otherwise.
#
# Side effects: None.
# --------------------------------------------------
sub _method_has_numeric_intent {
	my ($self, $schema) = @_;

	# Numeric output
	return 1 if ($schema->{output} && $schema->{output}{type} && $schema->{output}{type} =~ /^(number|integer)$/);

	# Numeric inputs
	foreach my $p (values %{ $schema->{input} || {} }) {
		next if $p->{optional};
		return 1 if ($p->{type} && $p->{type} =~ /^(number|integer)$/);
	}

	return 0;
}

# --------------------------------------------------
# _numeric_boundary_values
#
# Purpose:    Return the standard set of numeric
#             boundary values used as test hints
#             for methods with numeric intent.
#
# Entry:      None.
#
# Exit:       Returns an arrayref of boundary
#             values: [-1, 0, 1, 2, 100].
#
# Side effects: None.
# --------------------------------------------------
sub _numeric_boundary_values {
	return [ -1, 0, 1, 2, 100 ];
}

# --------------------------------------------------
# _detect_accessor_methods
#
# Purpose:    Detect whether a method is a getter,
#             setter, or combined getter/setter
#             accessor by analysing assignment and
#             return patterns involving $self->{...}.
#
# Entry:      $method - method hashref containing
#                       at minimum 'body' and
#                       optionally 'pod'.
#             $schema - schema hashref (modified
#                       in place).
#
# Exit:       Returns nothing. Modifies $schema in
#             place, setting accessor, input,
#             input_style, output, and _confidence
#             keys as appropriate.
#
# Side effects: Croaks if a getter/setter has more
#               than one argument, or if a setter
#               returns non-self data.
#               Logs detections to stdout when
#               verbose is set.
#
# Notes:      Four accessor patterns are detected
#             in order: (1) combined getter/setter
#             with shift, (2) combined getter/setter
#             with validated input, (3) getter only,
#             (4) setter that returns $self. Methods
#             accessing multiple $self fields are
#             skipped immediately.
# --------------------------------------------------
sub _detect_accessor_methods {
	my ($self, $method, $schema) = @_;

	# A constructor is not an accessor, even when it stores one field: the
	# harness may call new() with no arguments and let the defaults apply,
	# and its argument types come from the validator, not from the one
	# assignment the body happens to make.  Geocode::new stores only
	# _geocoder on the conditional path, and the accessor reading typed its
	# whole parameter list as a single string, so instance methods were
	# built with new(geocoder => 'test') and the constructor rightly refused.
	return if(($method->{name} // '') eq 'new');

	my $body = $method->{body};

	# Normalize whitespace for regex sanity
	my $code = $body;
	$code =~ s/\s+/ /g;

	# If a method touches more than one $self->{...}, it’s not an accessor.
	my %fields_seen;
	while ($code =~ /\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}/g) {
		$fields_seen{$1}++;
	}
	if (keys(%fields_seen) > 1) {
		$self->_log("  Skipping accessor detection: multiple fields accessed");
		return;
	}

	# A store guarded by the presence of an argument is the same get/set
	# idiom as `if (@_)`, just written against a named lexical:
	#
	#   my $status = shift;
	#   return $self->{status} = $status if(defined($status));
	#   ...
	#   return $self->{status} || 200;
	#
	# CGI::Info::status is this shape, and it was being typed as a plain
	# function because every branch below only looked for `if (@_)`.
	my $conditional_arg = 0;
	while($code =~ /\bmy\s+\$(\w+)\s*=\s*shift\b/g) {
		my $arg = $1;
		# The invocant is shifted too, but a test on $self says nothing
		# about whether an argument was supplied.
		next if($arg eq 'self');
		if($code =~ /(?:if|unless)\s*\(?\s*(?:defined\s*\(?\s*)?\$\Q$arg\E\b/) {
			$conditional_arg = 1;
			last;
		}
	}
	# `if (@_)` stays the strongest signal; a named-argument guard is
	# weaker evidence and must not turn a heuristic miss into a croak.
	# The guard must test the argument itself: CGI::Info::protocol reads
	# if($ENV{'SCRIPT_URI'}) and stores a value it computed, which says
	# nothing about how the method is called. Reading any `if($x)` as an
	# argument guard typed it as a getset accessor, and the harness then
	# set a value the routine never looks at.
	my $arg_guard = ($code =~ /\bif\s*\(\s*(?:\@_|scalar\s*\(\s*\@_\s*\))/) ? 1 : 0;

	# -------------------------------
	# Getter/Setter combo
	# -------------------------------
	if (
		# Require get/set of the same property
		$code =~ /\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}\s*=\s*shift\s*;/ &&
		$code =~ /return\s+\$self\s*->\s*\{\s*['"]?\Q$1\E['"]?\s*\}\s*;/ &&
		$code =~ /if\s*\(\s*\@_/
	) {
		my $property = $1;

		if(!defined($property)) {
			if($code =~ /\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}\s*=\s*shift\s*;/) {
				$property = $1;
			}
		}

		$schema->{accessor} = {
			type => 'getset',
			property => $property,
		};

		$self->_log("  Detected getter/setter accessor for property: $property");

		$schema->{input} ||= { value => { type => 'string', optional => 1 } };

		$schema->{input_style} = 'hash';

		$schema->{_confidence}{input} = {
			level => 'high',
			factors => ['Detected combined getter/setter accessor'],
		};
		if (my $pod = $method->{pod}) {
			if ($pod =~ /\b(LWP::UserAgent(?:::\w+)*)\b/) {
				my $class = $1;
				$schema->{output} = {
					type => 'object',
					isa => $class,
				};
				$schema->{input}{$property} = {
					type => 'object',
					isa => $class,
					optional => 1,
				};

				$schema->{_confidence}{output} = {
					level => 'high',
					factors => ['POD specifies UserAgent object'],
				};
			}
		}
	} elsif(($arg_guard || $conditional_arg) &&
	    $code =~ /\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}\s*=\s*(?:shift|\@_|\$_\[\d+\]|\$\w+)\b/x &&
	    $code =~ /return\b/
	) {
		# -------------------------------
		# Getter/Setter (validated input)
		# -------------------------------
		my $property = $1;

		# A named-argument guard is weaker evidence than `if (@_)`, so when
		# the method declares more than one parameter assume this is not an
		# accessor rather than croaking further down on an ambiguous match.
		if($conditional_arg && !$arg_guard &&
		   (ref($schema->{input}) eq 'HASH') && (scalar(keys %{$schema->{input}}) > 1)) {
			$self->_log("  Skipping conditional accessor: more than one argument");
			return;
		}

		if(!defined($property)) {
			if($code =~ /\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}\s*=/) {
				$property = $1;
			}
		}
		if ($code =~ /validate_strict/) {
			push @{ $schema->{_confidence}{input}{factors} }, 'Setter uses Params::Validate::Strict';
		} else {
			# ---------------------------------------
			# Detect object input via blessed($arg)
			# ---------------------------------------
			if ($code =~ /blessed\s*\(\s*\$(\w+)\s*\)/) {
				my $param = $1;

				$self->_log("  Detected object input via blessed(\$$param)");

				$schema->{input} = {
					$param => {
						type => 'object',
						optional => 1,
					}
				};

				$schema->{_confidence}{input} = {
					level   => 'high',
					factors => ['Input validated by Scalar::Util::blessed'],
				};
			} else {
				# fallback ONLY if nothing known
				$schema->{input} ||= {
					value => { type => 'string', optional => 1 },
				};
			}
		};
		$schema->{accessor} = {
			type => 'getset',
			property => $property,
		};

		$self->_log("  Detected getter/setter accessor for property: $property");
		if (my $pod = $method->{pod}) {
			if ($pod =~ /\b(LWP::UserAgent(?:::\w+)*)\b/) {
				my $class = $1;
				$schema->{output} = {
					type => 'object',
					isa => $class,
				};
				$schema->{input}{$property} = {
					type => 'object',
					isa => $class,
					optional => 1,
				};

				$schema->{_confidence}{output} = {
					level => 'high',
					factors => ['POD specifies UserAgent object'],
				};
			}
		}
		# Set position 0 on whichever single input parameter already exists.
		# The parameter may be named differently from the stored property
		# (e.g. $dir for the logdir property), so find the existing key
		# rather than creating a new entry keyed by $property — doing the
		# latter produces a duplicate-position collision between the real
		# param and the spurious $property key.
		if(ref($schema->{input}) eq 'HASH') {
			my @input_keys = keys %{$schema->{input}};
			if(scalar @input_keys > 1) {
				croak(__PACKAGE__, ': A getset accessor function can have at most one argument');
			} elsif(@input_keys == 1) {
				$schema->{input}{$input_keys[0]}{position} = 0;
			} else {
				$schema->{input}{$property}{position} = 0;
			}
		}
	} elsif ($code =~ /return\s+\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}\s*;/) {
		# -------------------------------
		# Getter
		# -------------------------------
		my $property = $1;

		# Don't flag mutators like
		# sub foo {
		    # my $self = shift;
		    # $self->{bar} = shift;
		    # return $self->{bar};
		# }
		# Only exclude if the property is being set FROM EXTERNAL INPUT
		if($code !~ /\$self\s*->\s*\{\s*['"]?\Q$property\E['"]?\s*\}\s*=\s*(?:shift|\$\w+\s*=\s*shift|\@_|\$_\[\d+\])/) {
			my @returns = $code =~ /return\b/g;
			my @self_returns = $code =~ /return\s+\$self\s*->\s*\{\s*['"]?\Q$property\E['"]?\s*\}/g;
			# it's a getter
			if (scalar(@returns) == scalar(@self_returns)) {
				# all returns are returning $self->{$property}, so it's a getter
				$schema->{accessor} = {
					type => 'getter',
					property => $property,
				};

				$self->_log("  Detected getter accessor for property: $property");

				# A memoised property's initializer is the only evidence of
				# what the getter returns:
				#   $self->{proposals} //= [ map { ... } @{ $self->survivors } ];
				# Without it the expression looks like a scalar, and the
				# harness validates the returned arrayref as a string.
				$schema->{output} ||= {};
				if($code =~ /\$self\s*->\s*\{\s*['"]?\Q$property\E['"]?\s*\}\s*\/\/=\s*\[/) {
					$schema->{output}{type} = 'arrayref';
				} elsif($code =~ /\$self\s*->\s*\{\s*['"]?\Q$property\E['"]?\s*\}\s*\/\/=\s*\{/) {
					$schema->{output}{type} = 'hashref';
				}

				$schema->{_confidence}{output} = {
					level => 'high',
					factors => ['Detected getter method'],
				};
				delete $schema->{input};
			}
		}
	} elsif (
		$code =~ /return\s+\$self\b/ &&
		$code =~ /\$self\s*->\s*\{\s*['"]?([^}'"]+)['"]?\s*\}\s*=\s*\$(\w+)\s*;/
	) {
		# -------------------------------
		# Setter
		# -------------------------------
		my ($property, $param) = ($1, $2);

		$schema->{accessor} = {
			type => 'setter',
			property => $property,
			param => $param,
		};

		$self->_log("  Detected setter accessor for property: $property");

		# A setter that hands the argument to something else before storing
		# it, such as CGI::Info::set_logger's
		#
		#   $self->{'logger'} = Log::Abstraction->new($logger);
		#
		# does not constrain what the argument may be, so the 'string' default
		# would invent cases like "a hash ref must die" that the routine
		# rightly accepts. Claim 'string' only when every assignment stores the
		# argument itself.
		my $param_type = 'string';
		while($code =~ /\$self\s*->\s*\{\s*['"]?\Q$property\E['"]?\s*\}\s*=\s*([^;]+);/g) {
			if($1 =~ /(?:->|::)\w+\s*\([^)]*\$\Q$param\E\b/) {
				$param_type = 'any';
				last;
			}
		}

		$schema->{input} = {
			$param => { type => $param_type }, # safe default
		};
		$schema->{input_style} = 'hash';

		$schema->{_confidence}{input} = {
			level => 'high',
			factors => ['Detected setter/accessor method'],
		};
		if($schema->{output}{_returns_self}) {
			if($schema->{output}{type} ne 'object') {
				croak 'Setter can not return data other than $self';
			}
			if($schema->{output}{isa} ne $self->{_package_name}) {
				croak 'Setter can not return data other than $self';
			}
		} elsif(scalar(keys %{$schema->{output}}) != 0) {
			$self->_analysis_error(
				method  => $method->{name},
				message => "Setter cannot return data",
			);
		}
	}

	if(exists($schema->{accessor})) {
		if($schema->{accessor}{type} && $schema->{accessor}{type} =~ /setter|getset/ && $schema->{input}) {
			for my $param (keys %{ $schema->{input} }) {
				my $in = $schema->{input}{$param};

				if ($in->{type} && ($in->{type} eq 'object')) {
					$schema->{output} = {
						type => 'object',
						($in->{isa} ? (isa => $in->{isa}) : ()),
					};

					$schema->{_confidence}{output} = {
						level => 'high',
						factors => ['Output type propagated from setter input'],
					};
				}
			}
		}

		if($schema->{accessor}{type} && $schema->{accessor}{property} && ($schema->{accessor}{type} =~ /getter|getset/) &&
		   ((!defined($schema->{output}{type})) || ($schema->{output}{type} eq 'string'))) {
			if (my $pod = $method->{pod}) {
				# POD says "UserAgent object"
				if ($pod =~ /\bUser[- ]?Agent\b.*\bobject\b/i) {
					$schema->{output}{type} = 'object';
					$schema->{output}{isa} = 'LWP::UserAgent';

					push @{ $schema->{_confidence}{output}{factors} }, 'POD indicates UserAgent object';

					$schema->{_confidence}{output}{level} = 'high';
				}
			}
		}
	}
}

# --------------------------------------------------
# _analysis_error
#
# Purpose:    Report a fatal analysis error with
#             module, method, and file context,
#             then croak.
#
# Entry:      Named args:
#               method  - method name string.
#               message - error description string.
#
# Exit:       Does not return — always croaks.
#
# Side effects: None beyond the croak.
# --------------------------------------------------
sub _analysis_error {
	my ($self, %args) = @_;

	my $method = $args{method} // 'UNKNOWN';
	my $msg = $args{message} // 'Analysis error';

	my $module = $self->{_package_name} // 'UNKNOWN';
	my $file   = $self->{input_file} // 'UNKNOWN';

	croak join "\n",
		$msg,
		"  Module: $module",
		"  Method: $method",
		"  File:   $file",
	'';
}

# --------------------------------------------------
# _extract_validator_schema
#
# Purpose:    Try each supported validator extractor
#             in priority order and return the first
#             schema that yields a non-empty input
#             spec. Used to detect explicit
#             parameter validation declarations
#             before falling back to heuristic
#             code analysis.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns a schema hashref on success,
#             or undef if no supported validator
#             call is detected.
#
# Side effects: None.
#
# Notes:      Extractors tried in order:
#             Params::Validate::Strict,
#             Params::Validate,
#             MooseX::Params::Validate,
#             Type::Params.
# --------------------------------------------------
sub _extract_validator_schema {
	my ($self, $code) = @_;

	for my $extractor ('_extract_pvs_schema', '_extract_pv_schema', '_extract_moosex_params_schema', '_extract_type_params_schema') {
		my $res = $self->$extractor($code);
		return $res if ($res && ref($res) eq 'HASH' && keys %{ $res->{input} || {} });
	}

	return;
}

# --------------------------------------------------
# _ppi_hash_pairs
#
# Purpose:    Split the contents of a PPI { ... } into its key => value
#             entries.
#
# Entry:      $block - a PPI node holding the entries.
#
# Exit:       Returns a list of [ key, value element, ... ].  Anything that
#             is not of the form key => value is left out.
#
# Side effects: None.
# --------------------------------------------------
sub _ppi_hash_pairs {
	my $block = $_[0];

	my @pairs;
	for my $statement (grep { $_->isa('PPI::Statement') } $block->children) {
		my @entry;
		for my $element ($statement->schildren, undef) {
			my $is_operator = defined($element) && $element->isa('PPI::Token::Operator');
			if(defined($element) && !($is_operator && ($element->content eq ','))) {
				push @entry, $element unless $element->content eq ';';
				next;
			}
			my ($name, $arrow, @value) = @entry;
			@entry = ();
			next unless @value && $arrow->isa('PPI::Token::Operator') && ($arrow->content eq '=>');
			(my $key = $name->content) =~ s/^['"]|['"]$//g;
			push @pairs, [ $key, @value ];
		}
	}

	return @pairs;
}

# --------------------------------------------------
# _parse_schema_hash
#
# Purpose:    Parse a PPI block node representing
#             a validator schema hash literal and
#             return a normalised schema structure
#             suitable for use as input spec.
#
# Entry:      $hash - a PPI node with a children()
#                     method, typically a
#                     PPI::Structure::Block from
#                     a validate_strict call.
#
# Exit:       Returns a hashref with keys:
#               input       - hashref of param specs
#               input_style - 'hash'
#               _confidence - confidence hashref
#             or undef if parsing fails.
#
# Side effects: None.
# --------------------------------------------------
sub _parse_schema_hash {
	my ($self, $hash) = @_;

	my %result;

	for my $entry (_ppi_hash_pairs($hash)) {
		my ($key, @value) = @{$entry};
		next unless (@value == 1) && $value[0]->isa('PPI::Structure') && $value[0]->can('children');

		my %param;
		for my $attribute (_ppi_hash_pairs($value[0])) {
			my ($keyname, @tokens) = @{$attribute};

			my $value = join('', map { $_->content } @tokens);
			$value =~ s/^['"]|['"]$//g;

			# A variable is only known to the module itself
			next if $tokens[0]->isa('PPI::Token::Symbol');

			if ($keyname eq 'type') {
				$param{type} = lc($value);
			} elsif ($keyname eq 'optional') {
				$param{optional} = $value ? 1 : 0;
			} elsif ($keyname =~ /^(min|max)$/ && looks_like_number($value)) {
				$param{$keyname} = 0 + $value;
			} elsif ($keyname eq 'matches') {
				my ($pattern, $modifiers) = ($value, '');
				if($tokens[0]->isa('PPI::Token::QuoteLike::Regexp')) {
					$pattern = $tokens[0]->get_match_string;
					$modifiers = join('', grep { /^[imsxn]$/ } sort keys %{$tokens[0]->get_modifiers || {}});
				} else {
					$pattern =~ s{^/(.+)/$}{$1}s;
				}
				my $compiled = eval { no warnings; qr/(?$modifiers:$pattern)/ };
				if(!defined($compiled)) {
					$self->_log("  ignoring invalid matches pattern '$pattern'");
				} else {
					$param{matches} = length($modifiers) ? $compiled : qr/$pattern/;
				}
			}
		}

		$param{type} //= 'string';
		$param{optional} //= 0;

		$result{$key} = \%param;
	}

	return {
		input => \%result,
		input_style => 'hash',
		_confidence => {
			input => {
				level => 'high',
				factors => ['Input schema extracted from validator'],
			},
		},
	};
}

# --------------------------------------------------
# _ppi
#
# Purpose:    Return a PPI::Document for a code
#             string, using a per-instance cache
#             to avoid re-parsing the same string
#             multiple times during a single
#             analysis pass.
#
# Entry:      $code - either a string of Perl source
#                     code, or an object that
#                     already has a find() method
#                     (returned as-is).
#
# Exit:       Returns a PPI::Document, or the
#             original object if it already
#             supports find().
#
# Side effects: Populates $self->{_ppi_cache}.
# --------------------------------------------------
sub _ppi {
	my ($self, $code) = @_;

	return $code if ref($code) && $code->can('find');

	$self->{_ppi_cache} ||= {};
	return $self->{_ppi_cache}{$code} //= PPI::Document->new(\$code);
}

# --------------------------------------------------
# _extract_pvs_schema
#
# Purpose:    Detect and extract a parameter schema
#             from a Params::Validate::Strict
#             validate_strict() call in the method
#             body.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns a schema hashref with input,
#             style, and source keys on success,
#             or undef if no validate_strict call
#             is found or parsing fails.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_pvs_schema {
	my ($self, $code) = @_;

	return unless $code =~ /\bvalidate_strict\s*\(/;

	my $doc = $self->_ppi($code) or return;

	my $calls = $doc->find(sub {
		$_[1]->isa('PPI::Token::Word') && ($_[1]->content eq 'validate_strict' || $_[1]->content eq 'Params::Validate::Strict::validate_strict')
	}) or return;

	for my $call (@$calls) {
		my $list = $call->parent();
		while ($list && !$list->isa('PPI::Structure::List')) {
			$list = $list->parent();
		}
		if(!defined($list)) {
			my $next = $call->next_sibling();
			next unless defined $next;
			if($next->content() =~ /['"]?schema['"]?\s*=>\s*(\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\})/s) {
				my $schema_text = $1;
				next if $schema_text =~ $UNSAFE_KEYWORD_RE;
				my $compartment = Safe->new();
				$compartment->permit_only(qw(:base_core :base_mem :base_orig));

				my $schema_str = 'my $schema = ' . $self->_inline_module_constants($schema_text);
				my $schema = $compartment->reval($schema_str);
				if($self->_usable_validator_schema($schema)) {
					return {
						input => $schema,
						style => 'hash',
						source => SOURCE_VALIDATOR
					}
				}
			}
		}
		next unless $list;

		my ($schema_block) = grep { $_->isa('PPI::Structure::Block') } $list->children;

		next unless $schema_block;

		my $schema = $self->_extract_schema_hash_from_block($schema_block);
		return $self->_normalize_validator_schema($schema) if $schema;
	}

	return;
}

# --------------------------------------------------
# _extract_pv_schema
#
# Purpose:    Detect and extract a parameter schema
#             from a Params::Validate validate()
#             call in the method body.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns a schema hashref with input,
#             style, and source keys on success,
#             or undef if no validate() call is
#             found or parsing fails.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_pv_schema {
	my ($self, $code) = @_;

	return unless $code =~ /\bvalidate\s*\(/;

	my $doc = $self->_ppi($code) or return;

	my $calls = $doc->find(sub {
		$_[1]->isa('PPI::Token::Word') && ($_[1]->content eq 'validate' || $_[1]->content eq 'Params::Validate::validate')
	}) or return;

	for my $call (@$calls) {
		my $list = $call->parent;
		while ($list && !$list->isa('PPI::Structure::List')) {
			$list = $list->parent;
		}
		if(!defined($list)) {
			my $next = $call->next_sibling();
			my (undef, $schema_text) = $self->_parse_pv_call($next);

			if($schema_text && $schema_text !~ $UNSAFE_KEYWORD_RE) {
				my $compartment = Safe->new();
				$compartment->permit_only(qw(:base_core :base_mem :base_orig));

				my $schema_str = 'my $schema = ' . $self->_inline_module_constants($schema_text);
				my $schema = $compartment->reval($schema_str);

				if($self->_usable_validator_schema($schema)) {
					foreach my $arg(keys %{$schema}) {
						my $field = $schema->{$arg};
						if(my $type = $field->{'type'}) {
							if($type eq 'ARRAYREF') {
								$field->{'type'} = 'arrayref';
							} elsif($type eq 'SCALAR') {
								$field->{'type'} = 'string';
							}
						}
						delete $field->{'callbacks'};
					}

					return {
						input => $schema,
						style => 'hash',
						source => SOURCE_VALIDATOR
					}
				}
			}
		}
		next unless $list;

		my ($schema_block) = grep { $_->isa('PPI::Structure::Block') } $list->children;

		next unless $schema_block;

		my $schema = $self->_extract_schema_hash_from_block($schema_block);
		return $self->_normalize_validator_schema($schema) if $schema;
	}

	return;
}

# --------------------------------------------------
# _parse_pv_call
#
# Purpose:    Split a Params::Validate call argument
#             string into its two components: the
#             first argument (typically \@_) and
#             the schema hash string.
#
# Entry:      $string - the raw argument string
#                       from the validate() call,
#                       including outer parentheses.
#
# Exit:       Returns a two-element list:
#               ($first_arg, $hash_str)
#             or an empty list if no comma is found
#             at brace depth zero (malformed call).
#
# Side effects: None.
# --------------------------------------------------
sub _parse_pv_call {
	my ($self, $string) = @_;

	# Remove outer parentheses and whitespace
	$string =~ s/^\s*\(\s*//;
	$string =~ s/\s*\)\s*$//;

	# Find the first comma at brace-depth 0, jumping over each balanced
	# {...} block in one step via extract_bracketed rather than
	# counting depth character by character
	require Text::Balanced;
	my $rest = $string;
	my $comma_pos = 0;
	my $found_comma = 0;

	while (length $rest) {
		if (substr($rest, 0, 1) eq '{') {
			# extract_bracketed advances $rest past the extracted block
			# in place, so $rest must not be re-truncated afterwards
			my $extracted = Text::Balanced::extract_bracketed($rest, '{}');
			return unless defined $extracted;	# Broken source code
			$comma_pos += length $extracted;
			next;
		}
		if (substr($rest, 0, 1) eq ',') {
			$found_comma = 1;
			last;
		}
		$comma_pos++;
		$rest = substr($rest, 1);
	}

	return unless $found_comma;

	my $first_arg = substr($string, 0, $comma_pos);
	my $hash_str = substr($string, $comma_pos + 1);

	# Trim whitespace
	$first_arg =~ s/^\s+|\s+$//g;
	$hash_str =~ s/^\s+|\s+$//g;

	return ($first_arg, $hash_str);
}

# --------------------------------------------------
# _extract_moosex_params_schema
#
# Purpose:    Detect and extract a parameter schema
#             from a MooseX::Params::Validate
#             validated_hash() call in the method
#             body.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns a schema hashref with input,
#             style, and source keys on success,
#             or undef if no validated_hash() call
#             is found or parsing fails.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_moosex_params_schema
{
	my ($self, $code) = @_;

	return unless $code =~ /\bvalidated_hash\s*\(/;

	my $doc = $self->_ppi($code) or return;

	my $calls = $doc->find(sub {
		$_[1]->isa('PPI::Token::Word') && ($_[1]->content eq 'validated_hash')
	}) or return;

	for my $call (@$calls) {
		my $list = $call->parent();
		while ($list && !$list->isa('PPI::Structure::List')) {
			$list = $list->parent;
		}
		if(!defined($list)) {
			my $next = $call->next_sibling();
			my (undef, $schema_text) = $self->_parse_pv_call($next);

			if($schema_text && $schema_text !~ $UNSAFE_KEYWORD_RE) {
				my $compartment = Safe->new();
				$compartment->permit_only(qw(:base_core :base_mem :base_orig));

				my $schema_str = "my \$schema = { $schema_text }";
				$schema_str =~ s/ArrayRef\[(.+?)\]/arrayref, element_type => $1/g;
				my $schema = $compartment->reval($schema_str);

				if($self->_usable_validator_schema($schema)) {
					foreach my $arg(keys %{$schema}) {
						my $field = $schema->{$arg};
						if(my $isa = delete $field->{'isa'}) {
							$field->{'type'} = $isa;
						}
						if(exists($field->{'required'})) {
							my $required = delete $field->{'required'};
							$field->{'optional'} = $required ? 0 : 1;
						} else {
							$field->{'optional'} = 1;
						}
						if(ref($field->{'default'}) eq 'CODE') {
							delete $field->{'default'};	# TODO
						}
					}

					foreach my $arg(keys %{$schema}) {
						my $field = $schema->{$arg};
						if(my $type = $field->{'type'}) {
							if($type eq 'ARRAYREF') {
								$field->{'type'} = 'arrayref';
							} elsif($type eq 'SCALAR') {
								$field->{'type'} = 'string';
							}
						}
						delete $field->{'callbacks'};
					}

					return {
						input => $schema,
						style => 'hash',
						source => SOURCE_VALIDATOR
					}
				}
			}
		}
		next unless $list;

		my ($schema_block) = grep { $_->isa('PPI::Structure::Block') } $list->children;

		next unless $schema_block;

		my $schema = $self->_extract_schema_hash_from_block($schema_block);
		return $self->_normalize_validator_schema($schema) if $schema;
	}

	return;
}

# --------------------------------------------------
# _extract_schema_hash_from_block
#
# Purpose:    Extract a parameter schema hashref from
#             a PPI::Structure::Block node representing
#             the schema argument to a validator call
#             such as validate_strict({ ... }).
#
# Entry:      $block - a PPI::Structure::Block node.
#
# Exit:       Returns a hashref of parameter name to
#             spec hashref, or undef if parsing fails.
#
# Side effects: None.
#
# Notes:      Delegates to _parse_schema_hash which
#             expects a PPI node with a children()
#             method. This method exists to provide
#             a clear semantic name at the call site.
# --------------------------------------------------
sub _extract_schema_hash_from_block {
	my ($self, $block) = @_;

	return unless $block && $block->can('children');

	my $result = $self->_parse_schema_hash($block);

	return unless $result && ref($result) eq 'HASH' && $result->{input};

	return $result->{input};
}

# --------------------------------------------------
# _inline_module_constants
#
# Purpose:    Write the module's constants into the text of a validator
#             schema, so that matches => $NONCE_RE survives being evaluated
#             away from its module.
#
# Entry:      $text - schema source text.
#
# Exit:       Returns the text with each $NAME that is a file-level numeric
#             constant or a literal qr// replaced by its value.
#
# Side effects: None.
# --------------------------------------------------
sub _inline_module_constants {
	my ($self, $text) = @_;

	my %value = %{$self->_module_constants()};
	for my $regexp (@{ ($self->{_document} && $self->{_document}->find('PPI::Token::QuoteLike::Regexp')) || [] }) {
		my $assigns = $regexp->sprevious_sibling or next;
		next unless($assigns->content =~ /\A=>?\z/);
		my $name = $assigns->sprevious_sibling or next;
		next unless($name->isa('PPI::Token::Symbol') && !_in_routine($regexp));
		next unless($regexp->snext_sibling && ($regexp->snext_sibling->content eq ';'));

		# One built from other variables has no value here
		my $literal = $regexp->content;
		next if(($literal =~ /(?<!\\)[\$\@][\w\{]/) || ($literal =~ $UNSAFE_KEYWORD_RE));
		$value{$name->content =~ s/\A\$//r} = $literal;
	}

	$text =~ s/(\$(\w+)\b)(?!\s*(?:->|\[|\{|::))/$value{$2} \/\/ $1/ge;
	return $text;
}

# --------------------------------------------------
# _usable_validator_schema
#
# Purpose:    Decide whether a schema hash evaluated
#             from source code is a real parameter
#             schema, or the remains of a runtime
#             expression that was never meant to be
#             evaluated at all.
#
# Entry:      $schema - value returned by
#                       Safe->reval() on the schema
#                       text found in the call.
#
# Exit:       Returns true when the schema is a
#             non-empty hash of named parameters to
#             spec hashes, false otherwise.
#
# Side effects: None.
#
# Notes:      CGI::Info::params validates each
#             parameter inside a loop with
#
#               validate_strict({
#                   schema => { $key => $schema },
#                   args   => { $key => $value },
#               });
#
#             Evaluating { $key => $schema } with
#             both lexicals undefined yields
#             { '' => undef }. Accepting that as the
#             method's input gave the schema an empty
#             parameter name, which the harness
#             generator rightly refuses to turn into
#             a Perl variable, so no harness could be
#             generated for the routine at all.
# --------------------------------------------------
sub _usable_validator_schema {
	my ($self, $schema) = @_;

	return 0 unless ref($schema) eq 'HASH';

	my @names = keys %$schema;
	return 0 unless @names;

	for my $name (@names) {
		return 0 unless length($name);
		return 0 unless ref($schema->{$name}) eq 'HASH';
	}

	return 1;
}

# --------------------------------------------------
# _normalize_validator_schema
#
# Purpose:    Normalise a raw validator schema
#             hashref (as extracted from PPI) into
#             the standard input spec format used
#             throughout the extractor.
#
# Entry:      $schema - hashref of parameter name
#                       to raw spec hashref, as
#                       produced by
#                       _extract_schema_hash_from_block.
#
# Exit:       Returns a hashref with keys:
#               input_style - 'hash'
#               input       - normalised param specs
#             Each param spec gains an explicit
#             optional key and _source / _type_confidence
#             metadata.
#
# Side effects: None.
# --------------------------------------------------
sub _normalize_validator_schema {
	my ($self, $schema) = @_;

	my %input;

	for my $name (keys %$schema) {
		my $spec = $schema->{$name};

		$input{$name} = {
			%$spec,
			optional => exists $spec->{optional} ? $spec->{optional} : 0,
			_source => SOURCE_VALIDATOR,
			_type_confidence => 'high',
		};
	}

	return {
		input_style => 'hash',
		input => \%input,
	};
}

# --------------------------------------------------
# _extract_type_params_schema
#
# Purpose:    Detect and extract a parameter schema
#             from a Type::Params signature_for()
#             declaration for the current method,
#             located in the module-level document.
#
# Entry:      $code - method body source string
#                     (used to extract the function
#                     name for lookup).
#
# Exit:       Returns a schema hashref on success,
#             or undef if no signature_for
#             declaration is found or compilation
#             fails.
#
# Side effects: May fork a child process to compile
#               the signature in isolation.
# --------------------------------------------------
sub _extract_type_params_schema {
	my ($self, $code) = @_;

	my $function = $self->_extract_function_name($code) or return;

	my $doc = $self->{_document} or return;
	my $stmt = $self->_find_signature_statement($doc, $function) or return;

	my $signature_expr = $self->_extract_signature_expression($stmt, $function) or return;

	my $meta = $self->_compile_signature_isolated($function, $signature_expr) or return;

	return $self->_build_schema_from_meta($meta);
}

# --------------------------------------------------
# _extract_function_name
#
# Purpose:    Extract the subroutine name from the
#             start of a method body string, used
#             to look up its Type::Params signature.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns the subroutine name string,
#             or undef if no 'sub name' declaration
#             is found.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_function_name {
	my ($self, $code) = @_;
	return $1 if $code =~ /^\s*sub\s+([a-zA-Z0-9_]+)/;
	return;
}

# --------------------------------------------------
# _find_signature_statement
#
# Purpose:    Search a PPI document for a
#             signature_for statement that
#             corresponds to a named function.
#
# Entry:      $doc      - PPI::Document to search.
#             $function - function name string.
#
# Exit:       Returns the matching PPI::Statement
#             node, or undef if none is found.
#
# Side effects: None.
# --------------------------------------------------
sub _find_signature_statement {
	my ($self, $doc, $function) = @_;

	my $statements = $doc->find(
		sub {
			$_[1]->isa('PPI::Statement') && $_[1]->content =~ /^\s*signature_for\b/
		}
	) or return;

	foreach my $stmt (@$statements) {
		my $content = $stmt->content;
		if ($content =~ /^\s*signature_for\s+\Q$function\E\b/) {
			return $stmt;
		}
	}

	return;
}

# --------------------------------------------------
# _extract_signature_expression
#
# Purpose:    Extract the Type::Params signature
#             expression (everything after =>) from
#             a signature_for statement node.
#
# Entry:      $stmt     - PPI::Statement node.
#             $function - function name string,
#                         used in the match pattern.
#
# Exit:       Returns the signature expression
#             string, or undef if the pattern
#             does not match.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_signature_expression {
	my ($self, $stmt, $function) = @_;

	my $content = $stmt->content;

	if ($content =~ /^\s*signature_for\s+\Q$function\E\s*=>\s*(.+?);?\s*$/s) {
		return $1;
	}

	return;
}

# --------------------------------------------------
# _compile_signature_isolated
#
# Purpose:    Compile and evaluate a Type::Params
#             signature expression in an isolated
#             process to extract parameter metadata
#             without polluting the current process.
#
#             Only runs when the caller passed
#             allow_signature_exec => 1 to new().
#             Extracting parameter types from a
#             Type::Params signature_for() declaration
#             requires actually building the type
#             objects at runtime -- there is no purely
#             static way to do it -- so this is real
#             execution of an excerpt of the target
#             module's own source. Every other code
#             path in this module is static (PPI-only)
#             analysis that never runs the target's
#             code, so this one feature must be opted
#             into explicitly rather than triggered
#             implicitly by extract_all().
#
#             A Safe compartment was previously tried
#             first as a "fast path" before falling
#             back to this subprocess unconditionally.
#             It was removed: Type::Params and
#             Types::Common pull in XS modules (e.g.
#             B.pm via Type::Params), and Safe cannot
#             host XS/dynamic loading at all, so the
#             compartment never succeeded for any real
#             signature_for() declaration -- it was
#             dead code that gave a false impression of
#             sandboxing while every real call fell
#             through to the unconditional subprocess
#             below.
#
# Entry:      $function        - function name string.
#             $signature_expr  - Type::Params
#                                signature expression
#                                string.
#
# Exit:       Returns a decoded JSON hashref
#             containing parameters and returns
#             metadata on success.
#             Returns undef without running anything if
#             allow_signature_exec was not enabled.
#             Croaks on unsafe expressions, timeout,
#             or compile errors.
#
# Side effects: May fork a child process with a
#               memory limit applied via
#               BSD::Resource if available.
#               Memory limiting is best-effort and
#               silently skipped on platforms where
#               BSD::Resource is unavailable.
# --------------------------------------------------
sub _compile_signature_isolated {
	my ($self, $function, $signature_expr) = @_;

	unless ($self->{allow_signature_exec}) {
		carp "Skipping Type::Params signature_for($function) extraction: ",
			'allow_signature_exec => 1 was not passed to new() ',
			'(this would execute code from the target module)'
			if $self->{verbose};
		return;
	}

	# Remove comments
	$signature_expr =~ s/#.*$//mg;

	# Reject obviously dangerous constructs. This is defense in depth
	# only, not a real security boundary -- it is a denylist of literal
	# tokens and cannot catch e.g. a symbolic-ref call built by string
	# concatenation. The actual control here is the allow_signature_exec
	# opt-in above: this code must never run against a module the caller
	# has not already decided to trust enough to execute.
	# Both checks unified into one croak so the message and class are consistent
	if ($signature_expr =~ $UNSAFE_KEYWORD_RE || $signature_expr =~ $UNSAFE_CHAR_RE) {
		croak 'Unsafe signature expression -- rejected to prevent code execution';
	}

	my $payload = <<'PERL';
use strict;
use warnings;
use Type::Params -sigs;
use Types::Common -types;
use JSON::MaybeXS;

# Apply address-space limit passed from parent via env.  Done here (in the
# child) rather than in the parent so the parent's memory is never capped.
if (my $limit = $ENV{_ATG_RLIMIT_AS}) {
    eval {
        require BSD::Resource;
        BSD::Resource::setrlimit(BSD::Resource::RLIMIT_AS(), $limit, $limit);
    };
}

# Stub sub so Perl can parse it
sub FUNCTION_NAME {}

# Create the Type::Params signature object
my $sig = signature_for FUNCTION_NAME => SIGNATURE_EXPR;

# Extract parameters — guard against older Type::Params (< 2.x) where
# signature_for() installs the constraint but returns undef rather than
# the signature object, so ->parameters() would die.
my @sig_params = (defined $sig && ref $sig && $sig->can('parameters'))
	? @{ $sig->parameters || [] }
	: ();
my $pos = 0;
my @params;

# if ($sig->method) {
    # The $self value
    # push @params, {
        # name     => 'arg0',
        # optional => 0,
        # position => $pos++,
    # };
# }

for my $p (@sig_params) {
	my $name = ($p->can('name') && defined($p->name) && length($p->name))
		? $p->name
		: "arg$pos";
	push @params, {
		name => $name,
		optional => $p->optional ? 1 : 0,
		position => $pos,
		type => $p->type->name
	};
	$pos++;
}

# Extract return type
my $returns;
if (my $r = $sig->returns_scalar) {
	$returns = {
		context => 'scalar',
		type => $r ? $r->name : 'unknown',
	};
} elsif ($r = $sig->returns_list) {
	$returns = {
		context => 'list',
		type => $r ? $r->name : 'unknown',
	};
}

print encode_json({
	parameters => \@params,
	returns => $returns,
});
PERL

	# Substitute function name and signature expression
	$payload =~ s/FUNCTION_NAME/$function/g;
	$payload =~ s/SIGNATURE_EXPR/$signature_expr/;

	# Run in an isolated Perl process
	my ($wtr, $rdr, $err) = (undef, undef, gensym);
	local %ENV;

	# Pass the memory limit to the child via env so the child can apply
	# setrlimit on itself after exec.  Must NOT call setrlimit here in the
	# parent: setrlimit(RLIMIT_AS) constrains the parent's own address
	# space, and when the parent later tries to allocate memory for test
	# framework teardown it would OOM and crash inside the Test::Builder
	# subtest context, producing a "context destroyed" error.
	$ENV{_ATG_RLIMIT_AS} = $MEMORY_LIMIT_BYTES;

	my $pid = open3($wtr, $rdr, $err, $^X, '-T');

	# A child that exits without reading its payload (killed by its memory
	# limit, or a broken perl) would otherwise kill this process with
	# SIGPIPE.  A failed write needs no handling: the empty or non-JSON
	# output below gives the POD and code types.
	{
		no autodie qw(close);
		local $SIG{PIPE} = 'IGNORE' if exists $SIG{PIPE};
		print $wtr $payload;
		close $wtr;
	}

	# A child that hangs is stopped, and the types come from the POD and code
	my ($stdout, $stderr);
	my $finished = do {
		local $@;
		local $SIG{ALRM} = sub { die "timeout\n" };
		my $ok = eval {
			eval { alarm($SIGNATURE_TIMEOUT_SECS) };	# no-op on Windows
			$stdout = do { local $/; <$rdr> };
			$stderr = do { local $/; <$err> };
			1;
		};
		eval { alarm 0 };
		$ok;
	};

	unless($finished) {
		kill 'KILL', $pid;
		waitpid($pid, 0);
		carp 'Signature compile timeout' if $self->{verbose};
		return;
	}

	waitpid($pid, 0);

	if ($stderr && length $stderr) {
		carp "Error compiling signature:\n$stderr" if $self->{verbose};
		return;
	}

	# Child may be killed by the kernel OOM killer (SIGKILL) before it can
	# write anything to stdout or stderr.  Guard both cases so we degrade
	# gracefully rather than croaking with "malformed JSON".
	if (!defined($stdout) || !length($stdout)) {
		carp 'Signature subprocess produced no output' if $self->{verbose};
		return;
	}

	my $result = eval { decode_json($stdout) };
	if ($@) {
		carp "Error decoding signature output: $@" if $self->{verbose};
		return;
	}
	return $result;
}

# --------------------------------------------------
# _build_schema_from_meta
#
# Purpose:    Convert the parameter and return type
#             metadata produced by
#             _compile_signature_isolated into a
#             standard schema hashref.
#
# Entry:      $meta - hashref with 'parameters'
#                     arrayref and optional
#                     'returns' hashref, as decoded
#                     from the isolated compile
#                     JSON output.
#
# Exit:       Returns a schema hashref with input,
#             output, style, source, _notes, and
#             _confidence keys.
#
# Side effects: None.
#
# Notes:      Unknown Type::Params type names are
#             mapped to 'string' with a note added
#             and confidence downgraded to 'medium'.
# --------------------------------------------------
sub _build_schema_from_meta {
	my ($self, $meta) = @_;

	my %type_map = (
		Num => 'number',
		Int => 'integer',
		Str => 'string',
		Bool => 'boolean',
		Object  => 'object',
		ArrayRef => 'array',
		HashRef  => 'object',
	);

	my $input;
	my $position = 0;
	my $confidence = 'high';
	my @notes = ('Type::Params detected');

	foreach my $p (@{ $meta->{parameters} || [] }) {
		my $type = $type_map{ $p->{type} } // 'string';

		if (!exists $type_map{$p->{type}}) {
			push @notes, "Unknown type $p->{type}, defaulting to string";
			$confidence = 'medium';
		}

		$input->{"arg$position"} = {
			type => $type,
			position => $position,
			optional => $p->{optional} ? 1 : 0,
		};

		$position++;
	}

	my $output;

	if (my $ret = $meta->{returns}) {
		my $type = $type_map{ $ret->{type} } // 'string';

		if (!exists $type_map{$ret->{type}}) {
			push @notes, "Unknown return type $ret->{type}, defaulting to string";
			$confidence = 'medium';
		}

		$output = {
			type => $type,
			"_$ret->{context}_context" => { type => $type },
		};
	}

	return {
		input  => $input,
		output => $output,
		style  => 'hash',
		source => SOURCE_VALIDATOR,
		_notes => \@notes,
		_confidence => {
			input => $confidence,
		},
	};
}

# --------------------------------------------------
# _analyze_pod
#
# Purpose:    Parse POD documentation for a method
#             and extract parameter names, types,
#             constraints, and optionality from
#             multiple POD patterns.
#
# Entry:      $pod - string of POD content as
#                    returned by _extract_pod_before.
#                    May be undef or empty.
#
# Exit:       Returns a hashref of parameter name
#             to parameter spec hashref. Returns an
#             empty hashref if no POD is provided
#             or no parameters are found.
#
# Side effects: Carps when a semantic type is
#               detected, advising the caller to
#               set config->properties.
#               Logs progress to stdout when
#               verbose is set.
#
# Notes:      Three pattern strategies are tried
#             in order: (1) named Parameters section,
#             (2) inline $name - type format,
#             (3) =over/=item list. Parameters found
#             earlier take precedence over later
#             discoveries. Default values from POD
#             are merged in last.
# --------------------------------------------------
sub _analyze_pod {
	my ($self, $pod, $routine) = @_;

	return {} unless $pod;

	my %params;
	my $position_counter = 0;

	# Check for positional arguments in method signature
	# Pattern: =head2 method_name($arg1, $arg2, $arg3)
	if ($pod =~ /=head2\s+\w+\s*\(([^)]+)\)/s) {
		my $sig = $1;
		# Extract parameter names in order
		my @sig_params = $sig =~ /\$(\w+)/g;

		# Skip $self or $class
		shift @sig_params if @sig_params && $sig_params[0] =~ $INVOCANT_RE;

		# Assign positions
		foreach my $param (@sig_params) {
			$params{$param}{position} //= $position_counter;
			$self->_log("  POD: $param has position $params{$param}{position}");
			$position_counter++;
		}
	}

	$self->_log("  POD: Found $position_counter unnamed parameters to add to the position list");

	# Pattern 1: Parse line-by-line in Parameters section
	# First, extract the Parameters section
	my $param_section;
	if($pod =~ /(?:^|\n)(?:Parameters?|Arguments?|Inputs?)\s*:?\s*\n((?:(?:\s*[-*]\s+\S.*|\s*\$\w+\s*-\s*\S.*|\s*C<\$\w+>\s*-\s*\S.*)\n)+)/si) {
		$param_section = $1;
	} elsif($pod =~ /^=head\d+\s+(?:Parameters?|Arguments?|Inputs?)\b.*?\n(.*?)(?=^=head|\Z)/msi) {
		$param_section = $1;
	}
	if($param_section) {
		my $param_order = 0;

		$self->_log("  POD: Scan for named parameters in '$param_section'");
		# Now parse each line that starts with $varname
		foreach my $line (split /\n/, $param_section) {
			if ($line =~ /C<\$(\w+)>\s*\((Required|Mandatory)\)/i) {
				$params{$1}{optional} = 0;
				$self->_log("  POD: $1 marked required from item header");
			}

			# Match: $name - type (constraints), description
			# or:	$name - type, description
			# or:	$name - type
			if(($line =~ /^\s*\$(\w+)\s*-\s*(\w+)(?:\s*\(([^)]+)\))?\s*,?\s*(.*)$/i) ||
			   ($line =~ /^\s*C<\$(\w+)>\s*-\s*(\w+)(?:\s*\(([^)]+)\))?\s*,?\s*(.*)$/i)) {
				my ($name, $type, $constraint, $desc) = ($1, lc($2), $3, $4);

				# Clean up
				$desc =~ s/^\s+|\s+$//g if $desc;

				# Skip common non-parameters
				next if $name =~ /^(self|class|pkg|proto|klass|return|returns?)$/i;

				$params{$name} ||= { _source => SOURCE_POD };

				# If we haven't already assigned a position from the signature, use order in Parameters section
				unless (exists $params{$name}{position}) {
					$params{$name}{position} = $param_order++;
					$self->_log("  POD: $name has position $params{$name}{position} (from Parameters order)");
				}

				# Normalize type names
				$type = 'integer' if $type eq 'int';
				$type = 'number' if $type eq 'num' || $type eq 'float';
				$type = 'boolean' if $type eq 'bool';
				$type = 'arrayref' if $type eq 'array';
				$type = 'hashref' if $type eq 'hash';

				$params{$name}{type} = $type;

				# Parse constraints
				if($constraint) {
					$self->_parse_constraints($params{$name}, $constraint);
				}

				# Check for optional/required in description OR constraint.
				# Use word boundaries to avoid matching "optionally" as "optional".
				my $full_text = ($constraint || '') . ' ' . ($desc || '');
				if ($full_text =~ /\boptional\b/i) {
					$params{$name}{optional} = 1;
					$self->_log("  POD: $name marked as optional");
				} elsif ($full_text =~ /required|mandatory/i) {
					$params{$name}{optional} = 0;
					$self->_log("  POD: $name marked as required");
				}

				# Detect semantic types:
				if ($desc =~ /\b(email|url|uri|path|filename)\b/i) {
					# TODO: ensure properties is set to 1 in $config
					carp('Manually set config->properties to 1 in ', $self->{'input_file'});
					$params{$name}{semantic} = lc($1);
				}

				# Look for regex patterns
				if ($desc && $desc =~ m{matches?\s+(/[^/]+/|qr/.+?/)}i) {
					$params{$name}{matches} = $1;
					$params{$name}{_source} = SOURCE_POD;	# documentation, not a check
				}

				if(my $values = $self->_prose_memberof($desc)) {
					$params{$name}{memberof} = $values;
					$params{$name}{_source} = SOURCE_POD;	# documentation, not a check
					$self->_log("  POD: $name memberof from prose: " . join(', ', @{$values}));
				}

				$self->_log("  POD: Found parameter '$name' in parameters section, type=$type" .
						($constraint ? " ($constraint)" : '') .
						($desc ? " - $desc" : ''));
			}

			# Bullet list format: `- name: description` or
			# `- name1, name2: description`.  The code's signature gives
			# positions, if any; the list itself does not promise call order.
			if($line =~ /^\s*[-*]\s+([^:]+?)\s*:\s*(\S.*)$/) {
				my ($names_text, $desc) = ($1, $2);
				$desc =~ s/^\s+|\s+$//g;
				# `C<$file>` is the name file, and `count (integer, optional)`
				# names count: the parenthesised words describe it.
				$names_text =~ s/\b[CBIL]<+\s*([^<>]*?)\s*>+/$1/g;
				my @notes;
				push @notes, $1 while($names_text =~ s/\(([^()]*)\)/ /);
				my $notes = join(' ', @notes);
				for my $name ($names_text =~ /(?<![\w\$\@%])[\$\@%]?([A-Za-z_]\w*)/g) {
					next if $name =~ /^(?:self|class|pkg|proto|klass|returns?|and|or)$/i;
					$params{$name} ||= { _source => SOURCE_POD };
					my $p = $params{$name};
					$p->{type} //= _bullet_type($notes) // _bullet_type($desc) // 'string';
					if("$notes $desc" =~ /\boptional\b/i) {
						$p->{optional} = 1;
					} elsif("$notes $desc" =~ /\b(?:required|mandatory)\b/i) {
						$p->{optional} = 0;
					}
					if($desc =~ /\b(?:existing|readable|writable)\b/i && $desc =~ /\bdir(?:ectory)?\b/i) {
						$p->{semantic} = 'directory';
					} elsif($desc =~ /\b(?:existing|readable)\b/i && $desc =~ /\bfile\b/i) {
						$p->{semantic} = 'existing_file';
					}
					if(my $values = $self->_prose_memberof($desc)) {
						$p->{memberof} = $values;
						$p->{_source} = SOURCE_POD;
					}
					$self->_log("  POD: Found parameter '$name' in Parameters bullet list, type=" . ($p->{type} // 'unknown'));
				}
			}
		}
	}

	# Pattern 2: Also try the inline format in case Parameters: section wasn't found
	while ($pod =~ /\$(\w+)\s*-\s*(string|integer|int|number|num|float|boolean|bool|arrayref|array|hashref|hash|object|any)(?:\s*\(([^)]+)\))?\s*,?\s*(.*)$/gim) {
		my ($name, $type, $constraint, $desc) = ($1, lc($2), $3, $4);

		# Only process if we haven't already found this param in the Parameters section
		next if exists $params{$name};

		# Clean up description - remove leading/trailing whitespace
		$desc =~ s/^\s+|\s+$//g if $desc;

		# Skip common words that aren't parameters
		next if $name =~ /^(self|class|pkg|proto|klass|return|returns?)$/i;

		$params{$name} ||= { _source => SOURCE_POD };

		# Normalize type names
		$type = 'integer' if $type eq 'int';
		$type = 'number' if $type eq 'num' || $type eq 'float';
		$type = 'boolean' if $type eq 'bool';
		$type = 'arrayref' if $type eq 'array';
		$type = 'hashref' if $type eq 'hash';

		$params{$name}{type} = $type;

		# Parse constraints
		if ($constraint) {
			$self->_parse_constraints($params{$name}, $constraint);
		}

		# Check for optional/required in description.
		# Use word boundaries to avoid matching "optionally" as "optional".
		if ($desc) {
			if ($desc =~ /\boptional\b/i) {
				$params{$name}{optional} = 1;
			} elsif ($desc =~ /required|mandatory/i) {
				$params{$name}{optional} = 0;
			}

			# Look for regex patterns in description
			if ($desc =~ m{matches?\s+(/[^/]+/|qr/.+?/)}i) {
				$params{$name}{matches} = $1;
			}
		}

		if(my $values = $self->_prose_memberof($desc)) {
			$params{$name}{memberof} = $values;
			$params{$name}{_source} = SOURCE_POD;	# documentation, not a check
			$self->_log("  POD: $name memberof from prose: " . join(', ', @{$values}));
		}

		$self->_log("  POD: Found parameter '$name' in the inline documentation, type=$type" .
					($constraint ? " ($constraint)" : ''));
	}

	# Pattern 3: Parse =over /=item list of arguments, e.g. `=item * C<$name>`.
	# The sigil is required here: `=item * C<field>` without one usually
	# documents a returned key or an internal field, not an argument.
	#
	# Inside an Arguments section the sigil is optional: some modules write
	# `=item * C<mutation_results>` for a real argument.  Add the sigil for
	# those items only, so a Returns list elsewhere still cannot name an
	# argument.
	my $item_pod = $pod;
	$item_pod =~ s{
		(?:^=head[2-6]\s+arguments?\b)
		(.*?)
		(?=^=head[1-6]\b|\z)
	}{
		my $section = $&;
		my ($over_depth, @lines) = (0);
		for my $line (split /\n/, $section, -1) {
			if($line =~ /^=over\b/) {
				$over_depth++;
			} elsif($line =~ /^=back\b/) {
				$over_depth-- if $over_depth > 0;
			} elsif($over_depth <= 1) {
				$line =~ s{^=item(\s+(?:\*\s+)?)C<\s*([A-Za-z_]\w*)\s*>}{
					'=item' . $1 . 'C<$' . $2 . '>'
				}gme;
			}
			push @lines, $line;
		}
		join("\n", @lines);
	}msgeix;

	while ($item_pod =~ /=item\s+(?:\*\s*)?(?:C<)?\$(\w+)\b(?:>)?\s*(?:-.*)?\n?(.*?)(?==item|\=back|\=head)/sig) {
		my $name = $1;
		my $desc = $2;

		# Never allow empty or undefined parameter names
		next unless defined $name && length $name;

		$desc =~ s/^\s+|\s+$//g;

		# Skip common non-parameters
		next if $name =~ /^(self|class|pkg|proto|klass|return|returns?)$/i;

		$params{$name} ||= { _source => SOURCE_POD };

		# `=item C<$name> (arrayref of strings, required)` puts the type
		# in parentheses, sometimes followed by `of ...`.
		(my $type_desc = $desc) =~ s/\A\(([^)]+)\).*\z/$1/s;

		# Explicit typed form only:
		#	$param - type (constraints)
		if ($type_desc =~ /^\s*(scalar|string|integer|int|number|num|float|boolean|bool|array|arrayref|hash|hashref|any)\b(?:\s+of\s+\w+)?(?:\s*\(([^)]+)\))?/i) {
			my $type = lc($1);
			my $constraint = $2;

			# Normalize type names
			$type = 'string' if $type eq 'scalar';
			$type = 'integer' if $type eq 'int';
			$type = 'number' if $type eq 'num' || $type eq 'float';
			$type = 'boolean' if $type eq 'bool';
			$type = 'arrayref' if $type eq 'array';
			$type = 'hashref' if $type eq 'hash';

			$params{$name}{type} = $type;
			if(my $shape = _pod_nested_input_shape($type, $type_desc)) {
				$params{$name}{schema} = $shape;
			}

			if ($constraint) {
				$self->_parse_constraints($params{$name}, $constraint);
			}

			$self->_log("  POD: Explicit type '$type' for $name");
		} else {
			# Heuristic inference from description text
			if ($desc =~ /\bstring\b/i) {
				$params{$name}{type} = 'string';
			} elsif ($desc =~ /\b(int|integer)\b/i) {
				$params{$name}{type} = 'integer';
			} elsif ($desc =~ /\b(num|number|float)\b/i) {
				$params{$name}{type} = 'number';
			} elsif ($desc =~ /\b(bool|boolean)\b/i) {
				$params{$name}{type} = 'boolean';
			} elsif ($desc =~ /\bhashref\b/i) {
				# "either a path or an already decoded hashref": the harness
				# can build a hashref, so prefer it over the default string.
				$params{$name}{type} = 'hashref';
			}
		}

		# Check for optional/required in description.
		# Use word boundaries to avoid matching "optionally" as "optional".
		# Ignore code spans: a description that mentions the parameter name
		# C<optional> (CoverageGuidedFuzzer's schema) is not saying the
		# parameter itself is optional, and can still say "Required."
		my $optionality_text = $desc;
		$optionality_text =~ s/\b[CBIL]<[^>]*>//g;
		if ($optionality_text =~ /\boptional\b/i) {
			$params{$name}{optional} = 1;
		} elsif ($optionality_text =~ /\b(?:required|mandatory)\b/i) {
			$params{$name}{optional} = 0;
		}

		# Look for regex patterns
		if ($desc =~ m{matches?\s+(/[^/]+/|qr/.+?/)}i) {
			$params{$name}{matches} = $1;
			$params{$name}{_source} = SOURCE_POD;	# documentation, not a check
		}

		(my $prose = $desc) =~ s/\A\s*\([^)]*\)\s*//s;
		my $member_type = $params{$name}{type} // '';
		if($member_type !~ /^(?:object|arrayref|hashref|coderef)$/ && (my $values = $self->_prose_memberof($prose))) {
			$params{$name}{memberof} = $values;
			$params{$name}{_source} = SOURCE_POD;	# documentation, not a check
			$self->_log("  POD: $name memberof from prose: " . join(', ', @{$values}));
		}

		$self->_log("  POD: Found parameter '$name' from =item list");
	}

	# Extract default values from POD
	my $pod_defaults = $self->_extract_defaults_from_pod($pod);
	foreach my $param (keys %$pod_defaults) {
		if (exists $params{$param}) {
			$params{$param}{_default} = $pod_defaults->{$param};
			$params{$param}{optional} = 1 unless defined $params{$param}{optional};
			$self->_log(sprintf("  POD: %s has default value: %s",
				$param,
				defined($pod_defaults->{$param}) ? $pod_defaults->{$param} : 'undef'
			));
		}
	}

	# Default undocumented optionality: documented params are REQUIRED unless stated otherwise
	for my $name (keys %params) {
		next if $name =~ $INVOCANT_RE;

		# TODO: if optionality was never explicitly set, assume required.
		# Currently disabled as it breaks some schemas — revisit in a future pass.
		# if (!exists $params{$name}{optional}) {
			# $params{$name}{optional} = 0;
			# $self->_log("  POD: $name assumed required (no optional/default specified)");
		# }
	}

	# Pattern 0: =head3|4 Input formal spec — highest-priority type source.
	# Runs last so positional matching can use positions set by earlier patterns.
	# Accepts positional array format: [ {type=>'...'}, ... ]
	# and named hash format:           { name => {type=>'...'}, ... }
	if ($pod =~ /=head[34]\s+Input\b(.*?)(?==head|\z)/si) {
		my $block = $1;
		$block =~ s/\A\s+//;
		# The spec may follow introductory prose and comment lines: start at
		# the first line that opens the structure.
		$block =~ s/\A.*?^[ \t]+(?=[\[\{])//ms unless($block =~ /\A[\[\{]/);

		if ($block =~ /\A\[/) {
			# Positional format: each {…} maps to the param at that array index.
			my $idx = 0;
			while ($block =~ /(\{(?:[^{}]++|(?1))*+\})/g) {
				my $body = substr($1, 1, -1);
				my $spec = _own_spec_text($body);
				my ($name) = grep { ($params{$_}{position} // -1) == $idx }
				             keys %params;
				if (defined $name) {
					$params{$name}{_source} = SOURCE_INPUT_SPEC;
					if (my $t = $self->_map_formal_input_type($spec)) {
						$params{$name}{type} = $t;
						$self->_log("  POD: $name type '$t' from =head Input (positional $idx)");
					}
					if(defined(my $opt = _spec_optionality($spec))) {
						$params{$name}{optional} = $opt;
					}
					if(my $nested = $self->_formal_nested_schema($body)) {
						$params{$name}{schema} = $nested;
					}
				}
				$idx++;
			}
		} elsif ($block =~ /\A\{/) {
			# Named format: each 'name => {…}' entry maps directly by name.
			for my $entry (_top_level_hash_entries(substr($block, 1))) {
				my ($name, $body) = @{$entry};
				next if $name =~ $INVOCANT_RE;
				my $spec = _own_spec_text($body);
				$params{$name} //= { _source => SOURCE_INPUT_SPEC };
				$params{$name}{_source} = SOURCE_INPUT_SPEC;
				if(my $nested = $self->_formal_nested_schema($body)) {
					$params{$name}{schema} = $nested;
				}
				if (my $t = $self->_map_formal_input_type($spec)) {
					$params{$name}{type} = $t;
					$self->_log("  POD: $name type '$t' from =head Input (named)");
				}
				if(defined(my $opt = _spec_optionality($spec))) {
					$params{$name}{optional} = $opt;
				}
				if ($spec =~ /\bmemberof\s*=>\s*\[([^\]]*)\]/i) {
					my $list_str = $1;
					my @vals;
					while ($list_str =~ /['"]([^'"]*)['"]/g) {
						push @vals, $1;
					}
					if(@vals) {
						$params{$name}{memberof} = \@vals;
						# The list is documentation: the code may accept more.
						$params{$name}{_source} = SOURCE_INPUT_SPEC;
					}
				}
				if ($spec =~ /\bmin\s*=>\s*(-?\d+(?:\.\d+)?)/i) {
					$params{$name}{min} = $1 + 0;
				}
				if ($spec =~ /\bmax\s*=>\s*(-?\d+(?:\.\d+)?)/i) {
					$params{$name}{max} = $1 + 0;
				}
				# A documented size is a claim about valid input, not a check
				# the routine has been seen to make: NameCase's spec says
				# min => 1 while its code accepts [].  The harness still uses
				# the bound to build valid data, but generates no outside case.
				if(exists($params{$name}{min}) || exists($params{$name}{max})) {
					$params{$name}{_source} = SOURCE_INPUT_SPEC;
				}
				if ($spec =~ /\bisa\s*=>\s*['"]([^'"]+)['"]/i) {
					$params{$name}{isa} = $1;
				}
			}
			# Two or more documented names signal a hash/named API, and
			# positional info from signature analysis is then not meaningful:
			# it causes "param X missing position" errors when params are
			# mixed.  A lone name may instead label the first positional
			# argument, which _positional_pod_input decides once the body is
			# known.
			delete $params{$_}{position} for keys %params;
		}

		# A human-readable table names each parameter once, as
		# `lat : number  -90 .. 90` or `$path SCALAR  a readable .json file`.
		# It is a formal specification like the structures above, so the type
		# it gives is documented rather than a check the code was seen to make.
		$self->_apply_pod_input_table($block, \%params, $routine);

		# Some input specs are a bare list of `name => { ... }` entries with no
		# outer braces, as Database::Join's new() has.  Parsing the whole bare
		# list would read unrelated examples in the block, so only the
		# unambiguous required flag is taken from it; the parameter itself is
		# described by the validator, signature or prose.  A structured spec
		# was read above, and only top-level entries count: a nested
		# properties entry's required flag belongs to that property.
		unless($block =~ /\A[\[\{]/) {
			for my $entry (_top_level_hash_entries($block)) {
				my ($bare_name, $bare_spec) = @{$entry};
				next if $bare_name =~ $INVOCANT_RE;
				my $own = _own_spec_text($bare_spec);
				next unless $own =~ /\brequired\s*=>\s*(0|1)/i;
				next if $own =~ /\boptional\s*=>\s*(?:0|1)/i;
				$params{$bare_name} //= { _source => SOURCE_INPUT_SPEC };
				$params{$bare_name}{optional} = 1 - ($1 + 0);

				# The comment lines under the entry describe its shape.
				my ($desc) = $block =~ /(?:^|\n)[ \t]*\Q$bare_name\E\s*=>[^\n]*(?:\n[ \t]+[^\n#][^\n]*)*\n((?:[ \t]*#[^\n]*(?:\n|\z))+)/;
				my ($bare_type) = $own =~ /\btype\s*=>\s*'?(\w+)/;
				if(my $shape = _pod_nested_input_shape($bare_type // '', $desc)) {
					$params{$bare_name}{schema} = $shape;
				}
			}
		}

		# A formal Input spec is authoritative about which parameters exist:
		# prose =item entries elsewhere in the POD (for example a $dist example
		# in provenance) are not arguments unless that block names them.
		my @formal = grep { ($params{$_}{_source} // '') eq SOURCE_INPUT_SPEC } keys %params;
		if(@formal) {
			my %seen = map { $_ => 1 } @formal;
			for my $name (keys %params) {
				next if $seen{$name};
				next unless(($params{$name}{_source} // '') eq SOURCE_POD);
				delete $params{$name} unless($block =~ /\b\Q$name\E\b/);
			}
		}
	}

	# Documented value lists in =item prose, e.g.
	#	=item * C<$colour> - one of red, green or blue
	# Run after the formal =head Input spec, which can be the only place a
	# parameter is named (strict_pod is such a parameter): the prose list
	# then still reaches it.  Only parameters already found are updated:
	# a Returns section also uses =item, and its entries are outputs.
	while ($pod =~ /=item\s+(?:\*\s*)?(?:C<\$?(\w+)>|\$(\w+))\s*-?\s*((?:[^\n]*\n)*?)(?==item|\=back|\=head)/gi) {
		my ($name, $text) = ($1 // $2, $3);
		next unless $params{$name};
		if(!defined($params{$name}{semantic})) {
			if($text =~ /\b(?:existing|readable|writable)\b[^\n.;]*\bdir(?:ectory)?\b|\bdir(?:ectory)?\b[^\n.;]*\b(?:existing|readable|writable)\b/i) {
				$params{$name}{semantic} = 'directory';
				$params{$name}{type} //= 'string';
			} elsif($text =~ /\b(?:existing|readable)\b[^\n.;]*\bfile\b/i) {
				$params{$name}{semantic} = 'existing_file';
				$params{$name}{type} //= 'string';
			}
		}
		next if defined($params{$name}{memberof});
		my $member_type = $params{$name}{type} // '';
		next if $member_type =~ /^(?:object|arrayref|hashref|coderef)$/;

		if(my $values = $self->_prose_memberof($text)) {
			$params{$name}{memberof} = $values;
			$params{$name}{_source} = SOURCE_POD;	# documentation, not a check
			$self->_log("  POD: $name memberof from prose: " . join(', ', @{$values}));
		}
	}

	$self->_sanitize_parameter_names(\%params, 'POD analysis');
	return \%params;
}

# --------------------------------------------------
# _map_formal_input_type
#
# Purpose:    Extract and normalise the type string
#             from a parameter spec fragment such as
#             "type => 'scalar | scalarref'".
#             Handles union types by returning the
#             canonical ATG type for the first
#             recognised alternative.
#
# Entry:      $spec - text content of a { } block
#                     from a =head3|4 Input spec.
#
# Exit:       Canonical type string, or undef when
#             no 'type' key is present or the value
#             is not a recognised type name.
# --------------------------------------------------
sub _map_formal_input_type {
	my ($self, $spec) = @_;
	my @raw;
	if($spec =~ /\btype\s*=>\s*\[([^\]]*)\]/i) {
		@raw = ($1 =~ /['"]([^'"]+)['"]|([A-Z_]+)/g);
		@raw = grep { defined } @raw;
	} elsif($spec =~ /\btype\s*=>\s*(?:['"]([^'"]+)['"]|([A-Z_]+))/i) {
		@raw = (defined($1) ? $1 : $2);
	} else {
		return undef;
	}

	my %map = (
		scalar    => 'string',
		scalarref => 'string',
		stringref => 'string',
		string_ref=> 'string',
		str       => 'string',
		string    => 'string',
		int       => 'integer',
		integer   => 'integer',
		num       => 'number',
		number    => 'number',
		float     => 'number',
		bool      => 'boolean',
		boolean   => 'boolean',
		array     => 'arrayref',
		arrayref  => 'arrayref',
		hash      => 'hashref',
		hashref   => 'hashref',
		object    => 'object',
		any       => 'any',
		undef     => 'undef',
		coderef   => 'coderef',
	);

	for my $value (@raw) {
		my $raw = lc($value);
		$raw =~ s/\s+//g;
		for my $t (split /\|/, $raw) {
			return $map{$t} if exists $map{$t};
		}
	}
	return undef;
}

# --------------------------------------------------
# _apply_pod_input_table
#
# Purpose:    Read a =head3|4 Input section written as a table, one
#             `name : type ...` (or `$name SCALAR ...`) line per parameter,
#             and record the type each one documents.
#
# Entry:      $block  - text of the Input section.
#             $params - parameters found so far; updated in place.
#
# Exit:       Returns the number of parameters the table describes.
#
# Notes:      The table is a formal input specification, so its type is
#             documented: the harness builds valid data from it instead of
#             expecting a wrong-typed value to die.  A range in the entry,
#             such as `-90 .. 90`, is a documented bound, and "optional" or
#             "default" makes the parameter optional.
# --------------------------------------------------
# --------------------------------------------------
# _pod_documents_class_invocant
#
# Purpose:    Say whether a method's POD INPUT section documents a $class
#             invocant, which makes the routine a class method.
#
# Entry:      $pod - the method's POD text.
#
# Exit:       Returns 1 when the INPUT section names $class, 0 otherwise.
# --------------------------------------------------
sub _pod_documents_class_invocant {
	my ($self, $pod) = @_;

	return 0 unless defined($pod) && length($pod);

	# Prose can state the invocant when the INPUT table names only the
	# arguments, as Geocode::file_cache does ("This is a B<class method>").
	# A code span may be an error message ("Reset is a class method").
	(my $prose = $pod) =~ s/\bC<[^<>]*>/''/g;
	return 1 if $prose =~ /\b(?:is|are)\s+(?:a\s+|an\s+)?(?:B<)?class\s+methods?\b/i;

	return 0 unless $pod =~ /=head[34]\s+Input\b(.*?)(?==head|\z)/si;

	# `$class   SCALAR   the class (called as a class method)` and
	# `class : SCALAR` are both written this way.
	return (($1 =~ /^\s*\$?class\b/mi) ? 1 : 0);
}

# --------------------------------------------------
# _strip_literals
#
# Purpose:    Remove quoted strings and regex literals from a code fragment
#             before looking for arithmetic operators in it.  A '-' in
#             'Period-over-period', a '%' in sprintf '%04d', or a '/' in
#             /[0-9%]/ is text, not arithmetic, and reading it as an operator
#             typed string arguments and string-returning routines as numbers.
#
# Entry:      $code - source fragment (a parameter body or a return value).
#
# Exit:       The fragment with each quoted string, word list and regex
#             replaced by ''.  Undef is treated as an empty fragment.
# --------------------------------------------------
sub _strip_literals {
	my ($self, $code) = @_;

	return '' unless defined($code);

	my $doc = $self->_ppi($code) or return $code;
	return join '', map {
		($_->isa('PPI::Token::Quote') || $_->isa('PPI::Token::QuoteLike') || $_->isa('PPI::Token::Regexp'))
			? "''" : $_->content
	} $doc->tokens;
}

# --------------------------------------------------
# _strip_comments
#
# Purpose:    Remove Perl comments from a code fragment before it is scanned
#             for parameters.  A comment may quote an example signature;
#             reading it as code invents parameters the routine does not take
#             (an example in extract_all() once added $password to its schema).
#
# Entry:      $code - source fragment (a method body).
#             $node - optional PPI node for the same code, to save parsing it.
#
# Exit:       The fragment with each comment removed.  A heredoc becomes '':
#             PPI keeps its body apart from its marker, and a marker alone
#             would swallow the rest of the routine when parsed again.
#             Undef is treated as an empty fragment.
# --------------------------------------------------
sub _strip_comments {
	my ($code, $node) = @_;

	return '' unless defined($code);

	$node = PPI::Document->new(\$code) unless($node && $node->can('tokens'));
	return $code unless $node;

	return join '', map {
		$_->isa('PPI::Token::Comment') ? ''
			: $_->isa('PPI::Token::HereDoc') ? "''"
			: $_->content
	} $node->tokens;
}

# --------------------------------------------------
# _pod_input_prose_type
#
# Purpose:    Name the type a one-line description of an input value gives,
#             for the `$value # string` form of an Input table.
#
# Entry:      $text - the description after the '#'.
#
# Exit:       Canonical type string, or undef when it names none.
# --------------------------------------------------
sub _pod_input_prose_type {
	my ($text) = @_;

	return undef unless defined($text);
	return 'arrayref' if $text =~ /\barrayref\b|\barray\s+of\b|\blist\s+of\b/i;
	return 'hashref'  if $text =~ /\bhashref\b|\bhash\s+of\b/i;
	return 'boolean'  if $text =~ /\bboolean\b|\bbool\b/i;
	return 'integer'  if $text =~ /\binteger\b|\bint\b/i;
	return 'number'   if $text =~ /\bnumber\b|\bfloat\b/i;
	return 'string'   if $text =~ /\bstring\b|\btext\b/i;
	return 'string'   if $text =~ /\A\d[\d_]*\s+(?:bytes?|octets?|characters?|chars?)\b/i;
	return undef;
}

# --------------------------------------------------
# _pod_input_hash_dump
#
# Purpose:    Read an Input section written as the Perl
#             hash it documents, one outer key per
#             parameter:
#
#                 {
#                     name     => { type => 'string', optional => 1 },
#                     strategy => { type => HASHREF, optional => 0 },
#                 }
#
#             Only the outer keys are parameters; an inner
#             key describes its parameter.  Lines outside
#             those hashes ("Valid and invalid input, by
#             partition:") are prose.
#
# Entry:      $block - the Input section's text.
#
# Exit:       A list of [ $name, \%fields, $body ] in document
#             order, the fields being the entry's own, or an empty list when the section is
#             not a hash dump.
# --------------------------------------------------
sub _pod_input_hash_dump {
	my ($block) = @_;

	my @rows;
	my ($name, $body, $depth) = (undef, '', 0);

	for my $line (split(/\n/, $block)) {
		my $added;
		if(!defined($name)) {
			next unless $line =~ /^\s*['"]?(\w+)['"]?\s*=>\s*\{(.*)$/;
			($name, $body, $depth) = ($1, '', 1);
			$added = $2;
		} else {
			$added = $line;
		}

		$body .= ' ' . $added;
		$depth += ($added =~ tr/{//) - ($added =~ tr/}//);
		next if $depth > 0;

		push @rows, [ $name, _pod_input_hash_fields(_own_spec_text($body)), $body ] if $depth == 0;
		undef $name;
		$body = '';
		$depth = 0;
	}

	# A lone `schema => { last => { ... }, ... }` with no type of its own is
	# the validator's argument, so the parameters are the keys inside it.
	if((@rows == 1) && ($rows[0][0] eq 'schema') && !defined($rows[0][1]{type})) {
		my @inner = map { [ $_->[0], _pod_input_hash_fields(_own_spec_text($_->[1])), $_->[1] ] }
			_top_level_hash_entries($rows[0][2]);
		return @inner if @inner;
	}

	return @rows;
}

sub _pod_input_hash_fields {
	my ($body) = @_;

	my %fields;
	# Keys are often quoted ('type' => 'boolean'), so the quote before =>
	# belongs to the key.
	while($body =~ /'?(\w+)'?\s*=>\s*'?([A-Za-z0-9_:.]+)'?/g) {
		$fields{$1} = $2;
	}
	# An enum names the documented values; the bare-word scan above cannot
	# read the list, so record it separately.
	if($body =~ /\benum\s*=>\s*\[([^\]]*)\]/) {
		my @values = $1 =~ /['"]([^'"]+)['"]/g;
		$fields{enum} = \@values if(@values);
	}
	if($body =~ /\bmemberof\s*=>\s*\[([^\]]*)\]/) {
		my @values = $1 =~ /['"]([^'"]+)['"]/g;
		$fields{memberof} = \@values if(@values);
	}
	# A qr// keeps its modifiers as an inline (?flags:...) group, since the
	# schema stores the pattern as a string.
	if($body =~ /\bmatches\s*=>\s*(?:qr\s*(?:\/((?:\\.|[^\/\\])*)\/|\{((?:\\.|[^\}\\])*)\}|!((?:\\.|[^!\\])*)!|\|((?:\\.|[^|\\])*)\||\(((?:\\.|[^)\\])*)\)|\[((?:\\.|[^\]\\])*)\])([msixn]*)|'([^']*)'|"([^"]*)")/) {
		my ($flags, $pattern) = ($7, $1 // $2 // $3 // $4 // $5 // $6);
		if(defined($pattern)) {
			$pattern = "(?$flags:$pattern)" if(length($flags) && length($pattern));
		} else {
			$pattern = $8 // $9;
		}
		$fields{matches} = $pattern if defined($pattern) && length($pattern);
	}

	return \%fields;
}

# The shape of the rows in an arrayref argument, from a sentence such as
# "Each element of C<$data> is C<[ Str, Num ]>" in its Input section.  A list
# of specs describes a row by position.  Undef when a listed type is unknown.
sub _pod_element_list
{
	my ($name, $block) = @_;

	return undef unless($block =~ /\bEach\s+element\s+of\s+(?:C<)?\\?[\$\@]?\Q$name\E>?\s*(?:is|:)\s*(?:C<)?\[([^\]]+)\]/);

	my %types = (
		str => 'string', num => 'number', int => 'integer', bool => 'boolean',
		hashref => 'hashref', arrayref => 'arrayref',
	);
	my @row;
	for my $word (split /,/, $1) {
		my ($type) = $word =~ /\A\s*(\w+)/;
		$type = $types{lc($type // '')} or return undef;
		push @row, { type => $type };
	}
	return @row ? { type => 'arrayref', schema => \@row } : undef;
}

# The shape of a documented nested argument, read from the comment lines
# under its Input entry: "Arrayref of {col, op, val} predicate hashrefs" is
# an array of hashes with those keys, and "index => criteria hashref" is a
# hash whose values are hashes.  A type-less element spec maps key names to
# their specs, which is how the harness builds a fixed-key hash.
sub _pod_nested_input_shape {
	my ($type, $desc) = @_;

	return undef unless(defined($type) && length($type));
	return undef unless(defined($desc) && !ref($desc) && length($desc));

	if(($type eq 'arrayref') && $desc =~ /\bof\s+\{([^}]+)\}/i) {
		my %element;
		for my $key ($1 =~ /(\w+)/g) {
			my %spec = (type => 'string');
			# "op -- one of: eq, ne, ..." is the documented domain.
			if($desc =~ /\b\Q$key\E\s*--\s*one\s+of:\s*([^\n]+)/i) {
				my @values = map { s/\A\s+|\s+\z//gr } split /,/, $1;
				$spec{memberof} = \@values if(@values);
			}
			$element{$key} = \%spec;
		}
		return { %element } if(%element);
	}

	# "Arrayref of insight hashrefs" (Database::BI::Summary's insights) holds
	# hashes, not the strings a bare arrayref would otherwise be given.
	if(($type eq 'arrayref') && $desc =~ /\bhashrefs?\b/i) {
		return { type => 'hashref' };
	}

	return { type => 'hashref' }
		if(($type eq 'hashref') && $desc =~ /=>\s*\w+\s+hashref\b/i);

	return undef;
}

# `10_000` is the number 10000 written for a reader, not a string with
# underscores in it.
sub _undigitised {
	my ($number) = @_;

	return undef unless defined($number);
	$number =~ s/_//g;
	return $number + 0;
}

sub _apply_pod_input_table {
	my ($self, $block, $params, $routine) = @_;

	my %types = (
		scalar    => 'string',
		str       => 'string',
		string    => 'string',
		int       => 'integer',
		integer   => 'integer',
		num       => 'number',
		number    => 'number',
		float     => 'number',
		bool      => 'boolean',
		boolean   => 'boolean',
		array     => 'arrayref',
		arrayref  => 'arrayref',
		hash      => 'hashref',
		hashref   => 'hashref',
		object    => 'object',
		coderef   => 'coderef',
		code      => 'coderef',
		any       => 'any',
	);

	# The section may document the interface as the Perl hash it is:
	#
	#     {
	#         name     => { type => 'string', optional => 1 },
	#         strategy => { type => HASHREF, optional => 0 },
	#     }
	#
	# Its outer keys are the parameters, in order, and their type and
	# optionality are stated rather than inferred.  Prose elsewhere in the
	# section is not a row.
	if(my @dump = _pod_input_hash_dump($block)) {
		my $count = 0;
		for my $row (@dump) {
			my ($name, $fields, $body) = @{$row};
			next if $name =~ /^(?:self|class|pkg|proto|klass|returns?)$/i;

			# A hash documents named arguments, not call order: whether the
			# routine takes them positionally is the code's business, so the
			# call positions (if any) come from its signature.
			my $p = $params->{$name} //= {};

			if(defined($fields->{type})) {
				my $type = $types{lc($fields->{type})};
				$p->{type} = $type if defined($type);
			}
			# Record only what the hash states: _determine_optional_status
			# makes an argument required when its spec says nothing.
			my $stated = $fields->{optional} // $fields->{nullable};
			$p->{optional} = ($stated ? 1 : 0) if defined($stated);
			$p->{isa} = $fields->{isa}
				if defined($fields->{isa}) && $fields->{isa} !~ /\Aundef\z/i;
			$p->{can} = $fields->{can} if defined($fields->{can});
			# The documented values are the domain: a generated string outside
			# them is an error the routine promises to reject.
			my $memberof = $fields->{memberof} // $fields->{enum};
			$p->{memberof} = $memberof
				if ref($memberof) eq 'ARRAY' && @$memberof;
			$p->{matches} = $fields->{matches}
				if defined($fields->{matches}) && length($fields->{matches});
			$p->{semantic} = $fields->{semantic}
				if defined($fields->{semantic}) && $fields->{semantic} =~ /\A(?:directory|existing_file|bytes)\z/;
			$p->{min} = $fields->{min} + 0
				if defined($fields->{min}) && $fields->{min} =~ /\A-?\d/;
			$p->{max} = $fields->{max} + 0
				if defined($fields->{max}) && $fields->{max} =~ /\A-?\d/;
			$p->{_source} = SOURCE_INPUT_SPEC;
			if(my $nested = $self->_formal_nested_schema($body)) {
				$p->{schema} = $nested;
			}

			if((($p->{type} // '') eq 'arrayref') && !$p->{schema} && (my $row_shape = _pod_element_list($name, $block))) {
				$p->{schema} = $row_shape;
			}

			# The comment lines under the row describe the documented shape.
			# "Arrayref of {col, op, val} predicate hashrefs" fixes the element
			# keys (Database::Join::new's mandatory_filters), and a hashref
			# documented as "index => criteria hashref" holds hashrefs rather
			# than the strings a bare hashref would otherwise be given.
			my ($desc) = $block =~ /(?:^|\n)[ \t]*\Q$name\E\s*=>[^\n]*\n((?:[ \t]*#[^\n]*(?:\n|\z))+)/;
			if(my $shape = _pod_nested_input_shape($p->{type}, $desc)) {
				$p->{schema} = $shape;
			}

			$self->_log('  POD: ' . $name . ' type '
				. (defined($p->{type}) ? "'$p->{type}'" : '(none)')
				. ' from the Input hash');
			$count++;
		}

		return $count if $count;
	}

	my @found;
	my %row_text;

	# The table lists the arguments in call order, so it gives their positions.
	my $position = 0;
	my $row_routine;

	# A row can name several parameters at once: `$spec, $mtime, $size   # as
	# for path`.  Each is an argument of the routine, in this order, described
	# by the rest of the row, so the row is read once per name.
	my @lines;
	for my $line (split(/\n/, $block)) {
		if($line =~ /^(\s{0,8})(\\?[\$\@%]\w+\s*,\s*(?:\\?[\$\@%]\w+\s*,\s*)*\\?[\$\@%]\w+)\s*(.*)$/) {
			my ($indent, $names, $rest) = ($1, $2, $3);
			push @lines, map { $indent . $_ . " $rest" } ($names =~ /\\?([\$\@%]\w+)/g);
		# `id, results, checks ([ { alias, op, value } ]), now : required`
		# groups several names on one row.  Expand each name into its own
		# row, keeping any parenthesised shape as its specification.
		} elsif($line =~ /^(\s{0,8})(.+?)\s*:\s*(required|optional)\b\s*$/i) {
			my ($names, $opt) = ($2, lc($3));
			my @expanded;
			my $ok = 1;
			for my $item (_split_top_level($names)) {
				$item =~ s/\A\s+|\s+\z//g;
				next unless length $item;
				unless($item =~ /^([A-Za-z_]\w*)(?:\s*(\(.*\)))?\s*$/) {
					$ok = 0;
					last;
				}
				my ($name, $desc) = ($1, $2);
				my $spec = $opt;
				if(defined($desc) && $desc =~ /^\(\s*\[\s*\{([^}]+)\}\s*\]\s*\)$/) {
					$spec = "arrayref of { $1 } $opt";
				} elsif(defined($desc) && (my $type = _pod_input_prose_type($desc))) {
					$spec = "$type $opt";
				}
				push @expanded, "\x01$name\x01$spec";
			}
			if($ok && @expanded) {
				push @lines, @expanded;
			} else {
				push @lines, $line;
			}
		} else {
			push @lines, $line;
		}
	}

	for my $line (@lines) {
		my ($name, $spec, $prose);

		if($line =~ /^\x01(\w+)\x01(.*)$/) {
			($name, $spec) = ($1, $2);
		# One block can document several helpers, each row prefixed with the
		# routine it belongs to: `compile_pattern: $pattern   # string`.
		} elsif($line =~ /^\s{0,8}(\w+)\s*:\s*\\?[\$\@%](\w+)\s+#\s*(\S.*)$/) {
			($row_routine, $name, $spec, $prose) = ($1, $2, $3, 1);
		# The section's own indentation is stripped from its first line, so no
		# leading space is required.  `$name : type`, `$name => type`, and the
		# sigil forms `\@rows arrayref ...` / `\%models => hashref ...` all
		# name a parameter and give its type; the sigil rows were previously
		# skipped, leaving those parameters to the inferred code types.
		} elsif($line =~ /^\s{0,8}\\?[\$\@%]?(\w+)\s*(?::|=>)\s*(\S.*)$/) {
			($name, $spec) = ($1, $2);
			# A prose line can look like a row ("Effect: on the array
			# backend ..."); only a value that begins with a documented type
			# declares an argument.  A type can be written quoted
			# ("'string',") or with a sigil first, and an exact size in
			# bytes or characters ("16 bytes ...") declares a string.
			(my $first = $spec) =~ s/\A['"]//;
			($first) = $first =~ /\A([A-Za-z]+)/;
			next unless((defined($first) && exists($types{lc($first)}))
				|| $spec =~ /\A\d[\d_]*\s+(?:bytes?|octets?|characters?|chars?)\b/i);
		} elsif($line =~ /^\s{0,8}\\?[\$\@%](\w+)\s+(SCALAR|ARRAYREF|HASHREF|CODEREF|CODE|OBJECT|GLOB)\b\s*,?\s*(.*)$/i) {
			($name, $spec) = ($1, "$2 $3");
		} elsif($line =~ /^\s*\\?[\$\@%](\w+)\s+#\s*(\S.*)$/) {
			# `\t$value   # string`, or a wider indent under a routine's
			# first row: the comment describes the value.
			($name, $spec, $prose) = ($1, $2, 1);
		} elsif($line =~ /^\s{0,8}\\?[\$\@%](\w+)\s+(\S.*)$/) {
			# `\@rows    arrayref of hashrefs   # required; ...`: the type
			# follows the parameter, in lower case.
			($name, $spec, $prose) = ($1, $2, 1);
		} else {
			next;
		}

		# Another routine's rows are not this routine's arguments.
		next if defined($routine) && defined($row_routine) && $row_routine ne $routine;

		next if $name =~ /^(?:self|class|pkg|proto|klass|returns?)$/i;

		# A quoted type ('arrayref',) is written the same way as a bare one:
		# the quote belongs to the value, not to the type's name.
		(my $typed_spec = $spec) =~ s/\A['"]//;
		my ($type_word) = $typed_spec =~ /\A([A-Za-z]+)/;
		my $type;
		if($prose) {
			# In a comment the first word is prose, not a type: `$spec # any
			# spec string, or undef` documents a string, though its first word
			# is "any".  The type is the one the description names.
			$type = _pod_input_prose_type($spec);
			$type = $types{lc($type_word)} if(!defined($type) && defined($type_word));
		} else {
			$type = defined($type_word) ? $types{lc($type_word)} : undef;
			$type //= _pod_input_prose_type($spec);
		}

		# The row documents the argument, so it exists and has this call
		# position even when the description names no type the extractor
		# recognises; the code's type then stands rather than the row
		# claiming a constraint it does not state.
		my $p = $params->{$name} //= {};
		$p->{position} = $position++ unless defined $p->{position};
		$p->{type} = $type if defined($type);
		$p->{_source} = SOURCE_INPUT_SPEC;
		$row_text{$name} = $spec;

		# The row's own comment describes the documented shape: an arrayref
		# of "insight hashrefs" holds hashes rather than strings.
		if(my $shape = _pod_nested_input_shape($type, $spec)) {
			$p->{schema} = $shape;
		}

		if($spec =~ /\boptional\b/i || $spec =~ /\bdefault\b/i) {
			$p->{optional} = 1;
		} else {
			# Required, whether or not the row says so
			$p->{optional} = 0;
		}

		# `one or more` and `at least one` state the same size floor: an
		# empty list is the documented error, so say so rather than letting
		# the harness treat [] as a legal value.  A list that must hold at
		# least one element cannot be left out either, so it is required
		# unless the row itself says optional.
		if(defined($type) && $type eq 'arrayref' && $spec =~ /\b(?:one\s+or\s+more|at\s+least\s+one|non-empty)\b/i) {
			$p->{min} = 1;
			$p->{optional} = 0 unless defined $p->{optional};
		}

		# "a readable .json file" is a precondition on the path: the harness
		# has to supply an existing file, not a generated string.
		if(defined($type) && $type eq 'string' && $spec =~ /\b(?:readable|existing)\b[^;:]*\bfile\b/i) {
			$p->{semantic} = 'existing_file';
		}

		# "an existing directory" is the same kind of precondition, for the
		# cache factories that stat the directory they are given.  The
		# harness makes a temporary directory rather than guessing at a path.
		if(defined($type) && $type eq 'string' && $spec =~ /\bdir(?:ectory)?\b/i
		   && $spec =~ /\b(?:existing|readable|writable)\b/i) {
			$p->{semantic} = 'directory';
		}

		# "the SQLite file's contents" is a byte string: a wide character is
		# not something a byte-oriented write accepts, so the harness passes
		# bytes rather than text (and no BOM probe, which is text).
		if($name =~ /\A(?:bytes|blob)\z/i
		   || $spec =~ /\braw\s+bytes\b|file'?s\s+contents|\bbinary\s+(?:data|contents)\b/i) {
			$p->{semantic} = 'bytes';
			$p->{type} //= 'string';
		}

		# A documented range, e.g. `lat : number  -90 .. 90`
		if($spec =~ /(-?\d+(?:\.\d+)?)\s*\.\.\s*(-?\d+(?:\.\d+)?)/) {
			$p->{min} = $1 + 0;
			$p->{max} = $2 + 0;
		# Or with words, as Database::BI::Password documents `rounds`:
		# `10_000 to 100_000_000 (default 200_000)`.  An underscore is a
		# digit separator, not part of the value.
		} elsif($spec =~ /(-?\d[\d_]*)\s+to\s+(-?\d[\d_]*)/) {
			$p->{min} = _undigitised($1);
			$p->{max} = _undigitised($2);
		# An exact size, as in `salt: 16 bytes (...)`: every valid value
		# has that many bytes or characters.
		} elsif(my ($size) = $spec =~ /\A(\d[\d_]*)\s+(?:bytes?|octets?|characters?|chars?)\b/i) {
			$p->{min} = _undigitised($size);
			$p->{max} = _undigitised($size);
		}

		# The documented default is the value the routine is meant to run
		# with, so a maximum far above it is a work factor: a PBKDF2 round
		# count near the documented maximum can take minutes per call, which
		# no fuzz run can afford.  Only then does the default cap the valid
		# data; an ordinary bounded option (a port, 1 to 65535 with default
		# 8080) must still be generated across its whole range, so the cap
		# needs the maximum to be at least ten times the default (and a
		# positive default, so a flag whose default is 0 is not pinned at 0).
		# max stays the documented bound either way, so a value above it is
		# still probed.
		if(defined($type) && ($type =~ /\A(?:integer|number)\z/)
		   && $spec =~ /\bdefault\b\s*\(?\s*(-?\d[\d_]*)/i) {
			my $default = _undigitised($1);
			$p->{default} = $default;
			$p->{sample_max} = $default
				if defined($p->{max}) && ($default > 0)
					&& ($p->{max} >= 10 * $default)
					&& (!defined($p->{min}) || ($default >= $p->{min}));
		}

		if(my $values = $self->_prose_memberof($spec)) {
			$p->{memberof} = $values;
		}

		$self->_log('  POD: ' . $name . ' type ' . (defined($type) ? "'$type'" : '(none)')
			. ' from the Input table');
		push @found, $name;
	}

	# A nested "Measure hashref keys:" block documents the shape of the
	# hashrefs an arrayref argument holds.  Without it the harness invents a
	# string element, which the routine rightly rejects; with it the
	# documented keys, their allowed values and their patterns are what the
	# harness builds.
	if($block =~ /^(\w+)\s+hashref\s+keys\s*:\s*\n(.*?)(?=\n\s*\n|\z)/msi) {
		my ($kind, $rows) = ($1, $2);
		my (%element, %alternation);
		for my $line (split /\n/, $rows) {
			next unless($line =~ /^\s{0,8}(\w+)\s*=>\s*(\S.*)$/);
			my ($key, $text) = ($1, $2);
			# A key another key's description makes conditional on the
			# function ("required for all functions except bare count") is
			# left out: the element is built for the function that needs no
			# further column.
			next if($text =~ /\brequired\b[^;]*\bexcept\b/i);
			my %spec = (type => 'string');
			if($text =~ /\(([^)]*\|[^)]*)\)/) {
				my @values = map { s/\A\s+|\s+\z//gr } split /\|/, $1;
				$spec{memberof} = \@values if(@values);
				$alternation{$key} = \@values;
			}
			if($text =~ /match(?:es)?\s+C?<\s*\/(.*?)\/\s*>/) {
				$spec{matches} = $1;
			}
			$element{$key} = \%spec;
		}

		# The description says which listed function needs no further key;
		# build the element for that one.
		if(my ($except) = $rows =~ /\bexcept\s+(?:bare\s+)?(\w+)/i) {
			for my $key (keys %alternation) {
				next unless(grep { $_ eq $except } @{$alternation{$key}});
				$element{$key}{memberof} = [ $except ];
			}
		}

		if(%element) {
			for my $name (keys %{$params}) {
				my $p = $params->{$name};
				next unless(($p->{_source} // '') eq SOURCE_INPUT_SPEC);
				next unless((($p->{type} // '') =~ /^array/));
				next unless(defined($row_text{$name})
					&& $row_text{$name} =~ /arrayref\s+of\s+\Q$kind\E\s+hashrefs/i);
				$p->{schema} = { %element };
			}
		}
	}

	# A section documenting "Reserved keys extracted before the rest is treated
	# as WHERE criteria" describes a variadic named API (Database::Join's
	# aggregate): only the key it marks required is required, and an optional
	# reference it gives no element shape for cannot be built validly, so it
	# is left out rather than fuzzed with invented contents.
	if($block =~ /\bReserved keys\b/i) {
		for my $name (keys %{$params}) {
			my $p = $params->{$name};
			next unless(($p->{_source} // '') eq SOURCE_INPUT_SPEC);

			$p->{optional} = 1 unless(defined($p->{optional}) && !$p->{optional});

			my $type = $p->{type} // '';
			next unless(($type eq 'arrayref') || ($type eq 'array') || ($type eq 'hashref'));
			next if(ref($p->{schema}) eq 'HASH');
			next if(ref($p->{memberof}) eq 'ARRAY' && @{$p->{memberof}});

			delete $params->{$name} if($p->{optional});
		}
	}

	return scalar @found;
}

# --------------------------------------------------
# _analyze_output
#
# Purpose:    Orchestrate analysis of a method's
#             return value by combining POD return
#             section parsing, code return statement
#             analysis, boolean detection, context
#             detection, void detection, chaining
#             detection, and error convention
#             detection.
#
# Entry:      $pod         - POD string for the method.
#             $code        - method body source string.
#             $method_name - name of the method being
#                            analysed, used for
#                            boolean heuristics.
#
# Exit:       Returns a hashref describing the
#             output type and behaviour, or an empty
#             hashref if nothing could be determined.
#             Keys include: type, value, isa, and
#             various _* metadata keys.
#
# Side effects: Logs progress to stdout when
#               verbose is set.
# --------------------------------------------------
sub _analyze_output {
	my ($self, $pod, $code, $method_name) = @_;

	my %output;

	$self->_analyze_output_from_pod(\%output, $pod);
	$self->_analyze_output_from_code(\%output, $code, $method_name);
	$self->_enhance_boolean_detection(\%output, $pod, $code, $method_name);
	$self->_detect_list_context(\%output, $code);
	$self->_detect_void_context(\%output, $code, $method_name);
	$self->_detect_chaining_pattern(\%output, $code);
	$self->_detect_error_conventions(\%output, $code);

	if($output{_union_output}) {
		delete $output{type};
		$output{optional} = 1;
		delete $output{_union_output};
		$self->_log('  OUTPUT: union type documented; no single type asserted');
	}

	# An isa class only describes an object result.  Code analysis can refine
	# a documented object into a list/array; a class name on that container is
	# rejected by Return::Set as meaningless.
	delete $output{isa} if(($output{type} // '') ne 'object');

	$self->_validate_output(\%output) if keys %output;

	# Don't return empty output
	return (keys %output) ? \%output : {};
}

# --------------------------------------------------
# _analyze_output_from_pod
#
# Purpose:    Parse the POD documentation for a
#             method's return value and populate
#             an output hashref with type, value,
#             and behaviour information.
#
# Entry:      $output - hashref to populate
#                       (modified in place).
#             $pod    - POD string for the method.
#
# Exit:       Returns nothing. Modifies $output
#             in place.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Two patterns are tried: (1) a
#             'Returns:' section of up to 3 lines,
#             and (2) an inline 'returns X' phrase.
#             The section pattern takes precedence.
# --------------------------------------------------
sub _analyze_output_from_pod {
	my ($self, $output, $pod) = @_;
	my %VALID_OUTPUT_TYPES = map { $_ => 1 }
		qw(string integer number float boolean arrayref hashref object coderef void undef);

	if ($pod) {
		# Pattern 0: =head4 Output formal spec (highest priority — explicit over heuristic)
		# The outer container shape determines the return type:
		#   (...)  — list/array of items
		#   [...]  — arrayref  (bare [] = empty/void, skip)
		#   {...}  — hashref spec; look for type => inside, or isa => for object
		if($pod =~ /=head4\s+Output\b(.*?)(?==head|\z)/si) {
			my $block = $1;
			my $shape_re = qr/\A(?:(?:Always|Usually)\s+)?(?:(?:An?|The)\s+)?(Hashref|Hash|Arrayref|Array|List)(?=\s*(?:of\b|:|\(|\[|\.|;|,|\z)|\s+C<)/i;
			$block =~ s/^\s+//;
			# As in an Input section, prose may introduce the specification
			# ("Cookie set:").  It is the first indented hash that opens
			# with a type or class, unless the prose names the container.
			$block =~ s/\A.*?^[ \t]+(?=\{\s*(?:#[^\n]*\n\s*)*['"]?(?:type|isa)\b)//ms
				unless($block =~ /\A[(\[\{]/ || $block =~ $shape_re);
			if($block =~ /^\(/) {
				$output->{type} = 'array';
				$self->_log("  OUTPUT: type 'array' from =head4 Output list notation");
			} elsif($block =~ /^\[/) {
				unless($block =~ /^\[\s*\]/) {
					$output->{type} = 'arrayref';
					$self->_log("  OUTPUT: type 'arrayref' from =head4 Output arrayref notation");
				}
			} elsif($block =~ /^\{/) {
				if($block =~ /\btype['"]?\s*=>\s*\[([^\]]*)\]/i) {
					my @documented = $1 =~ /['"]([^'"]+)['"]/g;
					my %map = (
						scalar => 'string', scalarref => 'string', str => 'string',
						int => 'integer', float => 'number', num => 'number',
						bool => 'boolean', hash => 'hashref', array => 'arrayref',
					);
					my %types;
					my $maybe_undef = 0;
					for my $name (map { lc } @documented) {
						$maybe_undef = 1 if($name eq 'undef');
						$name = $map{$name} // $name;
						$types{$name} = 1 if($VALID_OUTPUT_TYPES{$name} && ($name ne 'undef'));
					}
					my @types = sort keys %types;
					if(@types > 1) {
						$output->{_union_output} = 1;
						$output->{optional} = 1 if($maybe_undef);
						$self->_log("  OUTPUT: union type (" . join(', ', @types) . "); no single type asserted");
					} elsif(@types == 1) {
						$output->{type} = $types[0];
						$output->{optional} = 1 if($maybe_undef);
						$self->_log("  OUTPUT: type '$types[0]' from =head4 Output union spec");
					} elsif($maybe_undef) {
						$output->{optional} = 1;
					}
				} elsif($block =~ /\btype['"]?\s*=>\s*['"]?(\w[\w:]*?)(?:\s*\|\s*undef)?['"]?\s*[,}]/i) {
					my $type = lc($1);
					$type = 'boolean'  if $type eq 'scalar' && $block =~ /\bvalues['"]?\s*=>\s*\[\s*0\s*,\s*1\s*\]/;
					$type = 'string'   if $type eq 'scalar' || $type eq 'scalarref' || $type eq 'str';
					$type = 'integer'  if $type eq 'int';
					$type = 'number'   if $type eq 'float' || $type eq 'num';
					$type = 'boolean'  if $type eq 'bool';
					$type = 'hashref'  if $type eq 'hash';
					$type = 'arrayref' if $type eq 'array';
					if($VALID_OUTPUT_TYPES{$type}) {
						$output->{type} = $type;
						$self->_log("  OUTPUT: type '$type' from =head4 Output formal spec");
					} elsif($block =~ /\bisa\s*=>/) {
						$output->{type} = 'object';
						$self->_log("  OUTPUT: type 'object' from =head4 Output isa spec");
					}
					my $own_output = $block;
					if($block =~ /(\{(?:[^{}]++|(?1))*+\})/) {
						$own_output = _own_spec_text(substr($1, 1, -1));
					}
					if($own_output =~ /\boptional\s*=>\s*1\b/i || $own_output =~ /\btype\s*=>\s*\[[^\]]*['"]undef['"]/i) {
						$output->{optional} = 1;
					}
					if($own_output =~ /\bisa\s*=>\s*['"]([^'"]+)['"]/) {
						$output->{isa} = $1;
					}
				} elsif($block =~ /\bisa\s*=>/) {
					$output->{type} = 'object';
					$self->_log("  OUTPUT: type 'object' from =head4 Output isa spec");
				} elsif($block =~ /^\{[^}]*\}/ && $block =~ /=>/) {
					# A record such as
					# `{ n => 'integer', unit => 'string' } | undef`
					# documents a hashref return.
					$output->{type} = 'hashref';
					$self->_log("  OUTPUT: type 'hashref' from =head4 Output record notation");
				}
			} elsif($block =~ $shape_re) {
				# A documented shape such as "Hashref: column_name => {...}",
				# "Arrayref of hashrefs" or "Always an arrayref of hashrefs"
				# names the container first.  "The hash string." names a
				# string, so an article alone does not make it a container.
				my $word = lc($1);
				$output->{type} = ($word =~ /^array|^list/) ? 'arrayref' : 'hashref';
				$self->_log("  OUTPUT: type '$output->{type}' from =head4 Output shape");
			} elsif($block =~ /\A(?:An?\s+)?L<[A-Z]\w*(?:::\w+)*>/) {
				# "An L<LWP::UserAgent>, ..." or "A L<CHI> object ..."
				$output->{type} = 'object';
				$self->_log("  OUTPUT: type 'object' from =head4 Output link to a class");
			}
		}

		# Pattern 1: Returns: section
		# Up to 3 lines
		if ($pod =~ /Returns?:\s+([^\n]+(?:\n[^\n]+){0,2})/si) {
			my $returns_desc = $1;
			$returns_desc =~ s/^\s+|\s+$//g;

			$self->_log("  OUTPUT: Found Returns section: $returns_desc");

			# Try to infer type from description (skip if Pattern 0 already set type)
			if (!$output->{type} && $returns_desc =~ /\b(string|text)\b/i) {
				$output->{type} = 'string';
			} elsif (!$output->{type} && $returns_desc =~ /\b(integer|int|count)\b/i) {
				$output->{type} = 'integer';
			} elsif (!$output->{type} && $returns_desc =~ /\b(float|decimal|number)\b/i) {
				$output->{type} = 'number';
			} elsif (!$output->{type} && $returns_desc =~ /\b(boolean|true|false)\b/i) {
				$output->{type} = 'boolean';
			} elsif (!$output->{type} && $returns_desc =~ /\b(array|list)\b/i) {
				$output->{type} = 'arrayref';
			} elsif (!$output->{type} && $returns_desc =~ /\b(hash|hashref|dictionary)\b/i) {
				$output->{type} = 'hashref';
			} elsif (!$output->{type} && $returns_desc =~ /\b(object|instance)\b/i) {
				$output->{type} = 'object';
			} elsif (!$output->{type} && $returns_desc =~ /\bundef\b/i) {
				$output->{type} = 'undef';
			}

			# Look for specific values
			if ($returns_desc =~ /\b1\s+(?:on\s+success|if\s+successful)\b/i) {
				$output->{value} = 1;
				if(defined($output->{'type'}) && ($output->{type} eq 'scalar')) {
					$output->{type} = 'boolean';
				} else {
					$output->{type} ||= 'boolean';
				}
				$self->_log("  OUTPUT: Returns 1 on success");
			} elsif ($returns_desc =~ /\b0\s+(?:on\s+failure|if\s+fail)\b/i) {
				$output->{alt_value} = 0;
			} elsif ($returns_desc =~ /dies\s+on\s+(?:error|failure)/i) {
				$output->{_STATUS} = 'LIVES';
				$self->_log('  OUTPUT: Should not die on success');
			}
			if ($returns_desc =~ /\b(true|false)\b/i) {
				$output->{type} ||= 'boolean';
			}
			if ($returns_desc =~ /\bundef\b/i) {
				$output->{optional} = 1;
			}
		}

		# Pattern 2: Inline "returns X"
		if((!$output->{type}) && ($pod =~ /returns?\s+(?:an?\s+)?(\w+)/i)) {
			my $type = lc($1);

			$type = 'boolean' if $type =~ /^(true|false|bool)$/;
			# Skip if it's just a number (like "returns 1")
			$type = 'integer' if $type eq 'int';
			$type = 'number' if $type =~ /^(num|float)$/;
			$type = 'arrayref' if $type eq 'array';
			$type = 'hashref' if $type eq 'hash';

			if($type =~ /^\d+$/) {
				if($type eq '1' || $type eq '0') {
					# Try hard to guess if the result is a boolean
					if($pod =~ /1 on success.+0 (on|if) /i) {
						$type = 'boolean';
					} elsif($pod =~ /return 0 .+ 1 on success/) {
						$type = 'boolean';
					} else {
						$type = 'integer';
					}
				} else {
					$type = 'integer';
				}
			}

			$type = 'arrayref' if !$type && $pod =~ /returns?\s+.+\slist\b/i;
			# $output->{type} = $type if $type && $type !~ /^\d+$/;
			if ($VALID_OUTPUT_TYPES{$type}) {
				$output->{type} = $type;
				$self->_log("  OUTPUT: Inferred type from POD: $type");
			} else {
				$self->_log("  OUTPUT: POD return type '$type' is not a valid type, ignoring");
			}
		}
	}
}

# --------------------------------------------------
# _extract_defaults_from_pod
#
# Purpose:    Extract default values for parameters
#             from POD documentation using multiple
#             pattern strategies.
#
# Entry:      $pod - POD string for the method.
#                    May be undef or empty.
#
# Exit:       Returns a hashref of parameter name
#             to cleaned default value. Returns an
#             empty hashref if no POD is provided
#             or no defaults are found.
#
# Side effects: None.
#
# Notes:      Three strategies are tried: (1) lines
#             containing 'Default:' or 'Defaults to:',
#             (2) lines containing 'Optional, default',
#             (3) inline $name - type, default value
#             format. Parameter names are inferred
#             by scanning backwards from the default
#             phrase to the nearest $variable.
# --------------------------------------------------
sub _extract_defaults_from_pod {
	my ($self, $pod) = @_;

	return {} unless $pod;

	my %defaults;

	# Pattern 1: Default: 'value' or Defaults to: 'value'
	while ($pod =~ /(?:Default(?:s? to)?|default(?:s? to)?)[:]\s*([^\n\r]+)/gi) {
		my $default_text = $1;
		my $match_pos = pos($pod);
		$default_text =~ s/^\s+|\s+$//g;

		# Look backwards in the POD to find the parameter name
		my $context = substr($pod, 0, $match_pos);
		my @param_matches = ($context =~ /\$(\w+)/g);
		my $param = $param_matches[-1] if @param_matches;  # Last parameter before default

		if ($param) {
			# Always clean the default value - let _clean_default_value handle everything
			if ($default_text =~ /(\w+)\s*=\s*(.+)$/) {
				# Has explicit param = value format in the default text
				my ($p, $value) = ($1, $2);
				$defaults{$p} = $self->_clean_default_value($value);
			} else {
				# Just a value, associate with the found param
				$defaults{$param} = $self->_clean_default_value($default_text, 0);  # NOT from code
			}
		}
	}

	# Pattern 2: Optional, default 'value'
	while ($pod =~ /Optional(?:,)?\s+(?:default|value)\s*[:=]?\s*([^\n\r,;]+)/gi) {
		my $default_text = $1;
		my $match_pos = pos($pod);
		$default_text =~ s/^\s+|\s+$//g;

		# Look backwards for parameter name
		my $context = substr($pod, 0, $match_pos);
		my @param_matches = ($context =~ /\$(\w+)/g);
		if (@param_matches) {
			my $param = $param_matches[-1];  # Last parameter before the default
			$defaults{$param} = $self->_clean_default_value($default_text, 0);
		}
	}

	# Pattern 3: In parameter descriptions: $param - type, default 'value'
	while ($pod =~ /\$(\w+)\s*-\s*\w+(?:\([^)]*\))?[,\s]+default\s+['"]?([^'",\n]+)['"]?/gi) {
		my ($param, $value) = ($1, $2);
		$defaults{$param} = $self->_clean_default_value($value, 0);
	}

	return \%defaults;
}

# --------------------------------------------------
# _analyze_output_from_code
#
# Purpose:    Analyse return statements in a method
#             body to infer the output type by
#             counting and classifying each return
#             expression.
#
# Entry:      $output      - hashref to populate
#                            (modified in place).
#             $code        - method body source string.
#             $method_name - method name string.
#
# Exit:       Returns nothing. Modifies $output
#             in place.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _analyze_output_from_code
{
	my ($self, $output, $code, $method_name) = @_;

	if ($code) {
		# Early boolean detection - check for consistent 1/0 returns
		my @all_returns = $code =~ /return\s+([^;]+);/g;
		if (@all_returns) {
			my $boolean_count = 0;
			my $total_count = scalar(@all_returns);

			foreach my $ret (@all_returns) {
				$ret =~ s/^\s+|\s+$//g;
				# Match 0 or 1, even with conditions
				$boolean_count++ if ($ret =~ /^(?:0|1)(?:\s|$)/);
			}

			# If most returns are 0 or 1, strongly suggest boolean
			if ($boolean_count >= 2 && $boolean_count >= $total_count * 0.8) {
				unless ($output->{type}) {
					$output->{type} = 'boolean';
					$self->_log("  OUTPUT: Early detection - $boolean_count/$total_count returns are 0/1, setting boolean");
				}
			}
		}

		my @return_statements;

		if ($code =~ /return\s+bless\s*\{[^}]*\}\s*,\s*['"]?(\w+)['"]?/s) {
			# Detect blessed refs
			$output->{type} = 'object';
			if($method_name eq 'new') {
				# If we found the new() method, the object we're returning should be a sensible one
				if($self->{_document} && (my $package_stmt = $self->{_document}->find_first('PPI::Statement::Package'))) {
					$output->{isa} = $package_stmt->namespace();
					$self->{_package_name} //= $output->{isa};
				}
			} else {
				$output->{isa} = $1;
			}
			$self->_log("  OUTPUT: Bless found, inferring type from code is $output->{isa}");
		} elsif ($code =~ /return\s+bless/s) {
			$output->{type} = 'object';
			if($method_name eq 'new') {
				$output->{isa} = $self->_extract_package_name();
				$self->_log("  OUTPUT: Bless found, inferring type from code is $output->{isa}");
			} else {
				$self->_log('  OUTPUT: Bless found, inferring type from code is object');
			}
		} elsif ($code =~ /return\s*\(\s*[^)]+\s*,\s*[^)]+\s*\)\s*;/) {
			# Detect array context returns - must end with semicolon to be actual return
			$output->{type} = 'array';	# Not arrayref - actual array
			$self->_log('  OUTPUT: Found array contect return');
		} elsif ($code =~ /return\s+bless[^,]+,\s*__PACKAGE__/) {
			# Detect: bless {}, __PACKAGE__
			$output->{type} = 'object';
			# Get package name from the extractor's stored document
			if ($self->{_document}) {
				my $pkg = $self->{_document}->find_first('PPI::Statement::Package');
				$output->{isa} = $pkg ? $pkg->namespace : 'UNKNOWN';
				$self->_log('  OUTPUT: Object blessed into __PACKAGE__: ' . ($output->{isa} || 'UNKNOWN'));
				$self->{_package_name} //= $output->{isa};
			}
		} elsif ($code =~ /return\s*\(([^)]+)\)/) {
			my $content = $1;
			if ($content =~ /,/) {	# Has comma = multiple values
				$output->{type} = 'array';
			}
		} elsif ($code =~ /return\s+\$self\s*;/ && $code =~ /\$self\s*->\s*\{[^}]+\}\s*=/) {
			# Returns $self for chaining
			$output->{type} = 'object';
			if ($self->{_document}) {
				my $pkg = $self->{_document}->find_first('PPI::Statement::Package');
				$output->{isa} = $pkg ? $pkg->namespace : 'UNKNOWN';
				$self->_log('  OUTPUT: Object chained into __PACKAGE__: ' . ($output->{isa} || 'UNKNOWN'));
				$self->{_package_name} //= $output->{isa};
			}
		}

		# Find all return statements
		while ($code =~ /return\s+([^;]+);/g) {
			my $return_expr = $1;
			push @return_statements, $return_expr;
		}

		if (@return_statements) {
			$self->_log('  OUTPUT: Found ' . scalar(@return_statements) . ' return statement(s)');

			# Analyze return patterns
			my %return_types;

			if($output->{'type'}) {
				$return_types{$output->{'type'}} += 3;	# Add weighting to what's already been found
			}
			my $min;
			my $time_list;
			foreach my $ret (@return_statements) {
				$ret =~ s/^\s+|\s+$//g;

				# Arithmetic operators inside a regex literal or a quoted
				# string are not arithmetic.  SafeUA::numeric_host returns a
				# dotted quad and sprintf('%04d-...') returns a date: neither
				# is a number, though /:/ has a '/' and '%04d' a '%'.
				my $ops_ret = $self->_strip_literals($ret);

				# Literal values
				if ($ret eq '1' || $ret eq '0') {
					$return_types{boolean}++;
				} elsif ($ret =~ /^['"]/) {
					$return_types{string}++;
				} elsif ($ret =~ /^-?\d+$/) {
					$return_types{integer}++;
				} elsif ($ret =~ /^-?\d+\.\d+$/) {
					$return_types{number}++;
				} elsif ($ret =~ /\A(?:sprintf|join|lc|uc|lcfirst|ucfirst|quotemeta)\b/) {
					# A formatting or case call returns text, whatever arithmetic
					# its arguments contain: sprintf '%02d:%02d', $h, $m is a
					# timestamp string, not a number.
					$return_types{string} += 2;
				} elsif ($ret =~ /\Aundef\b/) {
					# `return undef unless $id` is an undef return with a guard,
					# the same error return as a bare `return undef`.
					$return_types{undef}++;
				} elsif ($self->_returns_time_list($ret)) {
					# localtime and gmtime give the nine-element time list in
					# list context; the arithmetic in their argument does not
					# make the return a number.
					$return_types{array} += 2;
					$time_list = 1;
				} elsif ($ret =~ /^\[/) {
				# Data structures
					$return_types{arrayref}++;
				} elsif ($ret =~ /^\{/) {
					$return_types{hashref}++;
				} elsif ($ret =~ /^\\\%/) {
					# `return \%checked`: a reference to a lexical hash has no
					# $ sigil, so before this it fell through every branch and
					# the routine was left with no output type at all.
					$return_types{hashref}++;
				} elsif ($ret =~ /^\\\@/) {
					$return_types{arrayref}++;
				} elsif ($ops_ret =~ m{
					# Numeric expressions (heuristic, medium confidence).
					# `->` is a method call, `//` a defined-or, and `-e` a file
					# test, not operators.
				    (?:
					\+ | -(?!>|[A-Za-z]\b) | \* | (?<!\/)\/(?!\/) | (?<!\\)%
				      | \+\+ | --
				    )
				}x) {
					$return_types{number} += 2;
				} elsif ($ret =~ /\|\|\s*\d+\b/) {
					# Logical-or fallback with numeric literal (e.g. $x || 200)
					$return_types{integer} += 2;
					$self->_log("  OUTPUT: Numeric fallback expression detected");
				} elsif($ret =~ /^length[\s\(]/) {
					$return_types{integer}++;
					$min = 0;
				} elsif($ret =~ /^pos[\s\(]/) {
					$return_types{integer}++;
					$min = 0;
				} elsif($ret =~ /^index[\s\(]/) {
					$return_types{integer}++;
					$min = -1;
				} elsif($ret =~ /^rindex[\s\(]/) {
					$return_types{integer}++;
					$min = -1;
				} elsif($ret =~ /^ord[\s\(]/) {
					$return_types{integer}++;
				} elsif ($ret =~ /\A[A-Z]\w*(?:::\w+)*\s*->\s*new\b/) {
					$return_types{object} += 2;
				} elsif ($ops_ret =~ /(?<![=!<>])=(?![=~>])/ && $ops_ret =~ /\$\w+/) {
					# Assignment returning a value (e.g. $self->{status} = $status)
					# If assignment involves a numeric literal or variable, assume numeric intent.
					# $1, $2 and friends are regex captures - strings, not numeric
					# literals - so drop them before looking for digits. CGI::Info::script_dir
					# returns "$self->{script_path} =~ $dir_regex ? $1 : ..." and the
					# "1" in $1 was being read as a numeric literal.
					(my $numeric_ret = $ops_ret) =~ s/\$\d+//g;
					if ($numeric_ret =~ /\b\d+\b/) {
						$return_types{integer} += 2;
						$self->_log("  OUTPUT: Assignment with numeric value detected");
					} else {
						$return_types{scalar}++;
					}
				}
				# Variables/expressions
				elsif ($ret =~ /\$\w+/) {
					# \@_ is this routine's own argument list being passed
					# along, not an arrayref being returned. CGI::Info::get_cookie
					# returns $self->cookie(\@_) and was typed as returning an
					# arrayref because of it.
					(my $ref_ret = $ops_ret) =~ s/\\\@_\b//g;
					# Nor is a reference inside a call's arguments: save($path, \@rows)
					$ref_ret =~ s/(?<=\w)\s*\(.*//s if($ref_ret =~ /\A[A-Za-z_]\w*(?:::\w+)*\s*\(/);
					if ($ref_ret =~ /\\\@/) {
						$return_types{arrayref}++;
					} elsif ($ref_ret =~ /\\\%/) {
						$return_types{hashref}++;
					} elsif ($ret =~ /bless/) {
						$return_types{object} += 2;	# Heigher weight
					} elsif ($ret =~ /^\{[^}]*\}$/) {
						$return_types{hashref}++;
					} elsif ($ret =~ /^\[[^\]]*\]$/) {
						$return_types{arrayref}++;
					} elsif($ret =~ /\A\$(\w+)\z/ && $code =~ /\bmy\s+\$$1\s*=\s*\{\s*\}\s*;/) {
						$return_types{hashref}++;
					} elsif($ret =~ /\A\$(\w+)\z/ && $code =~ /\bmy\s+\$$1\s*=\s*\[\s*\]\s*;/) {
						$return_types{arrayref}++;
					} else {
						$return_types{scalar}++;
					}
				}
			}

			# Determine most common return type
			if (keys %return_types) {
				# The undef paths are the documented error return
				# (_error_return), not the type of a successful value: a
				# routine returning a record or undef returns a record when
				# it succeeds, however many guards send it back undef.
				my %value_types = %return_types;
				delete $value_types{undef} if(keys(%value_types) > 1);
				# A tie is broken by name so the same code always yields the
				# same schema: hash order is randomised per process, and
				# Geo::Coder::Free::geocode_many alternated between string and
				# hashref in successive runs.
				my ($most_common) = sort { $value_types{$b} <=> $value_types{$a} || $a cmp $b } keys %value_types;
				# Prefer integer over scalar if numeric returns dominate
				if ($return_types{integer} && (!$return_types{string})) {
					if (!$output->{type} || $output->{type} eq 'scalar') {
						$output->{type} = 'integer';
						$self->_log("  OUTPUT: Numeric returns dominate, forcing integer");
						$output->{_type_confidence} ||= 'low';
						if(defined($min)) {
							$output->{min} = $min;
						}
					}
				}
				unless ($output->{type}) {
					$output->{type} = $most_common;

					# Assign confidence for inferred numeric expressions
					if ($most_common eq 'number') {
						$output->{_type_confidence} ||= 'medium';
						if(defined($min)) {
							$output->{min} = $min;
						}
					}

					$self->_log("  OUTPUT: Inferred type from code: $most_common");
				}

				if($time_list && ($output->{type} // '') eq 'array') {
					# 'number': a time field can be negative (a fixed offset
					# before the epoch), and Params::Validate::Strict reads
					# the '-' of an integer element as a non-digit.
					$output->{element_type} = 'number';
				}
			}

			# Check for consistent single value returns
			if (@return_statements == 1 && $return_statements[0] eq '1') {
				$output->{value} = 1;
				$output->{type} = 'boolean' if !$output->{type} || $output->{type} eq 'scalar';
				$self->_log("  OUTPUT: Type already set to '$output->{type}', overriding with boolean") if($output->{'type'});
			}
		} else {
			# No explicit return - might return nothing or implicit undef
			$self->_log("  OUTPUT: No explicit return statement found");
		}
	}
}

# --------------------------------------------------
# _enhance_boolean_detection
#
# Purpose:    Apply additional boolean-specific
#             detection heuristics using a weighted
#             scoring system, to override weak
#             type assignments when there is strong
#             evidence of a boolean return.
#
# Entry:      $output      - output hashref
#                            (modified in place).
#             $pod         - POD string.
#             $code        - method body source string.
#             $method_name - method name string.
#
# Exit:       Returns nothing. Modifies $output
#             in place, setting type to 'boolean'
#             if the score reaches
#             $BOOLEAN_SCORE_THRESHOLD.
#
# Side effects: Logs scoring details to stdout when
#               verbose is set.
#
# Notes:      Only fires when output type is
#             not yet set or is 'unknown'. Does not
#             override explicitly set types.
# --------------------------------------------------
sub _enhance_boolean_detection {
	my ($self, $output, $pod, $code, $method_name) = @_;

	my $boolean_score = 0;	# Track evidence for boolean return

	return unless !$output->{type} || $output->{type} eq 'unknown';

	# Look for stronger boolean indicators
	if ($pod && !$output->{type}) {
		# Common boolean return patterns in POD
		if ($pod =~ /returns?\s+(?:true|false|1|0)\s+(?:on|for|upon)\s+(?:success|failure|error|valid|invalid)/i) {
			$boolean_score += 30;
			$self->_log('  OUTPUT: Strong boolean indicator in POD (+30)');
		}

		# Check for method names that suggest boolean returns
		if ($pod =~ /(?:method|sub)\s+(\w+)/) {
			my $inferred_method_name = $1;
			if ($inferred_method_name =~ /^(is_|has_|can_|should_|contains_|exists_)/) {
				$boolean_score += 20;
				$self->_log("  OUTPUT: Inferred method name '$inferred_method_name' suggests boolean return (+20)");
			}
		}
	}

	# Analyze code for boolean patterns
	if ($code) {
		# Count boolean return idioms
		my $true_returns = () = $code =~ /return\s+1\s*;/g;
		my $false_returns = () = $code =~ /return\s+0\s*;/g;

		if ($true_returns + $false_returns >= 2) {
			$boolean_score += 40;
			$self->_log('  OUTPUT: Multiple 1/0 returns suggest boolean (+40)');
		} elsif ($true_returns + $false_returns == 1) {
			$boolean_score += 10;
			$self->_log('  OUTPUT: Single 1/0 return (+10)');
		}

		# Ternary operators that return booleans
		if ($code =~ /return\s+(?:\w+\s*[!=]=\s*\w+|\w+\s*>\s*\w+|\w+\s*<\s*\w+)\s*\?\s*(?:1|0)\s*:\s*(?:1|0)/) {
			$boolean_score += 25;
			$self->_log('  OUTPUT: Ternary with 1/0 suggests boolean (+25)');
		}

		# Check for common boolean method patterns
		if ($code =~ /return\s+[!\$\@\%]/) {
			# Returns negation or existence check
			$boolean_score += 15;
			$self->_log('  OUTPUT: Returns negation/existence check (+15)');
		}
	}

	# Check method name for boolean indicators
	if ($method_name) {
		if ($method_name =~ /^(?:is_|has_|can_|should_|contains_|exists_|check_|verify_|validate_)/) {
			$boolean_score += 25;
			$self->_log("  OUTPUT: Method name '$method_name' suggests boolean return (+25)");
		}
		if ($method_name =~ /_ok$/) {
			$boolean_score += 30;
			$self->_log("  OUTPUT: Method name '$method_name' ends with '_ok' (+30)");
		}
	}

	# Apply boolean type if we have strong evidence
	# Override weak type assignments (like 'array' from false positive)
	if($boolean_score >= $BOOLEAN_SCORE_THRESHOLD) {
		if (!$output->{type} || $output->{type} eq 'scalar' || $output->{type} eq 'array' || $output->{type} eq 'undef') {
			my $old_type = $output->{type} || 'none';
			$output->{type} = 'boolean';
			$self->_log("  OUTPUT: Boolean score $boolean_score >= $BOOLEAN_SCORE_THRESHOLD, setting type to boolean (was: $old_type)");
		}
	}
}

# --------------------------------------------------
# _detect_list_context
#
# Purpose:    Detect methods that return different
#             values depending on calling context
#             via wantarray, and methods that
#             return explicit lists.
#
# Entry:      $output - output hashref (modified
#                       in place).
#             $code   - method body source string.
#
# Exit:       Returns nothing. Modifies $output
#             in place, setting _context_aware,
#             _list_context, _scalar_context,
#             _list_return, and/or type keys.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_list_context {
	my ($self, $output, $code) = @_;
	return unless $code;

	# Check for wantarray usage
	if ($code =~ /wantarray/) {
		$output->{_context_aware} = 1;
		$self->_log('  OUTPUT: Method uses wantarray - context sensitive');

		# Debug: show what we're matching against
		if ($code =~ /(wantarray[^;]+;)/s) {
			$self->_log("  DEBUG wantarray line: $1");
		}

		if ($code =~ /wantarray\s*\?\s*\(([^)]+)\)\s*:\s*([^;]+)/s) {
			# Pattern 1: wantarray ? (list, items) : scalar_value (with parens)
			my ($list_return, $scalar_return) = ($1, $2);
			$self->_log("  DEBUG list (with parens): [$list_return], scalar: [$scalar_return]");

			$output->{_list_context} = $self->_infer_type_from_expression($list_return);
			$output->{_scalar_context} = $self->_infer_type_from_expression($scalar_return);
			$self->_log('  OUTPUT: Detected context-dependent returns (parenthesized)');
		} elsif ($code =~ /wantarray\s*\?\s*([^:]+?)\s*:\s*([^;]+)/s) {
			# Pattern 2: wantarray ? @array : scalar (no parens around list)
			my ($list_return, $scalar_return) = ($1, $2);
			# Clean up
			$list_return =~ s/^\s+|\s+$//g;
			$scalar_return =~ s/^\s+|\s+$//g;

			$self->_log("  DEBUG list (no parens): [$list_return], scalar: [$scalar_return]");

			$output->{_list_context} = $self->_infer_type_from_expression($list_return);
			$output->{_scalar_context} = $self->_infer_type_from_expression($scalar_return);
			$self->_log('  OUTPUT: Detected context-dependent returns (non-parenthesized)');
		} elsif ($code =~ /return[^;]*unless\s+wantarray.*?return\s*\(([^)]+)\)/s) {
			# Pattern 3: return unless wantarray; return (list);
			$output->{_list_context} = { type => 'array' };
			$self->_log('  OUTPUT: Detected list context return after wantarray check');
		}
	}

	# Detect explicit list returns (multiple values in parentheses)
	# Avoid false positives from function calls
	if ($code =~ /return\s*\(\s*([^)]+)\s*\)\s*;/) {
		my $content = $1;

		# Count commas outside of nested structures, jumping over each
		# balanced bracketed block in one step via extract_bracketed
		require Text::Balanced;
		my $comma_count = 0;
		my $rest = $content;
		while (length $rest) {
			if (substr($rest, 0, 1) =~ /[(\[{]/) {
				my $extracted = Text::Balanced::extract_bracketed($rest, '(){}[]');
				last unless defined $extracted;	# Unbalanced brackets
				next;
			}
			# A comma inside a string does not separate values
			next if $rest =~ s/^(['"])(?:\\.|(?!\1).)*\1//s;
			$comma_count++ if substr($rest, 0, 1) eq ',';
			$rest = substr($rest, 1);
		}

		if ($comma_count > 0 && $content !~ /\b(?:bless|new)\b/) {
			# Multiple values returned
			unless ($output->{type} && $output->{type} eq 'boolean') {
				$output->{type} = 'array';
				$output->{_list_return} = $comma_count + 1;
				$self->_log('  OUTPUT: Returns list of ' . ($comma_count + 1) . ' values');
			}
		}
	}
}

# --------------------------------------------------
# _returns_time_list
#
# Purpose:    Decide whether a return expression
#             gives the nine-element list built by
#             localtime or gmtime, rather than a
#             scalar derived from one.
#
# Entry:      $ret - a return expression.
#
# Exit:       Returns true when the whole
#             expression, or the arm of a ternary
#             that ends it, is a localtime/gmtime
#             call.
# --------------------------------------------------
sub _returns_time_list {
	my ($self, $ret) = @_;

	return 0 unless defined($ret);
	return 0 unless $ret =~ /(?:\A|[?:])\s*\(*\s*(?:localtime|gmtime)\s*\(/;

	return $ret =~ /(?:localtime|gmtime)\s*\([^()]*\)\s*\)*\s*\z/ ? 1 : 0;
}

# --------------------------------------------------
# _detect_void_context
#
# Purpose:    Detect methods that return nothing
#             meaningful (void context), methods
#             that always return 1 as a success
#             indicator, and methods whose name
#             suggests void context (setters,
#             mutators, loggers).
#
# Entry:      $output      - output hashref
#                            (modified in place).
#             $code        - method body source string.
#             $method_name - method name string.
#
# Exit:       Returns nothing. Modifies $output
#             in place, setting _void_context,
#             _success_indicator, and/or type.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_void_context {
	my ($self, $output, $code, $method_name) = @_;
	return unless $code;

	$self->_log("  DEBUG _detect_void_context called for $method_name");

	# Methods that typically don't return meaningful values
	my $void_patterns = {
		'setter' => qr/^set_\w+$/,
		'mutator' => qr/^(?:add|remove|delete|clear|reset|update)_/,
		'logger' => qr/^(?:log|debug|warn|error|info)$/,
		'printer' => qr/^(?:print|say|dump)_/,
	};

	# Check if method name suggests void context
	foreach my $type (keys %$void_patterns) {
		if ($method_name =~ $void_patterns->{$type}) {
			$output->{_void_context_hint} = $type;
			$self->_log("  OUTPUT: Method name suggests $type (typically void context)");
			last;
		}
	}

	# Analyze return statements
	my @returns = $code =~ /return\s*([^;]*);/g;

	$self->_log('  DEBUG Found ' . scalar(@returns) . ' return statements');

	# Count different return patterns
	my $no_value_returns = 0;
	my $true_returns = 0;
	my $self_returns = 0;

	foreach my $ret (@returns) {
		$ret =~ s/^\s+|\s+$//g;
		$self->_log("  DEBUG return value: [$ret]");
		$no_value_returns++ if $ret eq '';
		$no_value_returns++ if($ret =~ /^(if|unless)\s/);
		$true_returns++ if $ret eq '1';
		$self_returns++ if $ret eq '$self';
		# A ternary inside a returned hash or array, or in the arguments of a
		# call, is only one of its values
		if(_top_level_text($ret) =~ /\?\s*1\s*:\s*0\b/) {
			# Strong boolean signal: ternary returning 1/0
			$true_returns++;
			# $self->_log("  OUTPUT: Ternary 1:0 return detected, treating as boolean (+40)");
			$self->_log('  OUTPUT: Ternary 1:0 return detected, treating as boolean');
		}
	}

	my $total_returns = scalar(@returns);

	$self->_log("  DEBUG no_value=$no_value_returns, true=$true_returns, self=$self_returns, total=$total_returns");

	# Void context indicators
	if ($no_value_returns > 0 && $no_value_returns == $total_returns) {
		$output->{_void_context} = 1;
		$output->{type} = 'void';  # This should override any previous type
		$self->_log('  OUTPUT: All returns are empty - void context method');
	} elsif ($true_returns > 0 && $true_returns == $total_returns && $total_returns >= 1) {
		# Methods that always return true (success indicator)
		$output->{_success_indicator} = 1;
		# Don't override type if already set to boolean
		unless ($output->{type} && $output->{type} eq 'boolean') {
			$output->{type} = 'boolean';
		}
		$self->_log('  OUTPUT: Always returns 1 - success indicator pattern');
	}
}

# --------------------------------------------------
# _detect_chaining_pattern
#
# Purpose:    Detect methods that return $self for
#             fluent interface chaining, by counting
#             the proportion of return statements
#             that return $self.
#
# Entry:      $output - output hashref (modified
#                       in place).
#             $code   - method body source string.
#
# Exit:       Returns nothing. Modifies $output
#             in place, setting type to 'object',
#             _returns_self to 1, and isa to the
#             current package name when the
#             proportion of $self returns is >= 0.8.
#
# Side effects: Logs detection to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_chaining_pattern {
	my ($self, $output, $code) = @_;
	return unless $code;

	# Count returns of $self
	my $self_returns = 0;
	my $total_returns = 0;

	while ($code =~ /return\s+([^;]+);/g) {
		my $ret = $1;
		$ret =~ s/^\s+|\s+$//g;
		$total_returns++;
		$self_returns++ if $ret eq '$self';
	}

	# If most/all returns are $self, it's a chaining method
	if ($self_returns > 0 && $total_returns > 0) {
		my $ratio = $self_returns / $total_returns;

		if ($ratio >= 0.8) {
			$output->{type} = 'object';
			$output->{_returns_self} = 1;

			# Get the class name
			if ($self->{_document}) {
				my $pkg = $self->{_document}->find_first('PPI::Statement::Package');
				$output->{isa} = $pkg ? $pkg->namespace : 'UNKNOWN';
				$self->{_package_name} //= $output->{isa};
			}

			$self->_log("  OUTPUT: Chainable method - returns \$self ($self_returns/$total_returns returns)");
		}
	}
}

# --------------------------------------------------
# _detect_error_conventions
#
# Purpose:    Analyse how a method signals errors
#             by detecting patterns such as
#             'return undef if', implicit bare
#             returns, empty list returns, 0/1
#             boolean error patterns, and eval
#             exception handling.
#
# Entry:      $output - output hashref (modified
#                       in place).
#             $code   - method body source string.
#
# Exit:       Returns nothing. Modifies $output
#             in place, setting _error_handling,
#             _error_return, and
#             _success_failure_pattern keys.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_error_conventions {
	my ($self, $output, $code) = @_;

	return unless $code;

	$self->_log('  DEBUG _detect_error_conventions called');

	my %error_patterns;

	# Pattern 1: return undef if/unless condition
	while ($code =~ /return\s+undef\s+(?:if|unless)\s+([^;]+);/g) {
		push @{$error_patterns{undef_on_error}}, $1;
		$self->_log("  DEBUG Found 'return undef' pattern");
	}

	# Pattern 2: return if/unless (implicit undef)
	while ($code =~ /return\s+(?:if|unless)\s+([^;]+);/g) {
		push @{$error_patterns{implicit_undef}}, $1;
		$self->_log("  DEBUG Found implicit undef pattern");
	}

	# Pattern 3: return () - matches with or without conditions
	if ($code =~ /return\s*\(\s*\)\s*(?:if|unless|;)/) {
		$error_patterns{empty_list} = 1;
		$self->_log("  DEBUG Found empty list return");
	}

	# Pattern 4: return 0/1 pattern (indicates boolean with error handling)
	my $zero_returns = 0;
	my $one_returns = 0;
	# Match "return 0" or "return 1" followed by anything (condition or semicolon)
	while ($code =~ /return\s+(0|1)\s*(?:;|if|unless)/g) {
		if ($1 eq '0') {
			$zero_returns++;
		} else {
			$one_returns++;
		}
	}

	if ($zero_returns > 0 && $one_returns > 0) {
		$error_patterns{zero_on_error} = 1;
		$self->_log("  DEBUG Found 0/1 return pattern ($zero_returns zeros, $one_returns ones)");
	}

	# Pattern 5: Exception handling with eval
	if ($code =~ /eval\s*\{/) {
		# Check if there's error handling after eval
		if ($code =~ /eval\s*\{.*?\}[^}]*(?:if\s*\(\s*\$\@|catch|return\s+undef)/s) {
			$error_patterns{exception_handling} = 1;
			$self->_log('  DEBUG Found exception handling with eval');
		}
	}

	# Detect success/failure return pattern
	my @all_returns = $code =~ /return\s+([^;]+);/g;
	my $has_undef = grep { /^\s*undef\s*(?:if|unless|$)/ } @all_returns;
	my $has_value = grep { !/^\s*undef\s*$/ && !/^\s*$/ } @all_returns;

	if ($has_undef && $has_value && scalar(@all_returns) >= 2) {
		$output->{_success_failure_pattern} = 1;
		$self->_log("  OUTPUT: Uses success/failure return pattern");
	}

	# Store error conventions in output
	if(scalar(keys %error_patterns)) {
		$output->{_error_handling} = \%error_patterns;

		# Determine primary error convention
		if ($error_patterns{undef_on_error}) {
			$output->{_error_return} = 'undef';
			$self->_log("  OUTPUT: Returns undef on error");
		} elsif ($error_patterns{implicit_undef}) {
			$output->{_error_return} = 'undef';
			$self->_log("  OUTPUT: Returns implicit undef on error");
		} elsif ($error_patterns{empty_list}) {
			$output->{_error_return} = 'empty_list';
			$self->_log("  OUTPUT: Returns empty list on error");
		} elsif ($error_patterns{zero_on_error}) {
			$output->{_error_return} = 'false';
			$self->_log("  OUTPUT: Returns 0/false on error");
		}

		if ($error_patterns{exception_handling}) {
			$self->_log("  OUTPUT: Has exception handling");
		}
	} else {
		delete $output->{_error_handling};
	}
}

# --------------------------------------------------
# _infer_type_from_expression
#
# Purpose:    Infer the data type of a return
#             expression string by matching it
#             against common Perl literal and
#             variable patterns.
#
# Entry:      $expr - return expression string,
#                     trimmed of leading and
#                     trailing whitespace.
#                     May be undef.
#
# Exit:       Returns a type hashref of the form
#             { type => '...' } and optionally
#             { min => N }. Defaults to
#             { type => 'scalar' } when no
#             pattern matches.
#
# Side effects: None.
# --------------------------------------------------
sub _infer_type_from_expression {
	my ($self, $expr) = @_;

	return { type => 'scalar' } unless defined $expr;

	$expr =~ s/^\s+|\s+$//g;

	# Check for multiple comma-separated values (indicates array/list)
	if ($expr =~ /,/) {
		require Text::Balanced;
		my $comma_count = 0;
		my $rest = $expr;
		while (length $rest) {
			if (substr($rest, 0, 1) =~ /[(\[{]/) {
				my $extracted = Text::Balanced::extract_bracketed($rest, '(){}[]');
				last unless defined $extracted;	# Unbalanced brackets
				next;
			}
			# A comma inside a string does not separate values
			next if $rest =~ s/^(['"])(?:\\.|(?!\1).)*\1//s;
			$comma_count++ if substr($rest, 0, 1) eq ',';
			$rest = substr($rest, 1);
		}

		if ($comma_count > 0) {
			return { type => 'array' };
		}
	}

	# Check for @ prefix (array)
	if ($expr =~ /^\@\w+/ || $expr =~ /^qw\(/ || $expr =~ /^\@\{/) {
		return { type => 'array' };
	}

	# Check for scalar() function - returns count
	if ($expr =~ /scalar\s*\(/) {
		return { type => 'integer', min => 0 };
	}

	# Check for array reference
	if ($expr =~ /^\[/ || $expr =~ /^\\\@/) {
		return { type => 'arrayref' };
	}

	# Check for hash reference
	if ($expr =~ /^\{/ || $expr =~ /^\\\%/) {
		return { type => 'hashref' };
	}

	# Check for hash
	if ($expr =~ /^\%\w+/ || $expr =~ /^\%\{/) {
		return { type => 'hash' };
	}

	# Check for strings
	if ($expr =~ /^['"]/ || $expr =~ /['"]$/) {
		return { type => 'string' };
	}

	# Check for booleans first — must come before the integer check
	# since /^-?\d+$/ would otherwise match 0 and 1 as integers
	if($expr =~ /^[01]$/) {
		return { type => 'boolean' };
	}

	# Check for integers
	if($expr =~ /^-?\d+$/) {
		return { type => 'integer' };
	}

	if ($expr =~ /^-?\d+\.\d+$/) {
		return { type => 'number' };
	}

	# Check for objects
	if ($expr =~ /bless/) {
		return { type => 'object' };
	}

	if($expr =~ /\blength\s*\(/) {
		return { type => 'integer', min => 0 };
	}

	# Default to scalar
	return { type => 'scalar' };
}

# --------------------------------------------------
# _detect_chaining_from_pod
#
# Purpose:    Check POD documentation for explicit
#             indications that a method is chainable
#             or part of a fluent interface.
#
# Entry:      $output - output hashref (modified
#                       in place).
#             $pod    - POD string for the method.
#
# Exit:       Returns nothing. Sets _returns_self
#             in $output if chaining keywords are
#             found.
#
# Side effects: Logs detection to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_chaining_from_pod {
	my ($self, $output, $pod) = @_;
	return unless $pod;

	# Look for explicit chaining documentation
	if ($pod =~ /returns?\s+(?:\$)?self\b/i ||
		$pod =~ /chainable/i ||
		$pod =~ /fluent\s+interface/i ||
		$pod =~ /method\s+chaining/i) {

		$output->{_returns_self} = 1;
		$self->_log("  OUTPUT: POD indicates chainable/fluent interface");
	}
}

# --------------------------------------------------
# _validate_output
#
# Purpose:    Apply basic sanity checks to the
#             assembled output hashref and warn
#             about suspicious type combinations,
#             normalising clearly invalid types to
#             'string'.  A documented 'undef' return is
#             not a type Params::Validate::Strict knows,
#             so the type is dropped and the output
#             made optional.
#
# Entry:      $output - output hashref (modified
#                       in place).
#
# Exit:       Returns nothing. May modify type key
#             in $output. Logs warnings to stdout
#             when verbose is set.
#
# Side effects: None.
# --------------------------------------------------
sub _validate_output {
	my ($self, $output) = @_;

	# Warn about suspicious combinations
	if (defined $output->{type} && $output->{type} eq 'boolean' && !defined($output->{value})) {
		$self->_log('  WARNING Boolean type without value - may want to set value: 1');
	}
	if ($output->{value} && defined $output->{type} && $output->{type} ne 'boolean') {
		$self->_log("  WARNING Value set but type is not boolean: $output->{type}");
	}
	my %valid_types = map { $_ => 1 } qw(string integer number boolean array arrayref hashref object void);
	if(exists $output->{type}) {
		if(($output->{type} // '') eq 'undef') {
			$self->_log('  OUTPUT: documented undef return, no type asserted');
			delete $output->{type};
			$output->{optional} = 1;
		} elsif(!$valid_types{$output->{type}}) {
			$self->_log("  WARNING Output value type is unknown: '$output->{type}', setting to string");
			$output->{type} = 'string';
		}
	}
}

# --------------------------------------------------
# _bullet_type
#
# Purpose:    Read a parameter type from the words of a POD bullet
#             list entry (`- name (integer): ...`).
# Entry:      $text - the parenthesised notes or the description.
# Exit:       A canonical ATG type, or undef when no type word is found.
# --------------------------------------------------
sub _bullet_type {
	my $text = $_[0];

	return undef unless(defined($text) && length($text));
	return 'hashref' if($text =~ /\bhash\s*ref(?:erence)?\b/i);
	return 'arrayref' if($text =~ /\barray\s*ref(?:erence)?\b/i);
	return 'object' if($text =~ /\bobject\b/i);
	return 'boolean' if($text =~ /\b(?:boolean|bool)\b/i);
	return 'integer' if($text =~ /\b(?:integer|int)\b/i);
	return 'number' if($text =~ /\b(?:number|float|decimal|degrees?)\b/i);
	return 'string' if($text =~ /\b(?:string|str)\b/i);
	return undef;
}

# --------------------------------------------------
# _prose_memberof
#
# Purpose:    Recognise a documented list of allowed values written as
#             prose, such as "one of red, green or blue", "must be one
#             of C<low>, C<moderate> or C<high>", "valid values are 1,
#             5 and 111" or "either C<host> or C<port>".
#             The list is documentation, not a check the routine was
#             seen to make, so callers mark the parameter
#             _source => 'pod': the harness uses the values as valid
#             data and generates no must-die case outside the set.
# Entry:      $text - a parameter description or constraint, possibly
#                     containing POD formatting codes.
# Exit:       Arrayref of the documented values, or undef when the text
#             holds no recognisable list.  Every value must be a single
#             token, so prose like "one of the four recognised keys set
#             to a true value also adds ..." is not mistaken for a list.
# --------------------------------------------------
sub _prose_memberof {
	my ($self, $text) = @_;

	return undef unless defined($text) && length($text);

	my $plain = $text;
	$plain =~ s/\b[CLIB]<([^<>]*)>/$1/g;	# drop POD formatting
	$plain =~ s/\bE<([^<>]*)>/$1/g;
	$plain =~ s/\A\s+//;
	$plain =~ s/\Aexactly\s+//i;
	$plain =~ s/\s+\z//;

	my $list;
	# "X or Y" is a list when the values are marked up (C<low> or C<high>) or
	# are the whole sentence (json or yaml.).  "Username or email of the
	# person" describes the value, and "string or arrayref" its type.
	my $literal = qr/(?:[CBI]<[\w:.+-]+>|'[\w:.+-]+'|"[\w:.+-]+")/;
	if(($plain =~ /\A\s*($literal)\s+or\s+($literal)/)
	   || ($plain =~ /\A([\w:+-]+)\s+or\s+([\w:+-]+)(?:\.\s|\.?\z)/)) {
		my ($first, $second) = ($1, $2);
		my $marked = ($text =~ /\A\s*(?:exactly\s+)?(?:[CBI]<|['"])/i);
		$list = "$first, $second" =~ s/[CBI]<([^<>]*)>/$1/gr;
		return undef if(!$marked && $list =~ /\b(?:undef|scalar|string|integer|number|boolean|object|\w+ref)\b/i);
	} elsif($plain =~ /\b(?:one\s+of\s*:?|valid\s+values?\s*(?:are|is)?\s*:?|allowed\s+values?\s*(?:are|is)?\s*:?|accepted\s+values?\s*(?:are|is)?\s*:?|permitted\s+values?\s*(?:are|is)?\s*:?)\s*(.+)$/i) {
		$list = $1;
	} elsif($plain =~ /\b(?:must\s+be\s+)?either\s+(.+)$/i) {
		$list = $1;
	} elsif($plain =~ /\b(?:also\s+)?accepts\s+the\s+strings?\s+(.+)$/i) {
		# "Also accepts the strings off, warn, and fatal."
		$list = $1;
	} else {
		return undef;
	}

	$list =~ s/\.(?:\s|\z).*\z//s;	# stop at the end of the sentence
	$list =~ s/\s*\.\s*\z//;
	$list =~ s/\s+\z//;

	my @values = grep { length } split(/\s*,\s*(?:(?:and|or)\s+)?|\s+(?:and|or)\s+/i, $list);
	return undef if(@values < 2 || @values > 20);

	for my $value (@values) {
		$value =~ s/\A\s+|\s+\z//g;
		$value =~ s/\A['"]|['"]\z//g;
		return undef unless $value =~ /\A[A-Za-z0-9_:.+-]+\z/;
	}

	return \@values;
}

# --------------------------------------------------
# _parse_constraints
#
# Purpose:    Parse a constraint string extracted
#             from POD documentation and populate
#             min, max, or other constraint fields
#             in a parameter hashref.
#
# Entry:      $param      - hashref for the parameter
#                           being annotated (modified
#                           in place).
#             $constraint - the constraint string,
#                           e.g. '3-50', 'positive',
#                           '>= 0', 'min 3'.
#
# Exit:       Returns nothing. Modifies $param in
#             place by setting min and/or max keys.
#
# Side effects: Logs min/max values to stdout when
#               verbose is set, and marks the constraints as
#               documented (documentation only).
# --------------------------------------------------
sub _parse_constraints {
	my ($self, $param, $constraint) = @_;

	# A documented list of values, e.g. "(one of red, green)"
	if(my $values = $self->_prose_memberof($constraint)) {
		$param->{memberof} = $values;
	}

	my $number = qr/-?\d+(?:\.\d+)?/;

	# Range: "3-50", "-90..90" or "0.5 to 1.5".  The bounds must be in
	# order, so that a date is not read as a range.
	if(($constraint =~ /(?<![\w.])($number)\s*(?:-|\.\.|\bto\b)\s*($number)/) && ($1 <= $2)) {
		$param->{min} = $1;
		$param->{max} = $2;
	} elsif($constraint =~ /\b(?:min|max|minimum|maximum|at least|up to)\s*$number/i) {
		# "min 3", "at least 5", "max 50", "up to 100" or both ends
		$param->{min} = $1 if $constraint =~ /\b(?:min|minimum|at least)\s*($number)/i;
		$param->{max} = $1 if $constraint =~ /\b(?:max|maximum|up to)\s*($number)/i;
	} elsif($constraint =~ /\bnon[- ]?positive/i) {
		$param->{max} = 0;
	}
	# Positive
	elsif ($constraint =~ /positive/i) {
		$param->{min} = 1 if $param->{type} && $param->{type} eq 'integer';
		$param->{min} = 0.01 if $param->{type} && $param->{type} eq 'number';
	}
	# Non-negative
	elsif ($constraint =~ /non-negative/i) {
		$param->{min} = 0;
	} elsif($constraint =~ /^([<>]=?)\s*(.+)$/) {
		my ($op, $val) = ($1, $2);
		if(looks_like_number($val)) {
			if ($op eq '<') {
				$param->{max} = $val - 1;
			} elsif ($op eq '<=') {
				$param->{max} = $val;
			} elsif ($op eq '>') {
				$param->{min} = $val + 1;
			} elsif ($op eq '>=') {
				$param->{min} = $val;
			}
		}
	}

	if(defined($param->{max})) {
		$self->_log("  Set max to $param->{max}");
	}
	if(defined($param->{min})) {
		$self->_log("  Set min to $param->{min}");
	}

	# These constraints come from prose ("3-50 chars", "at least 5"): they
	# describe valid input rather than a check the code was seen to make, so
	# the harness uses them as data hints and expects no croak outside them.
	if(defined($param->{min}) || defined($param->{max}) || $param->{memberof}) {
		$param->{_source} = SOURCE_POD;
	}
}

# --------------------------------------------------
# _analyze_code
#
# Purpose:    Analyse a method's source code using
#             pattern matching to infer parameter
#             names, types, constraints, defaults,
#             and optionality. Orchestrates all
#             per-parameter code analysis helpers.
#
# Entry:      $code   - method body source string.
#             $method - method hashref (used for
#                       constructor-specific logic
#                       when extracting parameters
#                       from @_ patterns).
#
# Exit:       Returns a hashref of parameter name
#             to parameter spec hashref, with as
#             much type and constraint information
#             as could be inferred from the code.
#
# Side effects: Logs progress and warnings to stdout
#               when verbose is set.
#
# Notes:      Analysis is capped at max_parameters
#             to prevent runaway processing on
#             pathological methods. Falls back to
#             classic @_ extraction if signature
#             extraction found no parameters.
# --------------------------------------------------
sub _analyze_code {
	my ($self, $code, $method) = @_;

	# A comment is prose, not code.  A signature shown in an example comment
	# (extract_all's # my ($password, %opts) = @_) must not become a parameter.
	$code = _strip_comments($code, $method->{node});

	my %params;

	# Safety check - limit parameter analysis to prevent runaway processing
	my $param_count = 0;

	# Extract parameter names from various signature styles
	$self->_extract_parameters_from_signature(\%params, $code);

	# Params::Get: get_params('key', \@_) passes the param name as a string,
	# not as a $var in the signature, so run this unconditionally as a second
	# pass after the early-returning signature parsers have finished.
	if($code =~ /Params::Get/) {
		my $pos = scalar keys %params;
		while($code =~ /get_params\s*\(\s*['"](\w+)['"]/g) {
			my $name = $1;
			next if $name =~ $INVOCANT_RE;
			$params{$name} //= { _source => SOURCE_CODE, position => $pos++ };
			$self->_log("  CODE: Found Params::Get parameter '$name'");
		}
	}

	$self->_extract_defaults_from_code(\%params, $code, $method);

	# Infer types from defaults
	foreach my $param (keys %params) {
		if ($params{$param}{_default} && !$params{$param}{type}) {
			my $default = $params{$param}{_default};
			if (ref($default) eq 'HASH') {
				$params{$param}{type} = 'hashref';
				$self->_log("  CODE: $param type inferred as hashref from default");
			} elsif (ref($default) eq 'ARRAY') {
				$params{$param}{type} = 'arrayref';
				$self->_log("  CODE: $param type inferred as arrayref from default");
			}
		}
	}

	if($code =~ /(?:croak|die)\(.*\)\s+if\s*\(\s*scalar\(\@_\)\s*<\s*(\d+)\s*\)/s) {
		my $required_count = $1;
		# @_ still holds the invocant when the whole list is assigned
		$required_count-- if ($code =~ /\bmy\s*\(\s*\$(\w+)[^)]*\)\s*=\s*\@_/) && ($1 =~ $INVOCANT_RE);
		my @param_names = sort { ($params{$a}{position} // 0) <=> ($params{$b}{position} // 0) } keys %params;
		for my $i (0 .. $required_count - 1) {
			last if $i > $#param_names;
			$params{$param_names[$i]}{optional} = 0;
			$self->_log("  CODE: $param_names[$i] marked required due to croak scalar check");
		}
	} elsif ($code =~ /(?:croak|die)\(.*\)\s+if\s*\(\s*scalar\(\@_\)\s*==\s*0\s*\)/s) {
		foreach my $param (keys %params) {
			$params{$param}{optional} = 0;
			$self->_log("  CODE: $param: all parameters are required due to 'scalar(@_) == 0' check");
		}
	}

	# Analyze each parameter (with safety limit)
	foreach my $param (keys %params) {
		if ($param_count++ > $self->{max_parameters}) {
			$self->_log("  WARNING: Max parameters ($self->{max_parameters}) exceeded, skipping remaining");
			last;
		}

		my $p = \$params{$param};

		$self->_analyze_parameter_type($p, $param, $code);
		$self->_analyze_parameter_constraints($p, $param, $code);
		$self->_analyze_parameter_validation($p, $param, $code);
		$self->_analyze_advanced_types($p, $param, $code);

		# Defined checks
		if ($code =~ /defined\s*\(\s*\$$param\s*\)/) {
			$$p->{optional} = 0;
			$self->_log("  CODE: $param is required (defined check)");
		}

		# Determine optional/required and numeric type from code
		if ($code =~ /\s*\$$param\s*(?:\/\/|\|\|)=/) {
			# e.g. $var //= 5; or $var ||= 5;
			$$p->{optional} = 1;
			$self->_log("  CODE: $param is optional (default value assigned in code)");
		} elsif (!defined($$p->{_default}) && $code =~ /\s*\$$param\s*(?!->)(?:[\+\-\*\%]|\/(?!\/)|(?:\+\+)|(?:--)|(?:[\+\-\*\%]=|\/(?!\/)=)|\+\$|\$[+-])/ ) {
			# Covers arithmetic usage:
			# $x + $param, $param++, $param--, $x += $param, $x -= $param, etc.
			$$p->{optional} = 0;
			$$p->{type} //= 'number';
			$self->_log("  CODE: $param is required (used in arithmetic context)");
		} elsif (!defined($$p->{_default}) && $code =~ /\$\b$param\b\s*(?:\+0|\*1)/) {
			# Forces numeric context, e.g., "$param + 0" or "$param * 1"
			$$p->{optional} = 0;
			$$p->{type} //= 'number';
			$self->_log("  CODE: $param is required (numeric context)");
		}

		# Required parameter checks (undef causes error)

		# Style 1: block form
		if ($code =~ /if\s*\(\s*!\s*defined\s*\(\s*\$$param\s*\)\s*\)\s*\{([^}]+)\}/s) {
			my $block = $1;
			if ($block =~ /\b(croak|die|confess)\b/) {
				$$p->{optional} = 0;
				$self->_log("  CODE: $param is required (undef causes error)");
			}
		}

		# Style 2: postfix unless
		if ($self->_has_required_guard($code, qr/\Adefined\s*\(\s*\$$param\s*\)/)) {
			$$p->{optional} = 0;
			$self->_log("  CODE: $param is required (postfix undef check)");
		}

		# Exists checks for hash keys
		if ($code =~ /exists\s*\(\s*\$$param\s*\)/) {
			$$p->{type} = 'hashkey';
			$self->_log("  CODE: $param is a hash key");
		}

		# Scalar context for arrays
		if ($code =~ /scalar\s*\(\s*\@?\$$param\s*\)/) {
			$$p->{type} = 'array';
			$self->_log("  CODE: $param used in scalar context (array)");
		}

		$self->_extract_error_constraints($p, $param, $code);
	}

	$self->_sanitize_parameter_names(\%params, 'code analysis');
	return \%params;
}

# --------------------------------------------------
# _analyze_parameter_type
#
# Purpose:    Infer the type of a single parameter
#             from ref() checks, isa() calls,
#             bless patterns, array/hash operations,
#             and numeric operator usage in the
#             method body.
#
# Entry:      $p_ref - reference to the parameter
#                      hashref (modified in place
#                      via the referenced hash).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies the
#             referenced parameter hashref.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _analyze_parameter_type {
	my ($self, $p_ref, $param, $code) = @_;
	my $p = $$p_ref;

	# Type inference from ref() checks
	if ($code =~ /ref\s*\(\s*(?:\$$param\b|\$\w+\s*(?:->)?\s*\{\s*['"]?$param['"]?\s*\})\s*\)\s*eq\s*['"](ARRAY|HASH|SCALAR)['"]/i) {
		my $reftype = lc($1);
		$p->{type} = $reftype eq 'array' ? 'arrayref' :
					 $reftype eq 'hash' ? 'hashref' :
					 'string';
		$self->_log("  CODE: $param is $p->{type} (ref check)");
	}
	# ISA checks for objects
	elsif ($code =~ /\$$param\s*->\s*isa\s*\(\s*['"]([^'"]+)['"]\s*\)/i) {
		$p->{type} = 'object';
		$p->{isa} = $1;
		$self->_log("  CODE: $param is object of class $1");
	}
	# Blessed references
	elsif ($code =~ /bless\s+.*\$$param/) {
		$p->{type} = 'object';
		$self->_log("  CODE: $param is blessed object");
	}
	# Array/hash operations
	if (!$p->{type}) {
		if ($code =~ /\@\{\s*\$$param\s*\}/ || $code =~ /push\s*\(\s*\@?\$$param/) {
			$p->{type} = 'arrayref';
		} elsif ($code =~ /\%\{\s*\$$param\s*\}/ || $code =~ /\$$param\s*->\s*\{/) {
			$p->{type} = 'hashref';
		}
	}

	# An argument used only as `$param->method` is an object the caller
	# supplies (a controller, a cache, a database handle).  The harness
	# cannot build one, so it is an object rather than a guessed scalar.
	# `$param->{...}` and `$param->[...]` are hash and array access, which
	# the check above has already typed.
	if (!$p->{type} && (($code =~ /\$$param\s*->\s*[A-Za-z_]\w*/) || $self->_method_holder_in_helper($param, $code))) {
		$p->{type} = 'object';
		# A method call on undef is an error, so the argument cannot be
		# omitted unless the body guards the call (a truthiness test in
		# _analyze_parameter_validation makes it optional again).
		$p->{optional} = 0;
		$self->_log("  CODE: $param is an object (called as a method holder)");
	}

	# Infer type from the default value if type is unknown
	if (!$p->{type} && exists $p->{_default}) {
		my $default = $p->{_default};
		if (ref($default) eq 'HASH') {
			$p->{type} = 'hashref';
			$self->_log("  CODE: $param type inferred as hashref from default");
		} elsif (ref($default) eq 'ARRAY') {
			$p->{type} = 'arrayref';
			$self->_log("  CODE: $param type inferred as arrayref from default");
		}
	}

	# ------------------------------------------------------------
	# Heuristic numeric inference (low confidence)
	# ------------------------------------------------------------
	if (!$p->{type}) {
		# A '-' or '%' in 'Period-over-period' or "%04d" is text, not
		# arithmetic, so the operators are looked for outside the literals.
		my $ops_code = $self->_strip_literals($code);
		# An explicit looks_like_number($param) check is a direct
		# numeric-type assertion by the author, stronger evidence than
		# incidental arithmetic adjacency (e.g. $param is only ever
		# used inside a defined-or default before the arithmetic, so
		# the arithmetic-operator check below never sees $param itself
		# next to an operator).
		if ($code =~ /\blooks_like_number\s*\(\s*\$$param\s*\)/) {
			$p->{type} = 'number';
			$p->{_type_confidence} = 'heuristic';
			$self->_log("  CODE: $param inferred as number (looks_like_number check)");
		}
		# Numeric operators: + - * / % **
		# Use \/(?!\/) to exclude // (defined-or) from matching as division.
		# `$c->req` is a method call, not $c minus something, so '-' before
		# '>' does not count as an operator.
		elsif (
			$ops_code =~ /\$$param\s*(?:[\+\*\%]|-(?!>|[A-Za-z]\b)|(?<!\/)\/(?!\/))/ ||
			$ops_code =~ /(?:[\+\*\%]|-(?!>|[A-Za-z]\b)|(?<!\/)\/(?!\/))\s*\$$param/ ||
			$ops_code =~ /\bint\s*\(\s*\$$param\s*\)/ ||
			$ops_code =~ /\babs\s*\(\s*\$$param\s*\)/
		) {
			$p->{type} = 'number';
			$p->{_type_confidence} = 'heuristic';
			$self->_log("  CODE: $param inferred as number (numeric operator)");
		}
		# Numeric comparison (not the fat comma in a hash constructor)
		elsif (
			do {
				my $cmp = $ops_code;
				$cmp =~ s/=>/  /g;
				($cmp =~ /\$$param\s*(?:==|!=|<=|>=|<|>)/ ||
				 $cmp =~ /(?:==|!=|<=|>=|<|>)\s*\$$param/)
			}
		) {
			$p->{type} = 'number';
			$p->{_type_confidence} = 'heuristic';
			$self->_log("  CODE: $param inferred as number (numeric comparison)");
		}
	}

	# Named-argument access (`$args{'parts'}`) behaves like the scalar
	# variable for container operations.
	my $named = qr/\$\w+\s*(?:->)?\s*\{\s*['"]?$param['"]?\s*\}/;
	if (!$p->{type}) {
		if ($code =~ /\@\{\s*(?:$named|\$$param\b)/ || $code =~ /\@\$$param\b/ || $code =~ /push\s*\(\s*\@?(?:$named|\$$param\b)/) {
			$p->{type} = 'arrayref';
		} elsif ($code =~ /\%\{\s*(?:$named|\$$param\b)/ || $code =~ /$named\s*->\s*\{/) {
			$p->{type} = 'hashref';
		}
	}

	# An arrayref copied into a local array whose elements are then read as
	# hashrefs holds hashrefs, not the strings a bare arrayref would get.
	if(($p->{type} // '') eq 'arrayref' && !$p->{schema}) {
		my @arrays;
		while($code =~ /\bmy\s+\@(\w+)\s*=\s*\@\{\s*(?:$named|\$$param\b)/g) {
			push @arrays, $1;
		}
		my @vars = @arrays;
		for my $arr (@arrays) {
			my $arr_re = quotemeta($arr);
			while($code =~ /\bfor(?:each)?\s+my\s+\$(\w+)\s*\(\s*\@(?:\s*$arr_re\b|\s*\{\s*\$$arr_re\b)/g) {
				push @vars, $1;
			}
		}
		while($code =~ /\bfor(?:each)?\s+my\s+\$(\w+)\s*\(\s*\@(?:\{\s*(?:$named|\$$param\b)|\$$param\b)/g) {
			push @vars, $1;
		}
		for my $var (@vars) {
			if($code =~ /\$$var\s*->\s*\{|\bref\s*\(\s*\$$var\s*\)\s*eq\s*['"]HASH['"]/i) {
				$p->{schema} = { type => 'hashref' };
				$self->_log("  CODE: $param elements are hashrefs");
				last;
			}
		}
	}
}

# --------------------------------------------------
# _analyze_advanced_types
#
# Purpose:    Apply enhanced type detection to a
#             single parameter, checking for
#             DateTime objects, file handles,
#             coderefs, and enum-like constraints
#             beyond what basic type inference
#             can determine.
#
# Entry:      $p_ref - reference to the parameter
#                      hashref (modified in place
#                      via the referenced hash).
#             $param - the parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies the
#             referenced parameter hashref in place.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Delegates to four specialised
#             detectors: _detect_datetime_type,
#             _detect_filehandle_type,
#             _detect_coderef_type, and
#             _detect_enum_type. Each detector
#             returns early on first match so
#             detectors are implicitly prioritised
#             in that order.
# --------------------------------------------------
sub _analyze_advanced_types {
	my ($self, $p_ref, $param, $code) = @_;

	# Dereference once to get the hash reference
	my $p = $$p_ref;

	# Now pass the dereferenced hash to the detection methods
	$self->_detect_datetime_type($p, $param, $code);
	$self->_detect_filehandle_type($p, $param, $code);
	$self->_detect_coderef_type($p, $param, $code);
	$self->_detect_enum_type($p, $param, $code);
}

# --------------------------------------------------
# _detect_datetime_type
#
# Purpose:    Detect DateTime objects, Time::Piece
#             objects, date strings, ISO 8601
#             strings, and UNIX timestamps by
#             analysing code patterns involving
#             the parameter.
#
# Entry:      $p     - parameter hashref (modified
#                      in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies $p in place,
#             setting type, isa, semantic, min,
#             matches, and/or format keys.
#             Returns immediately on first match.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_datetime_type {
	my ($self, $p, $param, $code) = @_;

	# Validate param is just a simple word
	return unless defined $param && $param =~ /^\w+$/;

	# DateTime object detection via isa/UNIVERSAL checks
	if ($code =~ /\$$param\s*->\s*isa\s*\(\s*['"]DateTime['"]\s*\)/i) {
		$p->{type} = 'object';
		$p->{isa} = 'DateTime';
		$p->{semantic} = 'datetime_object';
		$self->_log("  ADVANCED: $param is DateTime object");
		return;
	}

	# Check for DateTime method calls
	if ($code =~ /\$$param\s*->\s*(ymd|dmy|mdy|hms|iso8601|epoch|strftime)/) {
		$p->{type} = 'object';
		$p->{isa} = 'DateTime';
		$p->{semantic} = 'datetime_object';
		$self->_log("  ADVANCED: $param uses DateTime methods");
		return;
	}

	# Time::Piece detection
	if ($code =~ /\$$param\s*->\s*isa\s*\(\s*['"]Time::Piece['"]\s*\)/i ||
	    $code =~ /\$$param\s*->\s*(strftime|epoch|year|mon|mday)/) {
		$p->{type} = 'object';
		$p->{isa} = 'Time::Piece';
		$p->{semantic} = 'timepiece_object';
		$self->_log("  ADVANCED: $param is Time::Piece object");
		return;
	}

	# ISO 8601 date pattern.  Checked before the looser date-string match
	# below, which would otherwise claim a full datetime first.
	if ($code =~ /\$$param\s*=~\s*\/([^\/]+)\//) {
		my $regex = $1;
		if ($self->_looks_like_iso8601_regex($regex)) {
			$p->{type} = 'string';
			$p->{semantic} = 'iso8601_string';
			$p->{matches} = '/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z?$/';
			$self->_log("  ADVANCED: $param validated as ISO 8601 datetime");
			return;
		}
	}

	# String date/time patterns via regex matching
	if ($code =~ /\$$param\s*=~\s*\/.*?\\d\{4\}.*?\\d\{2\}.*?\\d\{2\}/) {
		$p->{type} = 'string';
		$p->{semantic} = 'date_string';
		$p->{format} = 'YYYY-MM-DD or similar';
		$self->_log("  ADVANCED: $param validated as date string pattern");
		return;
	}

	# UNIX timestamp detection (numeric with specific range)
	if ($code =~ /\$$param\s*>\s*\d{9,}/ || # UNIX timestamps are 10+ digits
	    $code =~ /time\(\s*\)\s*-\s*\$$param/ ||
	    $code =~ /\$$param\s*-\s*time\(\s*\)/) {
		$p->{type} = 'integer';
		$p->{semantic} = 'unix_timestamp';
		$p->{min} = 0;
		$self->_log("  ADVANCED: $param appears to be UNIX timestamp");
		return;
	}

	# Date parsing with strptime or similar
	if ($code =~ /strptime\s*\(\s*\$$param/ ||
	    $code =~ /DateTime::Format::\w+\s*->\s*parse_datetime\s*\(\s*\$$param/) {
		$p->{type} = 'string';
		$p->{semantic} = 'datetime_parseable';
		$self->_log("  ADVANCED: $param is parsed as datetime");
		return;
	}
}

# --------------------------------------------------
# _looks_like_iso8601_regex
#
# Purpose:    Decide whether a regex body names an
#             ISO 8601 datetime rather than merely
#             containing the letters t and z, which
#             a timezone alternation such as
#             /\A(?:utc|gmt|z)\z/i also does.
#
# Entry:      $regex - regex body without its
#                      delimiters.
#
# Exit:       Returns true when the body spells out
#             a year, month and day before the time
#             separator.
# --------------------------------------------------
sub _looks_like_iso8601_regex {
	my ($self, $regex) = @_;

	return 0 unless defined $regex && $regex =~ /[Tt]/ && $regex =~ /[Zz]/;

	my $digit = qr/(?:\\d|\[0-9\])/;
	my $year  = qr/(?:$digit\s*\{\s*4\s*\}|$digit$digit$digit$digit)/;
	my $short = qr/(?:$digit\s*\{\s*[12]\s*\}|$digit$digit)/;

	return $regex =~ /$year[^A-Za-z]{0,3}$short[^A-Za-z]{0,3}$short/ ? 1 : 0;
}

# --------------------------------------------------
# _detect_filehandle_type
#
# Purpose:    Detect file handle parameters and
#             file path string parameters by
#             analysing I/O operations, file test
#             operators, and path manipulation
#             patterns involving the parameter.
#
# Entry:      $p     - parameter hashref (modified
#                      in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies $p in place,
#             setting type, isa, and semantic keys.
#             Returns immediately on first match.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_filehandle_type {
	my ($self, $p, $param, $code) = @_;

	return unless defined $param && $param =~ /^\w+$/;
	$code = $self->_strip_literals($code);

	# File handle operations.  The builtin has to be a name of its own: an
	# underscore before it means a call such as _json_read($path), whose
	# argument is a path, not a handle.
	# print $x; writes $x itself: it is a handle only when something to print
	# follows it.
	if($code =~ /(?<![\w:])(?:open|close|read|sysread|syswrite)\s*\(?\s*\$$param/
	   || $code =~ /(?<![\w:])(?:print|say)\s*\(?\s*\$$param\s+(?!(?:if|unless|for|foreach|while|until|x|and|or|eq|ne)\b)[\$\@'"\w]/) {
		$p->{type} = 'object';
		$p->{isa} = 'IO::Handle';
		$p->{semantic} = 'filehandle';
		$self->_log("  ADVANCED: $param is a file handle");
		return;
	}

	# Filehandle-specific operations
	if ($code =~ /\$$param\s*->\s*(readline|getline|print|say|close|flush|autoflush)/) {
		$p->{type} = 'object';
		$p->{isa} = 'IO::Handle';
		$p->{semantic} = 'filehandle';
		$self->_log("  ADVANCED: $param uses filehandle methods");
		return;
	}

	# File::Spec->catdir or make_path on the value means a directory path.
	if ($code =~ /(?:File::Spec\s*(?:::|->)\s*catdir|make_path)\s*\(\s*\$$param\b/) {
		$p->{type} = 'string';
		$p->{semantic} = 'directory';
		$self->_log("  ADVANCED: $param is used as a directory");
		return;
	}

	# File test operators.  A -d test is a directory requirement: the value
	# has to name an existing directory, which no spelling pattern can
	# capture, so it gets its own semantic rather than a filepath pattern.
	my $access = qr/(?:\$$param\b|\$\w+\s*(?:->)?\s*\{\s*['"]?\Q$param\E['"]?\s*\})/;
	if ($code =~ /(?:-[frwxoOeszlpSbctugkTBMAC])\s+$access/) {
		$p->{type} = 'string';
		if ($code =~ /-d\s+$access/) {
			$p->{semantic} = 'directory';
			$self->_log("  ADVANCED: $param is tested as a directory");
		} else {
			$p->{semantic} = 'filepath';
			$self->_log("  ADVANCED: $param is tested as file path");
		}
		return;
	}

	# File::Spec operations or path manipulation
	if ($code =~ /File::(?:Spec|Basename)::\w+\s*\(\s*\$$param/ ||
	    $code =~ /(?:basename|dirname|fileparse)\s*\(\s*\$$param/) {
		$p->{type} = 'string';
		$p->{semantic} = 'filepath';
		$self->_log("  ADVANCED: $param manipulated as file path");
		return;
	}

	# Path validation patterns
	# Only match a literal path assigned or defaulted to this variable
	if(defined $p->{_default} && $p->{_default} =~ m{^([A-Za-z]:\\|/|\./|\.\./)}) {
		$p->{type} = 'string';
		$p->{semantic} = 'filepath';
		$self->_log("  ADVANCED: $param default looks like a path");
		return;
	}

	# IO::File detection
	if ($code =~ /\$$param\s*->\s*isa\s*\(\s*['"]IO::File['"]\s*\)/ ||
	    $code =~ /IO::File\s*->\s*new\s*\(\s*\$$param/) {
		$p->{type} = 'object';
		$p->{isa} = 'IO::File';
		$p->{semantic} = 'filehandle';
		$self->_log("  ADVANCED: $param is IO::File object");
		return;
	}
}

# --------------------------------------------------
# _detect_coderef_type
#
# Purpose:    Detect coderef and callback parameters
#             by analysing ref() checks, invocation
#             patterns, and parameter naming
#             conventions.
#
# Entry:      $p     - parameter hashref (modified
#                      in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies $p in place,
#             setting type and semantic keys.
#             Returns immediately on first match.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_coderef_type {
	my ($self, $p, $param, $code) = @_;

	return unless defined $param && $param =~ /^\w+$/;

	# ref() check for CODE, for a plain variable or a named argument
	if ($code =~ /ref\s*\(\s*\$$param\s*\)\s*eq\s*['"]CODE['"]/i
	    || $code =~ /ref\s*\(\s*\$args\{\s*['"]?$param['"]?\s*\}\s*\)\s*eq\s*['"]CODE['"]/i) {
		$p->{type} = 'coderef';
		$p->{semantic} = 'callback';
		$self->_log("  ADVANCED: $param is coderef (ref check)");
		return;
	}

	# Invocation as coderef - note the escaped @ in \@_
	if ($code =~ /\$$param\s*->\s*\(/ ||
	    $code =~ /\$$param\s*->\s*\(\s*\@_\s*\)/ ||
	    $code =~ /&\s*\{\s*\$$param\s*\}/) {
		$p->{type} = 'coderef';
		$p->{semantic} = 'callback';
		$self->_log("  ADVANCED: $param invoked as coderef");
		return;
	}

	# Parameter name suggests callback.  on_error is an error policy
	# (a string such as 'croak' or 'undef'), not a callback.
	if ($param =~ /^(?:callback|cb|handler|sub|code|fn|func|on_(?!\w*error\w*)\w+)$/i) {
		$p->{type} = 'coderef';
		$p->{semantic} = 'callback';
		$self->_log("  ADVANCED: $param name suggests coderef");
		return;
	}

	# Blessed coderef (unusual but valid)
	if ($code =~ /blessed\s*\(\s*\$$param\s*\)/ &&
	    $code =~ /ref\s*\(\s*\$$param\s*\)\s*eq\s*['"]CODE['"]/i) {
		$p->{type} = 'object';
		$p->{isa} = 'blessed_coderef';
		$p->{semantic} = 'callback';
		$self->_log("  ADVANCED: $param is blessed coderef");
		return;
	}
}

# --------------------------------------------------
# _detect_enum_type
#
# Purpose:    Detect enum-like parameters whose
#             valid values are a fixed set, by
#             analysing validation patterns
#             including regex alternations, hash
#             lookups, grep checks, given/when,
#             if/elsif chains, and smart match.
#
# Entry:      $p     - parameter hashref (modified
#                      in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies $p in place,
#             setting type, enum, and semantic keys.
#             Returns immediately on first match.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Requires at least 3 if/elsif branches
#             for pattern 5 to avoid false positives
#             from ordinary conditional code.
# --------------------------------------------------
sub _detect_enum_type {
	my ($self, $p, $param, $code) = @_;

	return unless defined $param && $param =~ /^\w+$/;

	# Pattern 1: die/croak unless value is in list
	# die 'Invalid status' unless $status =~ /^(active|inactive|pending)$/;
	if ($code =~ /unless\s+\$$param\s*=~\s*\/\^?\(([^)]+)\)/) {
		my $values = $1;
		my @enum_values = split(/\|/, $values);
		$p->{type} = 'string' unless $p->{type};
		$p->{enum} = \@enum_values;
		$p->{semantic} = 'enum';
		$self->_log("  ADVANCED: $param is enum with values: " . join(', ', @enum_values));
		return;
	}

	# Pattern 2: Hash lookup for validation
	# my %valid = map { $_ => 1 } qw(red green blue);
	# die unless $valid{$param};
	if ($code =~ /\%(\w+)\s*=.*?qw\s*[\(\[<{]([^)\]>}]+)[\)\]>}]/) {
		my $hash_name = $1;
		my $values_str = $2;
		if (defined $values_str && $code =~ /\$$hash_name\s*\{\s*\$$param\s*\}/) {
			my @enum_values = split(/\s+/, $values_str);
			$p->{type} = 'string' unless $p->{type};
			$p->{enum} = \@enum_values;
			$p->{semantic} = 'enum';
			$self->_log("  ADVANCED: $param validated via hash lookup: " . join(', ', @enum_values));
			return;
		}
	}

	# Pattern 3: Array grep validation
	# die unless grep { $_ eq $param } qw(foo bar baz);
	if ($code =~ /grep\s*\{[^}]*\$$param[^}]*\}\s*qw\s*[\(\[<{]([^)\]>}]+)[\)\]>}]/) {
		my $values_str = $1;
		my @enum_values = split(/\s+/, $values_str);
		$p->{type} = 'string' unless $p->{type};
		$p->{enum} = \@enum_values;
		$p->{semantic} = 'enum';
		$self->_log("  ADVANCED: $param validated via grep: " . join(', ', @enum_values));
		return;
	}

	# Pattern 4: Given/when (Perl 5.10+)
	if ($code =~ /given\s*\(\s*\$$param\s*\)/) {
		my @enum_values;
		while ($code =~ /when\s*\(\s*['"]([^'"]+)['"]\s*\)/g) {
			push @enum_values, $1;
		}
		if (@enum_values >= 2) {
			$p->{type} = 'string' unless $p->{type};
			$p->{enum} = \@enum_values;
			$p->{semantic} = 'enum';
			$self->_log("  ADVANCED: $param has enum values from given/when: " .
			           join(', ', @enum_values));
			return;
		}
	}

	# Pattern 5: Multiple if/elsif checking specific values
	my @if_values;
	while ($code =~ /if\s*\(\s*\$$param\s*eq\s*['"]([^'"]+)['"]\s*\)/g) {
		push @if_values, $1;
	}
	while ($code =~ /elsif\s*\(\s*\$$param\s*eq\s*['"]([^'"]+)['"]\s*\)/g) {
		push @if_values, $1;
	}
	if (@if_values >= 3) {
		$p->{type} = 'string' unless $p->{type};
		$p->{enum} = \@if_values;
		$p->{semantic} = 'enum';
		$self->_log("  ADVANCED: $param appears to be enum from if/elsif: " .
		           join(', ', @if_values));
		return;
	}

	# Pattern 6: Smart match (~~) with array
	if ($code =~ /\$$param\s*~~\s*\[([^\]]+)\]/ ||
	    $code =~ /\$$param\s*~~\s*qw\s*[\(\[<{]([^)\]>}]+)[\)\]>}]/) {
		my $values_str = $1;
		my @enum_values;
		if ($values_str =~ /['"]/) {
			@enum_values = $values_str =~ /['"](.*?)['"]/g;
		} else {
			@enum_values = split(/\s+/, $values_str);
		}
		if (@enum_values) {
			$p->{type} = 'string' unless $p->{type};
			$p->{enum} = \@enum_values;
			$p->{semantic} = 'enum';
			$self->_log("  ADVANCED: $param validated with smart match: " .
				   join(', ', @enum_values));
			return;
		}
	}
}

# --------------------------------------------------
# _extract_error_constraints
#
# Purpose:    Extract invalid-value constraints and
#             error messages from die/croak patterns
#             referencing a specific parameter, and
#             infer numeric bounds from comparisons
#             with literals.
#
# Entry:      $p_ref - reference to the parameter
#                      hashref (modified in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. May add _invalid,
#             _errors, min, and/or max to the
#             referenced parameter hashref.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _extract_error_constraints {
	my ($self, $p, $param, $code) = @_;

	# Look for die/croak/confess with a condition involving this param
	while ($code =~ /
		(?:die|croak|confess)       # error call
		\s*
		(?:
			["']([^"']+)["']        # captured error message
		|
			q[qw]?\s*[\(\[]([^)\]]+)[\)\]]  # q(), qq(), qw()
		)?
		\s*
		if\s+
		(.+?)                      # condition
		\s*;
	/gsx) {

		my $message = $1 || $2;
		my $condition = $3;

		# Only keep conditions that reference this parameter
		next unless $condition =~ /\$$param\b/;

		# Initialize storage
		$$p->{_invalid} ||= [];
		$$p->{_errors}  ||= [];

		# Normalize condition (strip surrounding parens)
		$condition =~ s/^\(|\)$//g;
		$condition =~ s/\s+/ /g;

		# Try to extract a meaningful invalid constraint
		my $constraint;

		# Examples:
		#   $age <= 0
		#   $x eq ''
		#   length($s) < 3
		if ($condition =~ /\$$param\s*([!<>=]=?|eq|ne|lt|gt|le|ge)\s*(.+)/) {
			$constraint = "$1 $2";
		}
		elsif ($condition =~ /length\s*\(\s*\$$param\s*\)\s*([<>=!]+)\s*(\d+)/) {
			$constraint = "length $1 $2";
		}
		elsif ($condition =~ /\$$param\s*==\s*0/) {
			$constraint = '== 0';
		}

		# Only a guard that is exactly one comparison enforces a bound;
		# an operand of a compound condition does not.
		if($condition =~ /^\s*\$$param\s*(<=|<|>=|>)\s*(-?\d+)\s*$/) {
			my ($op, $num) = ($1, $2);

			$$p->{optional} = 0;
			if($op eq '<=') {
				$$p->{min} = $num + 1;
			} elsif($op eq '<') {
				$$p->{min} = $num;
			} elsif($op eq '>=') {
				$$p->{max} = $num - 1;
			} else {
				$$p->{max} = $num;
			}
			$self->_log("  ERROR: $param normalized constraint from '$op $num'");
		}

		# Store results
		push @{ $$p->{_invalid} }, $constraint if $constraint;
		push @{ $$p->{_errors}  }, $message if defined $message;

		$self->_log(
			"  ERROR: $param invalid when [$condition]" .
			(defined $message ? " => '$message'" : '')
		);
	}

}

# True when an element sits in an anonymous sub inside the routine.  The
# routine can itself be anonymous (before foo => sub { ... }): an outermost
# sub in the first statement is the routine and not a closure.
sub _in_closure {
	my ($element) = @_;

	my @subs;
	for(my $node = $element->parent; $node; $node = $node->parent) {
		next unless $node->isa('PPI::Structure::Block');
		my $before = $node->sprevious_sibling or next;
		# sub ($x) { ... }: step back over a prototype or signature
		$before = $before->sprevious_sibling || $before unless $before->isa('PPI::Token::Word');
		push @subs, $before if($before->isa('PPI::Token::Word') && ($before->content eq 'sub'));
	}
	return 0 unless @subs;

	my $first = $element->top->schild(0);
	my $is_anonymous = !$first->isa('PPI::Statement::Sub') && ($subs[-1]->statement == $first);
	return (@subs > ($is_anonymous ? 1 : 0)) ? 1 : 0;
}

# --------------------------------------------------
# _top_level_text
#
# Purpose:    Reduce an expression to its top level: every bracketed group,
#             (...), [...] or {...}, becomes one NUL, after unwrapping
#             parentheses that enclose the whole expression.
#
# Entry:      $text - expression source.
#
# Exit:       The reduced text.  Brackets inside quoted strings are not
#             told apart, so an unbalanced one leaves its group in place.
# --------------------------------------------------
sub _top_level_text {
	my ($text) = @_;

	while(1) {
		my $flat = $text;
		1 while $flat =~ s/\([^()\[\]{}]*\)|\[[^()\[\]{}]*\]|\{[^()\[\]{}]*\}/\x00/g;
		if(($flat eq "\x00") && ($text =~ /\A\s*\((.*)\)\s*\z/s)) {
			$text = $1;
			next;
		}
		return $flat;
	}
}

# --------------------------------------------------
# _method_holder_in_helper
#
# Purpose:    Tell whether a routine passes an argument on to a sub of the
#             same file that calls a method on it, as run_recipe($c, ...)
#             passes $c to _recipe_sender($c), which calls $c->app.  The
#             argument is then an object the caller supplies, even though
#             the routine itself never calls a method on it.
#
# Entry:      $param - parameter name, without the sigil.
#             $code  - routine source.
#
# Exit:       1 when some such call is found, else 0.  Looks one call deep,
#             at plain name(...) calls whose argument list has no
#             parentheses inside.
# --------------------------------------------------
sub _method_holder_in_helper {
	my ($self, $param, $code) = @_;

	my $document = $self->{_document} or return 0;
	while($code =~ /(?<![\$\@%&>:\w])([A-Za-z_]\w*)\s*\(([^()]*)\)/g) {
		my ($name, $list) = ($1, $2);
		my @args = map { s/\A\s+|\s+\z//gr } split /,/, $list, -1;
		my ($index) = grep { $args[$_] eq "\$$param" } 0 .. $#args;
		next unless defined $index;

		my $sub = $document->find_first(sub {
			$_[1]->isa('PPI::Statement::Sub') && defined($_[1]->name) && ($_[1]->name eq $name)
		}) or next;
		my $body = $sub->content;

		my @positional;
		for my $op (@{ $self->_argument_unpacking($body) }) {
			if($op->{style} eq 'index') {
				$positional[$op->{index}] //= $op->{names}[0];
			} elsif($op->{style} eq 'shift') {
				push @positional, $op->{names}[0];
			} elsif($op->{style} eq 'list') {
				for my $n (@{$op->{names}}) {
					last unless($n =~ /\A\$/);
					push @positional, $n;
				}
				last;
			}
		}
		my $local = $positional[$index] or next;
		$local =~ s/\A\$//;
		return 1 if $body =~ /\$\Q$local\E\s*->\s*[A-Za-z_]\w*/;
	}
	return 0;
}

# --------------------------------------------------
# _argument_unpacking
#
# Purpose:    List the statements in which a routine takes its arguments out
#             of @_, in source order.  Closures unpack their own @_, so they
#             are left out.
#
# Entry:      $code - routine source.
#
# Exit:       An arrayref of hashrefs:
#               style - list    my (...) = @_, or my %h = @_
#                       hashref my $h = { @_ }
#                       shift   my $x = shift
#                       index   my $x = $_[N]
#               names - the variables, with their sigils
#               paren - true for the my (...) form
#               index - N, for the index style
# --------------------------------------------------
sub _argument_unpacking {
	my ($self, $code) = @_;

	my $doc = $self->_ppi($code) or return [];

	my @found;
	for my $my (@{ $doc->find(sub { $_[1]->isa('PPI::Token::Word') && ($_[1]->content eq 'my') }) || [] }) {
		my $target = $my->snext_sibling or next;
		my $equals = $target->snext_sibling or next;
		next unless($equals->isa('PPI::Token::Operator') && ($equals->content eq '='));
		my $value = $equals->snext_sibling or next;

		my $paren = $target->isa('PPI::Structure::List');
		my @names = map { $_->content } $paren ? @{ $target->find('PPI::Token::Symbol') || [] } : ($target);
		my $next = $value->snext_sibling;
		my %op = (names => \@names, paren => $paren);

		if($value->content eq '@_') {
			# my ($x, $y) = @_[1, 2] names its arguments by index; any other
			# slice, such as @_[1 .. $#_], is the rest of the list
			if($next && ($next->content =~ /\A\[\s*(\d+(?:\s*,\s*\d+)*)\s*\]\z/)) {
				my @indexes = split /\s*,\s*/, $1;
				next if _in_closure($my);
				push @found, map { { names => [ $names[$_] ], style => 'index', index => $indexes[$_] } }
					grep { defined($indexes[$_]) } 0 .. $#names;
				next;
			}
			$op{style} = 'list';
		} elsif($value->isa('PPI::Structure::Constructor') && ($value->content =~ /\A\{\s*\@_\s*\}\z/)) {
			$op{style} = 'hashref';
		} elsif(($value->content eq '$_') && $next && ($next->content =~ /\A\[\s*(\d+)\s*\]\z/)) {
			@op{qw(style index)} = ('index', $1);
		} elsif($value->isa('PPI::Token::Word') && ($value->content eq 'shift')) {
			# shift, shift @_ and shift(@_) take an argument; shift @list does
			# not, and shift->method uses up the invocant
			my $from = $next ? $next->content : '';
			next if($from eq '->');
			next if(($from =~ /\A\(?\s*\@/) && ($from !~ /\A\(?\s*\@_\s*\)?\z/));
			$op{style} = 'shift';
		} else {
			next;
		}
		push @found, \%op unless _in_closure($my);
	}

	# Plain `$opts = { @_ }` without `my` is also a hashref unpacking.
	for my $equals (@{ $doc->find(sub { $_[1]->isa('PPI::Token::Operator') && ($_[1]->content eq '=') }) || [] }) {
		my $target = $equals->sprevious_sibling or next;
		next unless($target->isa('PPI::Token::Symbol') && ($target->content =~ /\A\$/));
		my $value = $equals->snext_sibling or next;
		next unless($value->isa('PPI::Structure::Constructor') && ($value->content =~ /\A\{\s*\@_\s*\}\z/));
		push @found, { names => [ $target->content ], style => 'hashref' } unless _in_closure($equals);
	}

	my %seen;
	@found = grep {
		my $key = join('|', $_->{style} // '', $_->{index} // '', @{$_->{names} // []});
		!$seen{$key}++;
	} @found;
	return \@found;
}

# --------------------------------------------------
# _slurpy_arguments
#
# Purpose:    Read how a routine unpacks @_ when the arguments end in a hash
#             or list: my ($self, $x, %args) = @_, my %args = @_, or
#             my $args = { @_ }, with any scalars shifted off first.  After
#             such scalars, get_params(undef, \@_) reads the rest as a hash.
#
# Entry:      $code - routine source.
#
# Exit:       A hashref of positional (arrayref of the leading scalar names,
#             in call order, without the invocant) and hash (the name of the
#             hash, undef for a list), or undef when there is no slurpy.
# --------------------------------------------------
sub _slurpy_arguments {
	my ($self, $code) = @_;

	my @positional;
	for my $op (@{ $self->_argument_unpacking($code) }) {
		next if($op->{style} eq 'index');
		if($op->{style} eq 'shift') {
			push @positional, $op->{names}[0];
			next;
		}

		my ($hash) = grep { /\A%/ } @{$op->{names}};
		if($op->{style} eq 'hashref') {
			$hash = $op->{names}[0];
		} else {
			# my @args = @_ only copies the arguments
			return undef unless($hash || ($op->{paren} && grep { /\A\@/ } @{$op->{names}}));
			for my $name (@{$op->{names}}) {
				last unless($name =~ /\A\$/);
				push @positional, $name;
			}
		}
		return {
			positional => [ grep { $_ !~ $INVOCANT_RE } map { substr($_, 1) } @positional ],
			hash => defined($hash) ? substr($hash, 1) : undef,
		};
	}
	# Whatever new() calls it, its first argument is the class
	shift @positional if(@positional && ($code =~ /\A\s*sub\s+new\b/));
	@positional = grep { $_ !~ $INVOCANT_RE } map { substr($_, 1) } @positional;
	return { positional => \@positional, hash => undef }
		if(@positional && ($code =~ /\bget_params\s*\(\s*undef\s*,\s*\\?\@_\s*\)/));
	return undef;
}

# The literal keys in a hash subscript: {name}, {'name'}, {'a', 'b'} and
# {qw(a b)}.  Empty when any part of the subscript is computed.
sub _subscript_keys {
	my ($subscript) = @_;

	my @keys;
	for my $token (grep { $_->significant } map { $_->isa('PPI::Node') ? $_->tokens : $_ } $subscript->children) {
		if($token->isa('PPI::Token::QuoteLike::Words')) {
			push @keys, $token->literal;
		} elsif($token->isa('PPI::Token::Quote')) {
			push @keys, $token->string;
		} elsif($token->isa('PPI::Token::Word')) {
			push @keys, $token->content;
		} elsif($token->content ne ',') {
			return ();
		}
	}
	return grep { /\A\w+\z/ } @keys;
}

# --------------------------------------------------
# _hash_keys_read
#
# Purpose:    List the literal keys a routine uses on one hash or hashref, in
#             every spelling: $h{k}, $h->{k}, $$h{k}, @h{...}, @$h{...},
#             @{$h}{...}, $h->@{...}, and "$h{k}" inside a string.
#
# Entry:      $code - routine source.
#             $name - the variable's name, without a sigil.
#
# Exit:       The keys, in source order, with repeats.
# --------------------------------------------------
sub _hash_keys_read {
	my ($self, $code, $name) = @_;

	my $doc = $self->_ppi($code) or return ();

	my @keys;
	for my $element (@{ $doc->find(sub {
		$_[1]->isa('PPI::Structure::Subscript') || $_[1]->isa('PPI::Token::Quote')
			|| $_[1]->isa('PPI::Token::Regexp') || $_[1]->isa('PPI::Token::QuoteLike::Regexp')
	}) || [] }) {
		if($element->isa('PPI::Token')) {
			# PPI does not parse what a string interpolates
			next if($element->isa('PPI::Token::Quote::Single') || $element->isa('PPI::Token::Quote::Literal'));
			push @keys, ($element->content =~ /\$\Q$name\E(?:->)?\{\s*['"]?(\w+)['"]?\s*\}/g);
			next;
		}
		next unless($element->content =~ /\A\{/);

		my $owner = $element->sprevious_sibling or next;
		$owner = $owner->sprevious_sibling or next if($owner->isa('PPI::Token::Cast'));
		$owner = $owner->sprevious_sibling or next if($owner->content eq '->');
		push @keys, _subscript_keys($element) if($owner->content =~ /\A(?:[\$\@%]|\{\s*\$)\Q$name\E\s*\}?\z/);
	}
	return @keys;
}

# --------------------------------------------------
# _extract_parameters_from_signature
#
# Purpose:    Extract parameter names and positions
#             from a method's signature, trying
#             modern Perl subroutine signatures
#             first and falling back to traditional
#             @_ extraction styles.
#
# Entry:      $params - hashref to populate with
#                       parameter specs (modified
#                       in place).
#             $code   - method body source string.
#
# Exit:       Returns nothing. Populates $params.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      The traditional styles are read with
#             PPI: my ($self, ...) = @_,
#             my $self = shift; my $x = shift,
#             my $x = $_[N], and a hash of named
#             arguments. The invocant is always
#             excluded from the returned parameters.
# --------------------------------------------------
sub _extract_parameters_from_signature {
	my ($self, $params, $code) = @_;

	# Modern Style: Subroutine signatures with attributes
	# Handle multi-line signatures
	# sub foo :attr1 :attr2(val) (
	#     $self,
	#     $x :Type,
	#     $y = default
	# ) { }

	# Try to match signature after attributes
	# Look for the parameter list - it's the last (...) before the opening brace
	# that contains sigils ($, %, @)
	if(defined(my $sig = _modern_signature($code))) {
		$self->_log("  SIG: Found modern signature: ($sig)");
		$self->_parse_modern_signature($params, $sig);
		return;
	}

	my @unpacking = @{ $self->_argument_unpacking($code) };

	# Direct-index style: my $self = $_[0];  my $arg = $_[1]; ...
	my @indexed = grep { $_->{style} eq 'index' } @unpacking;
	if(grep { ($_->{index} == 0) && ($_->{names}[0] =~ /\A\$(?:self|class)\z/) } @indexed) {
		my $pos = 0;
		for my $op (@indexed) {
			my $name = substr($op->{names}[0], 1);
			next if $name =~ $INVOCANT_RE;
			$params->{$name} //= { _source => SOURCE_CODE, optional => 1, position => $pos++ };
			$self->_log("  CODE: Found direct-index parameter '\$$name' at \$_[$op->{index}]");
		}
		return;
	}

	# Named arguments: my (%args) = @_, my ($self, %args) = @_, or
	# my $args = { @_ };.  Keys are the hash elements read in the body.
	my $unpacked = $self->_slurpy_arguments($code);
	if($unpacked && defined($unpacked->{hash})) {
		my $pos = 0;
		for my $name (@{$unpacked->{positional}}) {
			$params->{$name} //= { _source => SOURCE_CODE, optional => 1 };
			$params->{$name}{position} //= $pos;
			$pos++;
		}

		for my $key ($self->_hash_keys_read($code, $unpacked->{hash})) {
			next if $key =~ $INVOCANT_RE;
			$params->{$key} //= { _source => SOURCE_CODE, optional => 1 };
			$self->_log("  CODE: Found named argument '$key'");
		}
		return;
	}

	# Traditional Style 1: my ($self, $arg1, $arg2) = @_;, with any
	# arguments shifted off before it
	my @shifted;
	for my $op (@unpacking) {
		push @shifted, $op->{names}[0] if($op->{style} eq 'shift');
		next unless(($op->{style} eq 'list') && $op->{paren});

		my $pos = 0;
		for my $name (map { substr($_, 1) } grep { /\A\$/ } @shifted, @{$op->{names}}) {
			next if $name =~ $INVOCANT_RE;
			$params->{$name} //= { _source => SOURCE_CODE, optional => 1 };
			$params->{$name}{position} //= $pos;
			$pos++;
		}
		return;
	}

	# Traditional Style 2: my $self = shift; my $arg1 = shift;
	if(grep { $_ eq '$self' } @shifted) {
		my @names = map { substr($_, 1) } @shifted;
		shift @names if $names[0] =~ $INVOCANT_RE;
		my $pos = 0;
		foreach my $param (@names) {
			$params->{$param} ||= { _source => SOURCE_CODE, optional => 1, position => $pos++ };
		}
	}
}

# The names of the routines that send a request through a user agent, directly
# or through another method of the same object, private helpers included.  A
# request made only if something holds, such as Database::Abstraction's when it
# is given a URL, does not count: the other path can still be tested.  One
# made only if something is missing, such as a cached reply, does.
sub _network_methods
{
	my $document = $_[0];

	my (%network, %calls);
	for my $sub (@{ $document->find('PPI::Statement::Sub') || [] }) {
		my $name = $sub->name or next;
		for my $arrow (@{ $sub->find(sub { $_[1]->isa('PPI::Token::Operator') && ($_[1]->content eq '->') }) || [] }) {
			my $method = $arrow->snext_sibling;
			next unless($method && $method->isa('PPI::Token::Word') && !_is_conditional($arrow, 1));
			# $html //= $self->_fetch() is for a caller that gave no $html, and
			# a helper may return before it gets here
			next if($arrow->statement->find_any(sub { $_[1]->isa('PPI::Token::Operator') && ($_[1]->content =~ m{\A(?://|\|\|)=\z}) }));
			next if(($name =~ /\A_/) && _follows_early_return($arrow));

			# $self->{ua}, $self->ua(), $self->ua and $ua
			my $invocant = $arrow->sprevious_sibling or next;
			$invocant = $invocant->sprevious_sibling // $invocant if($invocant->isa('PPI::Structure::List'));
			if(($invocant->content =~ /\A\W*(?:ua|user_?agent|http|browser)\W*\z/i)
			   && ($method->content =~ /\A(?:get|post|put|head|delete|request|simple_request|mirror)\z/)) {
				$network{$name} = 1;
			} elsif($invocant->content =~ /\A\$(?:self|class)\z/) {
				push @{$calls{$name}}, $method->content;
			}
		}
	}

	my $found;
	do {
		$found = 0;
		for my $name (grep { !$network{$_} } keys %calls) {
			next unless(grep { $network{$_} } @{$calls{$name}});
			$network{$name} = $found = 1;
		}
	} while($found);

	return sort keys %network;
}

# True when an element runs only if a condition in its routine holds: it is in
# the block of an if, or its statement ends in one.  With the second argument,
# a condition that something is absent (unless ..., if(!...)) does not count,
# but a loop over a list that may be empty does; 0 .. $retries is not one.
sub _is_conditional
{
	my ($element, $unless_absent) = @_;

	for(my $node = $element; $node && !$node->isa('PPI::Statement::Sub'); $node = $node->parent) {
		my ($word, $condition) = ('', '');
		if($node->isa('PPI::Structure::Block') && $node->parent && $node->parent->isa('PPI::Statement::Compound')) {
			$word = $node->parent->schild(0)->content;
			$condition = $node->sprevious_sibling ? $node->sprevious_sibling->content : '';
			return 1 if($unless_absent && ($word =~ /\Afor(?:each)?\z/) && ($condition !~ /\.\.|;/));
		} elsif(length($condition = _postfix_condition($node, 'if'))) {
			$word = 'if';
		} elsif(length($condition = _postfix_condition($node, 'unless'))) {
			$word = 'unless';
		}
		next unless($word =~ /\A(?:if|unless)\z/);
		return 1 unless($unless_absent && (($word eq 'unless') || ($condition =~ /\A[\s(]*(?:!|not\b)/)));
	}
	return 0;
}

# True when a statement such as "return unless $host;" comes first in the same
# routine.
sub _follows_early_return
{
	my ($element) = @_;

	for(my $node = $element; $node && !$node->isa('PPI::Statement::Sub'); $node = $node->parent) {
		for(my $before = $node->sprevious_sibling; $before; $before = $before->sprevious_sibling) {
			return 1 if($before->isa('PPI::Statement::Break') && ($before->schild(0)->content eq 'return'));
		}
	}
	return 0;
}

# The text between the parentheses of a routine's signature, or undef when it
# has none.  A prototype such as ($$) holds sigils too, but names nothing.
sub _modern_signature
{
	my $code = $_[0];

	return undef unless($code =~ /sub\s+\w+\s*(?::\w+(?:\([^)]*\))?\s*)*\(((?:[^()]|\([^)]*\))*)\)\s*\{/s);
	my $sig = $1;
	return ($sig =~ /[\$\%\@]/) ? $sig : undef;
}

# True when perl itself rejects a surplus argument: the routine has a
# signature that names its arguments and does not end in @rest or %options.
sub _has_fixed_arity
{
	my $sig = _modern_signature($_[0]);

	return 0 unless(defined($sig) && ($sig =~ /\$\w/));
	# An @ or % inside a default value is not an argument
	1 while($sig =~ s/\([^()]*\)|\[[^\[\]]*\]|\{[^{}]*\}//g);
	return ($sig =~ /(?:\A|,)\s*[\@%]/) ? 0 : 1;
}

# --------------------------------------------------
# _parse_modern_signature
#
# Purpose:    Parse a Perl 5.20+ subroutine
#             signature string into individual
#             parameter specs, respecting nested
#             structures when splitting on commas.
#
# Entry:      $params - hashref to populate
#                       (modified in place).
#             $sig    - signature string with outer
#                       parentheses already removed.
#
# Exit:       Returns nothing. Populates $params
#             via _parse_signature_parameter.
#
# Side effects: Logs parsing details to stdout when
#               verbose is set.
# --------------------------------------------------
sub _parse_modern_signature {
	my ($self, $params, $sig) = @_;

	$self->_log("  DEBUG: Parsing signature: [$sig]");

	# Split signature by commas, but respect nested structures (e.g. a
	# default value containing a hashref/arrayref literal)
	require Text::Balanced;
	my @parts;
	my $current = '';
	my $rest = $sig;

	while (length $rest) {
		if (substr($rest, 0, 1) =~ /[(\[{]/) {
			# extract_bracketed advances $rest past the extracted block
			# in place, so $rest must not be re-truncated afterwards
			my $extracted = Text::Balanced::extract_bracketed($rest, '(){}[]');
			last unless defined $extracted;	# Unbalanced brackets
			$current .= $extracted;
			next;
		}
		if (substr($rest, 0, 1) eq ',') {
			push @parts, $current;
			$current = '';
			$rest = substr($rest, 1);
			next;
		}
		$current .= substr($rest, 0, 1);
		$rest = substr($rest, 1);
	}
	push @parts, $current if $current =~ /\S/;

	my $position = 0;

	foreach my $part (@parts) {
		$part =~ s/^\s+|\s+$//g;

		# Skip empty parts
		next unless $part;

		# Parse different parameter types
		my $param_info = $self->_parse_signature_parameter($part, $position);

		if ($param_info) {
			my $name = $param_info->{name};

			# Skip self/class
			if ($name =~ $INVOCANT_RE) {
				next;
			}

			$params->{$name} = $param_info;
			$self->_log("  SIG: $name has position $position" .
				($param_info->{optional} ? ' (optional)' : '') .
				($param_info->{_default} ? ", default: $param_info->{_default}" : ''));
			$position++;
		}
	}
}

# --------------------------------------------------
# _parse_signature_parameter
#
# Purpose:    Parse a single parameter declaration
#             from a modern Perl signature, handling
#             type constraints, default values,
#             plain scalars, and slurpy array/hash
#             parameters.
#
# Entry:      $part     - a single parameter string
#                         (one comma-separated
#                         element from the signature).
#             $position - zero-based position index
#                         of this parameter.
#
# Exit:       Returns a parameter info hashref on
#             success, or undef if the string does
#             not match any known pattern.
#
# Side effects: None.
#
# Notes:      Six patterns are tried in order:
#             (1) :Type with default,
#             (2) :Type without default,
#             (3) default without type,
#             (4) plain $name,
#             (5) slurpy @name,
#             (6) slurpy %name.
# --------------------------------------------------
sub _parse_signature_parameter {
	my ($self, $part, $position) = @_;

	my %info = (
		_source => SOURCE_SIGNATURE,
		position => $position,
		optional => 0,
	);

	# Pattern 1: Type constraint WITH default: $name :Type = default
	if ($part =~ /^\$(\w+)\s*:\s*(\w+)\s*=\s*(.+)$/s) {
		my ($name, $constraint, $default) = ($1, $2, $3);
		$default =~ s/^\s+|\s+$//g;

		$info{name} = $name;
		$info{optional} = 1;
		$info{_default} = $self->_clean_default_value($default, 1);

		# Apply type constraint
		if ($constraint =~ /^(Int|Integer)$/i) {
			$info{type} = 'integer';
		} elsif ($constraint =~ /^(Num|Number)$/i) {
			$info{type} = 'number';
		} elsif ($constraint =~ /^(Str|String)$/i) {
			$info{type} = 'string';
		} elsif ($constraint =~ /^(Bool|Boolean)$/i) {
			$info{type} = 'boolean';
		} elsif ($constraint =~ /^(Array|ArrayRef)$/i) {
			$info{type} = 'arrayref';
		} elsif ($constraint =~ /^(Hash|HashRef)$/i) {
			$info{type} = 'hashref';
		} else {
			$info{type} = 'object';
			$info{isa} = $constraint;
		}

		return \%info;
	} elsif ($part =~ /^\$(\w+)\s*:\s*(\w+)\s*$/s) {
		# Pattern 2: Type constraint WITHOUT default: $name :Type
		my ($name, $constraint) = ($1, $2);
		$info{name} = $name;
		$info{optional} = 0;

		# Apply type constraint (same as above)
		if ($constraint =~ /^(Int|Integer)$/i) {
			$info{type} = 'integer';
		} elsif ($constraint =~ /^(Num|Number)$/i) {
			$info{type} = 'number';
		} elsif ($constraint =~ /^(Str|String)$/i) {
			$info{type} = 'string';
		} elsif ($constraint =~ /^(Bool|Boolean)$/i) {
			$info{type} = 'boolean';
		} elsif ($constraint =~ /^(Array|ArrayRef)$/i) {
			$info{type} = 'arrayref';
		} elsif ($constraint =~ /^(Hash|HashRef)$/i) {
			$info{type} = 'hashref';
		} else {
			$info{type} = 'object';
			$info{isa} = $constraint;
		}

		return \%info;
	} elsif ($part =~ /^\$(\w+)\s*=\s*(.+)$/s) {
		# Pattern 3: Default WITHOUT type: $name = default
		my ($name, $default) = ($1, $2);
		$default =~ s/^\s+|\s+$//g;

	$info{name} = $name;
	$info{optional} = 1;
	$info{_default} = $self->_clean_default_value($default, 1);
	$info{type} = $self->_infer_type_from_default($info{_default}) if $self->can('_infer_type_from_default');

	return \%info;
	}

	# Pattern 4: Plain parameter: $name
	elsif ($part =~ /^\$(\w+)$/s) {
		$info{name} = $1;
		$info{optional} = 0;
		return \%info;
	}

	# Pattern 5: Array parameter: @name
	elsif ($part =~ /^\@(\w+)$/s) {
		$info{name} = $1;
		$info{type} = 'array';
		$info{slurpy} = 1;
		$info{optional} = 1;
		return \%info;
	}

	# Pattern 6: Hash parameter: %name
	elsif ($part =~ /^\%(\w+)$/s) {
		$info{name} = $1;
		$info{type} = 'hash';
		$info{slurpy} = 1;
		$info{optional} = 1;
		return \%info;
	}

	return undef;
}

# --------------------------------------------------
# _infer_type_from_default
#
# Purpose:    Infer a parameter type from its
#             default value when no explicit type
#             annotation is available.
#
# Entry:      $default - the cleaned default value
#                        scalar, hashref, or
#                        arrayref. May be undef.
#
# Exit:       Returns a type string ('hashref',
#             'arrayref', 'integer', 'number',
#             'boolean', 'string'), or undef if
#             $default is undef.
#
# Side effects: None.
# --------------------------------------------------
sub _infer_type_from_default {
	my ($self, $default) = @_;

	return undef unless defined $default;

	if (ref($default) eq 'HASH') {
		return 'hashref';
	} elsif (ref($default) eq 'ARRAY') {
		return 'arrayref';
	} elsif ($default =~ /^-?\d+$/) {
		return 'integer';
	} elsif ($default =~ /^-?\d+\.\d+$/) {
		return 'number';
	} elsif ($default eq '1' || $default eq '0') {
		return 'boolean';
	} else {
		return 'string';
	}
}

# --------------------------------------------------
# _extract_subroutine_attributes
#
# Purpose:    Extract Perl subroutine attributes
#             (e.g. :lvalue, :method, :Returns(Int))
#             from a method's source string.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns a hashref of attribute name
#             to value (1 for flag-only attributes,
#             the attribute argument string for
#             attributes with values).
#             Returns an empty hashref if no
#             attributes are found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _extract_subroutine_attributes {
	my ($self, $code) = @_;

	my %attributes;

	# Extract all attributes from the sub declaration
	# Attributes are :name or :name(value) between sub name and either ( or {
	# Pattern: sub name ATTRIBUTES ( params ) { }
	# or:      sub name ATTRIBUTES { }

	# First, find the attributes section (everything between sub name and ( or { )
	my $attr_section = '';

	if($code =~ /sub\s+\w+\s+((?::\w+(?:\([^)]*\))?\s*)+)/s) {
		$attr_section = $1;
	}

	# Parse individual attributes from the section
	if($attr_section) {
		while($attr_section =~ /:(\w+)(?:\(([^)]*)\))?/g) {
			my ($name, $value) = ($1, $2);

			if (defined $value && $value ne '') {
				$attributes{$name} = $value;
				$self->_log("  ATTR: Found attribute :$name($value)");
			} else {
				$attributes{$name} = 1;
				$self->_log("  ATTR: Found attribute :$name");
			}
		}
	}

	# Process common attributes
	if ($attributes{Returns}) {
		my $return_type = $attributes{Returns};
		if ($return_type ne '1') {  # Only log if it's an actual type, not just the flag
			$self->_log("  ATTR: Method declares return type: $return_type");
		}
	}

	if ($attributes{lvalue}) {
		$self->_log("  ATTR: Method is lvalue (can be assigned to)");
	}

	if ($attributes{method}) {
		$self->_log('  ATTR: Method explicitly marked as :method');
	}

	return \%attributes;
}

# --------------------------------------------------
# _analyze_postfix_dereferencing
#
# Purpose:    Detect usage of Perl 5.20+ postfix
#             dereferencing syntax in a method body
#             and record which dereference forms
#             are used.
#
# Entry:      $code - method body source string.
#
# Exit:       Returns a hashref whose keys are
#             dereference form names (array_deref,
#             hash_deref, scalar_deref, code_deref,
#             array_slice, hash_slice) with value 1
#             when detected.
#             Returns an empty hashref if no
#             postfix dereferencing is found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _analyze_postfix_dereferencing {
	my ($self, $code) = @_;

	my %derefs;

	# Array dereference: $ref->@*
	if ($code =~ /\$\w+\s*->\s*\@\*/) {
		$derefs{array_deref} = 1;
		$self->_log("  MODERN: Uses postfix array dereferencing (->@*)");
	}

	# Hash dereference: $ref->%*
	if ($code =~ /\$\w+\s*->\s*\%\*/) {
		$derefs{hash_deref} = 1;
		$self->_log("  MODERN: Uses postfix hash dereferencing (->%*)");
	}

	# Scalar dereference: $ref->$*
	if ($code =~ /\$\w+\s*->\s*\$\*/) {
		$derefs{scalar_deref} = 1;
		$self->_log('  MODERN: Uses postfix scalar dereferencing (->$*)');
	}

	# Code dereference: $ref->&*
	if ($code =~ /\$\w+\s*->\s*\&\*/) {
		$derefs{code_deref} = 1;
		$self->_log("  MODERN: Uses postfix code dereferencing (->&*)");
	}

	# Array element: $ref->@[0,2,4]
	if ($code =~ /\$\w+\s*->\s*\@\[/) {
		$derefs{array_slice} = 1;
		$self->_log("  MODERN: Uses postfix array slice (->@[...])");
	}

	# Hash element: $ref->%{key1,key2}
	if ($code =~ /\$\w+\s*->\s*\%\{/) {
		$derefs{hash_slice} = 1;
		$self->_log("  MODERN: Uses postfix hash slice (->%{...})");
	}

	return \%derefs;
}

# --------------------------------------------------
# _extract_field_declarations
#
# Purpose:    Extract Perl 5.38 field declarations
#             from a class body or method source
#             string, capturing field names,
#             :param attributes, default values,
#             and :isa type constraints.
#
# Entry:      $code - source string potentially
#                     containing 'field $name ...'
#                     declarations.
#
# Exit:       Returns a hashref of field name to
#             field_info hashref. Returns an empty
#             hashref if no field declarations
#             are found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _extract_field_declarations {
	my ($self, $code) = @_;

	my %fields;

	# Pattern: field $name :param;
	# Pattern: field $name :param(name);
	# Pattern: field $name = default;
	# More lenient pattern to catch various formats
	while ($code =~ /^\s*field\s+\$(\w+)\s*([^;]*);/gm) {
		my ($name, $modifiers) = ($1, $2);

		$self->_log("  FIELD: Found field \$$name with modifiers: [$modifiers]");

		my %field_info = (
			name => $name,
			_source => SOURCE_FIELD
		);

		# Check for :param attribute
		if ($modifiers =~ /:param(?:\(([^)]+)\))?/) {
			$field_info{is_param} = 1;

			if (defined $1) {
				# Explicit parameter name
				$field_info{param_name} = $1;
			} else {
				# Implicit - field name is param name
				$field_info{param_name} = $name;
			}

			$self->_log("  FIELD: $name maps to parameter: $field_info{param_name}");
		}

		# Check for default value - must come before type constraint check
	if ($modifiers =~ /=\s*(.+?)\s*(?::(?:param|isa|reader)\b.*)?\z/s) {
		my $default = $1;
		$default =~ s/\s+$//;
		$field_info{_default} = $self->_clean_default_value($default, 1);
		$field_info{optional} = 1;
		$self->_log("  FIELD: $name has default: " . (defined $field_info{_default} ? $field_info{_default} : 'undef'));
	}

	# Check for type constraints
	if ($modifiers =~ /:isa\(([^)]+)\)/) {
	    $field_info{isa} = $1;
	    $field_info{type} = 'object';
	    $self->_log("  FIELD: $name has type constraint: $1");
	}

		$fields{$name} = \%field_info;
	}

	return \%fields;
}

# --------------------------------------------------
# _merge_field_declarations
#
# Purpose:    Integrate Perl 5.38 field declarations
#             that carry the :param attribute into
#             the code parameter hashref, so they
#             appear as constructor parameters in
#             the generated schema.
#
# Entry:      $params - hashref of parameters
#                       extracted from code analysis
#                       (modified in place).
#             $fields - hashref of field declarations
#                       as returned by
#                       _extract_field_declarations.
#
# Exit:       Returns nothing. Modifies $params
#             in place.
#
# Side effects: Logs merges to stdout when verbose
#               is set.
#
# Notes:      Only fields with is_param => 1 are
#             merged. The param_name key in the
#             field (which may differ from the
#             field name if :param(name) was used)
#             determines the parameter key.
# --------------------------------------------------
sub _merge_field_declarations {
	my ($self, $params, $fields) = @_;

	foreach my $field_name (keys %$fields) {
		my $field = $fields->{$field_name};

		# Only process fields that are parameters
		next unless $field->{is_param};

		my $param_name = $field->{param_name};

		# Create or update parameter info
		$params->{$param_name} ||= {};
		my $p = $params->{$param_name};

		# Merge field information into parameter
		$p->{_source} = SOURCE_FIELD unless $p->{_source};
		$p->{field_name} = $field_name if $field_name ne $param_name;

		if($field->{optional} || defined($field->{_default})) {
			$p->{_default} = $field->{_default} if defined($field->{_default});
			$p->{optional} = 1;
		}

		if ($field->{isa}) {
			$p->{isa} = $field->{isa};
			$p->{type} = 'object';
		}

		$self->_log("  MERGED: Field $field_name -> parameter $param_name");
	}
}

# --------------------------------------------------
# _extract_defaults_from_code
#
# Purpose:    Scan a method body for default value
#             assignment patterns and populate the
#             optional and _default fields of
#             known parameters.
#
# Entry:      $params - hashref of parameters
#                       (modified in place).
#             $code   - method body source string.
#             $method - method hashref, used for
#                       constructor-specific
#                       exclusions of $class and
#                       $self.
#
# Exit:       Returns nothing. Modifies $params
#             in place.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Assignments and // or || operators are
#             read with PPI.
#             Only parameters already present in
#             $params are updated — this method
#             does not add new parameters.
#             Falls back to extracting all @_
#             assignments if $params is empty
#             after the main pass.
# --------------------------------------------------
sub _extract_defaults_from_code {
	my ($self, $params, $code, $method) = @_;

	my $doc = $self->_ppi($code) or return;

	for my $operator (@{ $doc->find('PPI::Token::Operator') || [] }) {
		my $op = $operator->content;
		next unless $op =~ m{\A(?:=|//=?|\|\|=?)\z};
		my $left = $operator->sprevious_sibling or next;
		my $param;

		if($left->isa('PPI::Structure::Subscript')) {
			# $args{timeout} // 15 and $args{timeout} //= 15, but not
			# $self->{timeout} // 15, a default for the object's state, nor
			# an alternative inside a condition
			next if(($op eq '=') || _is_tested($operator));
			($param) = _subscript_keys($left);
			next unless(defined($param) && exists($params->{$param}));
			next if exists $params->{$param}{_default};
			my $owner = $left->sprevious_sibling or next;
			$owner = $owner->sprevious_sibling or next if($owner->content eq '->');
			next unless($owner->isa('PPI::Token::Symbol') && ($owner->content ne '$self'));
			$self->_record_default($params, $param, _operand_text($operator), 'named');
			next;
		}

		next unless($left->isa('PPI::Token::Symbol') && ($op =~ /=/));
		($param) = $left->content =~ /\A\$(\w+)\z/ or next;
		my $value = _operand_text($operator);
		next unless length($value);

		# $param = defined $param ? $param : 'default' names a parameter by
		# itself; the other forms only describe one already found
		if(($op eq '=') && ($value =~ /\Adefined\s*\(?\s*\$\Q$param\E\s*\)?\s*\?\s*\$\Q$param\E\s*:\s*(.+)\z/s)) {
			$params->{$param} ||= {};
			$self->_record_default($params, $param, $1, 'ternary');
			next;
		}
		next unless exists $params->{$param};

		if($op ne '=') {
			$self->_record_default($params, $param, $value, $op);
		} elsif($value =~ /\A\$(?:\Q$param\E|args\{\s*['"]?\w+['"]?\s*\})\s*(?:\|\||\/\/)\s*(.+)\z/s) {
			$self->_record_default($params, $param, $1, '||');
		} elsif(_postfix_condition($operator, 'unless') =~ /\A\(?\s*(?:defined\b\s*\(?\s*)?\$\Q$param\E\b/) {
			$self->_record_default($params, $param, $value, 'unless');
		} elsif(($left->sprevious_sibling // '') eq 'my') {
			# my $x = shift and my $x = $args{x} fetch the argument; only a
			# literal or an alternative gives it a default
			next if $value =~ /->/;
			next unless($value =~ m{\A(?:['"\d+\[\{-]|q[qw]?\b|undef\b)|//|\|\|});
			$self->_record_default($params, $param, $value, 'my');
		}
	}

	# Fallback: extract parameters from classic Perl body styles
	# Only run if signature extraction found nothing AND the code does not use
	# the direct-index ($_[0]) style — that style is used for no-param methods
	# whose empty %params would otherwise trigger this fallback and pick up
	# my (...) = @_ from inner closures as if they were method params.
	# TODO:  On constructors, use $class to help to determine the output type
	return if keys %{$params};
	my @unpacking = @{ $self->_argument_unpacking($code) };
	return if(grep { ($_->{style} eq 'index') && ($_->{index} == 0) && (substr($_->{names}[0], 1) =~ $INVOCANT_RE) } @unpacking);

	my $position = 0;
	for my $style (qw(list shift)) {
		for my $op (grep { $_->{style} eq $style } @unpacking) {
			next if(($style eq 'list') && !$op->{paren});
			for my $var (map { substr($_, 1) } grep { /\A\$/ } @{$op->{names}}) {
				next if(($position == 0) && ($var =~ $INVOCANT_RE));
				$params->{$var} ||= { position => $position++ };
				$self->_log("  CODE: $var is extracted from \@_ ($style)");
			}
		}
	}
	for my $op (grep { $_->{style} eq 'index' } @unpacking) {
		my $var = substr($op->{names}[0], 1);
		$params->{$var} ||= { position => $op->{index} };
		$self->_log("  CODE: $var is extracted from \$_\[$op->{index}\]");
	}
}

# Store a parameter's default, which makes it optional.
sub _record_default {
	my ($self, $params, $param, $value, $how) = @_;

	# A hashref with contents cannot be evaluated; {} stands in for it
	$params->{$param}{_default} = ($value =~ /\A\{/) ? {} : $self->_clean_default_value($value, 1);
	$params->{$param}{optional} = 1;
	$self->_log("  CODE: $param has default ($how): " . $self->_format_default($params->{$param}{_default}));
}

# The source text of an operator's right-hand side: up to the end of the
# statement, a postfix modifier or low-precedence operator and, unless the
# operator assigns, the next comma or ternary.
sub _operand_text {
	my ($operator) = @_;

	my $assigns = ($operator->content =~ /=\z/);
	my $text = '';
	for(my $next = $operator->next_sibling; $next; $next = $next->next_sibling) {
		my $content = $next->content;
		last if($next->isa('PPI::Token::Structure') && ($content eq ';'));
		last if($next->isa('PPI::Token::Word') && ($content =~ /\A(?:if|unless|while|until|for|foreach)\z/));
		last if($next->isa('PPI::Token::Operator') && ($content =~ /\A(?:and|or|xor)\z/));
		last if($next->isa('PPI::Token::Operator') && !$assigns && ($content =~ /\A(?:,|=>|\?|:)\z/));
		$text .= $content;
	}
	return $text =~ s/\A\s+|\s+\z//gr;
}

# The source text after a postfix modifier (if, unless, ...) in the statement
# an element belongs to, or '' when there is none.
sub _postfix_condition {
	my ($element, $modifier) = @_;

	while($element = $element->snext_sibling) {
		next unless($element->isa('PPI::Token::Word') && ($element->content eq $modifier));
		my $text = '';
		while(($element = $element->next_sibling) && ($element->content ne ';')) {
			$text .= $element->content;
		}
		return $text =~ s/\A\s+|\s+\z//gr;
	}
	return '';
}

# True when an element is part of a condition: if(...), or ... if ...;
sub _is_tested {
	my ($element) = @_;

	for(my $node = $element; $node && !$node->isa('PPI::Structure::Block'); $node = $node->parent) {
		return 1 if $node->isa('PPI::Structure::Condition');
		next if $node->isa('PPI::Document');
		for(my $before = $node->sprevious_sibling; $before; $before = $before->sprevious_sibling) {
			return 1 if($before->isa('PPI::Token::Word') && ($before->content =~ /\A(?:if|unless|while|until)\z/));
		}
	}
	return 0;
}

# --------------------------------------------------
# _format_default
#
# Purpose:    Format a default value for display
#             in verbose log output.
#
# Entry:      $default - the default value to
#                        format. May be undef,
#                        a scalar, a hashref, or
#                        an arrayref.
#
# Exit:       Returns a display string: 'undef'
#             for undef, 'HASH ref' / 'ARRAY ref'
#             for references, or the value itself
#             for scalars.
#
# Side effects: None.
# --------------------------------------------------
sub _format_default {
	my ($self, $default) = @_;
	return 'undef' unless defined $default;
	return ref($default) . ' ref' if ref($default);
	return $default;
}

# Resolve the right-hand side of a length comparison: a literal or a
# Readonly/use-constant name.
sub _length_constraint_value {
	my ($self, $rhs) = @_;

	return $rhs + 0 if $rhs =~ /^\d+$/;
	return undef unless $rhs =~ /^\$(\w+)$/;
	return $self->_module_constants()->{$1};
}

# Record the accepted length range.  When the comparison is an error
# condition (an `if` guard), the accepted range is its negation.
sub _record_length_constraint {
	my ($self, $p, $op, $val, $invert) = @_;

	if($invert) {
		my %negated = ('<' => '>=', '<=' => '>', '>' => '<=', '>=' => '<');
		$op = $negated{$op};
	}

	if($op eq '<') {
		my $max = $val - 1;
		$p->{max} = $max if !defined($p->{max}) || $max < $p->{max};
	} elsif($op eq '<=') {
		$p->{max} = $val if !defined($p->{max}) || $val < $p->{max};
	} elsif($op eq '>') {
		my $min = $val + 1;
		$p->{min} = $min if !defined($p->{min}) || $min > $p->{min};
	} elsif($op eq '>=') {
		$p->{min} = $val if !defined($p->{min}) || $val > $p->{min};
	}
}

# Whether the comparison at [$start, $end) shares its statement with an
# && or || operator.  A comparison that is only one operand of a compound
# condition enforces no bound of its own: the negative-month fix-up
# `$carry-- if $mon % 12 && $mon < 0` adjusts a month, it does not say the
# month is at most -1.
sub _comparison_is_compound {
	my ($code, $start, $end) = @_;

	my $before = substr($code, 0, $start);
	my $from = 0;
	for my $separator (';', '{', '}') {
		my $at = rindex($before, $separator);
		$from = $at if $at > $from;
	}
	my ($tail) = substr($code, $end) =~ /\A([^;{}]*)/;

	return 1 if (substr($code, $from, $end - $from) . ($tail // '')) =~ /&&|\|\||\s(?:and|or)\s/;
	return 1 if ($tail // '') =~ /\A\)*\s*\?/;
	return 0;
}

# Return ([ $op, $value ], ...) for the numeric bounds a guard condition
# enforces on $param.  A croak/die/confess with postfix if rejects the
# condition when true, so the accepted range is its negation; unless accepts
# it.  Each abs($param) > N clause gives a symmetric range.
sub _numeric_guard_bounds {
	my ($self, $param, $guard, $condition) = @_;

	$condition =~ s/^\s+//;
	$condition =~ s/\s+$//;
	my $q = quotemeta($param);

	my $has_and = ($condition =~ /&&/) ? 1 : 0;
	my $has_or = ($condition =~ /\|\|/) ? 1 : 0;
	if(($guard eq 'if' && $has_and) || ($guard eq 'unless' && $has_or)) {
		return ();
	}

	my @bounds;
	for my $clause (split /\s*(?:&&|\|\|)\s*/, $condition) {
		$clause =~ s/^\s+//;
		$clause =~ s/\s+$//;
		while($clause =~ /^\((.*)\)$/s) {
			my $inner = $1;
			my ($depth, $balanced) = (0, 1);
			foreach my $char (split(//, $inner)) {
				if($char eq '(') {
					$depth++;
				} elsif($char eq ')') {
					$depth--;
					if($depth < 0) {
						$balanced = 0;
						last;
					}
				}
			}
			last unless($balanced && ($depth == 0));
			$clause = $inner;
			$clause =~ s/^\s+//;
			$clause =~ s/\s+$//;
		}

		my ($is_abs, $op, $val);
		if($clause =~ /\Aabs\s*\(\s*\$$q\s*\)\s*([<>]=?)\s*(-?\d+(?:\.\d+)?)\z/) {
			($is_abs, $op, $val) = (1, $1, $2 + 0);
		} elsif($clause =~ /\A\$$q\s*([<>]=?)\s*(-?\d+(?:\.\d+)?)\z/) {
			($is_abs, $op, $val) = (0, $1, $2 + 0);
		} else {
			next;
		}

		if($guard eq 'if') {
			my %negated = ('<' => '>=', '<=' => '>', '>' => '<=', '>=' => '<');
			$op = $negated{$op};
		}

		if($is_abs) {
			next unless($op eq '<' || $op eq '<=');
			my ($lo, $hi);
			if($op eq '<=') {
				($lo, $hi) = (-$val, $val);
			} elsif($val =~ /\A-?\d+\z/) {
				($lo, $hi) = (-$val + 1, $val - 1);
			} else {
				next;
			}
			push @bounds, [ '>=', $lo ], [ '<=', $hi ];
		} else {
			push @bounds, [ $op, $val ];
		}
	}

	return @bounds;
}

# Return ($op, $value) when a guard condition is exactly one length
# comparison, or an empty list when the comparison is only one operand of a
# compound condition.  A compound condition enforces no bound of its own:
# `croak ... if length($t) < 5 || $other` still croaks for long text when
# $other is true, and `... if length($t) < 5 && $other` accepts short text
# when $other is false.  Only a condition that is nothing but the comparison
# makes the negation of that comparison a real constraint.
sub _whole_condition_length_guard {
	my ($self, $param, $condition) = @_;

	$condition =~ s/^\s+//;
	$condition =~ s/\s+$//;

	# Drop balanced outer parentheses, as in `if (length($t) < 5)`.
	while($condition =~ /^\((.*)\)$/s) {
		my $inner = $1;
		my $depth = 0;
		my $balanced = 1;
		foreach my $char (split(//, $inner)) {
			if($char eq '(') {
				$depth++;
			} elsif($char eq ')') {
				$depth--;
				if($depth < 0) {
					$balanced = 0;
					last;
				}
			}
		}
		last unless $balanced && ($depth == 0);
		$condition = $inner;
		$condition =~ s/^\s+//;
		$condition =~ s/\s+$//;
	}

	return unless $condition =~ /^length\s*\(\s*\$\Q$param\E\s*\)\s*([<>]=?)\s*(\d+|\$\w+)$/;

	my ($op, $rhs) = ($1, $2);
	my $val = $self->_length_constraint_value($rhs);
	return unless defined $val;

	return ($op, $val);
}

# --------------------------------------------------
# _module_constants
#
# Purpose:    Build and cache a hash of numeric
#             constant values declared in the target
#             module source, covering both Readonly
#             lexicals and 'use constant' barewords.
#             Used by _analyze_parameter_constraints
#             to resolve right-hand sides like
#             $MIN_NAME_LEN that are not literals.
#
# Entry:      None (uses $self->{_document}).
#
# Exit:       Returns a hashref { NAME => value }.
#             Returns {} if the PPI document is not
#             yet loaded.
#
# Side effects: Caches result in $self->{_constants}.
# --------------------------------------------------
sub _module_constants {
	my ($self) = @_;
	return $self->{_constants} if exists $self->{_constants};

	my %c;
	my $doc = $self->{_document};
	unless ($doc) {
		$self->{_constants} = \%c;
		return \%c;
	}

	# Readonly my $CONST => numeric_value; and use constant CONST => numeric_value;
	for my $arrow (@{ $doc->find(sub { $_[1]->isa('PPI::Token::Operator') && ($_[1]->content eq '=>') }) || [] }) {
		my $name = $arrow->sprevious_sibling or next;
		my $statement = $arrow->statement;
		next unless $statement->schild(0)->content =~ /\A(?:Readonly(?:::Scalar)?|use)\z/;
		next if(($statement->schild(0)->content eq 'use') && ($statement->schild(1)->content ne 'constant'));

		# Only a whole literal: 60 in 60 * 24 is not the constant's value
		my $value = _operand_text($arrow) =~ s/(?<=\d)_(?=\d)//gr;
		$c{$name->content =~ s/\A\$//r} = $value if $value =~ /\A[+-]?\d+(?:\.\d+)?\z/;
	}

	return $self->{_constants} = \%c;
}

# Regex constants declared with Readonly or use constant, used to read the
# element domain of an arrayref.  Returns { NAME => pattern }.
sub _module_regex_constants {
	my ($self) = @_;
	return $self->{_regex_constants} if exists $self->{_regex_constants};

	my %c;
	my $doc = $self->{_document};
	unless($doc) {
		$self->{_regex_constants} = \%c;
		return \%c;
	}

	for my $arrow (@{ $doc->find(sub { $_[1]->isa('PPI::Token::Operator') && ($_[1]->content eq '=>') }) || [] }) {
		my $name = $arrow->sprevious_sibling or next;
		my $statement = $arrow->statement;
		next unless($statement && $statement->schild(0));
		next unless($statement->schild(0)->content =~ /\A(?:Readonly(?:::Scalar)?|use)\z/);
		next if(($statement->schild(0)->content eq 'use') && (!$statement->schild(1) || ($statement->schild(1)->content ne 'constant')));

		my $value = _operand_text($arrow);
		my ($pattern) = $value =~ /\A(?:qr|m)\s*\/((?:\\.|[^\/])*)\/\z/s;
		$c{$name->content =~ s/\A\$//r} = $pattern if defined($pattern);
	}

	return $self->{_regex_constants} = \%c;
}

# Split on the commas that are not inside brackets.
sub _split_top_level {
	my ($text) = @_;

	my @items = ('');
	my $depth = 0;
	for my $ch (split //, $text) {
		if(($ch eq ',') && ($depth == 0)) {
			push @items, '';
			next;
		}
		$depth++ if $ch =~ /[\(\[\{]/;
		$depth-- if $ch =~ /[\)\]\}]/;
		$items[-1] .= $ch;
	}
	return @items;
}

# True when an element is inside a named routine.
sub _in_routine {
	my ($element) = @_;

	while($element = $element->parent) {
		return 1 if($element->isa('PPI::Statement::Sub') && !$element->isa('PPI::Statement::Scheduled'));
	}
	return 0;
}

# The keys of a module-level hash constant, from a qw() list or a hash
# constructor, e.g. Readonly my %OPS => (gt => sub {...}, ...).  Returns an
# arrayref, or undef when there is no such hash; the answer is cached.
sub _module_hash_keys {
	my ($self, $name) = @_;

	return undef unless defined($name) && length($name);

	my $cache = $self->{_module_hash_keys} //= {};
	return $cache->{$name} if exists($cache->{$name});

	my @keys;
	my $doc = $self->{_document};
	for my $symbol (@{ ($doc && $doc->find(sub {
		$_[1]->isa('PPI::Token::Symbol') && ($_[1]->content eq "%$name")
	})) || [] }) {
		# Declared, at module level, with a value
		next unless(($symbol->sprevious_sibling // '') =~ /\A(?:my|our)\z/);
		my $assigns = $symbol->snext_sibling or next;
		next unless($assigns->content =~ /\A=>?\z/);
		next if _in_routine($symbol);

		my $value = $assigns->snext_sibling or next;
		my @parts = ($value, $value->snext_sibling, $value->snext_sibling ? $value->snext_sibling->snext_sibling : ());
		if($value->isa('PPI::Structure::List')) {
			my $inside = $value->schild(0) or next;
			@parts = $inside->schildren;
		}

		if($parts[0]->content eq 'map') {
			# map { $_ => 1 } qw(a b): every word is a key
			my ($words) = grep { $_ && $_->isa('PPI::Token::QuoteLike::Words') } @parts;
			@keys = $words->literal if $words;
		} else {
			# key, value, key, value, whatever the mix of , => and qw()
			my @items = ([]);
			for my $part (grep { $_ && ($_->content ne ';') } @parts) {
				if($part->isa('PPI::Token::QuoteLike::Words')) {
					pop @items unless @{$items[-1]};
					push @items, map { [ $_ ] } $part->literal;
				} elsif($part->isa('PPI::Token::Operator') && ($part->content =~ /\A(?:,|=>)\z/)) {
					push @items, [];
				} else {
					push @{$items[-1]}, $part->isa('PPI::Token::Quote') ? $part->string : $part->content;
				}
			}
			@keys = map { $items[$_][0] } grep { !($_ % 2) && (@{$items[$_]} == 1) } 0 .. $#items;
			@keys = grep { /\A\w+\z/ } @keys;
		}
		last if @keys;
	}

	my %seen;
	@keys = grep { !$seen{$_}++ } @keys;
	return $cache->{$name} = @keys ? \@keys : undef;
}

# --------------------------------------------------
# _analyze_parameter_constraints
#
# Purpose:    Infer min, max, and regex match
#             constraints for a single parameter
#             from length checks, numeric
#             comparisons, and regex match
#             patterns in the method body.
#
# Entry:      $p_ref - reference to the parameter
#                      hashref (modified in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies the
#             referenced parameter hashref.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Numeric comparisons that appear
#             inside die/croak guard conditions
#             are excluded to avoid inferring
#             invalid-input ranges as valid
#             constraints.
# --------------------------------------------------
sub _analyze_parameter_constraints {
	my ($self, $p_ref, $param, $code) = @_;
	my $p = $$p_ref;

	# Do not treat comparisons inside die/croak/confess as valid constraints
	my $guarded = 0;
		if ($code =~ /(die|croak|confess)\b[^{;]*\bif\b[^{;]*\$$param\b/s) {
		$guarded = 1;
	}

	# Length checks for strings.  A comparison only describes the accepted
	# range when it guards an error: `croak ... unless length >= 5` accepts
	# >= 5, while `croak ... if length < 5` also accepts >= 5.  Reading the
	# second condition literally would invent a max of 4 and can contradict
	# a min inferred from the first form.
	$p->{type} ||= 'string' if $code =~ /length\s*\(\s*\$$param\s*\)/;

	my $postfix_guards = $code;
	while ($postfix_guards =~ /\b(?:croak|die|confess)\b[^;{}]*?\b(if|unless)\b\s*([^;{}]+)/g) {
		my ($guard, $condition) = ($1, $2);
		my ($op, $val) = $self->_whole_condition_length_guard($param, $condition);
		if(defined $op) {
			$self->_record_length_constraint($p, $op, $val, ($guard eq 'if'));
			$self->_log("  CODE: $param length constraint from $guard guard: $op $val");
		}
	}

	# Numeric ranges from guards such as
	# croak(...) if abs($lat1) > 90 || abs($lat2) > 90;
	my $numeric_guards = $code;
	while ($numeric_guards =~ /\b(?:croak|die|confess)\b[^;{}]*?\b(if|unless)\b\s*([^;{}]+)/g) {
		my ($guard, $condition) = ($1, $2);
		for my $bound ($self->_numeric_guard_bounds($param, $guard, $condition)) {
			my ($op, $val) = @{$bound};
			$p->{type} ||= 'number';
			if($op eq '<' || $op eq '<=') {
				my $max = ($op eq '<') ? $val - 1 : $val;
				$p->{max} = $max if !defined($p->{max}) || $max < $p->{max};
			} elsif($op eq '>' || $op eq '>=') {
				my $min = ($op eq '>') ? $val + 1 : $val;
				$p->{min} = $min if !defined($p->{min}) || $min > $p->{min};
			}
			$self->_log("  CODE: $param numeric range from $guard guard: $op $val");
		}
	}

	my $block_guards = $code;
	while ($block_guards =~ /\b(if|unless)\s*\(\s*length\s*\(\s*\$$param\s*\)\s*([<>]=?)\s*(\d+|\$\w+)\s*\)\s*\{([^{}]*)\}/g) {
		my ($guard, $op, $rhs, $block) = ($1, $2, $3, $4);
		next unless $block =~ /\b(?:croak|die|confess)\b/;
		my $val = $self->_length_constraint_value($rhs);
		next unless defined $val;
		$self->_record_length_constraint($p, $op, $val, ($guard eq 'if'));
		$self->_log("  CODE: $param length constraint from $guard block: $op $rhs");
	}

	# Numeric range checks (only if NOT part of error guard).  A comparison
	# that is one operand of a compound condition is skipped for the same
	# reason a compound length guard is: it names a case the code
	# distinguishes, not a bound it enforces.
	if(!$guarded) {
		while ($code =~ /\$$param\s*([<>]=?)\s*([+-]?(?:\d+\.?\d*|\.\d+))/g) {
			my ($op, $val) = ($1, $2);
			next if _comparison_is_compound($code, $-[0], $+[0]);
			$p->{type} ||= looks_like_number($val) ? 'number' : 'integer';

			if ($op eq '<' || $op eq '<=') {
				# Only set max if it tightens the range
				my $max = ($op eq '<') ? $val - 1 : $val;
				$p->{max} = $max if !defined($p->{max}) || $max < $p->{max};
			} elsif ($op eq '>' || $op eq '>=') {
				my $min = ($op eq '>') ? $val + 1 : $val;
				$p->{min} = $min if !defined($p->{min}) || $min > $p->{min};
			}
		}
	}

	# Regex pattern matching with better capture
	if($code =~ /\$$param\s*=~\s*(?:qr?\/([^\/]+)\/|(\$[\w:]+|\$\{\w+\}))/ ) {
		my ($body, $variable) = ($1, $2);
		$p->{type} ||= 'string';

		if(defined($variable)) {
			# The pattern lives in a variable whose value is not in the
			# schema, and the harness would emit that name as a regex.
			$self->_log("  CODE: $param matches $variable, a pattern held in a variable; not recorded");
		} elsif(!_pattern_is_self_contained($body)) {
			$self->_log("  CODE: $param matches '$body', which depends on run-time variables; not recorded");
		} else {
			$p->{matches} = "/$body/";
			$self->_log("  CODE: $param matches pattern: $p->{matches}");
		}
	}
}

# --------------------------------------------------
# _pattern_is_self_contained
#
# Purpose:    Decide whether a regex taken from the
#             source text still means the same thing
#             once the harness compiles it from a
#             string.
#
# Entry:      $pattern - regex body as written in the
#                        source.
#
# Exit:       Returns true when the pattern stands
#             alone.  \Q and \E are handled by the
#             regex lexer, so they quote nothing when
#             the pattern arrives as an interpolated
#             string; a pattern interpolating a
#             variable depends on a value no schema
#             carries (q_wrap's delimiter loop uses
#             /\Q$l\E|\Q$r\E/).
# --------------------------------------------------
sub _pattern_is_self_contained {
	my ($pattern) = @_;

	return 0 unless defined($pattern) && length($pattern);
	return 0 if $pattern =~ /\\[QE]/;
	return 0 if $pattern =~ /(?<!\\)[\$\@]\w/;

	return 1;
}

# --------------------------------------------------
# _analyze_parameter_validation
#
# Purpose:    Determine optionality and extract
#             default values for a single parameter
#             by analysing explicit required checks
#             (die/croak unless defined) and default
#             assignment patterns in the method body.
#
# Entry:      $p_ref - reference to the parameter
#                      hashref (modified in place).
#             $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns nothing. Modifies the
#             referenced parameter hashref.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Explicit required checks take highest
#             priority and override any default
#             value detected earlier.
# --------------------------------------------------
sub _analyze_parameter_validation {
	my ($self, $p_ref, $param, $code) = @_;
	my $p = $$p_ref;

	# Required/optional checks
	my $is_required = 0;

	my $access = qr/(?:\$$param\b|\$\w+\s*(?:->)?\s*\{\s*['"]?$param['"]?\s*\})/;

	# Die/croak if not defined
	# (unless $x =~ /.../ checks the value, so an argument that has a default
	# can still be left out)
	my $presence = qr/\A(?:defined\s+)?$access/;
	if($self->_has_required_guard($code, exists($p->{_default}) ? qr/$presence\s*(?:\z|&&|and\b)/ : $presence)) {
		$is_required = 1;
	}

	# A routine that refuses an empty value ("croak ... unless defined $x &&
	# length $x") does not accept one, so the harness's empty-string case is
	# an error rather than a survival case.
	if(my @refusals = grep { $_->[0] =~ /length\s*\(?\s*$access|defined\s+$access.*?\blength\b/s } $self->_guard_conditions($code)) {
		$is_required = 1;
		# Inside an if, something else decides whether it is refused
		$p->{(grep { !$_->[2] } @refusals) ? '_not_empty' : '_may_refuse_empty'} = 1;
		$self->_log("  CODE: $param must not be empty (the code rejects it)");
	}

	# Extract default values with the new method
	my $default_value = $self->_extract_default_value($param, $code);
	if (defined $default_value && !exists $p->{_default}) {
		$p->{optional} = 1;
		$p->{_default} = $default_value;

		# Try to infer type from default value if not already set
		unless ($p->{type}) {
			if (looks_like_number($default_value)) {
				$p->{type} = $default_value =~ /\./ ? 'number' : 'integer';
			} elsif (ref($default_value) eq 'ARRAY') {
				$p->{type} = 'arrayref';
			} elsif (ref($default_value) eq 'HASH') {
				$p->{type} = 'hashref';
			} elsif ($default_value eq 'undef') {
				$p->{type} = 'string';	# undef can be any scalar
			} elsif (defined $default_value && !ref($default_value)) {
				$p->{type} = 'string';
			}
		}

		$self->_log("  CODE: $param has default value: " . (ref($default_value) ? ref($default_value) . ' ref' : $default_value));
	}

	# Also check for simple default assignment without condition
	# Pattern: $param = 'value';
			if (!$default_value && !exists $p->{_default} && $code =~ /\$$param\s*=(?![=~>])\s*([^;{}]+?)(?:\s*[;}])/s) {

		my $assignment = $1;
		# Make sure it's not part of a larger expression
		if ($assignment !~ /\$$param/ && $assignment !~ /^shift/) {
			my $possible_default = $assignment;
			$possible_default =~ s/\s*;\s*$//;
			$possible_default = $self->_clean_default_value($possible_default);
			if (defined $possible_default) {
				$p->{_default} = $possible_default;
				$p->{optional} = 1;
				$self->_log("  CODE: $param has unconditional default: $possible_default");
			}
		}
	}

	# A bare truthiness test ("if($dir) {...}") is a presence test: the
	# routine does something different when nothing was passed, so the
	# argument can be omitted.  An explicit required check wins over this.
	if (!$is_required && ($code =~ /\b(?:if|unless)\s*\(\s*\$$param\s*\)/)) {
		$p->{optional} = 1;
		$self->_log("  CODE: $param is optional (only used when truthy)");
	}

	# Explicit required check overrides default detection
	if ($is_required) {
		$p->{optional} = 0;
		delete $p->{_default} if exists $p->{_default};
		$self->_log("  CODE: $param is required (validation check)");
	}
}

# --------------------------------------------------
# _resolve_scalar_type
#
# Purpose:    Replace the validator type 'scalar', which the harness does not
#             have, by the type the POD gives ("max => positive integer"), or
#             by string.
#
# Entry:      $spec - the parameter, modified in place.
#             $name - its name.
#             $pod  - the routine's POD.
#
# Exit:       Returns nothing.
# --------------------------------------------------
sub _resolve_scalar_type {
	my ($self, $spec, $name, $pod) = @_;

	$spec->{type} = 'string';
	return unless(($pod // '') =~ /^[ \t]*['"]?\Q$name\E['"]?\s*(?:=>|:)\s*(?:(positive|non-negative)\s+)?(integer|number|boolean)\b/m);

	$spec->{type} = $2;
	$spec->{min} //= ($1 eq 'positive') ? 1 : 0 if($1 && ($2 eq 'integer'));
	# The validator accepts any scalar, so the type is only documented
	$spec->{_source} = SOURCE_INPUT_SPEC;
	$self->_log("  POD: scalar $name is documented as $spec->{type}");
}

# --------------------------------------------------
# _apply_lookup_guard
#
# Purpose:    Take the keys of a file-level hash as the accepted values of an
#             argument that must be one of them:
#             my $level = $LEVELS{$name} or croak ...
#
# Entry:      $spec - the parameter, modified in place.
#             $name - its name.
#             $code - the routine's source, without comments.
#
# Exit:       Returns nothing.
# --------------------------------------------------
sub _apply_lookup_guard {
	my ($self, $spec, $name, $code) = @_;

	return if($spec->{memberof});
	for my $guard ($self->_guard_conditions($code)) {
		next if($guard->[1] || $guard->[2]);
		next unless($guard->[0] =~ /\A(?:exists\s*\(?\s*)?\$(\w+)\s*\{\s*\$(\w+)\s*\}\s*\)?\z/);
		my ($hash, $key) = ($1, $2);
		next unless(($key eq $name) || ($code =~ /\bmy\s+\$\Q$key\E\s*=\s*\$\w+\s*(?:->)?\s*\{\s*['"]?\Q$name\E['"]?\s*\}/));
		my $values = $self->_module_hash_keys($hash) or next;
		$spec->{memberof} = [ @{$values} ];
		$spec->{_constraint_source}{memberof} = SOURCE_VALIDATOR;
		$self->_log("  CODE: $name must be a key of %$hash");
		last;
	}
}

# --------------------------------------------------
# _guard_conditions
#
# Purpose:    List what a routine insists on: the condition of every
#             croak, die or confess ... unless condition, and of every
#             condition or croak.
#
# Entry:      $code - routine source.
#
# Exit:       A list of [ condition text, alternative, conditional ].
#             Alternative is true for a condition such as defined($a) ||
#             defined($b), which requires neither argument by itself.
#             Conditional is true for a guard inside an if or unless block.
# --------------------------------------------------
sub _guard_conditions {
	my ($self, $code) = @_;

	my $doc = $self->_ppi($code) or return ();

	my @conditions;
	for my $word (@{ $doc->find(sub {
		$_[1]->isa('PPI::Token::Word') && ($_[1]->content =~ /(?:\A|::)(?:croak|die|confess)\z/)
	}) || [] }) {
		my $condition = _postfix_condition($word, 'unless');
		# my $key = $args{key} or croak ... insists on the value assigned
		my $before = $word->sprevious_sibling();
		if(!length($condition) && $before && $before->isa('PPI::Token::Operator') && ($before->content =~ /\A(?:or|\|\|)\z/)
		   && !_is_conditional($word)) {
			while($before = $before->previous_sibling()) {
				$condition = $before->content . $condition;
			}
			$condition =~ s/\A\s*(?:my\s+)?\$\w+\s*=(?![=~])\s*//;
			$condition =~ s/\s+\z//;
			# A private name such as _db is not for a caller to give: see
			# _constructor_refuses_direct_instantiation
			next if($condition =~ /\{\s*['"]?_\w+['"]?\s*\}\z/);
		}
		next unless length($condition);
		my $parsed = $self->_ppi($condition);
		my $alternative = $parsed && $parsed->find_any(sub {
			$_[1]->isa('PPI::Token::Operator') && ($_[1]->content =~ m{\A(?:\|\||//|or)\z})
		});
		push @conditions, [ $condition, $alternative ? 1 : 0, _is_conditional($word->statement->parent) ];
	}
	return @conditions;
}

# True when a routine dies unless an expression matching the pattern holds.
sub _has_required_guard {
	my ($self, $code, $pattern) = @_;

	return (grep { !$_->[1] && ($_->[0] =~ $pattern) } $self->_guard_conditions($code)) ? 1 : 0;
}

# --------------------------------------------------
# _positional_pod_input
#
# Purpose:    Recognise a lone documented input parameter that is really the
#             first positional argument under another name.
#
# Entry:      $pod        - parameters from _analyze_pod; mutated.
#             $code_params - parameters from code analysis; mutated.
#             $code       - the subroutine body as source text.
#
# Exit:       Returns the documented name when it is treated as position 0,
#             otherwise undef.
#
# Notes:      Two or more documented names describe a hash of arguments, and
#             a body that reads an argument hash (my %args = @_, $args->{...},
#             $_[0]{...}) keeps the named style even with one name.  A body
#             that shows no positional use at all -- a wrapper forwarding @_,
#             say -- proves nothing either way, so it stays named rather than
#             guessing.
#
# Side effects: On success sets position 0, drops stray documented names and
#             replaces the code analysis with the one argument, renamed.
# --------------------------------------------------
sub _positional_pod_input {
	my ($self, $pod, $code_params, $code) = @_;

	my @documented = grep { ($pod->{$_}{_source} // '') eq SOURCE_INPUT_SPEC } keys %$pod;
	return undef unless @documented == 1;
	return undef unless $self->_argument_style($code) eq 'positional';

	my ($name) = @documented;
	$pod->{$name}{position} = 0;

	# The body names the same argument however it likes, so carry its facts
	# (a directory tested with -d, say) to the documented name.
	my @code_names = keys %$code_params;
	my $source = $code_params->{$name} ? $name
		: (@code_names == 1 ? $code_names[0] : undef);

	# Empty list, not {}: a hashref here would become a one-element list and
	# land in the hash as a "HASH(0x...)" key.
	%$code_params = $source ? ($name => $code_params->{$source}) : ();
	%$pod = ($name => $pod->{$name});
	$self->_log("  POD: single Input spec '$name' describes a positional argument");

	return $name;
}

# --------------------------------------------------
# _position_get_params_input
#
# Purpose:    Give positions to the arguments of a routine that reads them
#             with get_params('data', \@_).  Handed a reference to @_,
#             Params::Get takes f($data) and f($data, \%options), but reads
#             f(data => $data) as a list of two values.
#
# Entry:      $input - the routine's parameters; changed in place.
#             $pod   - parameters from _analyze_pod.
#             $code  - the routine's source text.
#
# Exit:       True when positions were given, which needs the arguments to be
#             that one value and at most one documented hashref of options.
#             Such a routine cannot take an argument more: Params::Get would
#             read the three as a list.
#
# Side effects: Removes the option names found in the code: they are keys of
#             the options hashref, not arguments.  One the POD lists beside
#             the hashref becomes part of its shape.
# --------------------------------------------------
sub _position_get_params_input
{
	my ($self, $input, $pod, $code) = @_;

	return unless(ref($input) eq 'HASH');
	return unless($code =~ /\bget_params\s*\(\s*(['"])(\w+)\1\s*,\s*\\\@_\s*\)/);
	my $main = $2;
	return unless($input->{$main});

	my @documented = grep { ($_ ne $main) && (($pod->{$_}{_source} // '') eq SOURCE_INPUT_SPEC) } sort keys %{$input};
	my ($holder) = grep { ($input->{$_}{type} // '') eq 'hashref' } @documented;
	if(defined($holder) && (@documented > 1)) {
		my @options = grep { $_ ne $holder } @documented;
		return if(grep { $code !~ /\$\Q$holder\E\s*->\s*\{\s*(['"]?)\Q$_\E\1\s*\}/ } @options);
		$input->{$holder}{schema} //= {
			map {
				my $spec = $input->{$_};
				$_ => { map { $_ => $spec->{$_} } grep { defined($spec->{$_}) } qw(type optional min max memberof) }
			} @options
		};
		@documented = ($holder);
	}
	return if(@documented > 1);
	if(my ($options) = @documented) {
		return unless(($input->{$options}{type} // '') eq 'hashref');
		# An option the body reads under its own name is a named argument
		return if($code =~ /\{\s*(['"]?)\Q$options\E\1\s*\}/);
		$input->{$options}{position} = 1;
		# Params::Get takes an empty options hash for the value itself
		$input->{$options}{min} //= 1;
		delete @{$input}{ grep { ($_ ne $main) && ($_ ne $options) } keys %{$input} };
	} elsif(keys(%{$input}) > 1) {
		return;
	}
	$input->{$main}{position} = 0;
	# Params::Get passes on what a lone reference to a scalar points to
	$input->{$main}{_dereferenced} = 1;
	$self->_log("  CODE: $main is positional (get_params with a reference to \@_)");

	return 1;
}

# --------------------------------------------------
# _argument_style
#
# Purpose:    Classify how a subroutine reads its arguments.
#
# Entry:      $code - the subroutine body as source text.
#
# Exit:       'named' when the body reads an argument hash, 'positional'
#             when it reads an argument by position, '' when neither shows.
#
# Notes:      $self->{...} is object state, not an argument, so it is removed
#             before looking for hash dereferences.  '' is not 'positional':
#             a wrapper that only forwards @_ proves nothing, so it keeps the
#             named style these heuristics started from.  An invocant shift
#             is not an argument.
#
# Side effects: None.
# --------------------------------------------------
sub _argument_style {
	my ($self, $code) = @_;

	return '' unless defined $code;

	my $body = $code;
	$body =~ s/\$self\s*->\s*\{[^}]*\}//g;

	return 'named' if($body =~ /\bmy\s+%\w+\s*=[^;]*\@_/s);
	return 'named' if($body =~ /\bmy\s*\(\s*[^)]*%\w+\s*\)\s*=\s*\@_/s);
	return 'named' if($body =~ /\$_\s*\[\s*\d+\s*\]\s*(?:->\s*)?\{/);
	return 'named' if($body =~ /\$\w+\s*->\s*\{/);

	return 'positional' if($body =~ /\$_\s*\[\s*\d+\s*\]/);
	return 'positional' if($body =~ /\bmy\s+\$(?!self\b|class\b)\w+\s*=\s*shift\b/);
	return 'positional' if($body =~ /\bmy\s*\((?!\s*\$(?:self|class)\s*\))[^)]*\)\s*=\s*\@_/s);

	return '';
}

# --------------------------------------------------
# _merge_parameter_analyses
#
# Purpose:    Merge parameter information from POD,
#             code, and signature analysis into a
#             single authoritative parameter hashref
#             for each parameter.
#
# Entry:      $pod - hashref of parameters from POD
#                    analysis.
#             $code - hashref of parameters from
#                     code analysis.
#             $sig  - hashref of parameters from
#                     signature analysis (optional,
#                     defaults to empty hashref).
#
# Exit:       Returns a merged hashref of parameter
#             name to spec hashref. Each spec has
#             all available information combined,
#             with POD taking highest priority,
#             code second, and signature filling
#             remaining gaps.
#
# Side effects: Logs merged parameter details to
#               stdout when verbose is set.
#
# Notes:      Position is determined by majority
#             vote across all sources, with the
#             lowest position winning ties. Optional
#             status is determined by
#             _determine_optional_status. The single
#             _source provenance marker is retained on
#             each merged parameter.
# --------------------------------------------------
# --------------------------------------------------
# _sanitize_parameter_names
#
# Purpose:    Drop keys that cannot be parameter names, and report them.
#
# Entry:      $params - hashref keyed by parameter name; modified in place.
#             $where  - the analysis stage, for the warning text.
#
# Exit:       Number of keys dropped.
#
# Notes:      A hashref used where a list of key/value pairs was meant
#             stringifies to "HASH(0x...)" and silently becomes a parameter.
#             Such a key is never a variable the routine can read, so the
#             schema would test an argument that does not exist.  Perl hash
#             keys are always strings, so the string form is what we see.
#
# Side effects: Emits a carp warning for each dropped key.
# --------------------------------------------------
sub _sanitize_parameter_names {
	my ($self, $params, $where) = @_;

	my $dropped = 0;
	for my $name (keys %$params) {
		my $invalid = ref($name) || !length($name)
			|| $name =~ /\A(?:HASH|ARRAY|SCALAR|CODE|GLOB|REF|REGEXP|Regexp|LVALUE|VSTRING|FORMAT|IO)\(0x[0-9a-fA-F]+\)\z/
			|| $name =~ /\s/;
		next unless $invalid;

		carp(__PACKAGE__ . ": ignoring parameter key '$name' from $where: not a parameter name");
		delete $params->{$name};
		$dropped++;
	}

	return $dropped;
}

sub _merge_parameter_analyses {
	my ($self, $pod, $code, $sig) = @_;

	# Belt and braces: every analysis should already be clean, but a merge is
	# the last point before these keys become schema parameters.
	$self->_sanitize_parameter_names($_, 'parameter merge')
		for grep { ref($_) eq 'HASH' } ($pod, $code, $sig);

	# A routine's POD may name a positional argument differently from the
	# variable the body assigns it to (`$value` documented, `$val` in code).
	# Calls are positional and the POD is the specification, so the code
	# analysis of that slot belongs to the documented parameter instead of
	# inventing a second argument.
	if(ref($pod) eq 'HASH' && ref($code) eq 'HASH') {
		for my $code_name (keys %$code) {
			next if exists $pod->{$code_name};
			my $pos = $code->{$code_name}{position};
			next unless defined($pos);
			my ($pod_name) = grep {
				!exists($code->{$_})
					&& defined($pod->{$_}{position})
					&& ($pod->{$_}{position} == $pos)
			} sort keys %$pod;
			next unless defined($pod_name);
			$code->{$pod_name} = delete $code->{$code_name};
			$self->_log("  MERGE: code parameter \$$code_name is the documented \$$pod_name");
		}
	}

	my %merged;

	my @constraint_keys = qw(min max memberof matches nomatch notmemberof);
	my %is_constraint = map { $_ => 1 } @constraint_keys;

	# Start with all parameters from all sources
	my %all_params = map { $_ => 1 } (keys %$pod, keys %$code, keys %$sig);

	foreach my $param (keys %all_params) {
		my $p = $merged{$param} = {};

		# Collect position from all sources
		my @positions;
		push @positions, $pod->{$param}{position} if $pod->{$param} && defined $pod->{$param}{position};
		push @positions, $sig->{$param}{position} if $sig->{$param} && defined $sig->{$param}{position};
		push @positions, $code->{$param}{position} if $code->{$param} && defined $code->{$param}{position};

		# Use the most common position, or lowest if tie
		if (@positions) {
			my %pos_count;
			$pos_count{$_}++ for @positions;
			my ($best_pos) = sort { $pos_count{$b} <=> $pos_count{$a} || $a <=> $b } keys %pos_count;
			$p->{position} = $best_pos unless(exists($p->{position}));
		}

		# POD has highest priority for type info and explicit declarations
		if ($pod->{$param}) {
			%$p = (%$p, %{$pod->{$param}});
			$p->{_source} //= SOURCE_POD;

			# Record which source each constraint came from, so a documented
			# minimum does not make a maximum enforced by the code tolerant.
			my $source = $pod->{$param}{_source} // SOURCE_POD;
			for my $key (@constraint_keys) {
				next unless exists($pod->{$param}{$key}) && defined($pod->{$param}{$key});
				$p->{_constraint_source}{$key} //= $source;
			}
		}

		# Code analysis adds concrete evidence (but doesn't override POD explicit types)
		if ($code->{$param}) {
			foreach my $key (keys %{$code->{$param}}) {
				next if $key eq '_source';
				next if $key eq 'position';
				# A formal input-spec row that names no type says the argument
				# exists and in which position, not that it has none: the
				# code's evidence still supplies the type.

				# Only override if POD didn't provide this info or it's a stronger signal
				my $from_pod = exists $pod->{$param};
				# A documented type is the specification; only a type the code
				# shows outright replaces it, not one a pattern in the body
				# was guessed to imply (qr/$pattern/ is not division).
				my $heuristic_type = (($code->{$param}{_type_confidence} // '') eq 'heuristic');
				if (!exists $p->{$key} ||
				   ($key eq 'type' && $from_pod && $p->{type} eq 'string' &&
				   $code->{$param}{$key} ne 'string' && !$heuristic_type)) {
					$p->{$key} = $code->{$param}{$key};
					$p->{_constraint_source}{$key} = SOURCE_CODE if $is_constraint{$key};
				}
			}
			$p->{_source} //= $code->{$param}{_source};
		}

		# Signature fills in remaining gaps
		if ($sig->{$param}) {
			foreach my $key (keys %{$sig->{$param}}) {
				next if $key eq '_source';
				next if $key eq 'position';
				next if defined($p->{$key});
				$p->{$key} = $sig->{$param}{$key};
				$p->{_constraint_source}{$key} = SOURCE_SIGNATURE if $is_constraint{$key};
			}
			$p->{_source} //= $sig->{$param}{_source};
		}

		# The source is the single provenance decision: validator-backed
		# parameters are type-checked, POD/input-spec parameters are
		# documentation, and code/signature/field parameters are inferred.

		# Handle optional field with better logic
		$self->_determine_optional_status($p, $pod->{$param}, $code->{$param});
	}

	# Debug logging
	if ($self->{verbose}) {
		foreach my $param (sort { ($merged{$a}{position} || 999) <=> ($merged{$b}{position} || 999) } keys %merged) {
			my $p = $merged{$param};
			$self->_log("  MERGED $param: " .
					'pos=' . (defined($p->{position}) ? $p->{position} : 'none') .
					", type=" . ($p->{type} || 'none') .
					", optional=" . (defined($p->{optional}) ? $p->{optional} : 'undef'));
		}
	}

	return \%merged;
}

# --------------------------------------------------
# _determine_optional_status
#
# Purpose:    Set the optional field on a merged
#             parameter spec based on evidence from
#             POD and code analysis, with POD taking
#             highest priority.
#
# Entry:      $merged_param - the merged parameter
#                             hashref (modified in
#                             place).
#             $pod_param    - parameter spec from
#                             POD analysis, or undef.
#             $code_param   - parameter spec from
#                             code analysis, or undef.
#
# Exit:       Returns nothing. Sets or leaves
#             $merged_param->{optional}.
#
# Side effects: None.
# --------------------------------------------------
sub _determine_optional_status {
	my ($self, $merged_param, $pod_param, $code_param) = @_;

	my $pod_optional = $pod_param ? $pod_param->{optional} : undef;
	my $code_optional = $code_param ? $code_param->{optional} : undef;

	# Explicit POD declaration wins
	if (defined $pod_optional) {
		$merged_param->{optional} = $pod_optional;
	}
	# A formal input spec follows Params::Validate::Strict, where an argument
	# is required unless the spec says otherwise.  Reading it from a hash does
	# not make it optional; a default in the code does.
	elsif($pod_param && (($pod_param->{_source} // '') eq SOURCE_INPUT_SPEC)) {
		$merged_param->{optional} = ($code_param && exists($code_param->{_default})) ? 1 : 0;
	}
	# Code validation evidence
	elsif (defined $code_optional) {
		$merged_param->{optional} = $code_optional;
	}
	# Default: if we have any info about the param, assume required
	elsif (keys %$merged_param > 0) {
		$merged_param->{optional} = 0;
	}
	# Otherwise leave undef (unknown)
}


# --------------------------------------------------
# _calculate_input_confidence
#
# Purpose:    Calculate a confidence score and level
#             for the input parameter analysis,
#             based on how much type, constraint,
#             and semantic information was inferred
#             for each parameter.
#
# Entry:      $params - hashref of merged parameter
#                       specs as produced by
#                       _merge_parameter_analyses.
#
# Exit:       Returns a hashref with keys:
#               level         - one of: none,
#                               very_low, low,
#                               medium, high
#               score         - numeric average
#                               across all params
#               factors       - arrayref of
#                               human-readable
#                               factor strings
#               per_parameter - hashref of per-
#                               parameter score
#                               and factor detail
#             Returns { level => 'none', ... } if
#             no parameters were found.
#
# Side effects: None.
# --------------------------------------------------
sub _calculate_input_confidence {
	my ($self, $params) = @_;

	my @factors;  # Track all confidence factors

	return { level => 'none', factors => ['No parameters found'] } unless keys %$params;

	my $total_score = 0;
	my $count = 0;
	my %param_details;	# Store per-parameter analysis

	foreach my $param (keys %$params) {
		my $p = $params->{$param};
		my $score = 0;
		my @param_factors;

		# Type information
		if ($p->{type}) {
			if ($p->{type} eq 'string' && ($p->{min} || $p->{max} || $p->{matches})) {
				$score += 25;
				push @param_factors, "Type: constrained string (+25)";
			} elsif ($p->{type} eq 'string') {
				$score += 10;
				push @param_factors, "Type: plain string (+10)";
			} else {
				$score += 30;
				push @param_factors, "Type: $p->{type} (+30)";
			}
		} else {
			push @param_factors, "No type information (-0)";
		}

		# Constraints
		if (defined $p->{min}) {
			$score += 15;
			push @param_factors, 'Has min constraint (+15)';
		}
		if (defined $p->{max}) {
			$score += 15;
			push @param_factors, "Has max constraint (+15)";
		}
		if (defined $p->{optional}) {
			$score += 20;
			push @param_factors, "Optional/required explicitly defined (+20)";
		}
		if ($p->{matches}) {
			$score += 20;
			push @param_factors, 'Has regex pattern constraint (+20)';
		}
		if ($p->{isa}) {
			$score += 25;
			push @param_factors, "Specific class constraint: $p->{isa} (+25)";
		}

		# Position information
		if (defined $p->{position}) {
			$score += 10;
			push @param_factors, "Position defined: $p->{position} (+10)";
		}

		# Default value
		if (exists $p->{_default}) {
			$score += 10;
			push @param_factors, "Has default value (+10)";
		}

		# Semantic information
		if ($p->{semantic}) {
			$score += 15;
			push @param_factors, "Semantic type: $p->{semantic} (+15)";
		}

		$param_details{$param} = {
			score => $score,
			factors => \@param_factors
		};

		$total_score += $score;
		$count++;
	}

	my $avg = $count ? ($total_score / $count) : 0;

	# Build summary factors
	push @factors, sprintf("Analyzed %d parameter%s", $count, $count == 1 ? '' : 's');
	push @factors, sprintf("Average confidence score: %.1f", $avg);

	# Add top contributing factors
	my @sorted_params = sort { $param_details{$b}{score} <=> $param_details{$a}{score} } keys %param_details;

	if (@sorted_params) {
		my $highest = $sorted_params[0];
		my $highest_score = $param_details{$highest}{score};
		push @factors, sprintf("Highest scoring parameter: \$$highest (score: %d)", $highest_score);

		if (@sorted_params > 1) {
			my $lowest = $sorted_params[-1];
			my $lowest_score = $param_details{$lowest}{score};
			push @factors, sprintf("Lowest scoring parameter: \$$lowest (score: %d)", $lowest_score);
		}
	}

	# Determine confidence level
	my $level;
	if ($avg >= $CONFIDENCE_HIGH_THRESHOLD) {
		$level = $LEVEL_HIGH;
		push @factors, "High confidence: comprehensive type and constraint information";
	} elsif ($avg >= $CONFIDENCE_MEDIUM_THRESHOLD) {
		$level = $LEVEL_MEDIUM;
		push @factors, "Medium confidence: some type or constraint information present";
	} elsif ($avg >= $CONFIDENCE_LOW_THRESHOLD) {
		$level = $LEVEL_LOW;
		push @factors, "Low confidence: minimal type information";
	} else {
		$level = $LEVEL_VERY_LOW;
		push @factors, "Very low confidence: little to no type information";
	}

	return {
		level => $level,
		score => $avg,
		factors => \@factors,
		per_parameter => \%param_details
	};
}

# --------------------------------------------------
# _calculate_output_confidence
#
# Purpose:    Calculate a confidence score and level
#             for the output analysis based on how
#             much return type, value, class,
#             context, and error convention
#             information was determined.
#
# Entry:      $output - the output hashref as built
#                       by _analyze_output.
#
# Exit:       Returns a hashref with keys:
#               level   - one of: none, very_low,
#                         low, medium, high
#               score   - numeric confidence score
#               factors - arrayref of factor strings
#             Returns { level => 'none', ... } if
#             output is empty.
#
# Side effects: None.
# --------------------------------------------------
sub _calculate_output_confidence {
	my ($self, $output) = @_;

	my @factors;

	return { level => 'none', factors => ['No return information found'] } unless keys %$output;

	my $score = 0;

	# Type information
	if ($output->{type}) {
		$score += 30;
		push @factors, "Return type defined: $output->{type} (+30)";
	} else {
		push @factors, 'No return type information (-0)';
	}

	# Specific value known
	if (defined $output->{value}) {
		$score += 30;
		push @factors, "Specific return value: $output->{value} (+30)";
	}

	# Class information for objects
	if ($output->{isa}) {
		$score += 30;
		push @factors, "Returns specific class: $output->{isa} (+30)";
	}

	# Context-aware returns
	if ($output->{_context_aware}) {
		$score += 20;
		push @factors, "Context-aware return (wantarray) (+20)";

		if ($output->{_list_context}) {
			push @factors, "  List context: $output->{_list_context}{type}";
		}
		if ($output->{_scalar_context}) {
			push @factors, "  Scalar context: $output->{_scalar_context}{type}";
		}
	}

	# Error handling information
	if ($output->{_error_return}) {
		$score += 15;
		push @factors, "Error return convention documented: $output->{_error_return} (+15)";
	}

	# Success/failure pattern
	if ($output->{_success_failure_pattern}) {
		$score += 10;
		push @factors, 'Success/failure pattern detected (+10)';
	}

	# Chainable methods
	if ($output->{_returns_self}) {
		$score += 15;
		push @factors, "Chainable method (fluent interface) (+15)";
	}

	# Void context
	if ($output->{_void_context}) {
		$score += 20;
		push @factors, "Void context method (no meaningful return) (+20)";
	}

	# Exception handling
	if ($output->{_error_handling} && $output->{_error_handling}{exception_handling}) {
		$score += 10;
		push @factors, 'Exception handling present (+10)';
	}

	push @factors, sprintf("Total output confidence score: %d", $score);

	# Determine confidence level
	my $level;
	if ($score >= $CONFIDENCE_HIGH_THRESHOLD) {
		$level = $LEVEL_HIGH;
		push @factors, "High confidence: detailed return type and behavior";
	} elsif ($score >= $CONFIDENCE_MEDIUM_THRESHOLD) {
		$level = $LEVEL_MEDIUM;
		push @factors, "Medium confidence: return type defined";
	} elsif ($score >= $CONFIDENCE_LOW_THRESHOLD) {
		$level = $LEVEL_LOW;
		push @factors, "Low confidence: minimal return information";
	} else {
		$level = $LEVEL_VERY_LOW;
		push @factors, 'Very low confidence: little return information';
	}

	return {
		level => $level,
		score => $score,
		factors => \@factors
	};
}

# --------------------------------------------------
# _generate_confidence_report
#
# Purpose:    Generate a human-readable text report
#             of all confidence factors for a
#             schema, for debugging and review
#             purposes.
#
# Entry:      $schema - schema hashref containing
#                       a populated _analysis key.
#
# Exit:       Returns a multi-line string report,
#             or nothing if $schema->{_analysis}
#             is absent.
#
# Side effects: None.
# --------------------------------------------------
sub _generate_confidence_report
{
	my ($self, $schema) = @_;

	return unless $schema->{_analysis};

	my $analysis = $schema->{_analysis};
	my @report;

	push @report, "Confidence Analysis for " . ($schema->{method_name} || 'method');
	push @report, '=' x 60;
	push @report, '';

	push @report, "Overall Confidence: " . uc($analysis->{overall_confidence});
	push @report, '';

	if ($analysis->{confidence_factors}{input}) {
		push @report, (
			"Input Parameters:",
			 "  Confidence Level: " . uc($analysis->{input_confidence})
		);
		foreach my $factor (@{$analysis->{confidence_factors}{input}}) {
			push @report, "  - $factor";
		}
		push @report, '';
	}

	if ($analysis->{confidence_factors}{output}) {
		push @report, 'Return Value:',
			"  Confidence Level: " . uc($analysis->{output_confidence});
		foreach my $factor (@{$analysis->{confidence_factors}{output}}) {
			push @report, "  - $factor";
		}
		push @report, '';
	}

	if ($analysis->{per_parameter_scores}) {
		push @report, 'Per-Parameter Analysis:';
		foreach my $param (sort keys %{$analysis->{per_parameter_scores}}) {
			my $details = $analysis->{per_parameter_scores}{$param};
			push @report, "  \$$param (score: $details->{score}):";
			foreach my $factor (@{$details->{factors}}) {
				push @report, "    - $factor";
			}
		}
		push @report, '';
	}

	return join("\n", @report);
}

# --------------------------------------------------
# _generate_notes
#
# Purpose:    Generate human-readable advisory notes
#             about parameters whose type or
#             optionality could not be determined,
#             to guide manual schema review.
#
# Entry:      $params - hashref of merged parameter
#                       specs.
#
# Exit:       Returns an arrayref of note strings.
#             Returns an empty arrayref if all
#             parameters have known types and
#             optionality.
#
# Side effects: None.
# --------------------------------------------------
sub _generate_notes {
	my ($self, $params) = @_;

	my @notes;

	foreach my $param (sort keys %$params) {
		my $p = $params->{$param};

		unless ($p->{type}) {
			push @notes, "$param: type unknown - please review - will set to 'string' as a default";
		}

		unless (defined $p->{optional}) {
			push @notes, "$param: optional status unknown";
			# Don't automatically set - let it be undef if we don't know
		}
	}

	return \@notes;
}

# --------------------------------------------------
# _set_defaults
#
# Purpose:    Apply default type values to any
#             parameters in a schema mode (input
#             or output) whose type was not set
#             during analysis, setting them to
#             'string' as a conservative fallback.
#
# Entry:      $schema - the schema hashref being
#                       built by _analyze_method.
#             $mode   - either 'input' or 'output'.
#
# Exit:       Returns nothing. Modifies $schema in
#             place by setting type => 'string' on
#             any parameter that lacks a type, and
#             downgrading input confidence to 'low'.
#
# Side effects: Logs type defaulting to stdout when
#               verbose is set.
#
# Notes:      Called after all analysis is complete
#             so that genuine type unknowns can be
#             distinguished from analysis gaps.
# --------------------------------------------------
sub _set_defaults {
	my ($self, $schema, $mode) = @_;

	my $params = $schema->{$mode};

	foreach my $param (keys %$params) {
		my $p = $params->{$param};

		next unless(ref($p) eq 'HASH');
		unless ($p->{type}) {
			$self->_log("  DEBUG {$mode}{$param}: Setting to 'string' as a default");
			$p->{'type'} = 'string';
			$schema->{_confidence}{$mode}->{level} = 'low';	# Setting a default means it's a guess
		}
	}
}

# --------------------------------------------------
# _analyze_relationships
#
# Purpose:    Detect inter-parameter relationships
#             in a method's source code, including
#             mutually exclusive parameters, required
#             groups, conditional requirements,
#             dependencies, and value-based
#             constraints.
#
# Entry:      $method - method hashref containing
#                       at minimum a 'body' key
#                       with the source string.
#
# Exit:       Returns an arrayref of relationship
#             hashrefs. Returns an empty arrayref
#             if no parameters or no relationships
#             are found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
#
# Notes:      Parameter names are extracted via
#             _extract_parameters_from_signature, so
#             every style it supports -- my (...) =
#             @_, shift-style (my $x = shift), direct-
#             index ($_[N]), and modern signatures --
#             is analysed for relationships, not just
#             the my (...) = @_ list-assignment form.
# --------------------------------------------------
sub _analyze_relationships {
	my ($self, $method, $input) = @_;

	my $code = $method->{body};
	my @relationships;

	# Extract all parameter names from the method, using the same
	# multi-style detection used for schema population so shift-style
	# and modern-signature methods get relationship analysis too
	my %params;
	$self->_extract_parameters_from_signature(\%params, $code);
	if(ref($input) eq 'HASH') {
		for my $name (keys %$input) {
			$params{$name} //= {};
		}
	}
	my @param_names = sort { ($params{$a}{position} // 0) <=> ($params{$b}{position} // 0) } keys %params;

	return [] unless @param_names;

	# Detect mutually exclusive parameters
	push @relationships, @{$self->_detect_mutually_exclusive($code, \@param_names)};

	# Detect required groups (OR logic)
	push @relationships, @{$self->_detect_required_groups($code, \@param_names)};

	# The POD, in prose or in an Input spec comment, can state a required
	# group ("at least one of X or Y is required") or a set of alternatives
	# ("latlng or lat+lon required").
	push @relationships, @{$self->_detect_pod_relationships($method->{pod}, \@param_names)};

	# Detect conditional requirements (IF-THEN)
	push @relationships, @{$self->_detect_conditional_requirements($code, \@param_names)};

	# Detect dependencies
	push @relationships, @{$self->_detect_dependencies($code, \@param_names)};

	# Detect value-based constraints
	push @relationships, @{$self->_detect_value_constraints($code, \@param_names)};

	# Deduplicate relationships
	my @unique = $self->_deduplicate_relationships(\@relationships);

	return \@unique;
}

# --------------------------------------------------
# _deduplicate_relationships
#
# Purpose:    Remove duplicate relationship entries
#             from the relationships list by
#             computing a canonical signature for
#             each relationship type.
#
# Entry:      $relationships - arrayref of
#                              relationship hashrefs.
#
# Exit:       Returns a deduplicated list of
#             relationship hashrefs.
#
# Side effects: None.
# --------------------------------------------------
sub _deduplicate_relationships {
	my ($self, $relationships) = @_;

	my @unique;
	my %seen;

	foreach my $rel (@$relationships) {
		# Create a signature for this relationship
		my $sig;
		if ($rel->{type} eq 'mutually_exclusive') {
			$sig = join(':', 'mutex', sort @{$rel->{params}});
		} elsif ($rel->{type} eq 'required_group') {
			$sig = join(':', 'reqgroup', sort @{$rel->{params}});
		} elsif ($rel->{type} eq 'alternatives') {
			$sig = join(':', 'alternatives', map { ref($_) eq 'ARRAY' ? join('+', @$_) : $_ } @{$rel->{params} // []});
		} elsif ($rel->{type} eq 'conditional_requirement') {
			$sig = join(':', 'condreq', $rel->{if}, $rel->{then_required});
		} elsif ($rel->{type} eq 'dependency') {
			$sig = join(':', 'dep', $rel->{param}, $rel->{requires});
		} elsif ($rel->{type} eq 'value_constraint') {
			$sig = join(':', 'valcon', $rel->{if}, $rel->{then}, $rel->{operator}, $rel->{value});
		} elsif ($rel->{type} eq 'value_conditional') {
			$sig = join(':', 'valcond', $rel->{if}, $rel->{equals}, $rel->{then_required});
		} else {
			$sig = join(':', map { "$_=" . ($rel->{$_} // '') } sort keys %$rel);
		}

		unless ($seen{$sig}++) {
			push @unique, $rel;
		}
	}

	return @unique;
}

# --------------------------------------------------
# _detect_mutually_exclusive
#
# Purpose:    Detect pairs of parameters that cannot
#             be specified together, by searching
#             for die/croak/confess patterns
#             that fire when both are truthy.
#
# Entry:      $code        - method body source string.
#             $param_names - arrayref of parameter
#                            name strings.
#
# Exit:       Returns an arrayref of relationship
#             hashrefs of type 'mutually_exclusive'.
#             Returns an empty arrayref if none found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_mutually_exclusive {
	my ($self, $code, $param_names) = @_;

	my @relationships;

	# Pattern 1: die/croak if $x && $y
	# Look for: die/croak ... if $param1 && $param2
	foreach my $param1 (@$param_names) {
		foreach my $param2 (@$param_names) {
			next if $param1 eq $param2;

			# Check various patterns
			if ($code =~ /(?:die|croak|confess)[^;]*if\s+\$$param1\s+&&\s+\$$param2\b/ ||
			    $code =~ /(?:die|croak|confess)[^;]*if\s+\$$param2\s+&&\s+\$$param1\b/) {

				# Avoid duplicates (param1,param2 vs param2,param1)
				my $found_reverse = 0;
				foreach my $rel (@relationships) {
					if ($rel->{type} eq 'mutually_exclusive' &&
					    (($rel->{params}[0] eq $param2 && $rel->{params}[1] eq $param1))) {
						$found_reverse = 1;
						last;
					}
				}

				next if $found_reverse;

				push @relationships, {
					type => 'mutually_exclusive',
					params => [$param1, $param2],
					description => "Cannot specify both $param1 and $param2"
				};

				$self->_log("  RELATIONSHIP: $param1 and $param2 are mutually exclusive");
			}

			# Pattern 2: die "Cannot specify both X and Y"
			if ($code =~ /(?:die|croak|confess)\s+['"](Cannot|Can't)[^'"]*both[^'"]*\b$param1\b[^'"]*\b$param2\b/i ||
			    $code =~ /(?:die|croak|confess)\s+['"](Cannot|Can't)[^'"]*both[^'"]*\b$param2\b[^'"]*\b$param1\b/i) {

				my $found_reverse = 0;
				foreach my $rel (@relationships) {
					if ($rel->{type} eq 'mutually_exclusive' &&
					    (($rel->{params}[0] eq $param2 && $rel->{params}[1] eq $param1))) {
						$found_reverse = 1;
						last;
					}
				}

				next if $found_reverse;

				push @relationships, {
					type => 'mutually_exclusive',
					params => [$param1, $param2],
					description => "Cannot specify both $param1 and $param2"
				};

				$self->_log("  RELATIONSHIP: $param1 and $param2 are mutually exclusive (from error message)");
			}
		}
	}

	return \@relationships;
}

# --------------------------------------------------
# _detect_required_groups
#
# Purpose:    Detect parameter groups where at least
#             one parameter must be specified (OR
#             logic), by searching for die/croak
#             patterns that fire unless any of the
#             group is truthy.
#
# Entry:      $code        - method body source string.
#             $param_names - arrayref of parameter
#                            name strings.
#
# Exit:       Returns an arrayref of relationship
#             hashrefs of type 'required_group'.
#             Returns an empty arrayref if none found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_required_groups {
	my ($self, $code, $param_names) = @_;

	my @relationships;

	# Pattern 1: die/croak unless $x || $y
	foreach my $param1 (@$param_names) {
		foreach my $param2 (@$param_names) {
			next if $param1 eq $param2;

			if ($code =~ /(?:die|croak|confess)[^;]*unless\s+\$$param1\s+\|\|\s+\$$param2\b/ ||
			    $code =~ /(?:die|croak|confess)[^;]*unless\s+\$$param2\s+\|\|\s+\$$param1\b/) {

				# Avoid duplicates
				my $found_reverse = 0;
				foreach my $rel (@relationships) {
					if ($rel->{type} eq 'required_group' &&
					    (($rel->{params}[0] eq $param2 && $rel->{params}[1] eq $param1))) {
						$found_reverse = 1;
						last;
					}
				}

				next if $found_reverse;

				push @relationships, {
					type => 'required_group',
					params => [$param1, $param2],
					logic => 'or',
					description => "Must specify either $param1 or $param2"
				};

				$self->_log("  RELATIONSHIP: Must specify either $param1 or $param2");
			}

			# Pattern 2: die "Must specify either X or Y"
			if ($code =~ /(?:die|croak|confess)\s+['"]Must\s+specify\s+either[^'"]*\b$param1\b[^'"]*\bor\b[^'"]*\b$param2\b/i ||
			    $code =~ /(?:die|croak|confess)\s+['"]Must\s+specify\s+either[^'"]*\b$param2\b[^'"]*\bor\b[^'"]*\b$param1\b/i) {

				my $found_reverse = 0;
				foreach my $rel (@relationships) {
					if ($rel->{type} eq 'required_group' &&
					    (($rel->{params}[0] eq $param2 && $rel->{params}[1] eq $param1))) {
						$found_reverse = 1;
						last;
					}
				}

				next if $found_reverse;

				push @relationships, {
					type => 'required_group',
					params => [$param1, $param2],
					logic => 'or',
					description => "Must specify either $param1 or $param2"
				};

				$self->_log("  RELATIONSHIP: Must specify either $param1 or $param2 (from error message)");
			}
		}
	}

	return \@relationships;
}

# --------------------------------------------------
# _detect_conditional_requirements
#
# Purpose:    Detect IF-THEN parameter relationships
#             where one parameter being present
#             makes another required, by searching
#             for die/croak patterns of the form
#             'die if $x && !$y'.
#
# Entry:      $code        - method body source string.
#             $param_names - arrayref of parameter
#                            name strings.
#
# Exit:       Returns an arrayref of relationship
#             hashrefs of type
#             'conditional_requirement'.
#             Returns an empty arrayref if none found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_conditional_requirements {
	my ($self, $code, $param_names) = @_;

	my @relationships;

	foreach my $param1 (@$param_names) {
		foreach my $param2 (@$param_names) {
			next if $param1 eq $param2;

			# Pattern 1: die if $x && !$y  (if x then y required)
			if ($code =~ /(?:die|croak|confess)[^;]*if\s+\$$param1\s+&&\s+!\$$param2\b/) {
				push @relationships, {
					type => 'conditional_requirement',
					if => $param1,
					then_required => $param2,
					description => "When $param1 is specified, $param2 is required"
				};

				$self->_log("  RELATIONSHIP: $param1 requires $param2");
			}

			# Pattern 2: die if $x && !defined($y)
			if ($code =~ /(?:die|croak|confess)[^;]*if\s+\$$param1\s+&&\s+!defined\s*\(\s*\$$param2\s*\)/) {
				push @relationships, {
					type => 'conditional_requirement',
					if => $param1,
					then_required => $param2,
					description => "When $param1 is specified, $param2 is required"
				};

				$self->_log("  RELATIONSHIP: $param1 requires $param2 (defined check)");
			}

			# Pattern 3: Error message "X requires Y"
			if ($code =~ /(?:die|croak|confess)\s+['"](?:[^'"]*\s)?$param1\b[^'"]*requires[^'"]*\b$param2\b/i) {
				push @relationships, {
					type => 'conditional_requirement',
					if => $param1,
					then_required => $param2,
					description => "When $param1 is specified, $param2 is required"
				};

				$self->_log("  RELATIONSHIP: $param1 requires $param2 (from error message)");
			}
		}
	}

	return \@relationships;
}

# --------------------------------------------------
# _detect_dependencies
#
# Purpose:    Detect simple parameter dependencies
#             where one parameter requires another
#             to also be present, by combining
#             error message pattern matching with
#             code condition matching.
#
# Entry:      $code        - method body source string.
#             $param_names - arrayref of parameter
#                            name strings.
#
# Exit:       Returns an arrayref of relationship
#             hashrefs of type 'dependency'.
#             Returns an empty arrayref if none found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_dependencies {
	my ($self, $code, $param_names) = @_;

	my @relationships;

	foreach my $param1 (@$param_names) {
		foreach my $param2 (@$param_names) {
			next if $param1 eq $param2;

			# Pattern 1: Error message mentions "X requires Y" AND code checks $x && !$y
			# Split into two checks to be more flexible
			if (($code =~ /(?:die|croak|confess)\s+['"](?:[^'"]*\s)?$param1\b[^'"]*requires[^'"]*\b$param2\b/i) &&
			    ($code =~ /if\s+\$$param1\s+&&\s+!\$$param2\b/)) {

				push @relationships, {
					type => 'dependency',
					param => $param1,
					requires => $param2,
					description => "$param1 requires $param2 to be specified"
				};

				$self->_log("  RELATIONSHIP: $param1 depends on $param2");
			}
		}
	}

	return \@relationships;
}

# --------------------------------------------------
# _detect_value_constraints
#
# Purpose:    Detect value-based constraints between
#             parameters, such as 'if $ssl then
#             $port must equal 443' or 'if $mode
#             eq secure then $key is required'.
#
# Entry:      $code        - method body source string.
#             $param_names - arrayref of parameter
#                            name strings.
#
# Exit:       Returns an arrayref of relationship
#             hashrefs of type 'value_constraint'
#             or 'value_conditional'.
#             Returns an empty arrayref if none found.
#
# Side effects: Logs detections to stdout when
#               verbose is set.
# --------------------------------------------------
sub _detect_value_constraints {
	my ($self, $code, $param_names) = @_;

	my @relationships;

	foreach my $param1 (@$param_names) {
		foreach my $param2 (@$param_names) {
			next if $param1 eq $param2;

			# Pattern 1: die if $x && $y != value
			if ($code =~ /(?:die|croak|confess)[^;]*if\s+\$$param1\s+&&\s+\$$param2\s*!=\s*(\d+)/) {
				my $value = $1;
				push @relationships, {
					type => 'value_constraint',
					if => $param1,
					then => $param2,
					operator => '==',
					value => $value,
					description => "When $param1 is specified, $param2 must equal $value"
				};

				$self->_log("  RELATIONSHIP: $param1 requires $param2 == $value");
			}

			# Pattern 2: die if $x && $y < value
			if ($code =~ /(?:die|croak|confess)[^;]*if\s+\$$param1\s+&&\s+\$$param2\s*<\s*(\d+)/) {
				my $value = $1;
				push @relationships, {
					type => 'value_constraint',
					if => $param1,
					then => $param2,
					operator => '>=',
					value => $value,
					description => "When $param1 is specified, $param2 must be >= $value"
				};

				$self->_log("  RELATIONSHIP: $param1 requires $param2 >= $value");
			}

			# Pattern 3: die if $x eq 'value' && !$y
			if ($code =~ /(?:die|croak|confess)[^;]*if\s+\$$param1\s+eq\s+['"]([^'"]+)['"]\s+&&\s+!\$$param2\b/) {
				my $value = $1;
				push @relationships, {
					type => 'value_conditional',
					if => $param1,
					equals => $value,
					then_required => $param2,
					description => "When $param1 equals '$value', $param2 is required"
				};

				$self->_log("  RELATIONSHIP: $param1='$value' requires $param2");
			}
		}
	}

	return \@relationships;
}

# Write a single method schema to a YAML file in output_dir.
#
# Entry:      $method_name is a non-empty string; $schema is a hashref.
# Exit:       YAML file written to output_dir/$method_name.yml.
# Side effects: Creates output_dir if it does not exist.
# Notes:      Croaks if output_dir was not set in new().

sub _write_schema {
	my ($self, $method_name, $schema) = @_;

	# output_dir is required here — croak early with a clear message
	# rather than letting make_path fail with a cryptic error
	croak(__PACKAGE__, ': output_dir must be provided to new() when writing schema files') unless defined $self->{output_dir};

	make_path($self->{output_dir}) unless -d $self->{output_dir};

	my $filename = "$self->{output_dir}/${method_name}.yml";

	local $YAML::XS::QuoteNumericStrings = 0;

	# Extract package name for module field
	my $package_name = '';
	if ($self->{_document}) {
		my $package_stmt = $self->{_document}->find_first('PPI::Statement::Package');
		$package_name = $package_stmt ? $package_stmt->namespace : '';
		$self->{_package_name} //= $package_name;
	}

	# Clean up schema for output - use the format expected by App::Test::Generator::Template
	my $output = {
		function => $method_name,
		module => $package_name,
		config => {
			close_stdin => 1,
			dedup => 1,
			test_nuls => 0,
			test_undef => 0,
			test_empty => 1,
			test_non_ascii => 0,
			test_security => 0
		}
	};

	# A file the POD documents the routine creating or writing is the
	# requested result, not a leftover, so turn that destructive check off.
	if($schema->{_analysis}{side_effects}{writes_file}) {
		$output->{config}{check_files} = 0;
	}
	# A routine that returns a database handle keeps a descriptor open by
	# design; the harness is told not to call that a leak.
	if($schema->{_analysis}{side_effects}{keeps_fd}) {
		$output->{config}{check_fds} = 0;
	}

	# Such a routine rejects a surplus argument
	if($schema->{_fixed_arity}) {
		$output->{config}{test_extra_argument} = 0;
	}

	# The routine has a precondition no generated value can meet, so there is
	# nothing meaningful to fuzz; the harness and all-fuzz report it skipped.
	$output->{skip} = $schema->{skip} if($schema->{skip});

	# A class method is called as Module->routine(...), not Module::routine(...).
	$output->{invocant} = $schema->{invocant} if($schema->{invocant});

	# Process input parameters with advanced type handling
	if($schema->{'input'}) {
		if(scalar(keys %{$schema->{'input'}})) {
			$output->{'input'} = {};

			foreach my $param_name (sort keys %{$schema->{'input'}}) {
				my $param = $schema->{'input'}{$param_name};
				if($param->{name}) {
					my $name = delete $param->{name};
					if($name ne $param_name) {
						# Sanity check
						croak("BUG: Parameter name - expected $param_name, got $name");
					}
				}
				my $cleaned_param = $self->_serialize_parameter_for_yaml($param);
				$output->{'input'}{$param_name} = $cleaned_param;
			}

			# If some params have positions and others neither a position nor
			# named: 1, treat the whole input as a named (hash) API and strip
			# all positions.  Such mixed state arises when a named-API method
			# also happens to have a Params::Get positional-key call alongside
			# =head4 Input named-block params that carry no position.  A param
			# marked named: 1 is deliberate: it is an option after the
			# positional arguments, and the two kinds are fuzzed together.
			my @with_pos    = grep { defined $output->{input}{$_}{position} } sort keys %{$output->{input}};
			my @without_pos = grep { !defined $output->{input}{$_}{position} } sort keys %{$output->{input}};
			if (@with_pos && grep { !$output->{input}{$_}{named} } @without_pos) {
				delete $output->{input}{$_}{position} for @with_pos;
			}
		} else {
			delete $output->{input};
		}
	}

	# Process output
	if($schema->{'output'} && (scalar(keys %{$schema->{'output'}}))) {
		if((ref($schema->{output}{_error_handling}) eq 'HASH') && (scalar(keys %{$schema->{output}{_error_handling}}) == 0)) {
			delete $schema->{output}{_error_handling};
		}
		# value/alt_value are inference metadata; Return::Set does not recognise them as validation rules
		my %out_spec = %{$schema->{'output'}};
		delete @out_spec{qw(value alt_value)};
		$output->{'output'} = \%out_spec;
	}

	if($schema->{'output'}{'type'} && ($schema->{'output'}{'type'} eq 'scalar')) {
		$schema->{'output'}{'type'} = 'string';
		$schema->{_confidence}{output}->{level} = 'low';	# A guess
	}

	# Add 'new' field if object instantiation is needed
	if ($schema->{new}) {
		if(ref($schema->{new}) || ($schema->{new} eq $package_name)) {
			$output->{new} = $schema->{new} eq $package_name ? undef : $schema->{'new'};
		} elsif(my $inherit = $self->_check_inheritance_for_constructor($package_name, '')) {
			my %parents;
			$parents{$inherit->{parent_class}} = 1 if($inherit->{parent_class});
			$parents{$_} = 1 for @{$inherit->{parent_statements} // []};
			$parents{$_} = 1 for @{$inherit->{isa_array} // []};
			if($parents{$schema->{new}}) {
				$output->{new} = undef;
				$self->_log("  NEW: $schema->{new} is a parent constructor of $package_name; using new: ~");
			} else {
				$self->_log("  NEW: Don't use $schema->{new} for object insantiation");
				delete $schema->{new};
				delete $output->{new};
			}
		} else {
			$self->_log("  NEW: Don't use $schema->{new} for object insantiation");
			delete $schema->{new};
			delete $output->{new};
		}
	}

	if(!defined($schema->{_confidence}{input}->{level})) {
		$schema->{_confidence}{input} = $self->_calculate_input_confidence($schema->{input});
	}
	if(!defined($schema->{_confidence}{output}->{level})) {
		$schema->{_confidence}{output} = $self->_calculate_output_confidence($schema->{output});
	}

	# Add relationships if detected
	if ($schema->{relationships} && @{$schema->{relationships}}) {
		$output->{relationships} = $schema->{relationships};
	}

	if($schema->{accessor} && scalar(keys %{$schema->{accessor}})) {
		$output->{accessor} = $schema->{accessor};
	}

	open my $fh, '>', $filename;
	{
		no autodie qw(close);
		print {$fh} YAML::XS::Dump($output), $self->_generate_schema_comments($schema, $method_name)
			or croak "Can't write '$filename': '$!'";
		close $fh or croak "Can't write '$filename': '$!'";
	}

	my $rel_info = $schema->{relationships} ?
		' [' . scalar(@{$schema->{relationships}}) . ' relationships]' : '';
	$self->_log("  Wrote: $filename (input confidence: $schema->{_confidence}{input}->{level})" .
				($schema->{new} ? " [requires: $schema->{new}]" : '') . $rel_info);
}

# --------------------------------------------------
# _generate_schema_comments
#
# Purpose:    Generate the YAML comment block
#             appended to the end of each written
#             schema file, containing provenance,
#             confidence levels, parameter type
#             notes, relationship summaries, and
#             warnings about types requiring
#             special test setup.
#
# Entry:      $schema      - the schema hashref as
#                            built by _analyze_method.
#             $method_name - the method name string,
#                            used in the fuzz
#                            command hint.
#
# Exit:       Returns a string of YAML comment lines
#             beginning with a blank line and ending
#             with a trailing newline.
#
# Side effects: None.
# --------------------------------------------------
sub _generate_schema_comments {
	my ($self, $schema, $method_name) = @_;

	my @comments;

	push @comments, '';
	push @comments, '# Generated by ' . ref($self);
	push @comments, "# Run: fuzz-harness-generator -r $self->{output_dir}/${method_name}.yml";
	push @comments, '#';
	push @comments, "# Input confidence: $schema->{_confidence}{input}->{level}";
	push @comments, "# Output confidence: $schema->{_confidence}{output}->{level}";

	# Add notes about parameters
	if ($schema->{input}) {
		my @param_notes;
		foreach my $param_name (sort keys %{$schema->{input}}) {
			my $p = $schema->{input}{$param_name};

			if ($p->{semantic}) {
				push @param_notes, "$param_name: $p->{semantic}";
			}

			if ($p->{enum}) {
				push @param_notes, "$param_name: enum with " . scalar(@{$p->{enum}}) . " values";
			}

			if ($p->{isa}) {
				push @param_notes, "$param_name: requires $p->{isa} object";
			}
		}

		if (@param_notes) {
			push @comments, '#';
			push @comments, '# Parameter types detected:';
			foreach my $note (sort @param_notes) {
				push @comments, "#   - $note";
			}
		}
	}

	# Add relationship notes, sorted so their order does not depend on
	# detection order.
	if ($schema->{relationships} && @{$schema->{relationships}}) {
		push @comments, (
			'#',
			'# Parameter relationships detected:'
		);
		my @relationship_notes = map {
			$_->{description} || _format_relationship($_)
		} @{$schema->{relationships}};
		foreach my $desc (sort @relationship_notes) {
			push @comments, "#   - $desc";
		}
	}

	# Add general notes
	if ($schema->{_notes} && scalar(@{$schema->{_notes}})) {
		push @comments, '#';
		push @comments, '# Notes:';
		foreach my $note (sort @{$schema->{_notes}}) {
			push @comments, "#   - $note";
		}
	}

	if($schema->{_analysis}) {
		push @comments, (
			'#',
			'# Analysis:',
			'# TODO:',
		);
		# confidence_factors:
		#   input:
		#   - No parameters found
		#   output:
		#   - 'Return type defined: object (+30)'
		#   - 'Total output confidence score: 30'
		#   - 'Medium confidence: return type defined'
		#   input_confidence: none
		#   output_confidence: medium
		#   overall_confidence: none
	}

	# Add warnings for complex types
	my @warnings;
	if ($schema->{input}) {
		foreach my $param_name (sort keys %{$schema->{input}}) {
			my $p = $schema->{input}{$param_name};

			if ($p->{type} && $p->{type} eq 'coderef') {
				push @warnings, "Parameter '$param_name' is a coderef - you'll need to provide a sub {} in tests";
			}

			if ($p->{semantic} && $p->{semantic} eq 'filehandle') {
				push @warnings, "Parameter '$param_name' is a filehandle - consider using IO::String or mock";
			}

			if ($p->{isa} && $p->{isa} =~ /DateTime/) {
				push @warnings, "Parameter '$param_name' requires DateTime - ensure DateTime is loaded";
			}
		}
	}

	if (@warnings) {
		push @comments, '#';
		push @comments, '# WARNINGS - Manual test setup may be required:';
		foreach my $warning (sort @warnings) {
			push @comments, "#   ! $warning";
		}
	}

	push @comments, '';

	return join("\n", @comments);
}

# --------------------------------------------------
# _serialize_parameter_for_yaml
#
# Purpose:    Convert a parameter spec hashref into
#             a cleaned, YAML-serialisable form
#             suitable for App::Test::Generator
#             consumption, handling semantic type
#             mappings, enum values, and object
#             class annotations.
#
# Entry:      $param - parameter spec hashref as
#                      produced by the merge and
#                      analysis pipeline.
#
# Exit:       Returns a new hashref containing only
#             the fields App::Test::Generator
#             understands, with internal _ keys
#             and semantic keys removed or converted.
#
# Side effects: None.
#
# Notes:      Semantic types are mapped to
#             appropriate base types with additional
#             constraint and note fields.
#             The original $param hashref is not
#             modified.
# --------------------------------------------------
sub _serialize_parameter_for_yaml {
	my ($self, $param) = @_;

	my %cleaned;

	# Copy basic fields that App::Test::Generator expects
	foreach my $field (qw(type position named optional min max sample_max matches default _not_empty)) {
		$cleaned{$field} = $param->{$field} if defined $param->{$field};
	}

	# Provenance drives the harness's tolerance and type-check decisions.
	$cleaned{_source} = $param->{_source} if defined($param->{_source}) && length($param->{_source});

	# Per-constraint provenance: a documented minimum and a code-enforced
	# maximum on the same field are separate decisions.
	if(ref($param->{_constraint_source}) eq 'HASH') {
		my %provenance;
		foreach my $key (qw(min max memberof matches nomatch notmemberof)) {
			my $source = $param->{_constraint_source}{$key};
			$provenance{$key} = $source if defined($source) && length($source);
		}
		$cleaned{_constraint_source} = \%provenance if keys %provenance;
	}

	# Handle advanced type mappings
	if(my $semantic = $param->{semantic}) {
		if ($semantic eq 'datetime_object') {
			# DateTime objects: test generator needs to know how to create them
			$cleaned{type} = 'object';
			$cleaned{isa} = $param->{isa} || 'DateTime';
			$cleaned{_note} = 'Requires DateTime object';
		} elsif ($semantic eq 'timepiece_object') {
			$cleaned{type} = 'object';
			$cleaned{isa} = $param->{isa} || 'Time::Piece';
			$cleaned{_note} = 'Requires Time::Piece object';
		} elsif ($semantic eq 'date_string') {
			# Date strings: provide regex pattern
			$cleaned{type} = 'string';
			$cleaned{matches} ||= '/^\d{4}-\d{2}-\d{2}$/';
			$cleaned{_example} = '2024-12-12';
		} elsif ($semantic eq 'bytes') {
			# A byte string is not text: the harness passes bytes and makes no
			# wide-character (BOM) probe, which a byte-oriented write rejects.
			$cleaned{semantic} = 'bytes';
			$cleaned{type} //= 'string';
		} elsif ($semantic eq 'iso8601_string') {
			$cleaned{type} = 'string';
			$cleaned{matches} ||= '/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z?$/';
			$cleaned{_example} = '2024-12-12T10:30:00Z';
		} elsif ($semantic eq 'unix_timestamp') {
			$cleaned{type} = 'integer';
			$cleaned{min} ||= 0;
			$cleaned{max} ||= $INT32_MAX;	# 32-bit max
			$cleaned{_note} = 'UNIX timestamp';
		} elsif ($semantic eq 'datetime_parseable') {
			$cleaned{type} = 'string';
			$cleaned{_note} = 'Must be parseable as datetime';
		} elsif ($semantic eq 'filehandle') {
			# File handles: special handling needed
			$cleaned{type} = 'object';
			$cleaned{isa} = $param->{isa} || 'IO::Handle';
			$cleaned{_note} = 'File handle - may need mock in tests';
		} elsif ($semantic eq 'filepath') {
			# File paths: string with path pattern
			$cleaned{type} = 'string';
			$cleaned{matches} ||= '/^[\\w\\/.\\-_]+$/';
			$cleaned{_note} = 'File path';
		} elsif ($semantic eq 'existing_file') {
			# The routine only tests that the file exists.  Any existing
			# file satisfies that, so keep the semantic for the harness to
			# supply a temporary file instead of guessing at a path.
			$cleaned{type} = 'string';
			$cleaned{semantic} = 'existing_file';
			$cleaned{_note} = 'Existing file';
		} elsif ($semantic eq 'directory') {
			# The value must name an existing directory.  No pattern can
			# express that and any generated path would fail the -d test,
			# so keep the semantic for the harness to act on instead of
			# guessing at the spelling.
			$cleaned{type} = 'string';
			$cleaned{semantic} = 'directory';
			$cleaned{_note} = 'Existing directory';
		} elsif ($semantic eq 'callback') {
			# Coderefs: mark as special type
			$cleaned{type} = 'coderef';
			$cleaned{_note} = 'CODE reference - provide sub { } in tests';
		} elsif ($semantic eq 'enum') {
			# Enum: keep as string but add valid values.
			# If the formal input spec explicitly declared a different type, honour
			# it — the enum values from code analysis are regex-internal alternates
			# (e.g. numeric format variants) that are meaningless as string choices.
			if (($param->{_source} // '') eq SOURCE_INPUT_SPEC && defined $param->{type} && $param->{type} ne 'string') {
				# Formal spec wins; suppress spurious regex-derived enum.
				delete $cleaned{enum};
			} else {
				$cleaned{type} = 'string';
				if ($param->{enum} && ref($param->{enum}) eq 'ARRAY') {
					$cleaned{enum} = $param->{enum};
					$cleaned{_note} = 'Must be one of: ' . join(', ', @{$param->{enum}});
				}
			}
		}
	}

	# The harness injected this value itself (a stub's advertised column), so
	# it is a fixture rather than a documented domain: no outside value is
	# expected to be an error.
	$cleaned{_fixture} = 1 if($param->{_fixture});
	for my $key (qw(_omit _dereferenced _may_refuse_empty)) {
		$cleaned{$key} = 1 if($param->{$key});
	}

	# The element shape of an arrayref of hashrefs, read from the POD's nested
	# key block: a YAML scalar cannot describe it.
	if(ref($param->{schema}) eq 'HASH') {
		$cleaned{schema} = $param->{schema};
	}

	# Handle memberof even if not marked with semantic.
	# enum and memberof are mutually exclusive — only set memberof when enum
	# is not already being output (avoids the "has both" validation error).
	# Also suppress when the formal input spec declared a non-string type —
	# the enum values are regex-internal alternates, not valid string members.
	my $formal_non_string = (($param->{_source} // '') eq SOURCE_INPUT_SPEC) && defined $param->{type} && $param->{type} ne 'string';
	if($param->{enum} && ref($param->{enum}) eq 'ARRAY' && !$cleaned{enum} && !$formal_non_string) {
		$cleaned{memberof} = $param->{enum};
	}
	if($param->{memberof} && ref($param->{memberof}) eq 'ARRAY') {
		$cleaned{memberof} = $param->{memberof};
	}

	# Handle object class
	if ($param->{isa} && !$cleaned{isa}) {
		$cleaned{isa} = $param->{isa};
	}
	if ($param->{can} && !$cleaned{can}) {
		$cleaned{can} = $param->{can};
	}

	# Add format hints where available
	if ($param->{format}) {
		$cleaned{_format} = $param->{format};
	}

	# Patterns harvested from source or POD arrive as slash-delimited
	# literals ('/^abc$/').  Consumers compile what they are given with
	# qr//, which would take the delimiters to be part of the pattern, so
	# store the pattern body.  It stays a plain string: a compiled Regexp
	# is written to YAML as a !!perl/regexp object that a YAML consumer
	# cannot read back, and the schema is a data file.
	if(defined(my $pattern = $cleaned{matches})) {
		if((reftype($pattern) // '') eq 'REGEXP') {
			# Some extraction paths hand over a compiled pattern, possibly a
			# blessed subclass (e.g. a regexp from a Safe compartment).
			my ($body) = re::regexp_pattern($pattern);
			$cleaned{matches} = $body if defined($body);
		} elsif(!ref($pattern)) {
			(my $body = $pattern) =~ s{^/(.+)/$}{$1}s;
			local $@;
			if(!defined(eval { qr/$body/ })) {
				$self->_log("  invalid matches pattern '$pattern': $@");
			} else {
				$cleaned{matches} = $body;
			}
		}
	}

	# A stand-in for an arrayref of live objects: the harness has to build
	# one, and a YAML scalar cannot describe it.
	if(ref($param->{_stub_elements}) eq 'HASH') {
		$cleaned{_stub_elements} = $param->{_stub_elements};
	}
	if(ref($param->{_stub}) eq 'HASH') {
		$cleaned{_stub} = $param->{_stub};
	}

	# Remove internal fields.  The directory and existing-file semantics are
	# kept: the harness needs them to supply a path that exists.
	delete $cleaned{semantic}
		unless(($cleaned{semantic} // '') =~ /^(?:directory|existing_file|bytes)$/);

	return \%cleaned;
}

# --------------------------------------------------
# _code_documents_class_invocant
#
# Purpose:    Tell whether the code unpacks a conventional class
#             invocant ($class, $pkg, $proto or $klass) first.
# Entry:      $code - the routine body.
# Exit:       1 or 0.
# --------------------------------------------------
sub _code_documents_class_invocant {
	my ($self, $code) = @_;

	my $ops = $self->_argument_unpacking($code);
	return 0 unless($ops && @$ops);
	my $first = $ops->[0];
	return 0 unless(($first->{style} // '') eq 'list' || ($first->{style} // '') eq 'shift');
	my $name = $first->{names}[0] // '';
	return $name =~ /\A\$(?:class|pkg|proto|klass)\z/ ? 1 : 0;
}

# --------------------------------------------------
# _detect_pod_relationships
#
# Purpose:    Read required groups ("at least one of X or Y is
#             required") and alternatives ("X or Y+Z required")
#             stated anywhere in the routine's POD, including
#             comments in a formal Input spec.
# Entry:      $pod - the routine's POD.
#             $param_names - arrayref of the routine's parameters.
# Exit:       Arrayref of relationship hashrefs; only names that are
#             parameters are accepted.
# --------------------------------------------------
sub _detect_pod_relationships {
	my ($self, $pod, $param_names) = @_;

	return [] unless(defined($pod) && length($pod));
	my %is_param = map { $_ => 1 } @$param_names;
	my @relationships;

	my $name = qr/(?:C<)?\$?(\w+)(?:>)?/;

	while($pod =~ /\bat\s+least\s+one\s+of\s+$name\s+or\s+$name\s+(?:is\s+)?required\b/gi) {
		my ($first, $second) = ($1, $2);
		next unless($is_param{$first} && $is_param{$second});
		push @relationships, {
			type => 'required_group',
			params => [$first, $second],
			logic => 'or',
			description => "Must specify either $first or $second",
		};
		$self->_log("  RELATIONSHIP: at least one of $first or $second required (POD)");
	}

	while($pod =~ /(?<![\w<])$name\s+or\s+$name\s*\+\s*$name\s+(?:is\s+)?required\b/gi) {
		my ($one, $left, $right) = ($1, $2, $3);
		next unless($is_param{$one} && $is_param{$left} && $is_param{$right});
		push @relationships, {
			type => 'alternatives',
			params => [ [$one], [$left, $right] ],
			description => "Either $one or both $left and $right is required",
		};
		$self->_log("  RELATIONSHIP: either $one or $left+$right required (POD)");
	}

	return \@relationships;
}

# --------------------------------------------------
# _format_relationship
#
# Purpose:    Format a relationship hashref as a
#             short human-readable description
#             string for use in YAML comments.
#
# Entry:      $rel - relationship hashref as
#                    produced by the relationship
#                    detection methods.
#
# Exit:       Returns a description string.
#             Returns 'Unknown relationship' for
#             unrecognised types.
#
# Side effects: None.
# --------------------------------------------------
sub _format_relationship {
	my $rel = $_[0];

	if ($rel->{type} eq 'mutually_exclusive') {
		return 'Mutually exclusive: ' . join(', ', @{$rel->{params}});
	} elsif ($rel->{type} eq 'required_group') {
		return "Required group (OR): " . join(', ', @{$rel->{params}});
	} elsif ($rel->{type} eq 'alternatives') {
		return 'Alternatives: ' . join(' or ', map { join('+', @$_) } @{$rel->{params} // []});
	} elsif ($rel->{type} eq 'conditional_requirement') {
		return "If $rel->{if} then $rel->{then_required} required";
	} elsif ($rel->{type} eq 'dependency') {
		return "$rel->{param} depends on $rel->{requires}";
	} elsif ($rel->{type} eq 'value_constraint') {
		return "If $rel->{if} then $rel->{then} $rel->{operator} $rel->{value}";
	} elsif ($rel->{type} eq 'value_conditional') {
		return "If $rel->{if}='$rel->{equals}' then $rel->{then_required} required";
	}
	return 'Unknown relationship';
}

# --------------------------------------------------
# _needs_object_instantiation
#
# Purpose:    Determine whether a method requires
# --------------------------------------------------
# _ctor_representative_args
#
# Purpose:    Given a new() method schema, return a
#             hashref of representative values for its
#             required parameters, suitable for use as
#             the new: key in an instance-method schema.
#             Returns {} for a no-arg constructor.
#             Returns undef when any required param is
#             of a type that cannot be represented as a
#             plain YAML scalar (e.g. coderef, object).
#
# Entry:      $ctor_schema - schema hashref for new().
#
# Exit:       Hashref of {param => value} or undef.
# --------------------------------------------------

# A parameter whose value the routine reads from disk is a precondition, not an
# argument the harness can make up.  Two cases are distinguishable:
#
#   * the routine only tests that the file exists (`-e`/`-f`) and keeps the
#     path, as a constructor validating its argument does.  Any existing file
#     will do, so the parameter is marked semantic => 'existing_file' and the
#     harness supplies a real temporary file.
#   * the routine parses or slurps the file's contents.  No synthesized or
#     empty fixture can satisfy that, so the routine is reported as skipped
#     rather than failed on a call it could never make correctly.
# A method that computes a path, tests that it exists and reads it, or dies
# when it cannot open it, has a precondition no generated value can meet.
sub _requires_computed_file {
	my ($body) = @_;

	return 0 unless(defined($body) && length($body));
	return 1 if(($body =~ /-[efr]\s+\$(\w+)/)
		&& ($body =~ /\b(?:die|croak|confess)\b[^;\n]*\bCan't open\b/i));

	if($body =~ /\bmy\s+\$(\w+)\s*=\s*\$self\s*->\s*\w+\s*\(/) {
		my $path = quotemeta($1);
		return 1 if(($body =~ /-[efr]\s+\$$path\b/)
			&& ($body =~ /\b(?:read_file|_read_file|slurp_file|open)\s*\(?\s*\$$path\b/));
	}

	return 0;
}

sub _requires_input_file
{
	my ($body, $input) = @_;

	return undef unless(ref($input) eq 'HASH');
	return undef unless(defined($body) && length($body));

	foreach my $param (sort keys %{$input}) {
		my $p = quotemeta($param);

		# The value is often copied out of %args under another name first.
		my @names = ($p);
		while($body =~ /\bmy\s+\$(\w+)\s*=\s*\$args(?:\s*->\s*|\s*)\{\s*['"]?$p['"]?\s*\}\s*;/g) {
			push @names, quotemeta($1) if($1 ne $param);
		}
		for(1..3) {
			my $v = '(?:' . join('|', @names) . ')';
			my @added;
			while($body =~ /(?:\bmy\s+)?\$(\w+)\s*=\s*\$$v\b/g) {
				my $name = quotemeta($1);
				next if(grep { $_ eq $name } @names);
				push @added, $name;
			}
			last unless(@added);
			push @names, @added;
		}
		my $v = '(?:' . join('|', @names) . ')';

		# A file whose contents are read, not merely tested for existence,
		# given by itself or as one of a list.
		my @files = ($v);
		while($body =~ /\bfor(?:each)?\s+my\s+\$(\w+)\s*\(\s*\@\{?\s*\$$v\b/g) {
			push @files, quotemeta($1);
		}
		my $file = '(?:' . join('|', @files) . ')';
		return 'needs an existing input file whose contents it parses'
			if($body =~ /\b(?:PPI::Document->new|_ppi_document|_load_schema|_slurp|_read_file|read_file|slurp_file|LoadFile)\s*\(\s*\$$file\b/
			   || $body =~ /\bopen\b\s*\(?[^;]*['"]<[^;]*\$$v\b/
			   || grep { /\bO_(?:RDONLY|RDWR)\b/ && !/\bO_CREAT\b/ } $body =~ /\bsysopen\b\s*\(?([^;]*\$$v\b[^;]*)/g);

		my $tests_existence = ($body =~ /-[ef]\s+\$args\{\s*['"]?$p['"]?\s*\}/)
			|| ($body =~ /-[ef]\s+\$$v\b/)
			|| ($body =~ /-[ef]\s+\$self->\{\s*['"]?$p['"]?\s*\}/);
		# Object::Configure reads the file its caller's config_file names and
		# croaks when it is missing; that test is not in this body to be seen.
		$tests_existence ||= ($param eq 'config_file')
			&& ($body =~ /\bObject::Configure::configure\s*\(/);
		next unless($tests_existence);

		my $spec = $input->{$param};
		$spec->{semantic} = 'existing_file' if(ref($spec) eq 'HASH');
	}

	return undef;
}

# The part of a formal-spec entry that describes the entry itself, without
# any nested { ... } such as a properties map.  The named and positional
# parsers capture up to the first closing brace, so an unbalanced trailing
# nested opening is dropped as well.  Quotes around a key ('type' => ...) mean
# nothing, so they are removed for the patterns that read the result.
sub _own_spec_text
{
	my $spec = $_[0] // '';

	1 while($spec =~ s/\{[^{}]*\}//g);
	$spec =~ s/\{.*\z//s;
	$spec =~ s/(['"])(\w+)\1(?=\s*=>)/$2/g;

	return $spec;
}

# The optional flag a formal-spec entry gives its own parameter: 0 or 1, or
# undef when it says nothing.  An explicit optional wins over required.
sub _spec_optionality
{
	my $own = _own_spec_text($_[0]);

	return $1 + 0 if($own =~ /\boptional\s*=>\s*(0|1)/i);
	return 1 - $1 if($own =~ /\brequired\s*=>\s*(0|1)/i);
	# optional => sub { ... } depends on the call, and Params::Validate::Strict
	# treats a nullable argument as optional
	return 1 if($own =~ /\boptional\s*=>|\bnullable\s*=>\s*1/i);
	return undef;
}

# The name => { ... } entries at brace depth 0 of a bare-list spec, as
# [ name, body ] pairs with the body's nested braces intact.
sub _top_level_hash_entries
{
	my $text = $_[0];

	my (@entries, $pending, $name, $start);
	my $depth = 0;
	while($text =~ /\b(\w+)['"]?\s*=>\s*(?=\{)|([{}])/g) {
		if(defined($1)) {
			$pending = $1 if($depth == 0);
			next;
		}
		if($2 eq '{') {
			if(($depth == 0) && defined($pending)) {
				($name, $start) = ($pending, pos($text));
			}
			undef $pending;
			$depth++;
			next;
		}
		next unless($depth > 0);
		$depth--;
		if(($depth == 0) && defined($name)) {
			push @entries, [ $name, substr($text, $start, pos($text) - 1 - $start) ];
			undef $name;
		}
	}

	return @entries;
}

# --------------------------------------------------
# _formal_nested_schema
#
# Purpose:    Read the `schema => { ... }` inside a formal-spec entry, which
#             describes the contents of a hashref or arrayref argument.
#
# Entry:      $body - the entry's text, nested braces included.
#
# Exit:       A spec for every element ({ type => ... }) or a map of key
#             names to specs, the two forms the harness builds from.  Undef
#             when the entry has no nested schema or it names no types.
# --------------------------------------------------
sub _formal_nested_schema
{
	my ($self, $body) = @_;

	my ($nested) = map { $_->[1] } grep { $_->[0] eq 'schema' } _top_level_hash_entries($body);
	return undef unless defined($nested);

	if(my $element = $self->_formal_element_spec($nested)) {
		return $element;
	}

	my %keys;
	for my $entry (_top_level_hash_entries($nested)) {
		my ($name, $text) = @{$entry};
		$keys{$name} = $self->_formal_element_spec($text) // { type => 'any' };
	}
	return %keys ? \%keys : undef;
}

# The type, bounds, allowed values and contents one formal-spec entry gives,
# or undef when it states no type.
sub _formal_element_spec
{
	my ($self, $body) = @_;

	my $own = _own_spec_text($body);
	my $type = $self->_map_formal_input_type($own);
	return undef unless defined($type);

	my %spec = (type => $type);
	for my $bound (qw(min max)) {
		$spec{$bound} = $1 + 0 if($own =~ /\b$bound\s*=>\s*(-?\d+(?:\.\d+)?)/);
	}
	if($own =~ /\b(?:memberof|enum)\s*=>\s*\[([^\]]*)\]/) {
		my @values = $1 =~ /['"]([^'"]*)['"]/g;
		$spec{memberof} = \@values if @values;
	}
	if(defined(my $optional = _spec_optionality($own))) {
		$spec{optional} = $optional;
	}
	if(my $nested = $self->_formal_nested_schema($body)) {
		$spec{schema} = $nested;
	}

	return \%spec;
}

# True when a required arrayref constructor parameter is not a list of
# values but a list of live objects: the constructor rejects an empty list,
# calls methods on the elements, or checks that they are blessed.  A YAML
# fixture cannot contain such objects, so both new() and the instance methods
# that need its result must be reported as skipped.
#
# Database::Join->new is the motivating case: its databases parameter must
# hold one or more Database::Abstraction instances, and the constructor calls
# columns() on each one to build its routing table.
# Mark the constructor arguments that are objects a fixture cannot provide and
# the caller need not: TimeZone::TimeZoneDB->new works without its cache.  The
# harness does not pass an argument marked _omit.
# Only a documented optional counts.  An argument merely seen in the code is
# marked optional by default, and its constructor may still insist on it.
# Returns the names marked.
sub _omit_optional_live_objects
{
	my ($ctor_schema) = @_;

	my $input = $ctor_schema->{input};
	return unless(ref($input) eq 'HASH');

	my %documented = map { $_ => 1 } (SOURCE_INPUT_SPEC, SOURCE_POD, SOURCE_VALIDATOR);
	my @omit = grep {
		my $spec = $input->{$_};
		(ref($spec) eq 'HASH') && $spec->{optional} && $documented{$spec->{_source} // ''}
			&& (($spec->{type} // '') =~ /\bobject\b/) && !defined($spec->{can}) && !defined($spec->{isa});
	} sort keys %{$input};

	$input->{$_}{_omit} = 1 for @omit;

	return @omit;
}

# True when a constructor takes an object it will call methods on and the
# schema gives no can/isa for standing one in, or an existing directory whose
# files it reads.  A YAML fixture can hold neither, so new() is reported as
# skipped and the instance methods that need its result are not fuzzed.
sub _constructor_needs_live_dependencies
{
	my ($ctor_schema) = @_;

	my $input = $ctor_schema->{input};
	return undef unless(ref($input) eq 'HASH');

	# An empty directory, which the harness can make, holds no table
	if(!grep { (ref($input->{$_}) ne 'HASH') || $input->{$_}{optional} } qw(directory table)) {
		return 'constructor needs a table file, which a fixture cannot provide';
	}

	for my $param (sort keys %$input) {
		my $spec = $input->{$param};
		next unless(ref($spec) eq 'HASH');
		next if($spec->{_omit});

		my $type = $spec->{type} // '';
		if(($type =~ /\bobject\b/) && !defined($spec->{can}) && !defined($spec->{isa})) {
			return "constructor needs a live '$param' object, which a fixture cannot provide";
		}
		if(($spec->{semantic} // '') eq 'directory' && !$spec->{optional}) {
			return "constructor needs an existing '$param' directory, which a fixture cannot provide";
		}
	}

	return undef;
}

# The required arrayref constructor parameters whose elements are live
# objects, with the reason each one is: the constructor rejects an empty
# list, calls a method on an element, or checks that an element is blessed.
# The names matter as well as the reasons, because a stand-in can be supplied
# for every such parameter when the POD says what the elements are.
sub _constructor_live_object_param_reasons
{
	my ($body, $ctor_schema) = @_;

	my $content = ref($body) ? eval { $body->content } : $body;
	return () unless(defined($content) && length($content));

	my $input = $ctor_schema->{input};
	return () unless(ref($input) eq 'HASH');

	my %reasons;
	for my $param (sort keys %$input) {
		my $spec = $input->{$param};
		next unless(ref($spec) eq 'HASH');
		next if($spec->{optional});

		my $type = $spec->{type} // '';
		next unless(($type eq 'arrayref') || ($type eq 'array'));

		my $p = quotemeta($param);
		my $field = qr/\$\w+(?:->)?\{\s*['"]?$p['"]?\s*\}/;

		# `croak ... unless @{ $p->{databases} }`.
		my $empty_guard = ($content =~ /\bcroak\b[^;]*?\bunless\b[^;]*?\@\{\s*$field\s*\}/s);

		# An element is blessed or has a method called on it.
		my $elements_are_objects =
			   ($content =~ /$field\s*(?:->\s*)?\[\s*[^\]]+\s*\]\s*->\s*\w+/)
			|| ($content =~ /\bblessed\s*\(\s*$field\s*(?:->\s*)?\[\s*[^\]]+\s*\]\s*\)/);

		next unless($elements_are_objects);

		$reasons{$param} = $empty_guard
			? "needs a non-empty arrayref of live objects in '$param'"
			: "needs live objects in '$param'";
	}

	return %reasons;
}

sub _constructor_requires_live_objects
{
	my ($body, $ctor_schema) = @_;

	my %reasons = _constructor_live_object_param_reasons($body, $ctor_schema);
	return undef unless(%reasons);

	my ($param) = sort keys %reasons;
	return $reasons{$param};
}

# The class the POD says a constructor's object elements must be, e.g.
# "Each element of C<databases> must be an already-instantiated subclass of
# C<Database::Abstraction>".  Reading it from the documentation keeps the
# stand-in the harness builds tied to what the constructor promises rather
# than to a class name guessed from the code.
sub _pod_constructor_element_class
{
	my ($pod) = @_;

	return undef unless(defined($pod) && length($pod));

	return $1 if($pod =~ /\bsubclass(?:es)?\s+of\s+(?:C<)?([A-Z]\w*(?:::\w+)+)/);
	return $1 if($pod =~ /\bisa\s*\(\s*['\"]?([A-Z]\w*(?:::\w+)+)/);
	return $1 if($pod =~ /\binstances?\s+of\s+(?:C<)?([A-Z]\w*(?:::\w+)+)/);

	return undef;
}

# Teach the harness to stand an object in for a constructor argument that
# YAML cannot hold.  Database::Join->new requires a non-empty list of live
# Database::Abstraction objects: nothing a generated file can name gives it
# one, so every instance method used to be skipped.  The POD names the base
# class, and the documented join_column default names the column the
# constructor checks for, so a stub that answers the DA methods the
# constructor calls can be built: it is blessed into a package inheriting
# from the documented class and answers columns(), schema() and
# selectall_arrayref().
#
# Only the Database::Abstraction interface is stubbed: those are the methods
# the canned answers describe.  Anything else keeps the skip.
sub _constructor_object_stubs
{
	my ($ctor_schema, $pod, $body) = @_;

	my %reasons = _constructor_live_object_param_reasons($body, $ctor_schema);
	return {} unless(%reasons);

	my $base = _pod_constructor_element_class($pod);
	return {} unless(defined($base) && ($base eq 'Database::Abstraction'));

	my $input = $ctor_schema->{input} // {};
	my $join_column = (ref($input->{join_column}) eq 'HASH')
		? $input->{join_column}{default} : undef;
	return {} unless(defined($join_column) && !ref($join_column) && length($join_column));

	my %stubs;
	for my $param (sort keys %reasons) {
		# The constructor's own `croak ... unless @{ $p->{$param} }` documents
		# that the list must not be empty.
		$input->{$param}{min} = 1;
		my $stub = {
			isa => $base,
			methods => {
				columns => [ $join_column ],
				schema => {},
				selectall_arrayref => [],
			},
		};
		$input->{$param}{_stub_elements} = $stub;
		$stubs{$param} = $stub;
	}

	# The stand-in advertises only the join column, so that is the only value
	# its columns() reports and the only one the constructor's check accepts.
	# The list is a harness fixture, not a documented domain: every other
	# string is absent from every stub database and rightly croaks, so only
	# the fixture value is exercised.
	if(ref($input->{join_column}) eq 'HASH') {
		$input->{join_column}{memberof} = [ $join_column ];
		$input->{join_column}{_constraint_source}{memberof} = 'fixture';
		$input->{join_column}{_fixture} = 1;
	}

	# A documented predicate's column must exist in the merged view too, and
	# the only column the stand-in publishes is the join column
	# (Database::Join::new's mandatory_filters).
	for my $param (keys %$input) {
		my $element = $input->{$param}{schema};
		next unless(ref($element) eq 'HASH' && ref($element->{col}) eq 'HASH');
		next if(ref($element->{col}{memberof}) eq 'ARRAY' && @{$element->{col}{memberof}});
		$element->{col}{memberof} = [ $join_column ];
		$element->{col}{_constraint_source}{memberof} = 'fixture';
		$element->{col}{_fixture} = 1;
	}

	return \%stubs;
}

# --------------------------------------------------
# _keeps_database_handle
#
# Purpose:    Decide whether a call keeps a database handle open on purpose,
#             so the harness's "no file descriptors leaked" check can be off.
#
# Entry:      $body - the subroutine source text.
#             $pod  - the routine's POD text ('' when it has none).
#
# Exit:       Returns 1 when the call holds a descriptor rather than leaking
#             one, 0 otherwise.
#
# Notes:      Three documented shapes, each narrow.  A handle returned to the
#             caller needs the POD to document C<dbh> (Database::Join's
#             dbi_source).  A routine that queries the documented SQLite
#             cache goes through the cache path, whose first call builds the
#             cache and keeps the handle on the object (count and aggregate
#             document "the cached join tables" / "the existing SQLite
#             cache").  Storing the handle on the object is retention in
#             itself, so it needs no inference (the cache builder).
#             Invalidation is not retention: Database::Join::add_database
#             deletes and disconnects the cache and documents no cache, so
#             its calls stay checked.
#
# Side effects: None.
# --------------------------------------------------
sub _keeps_database_handle
{
	my ($body, $pod) = @_;

	return 0 unless defined($body);

	# A handle handed to the caller, as the POD's output documents it.
	return 1 if(($body =~ /\breturn\s*\{[^}]*\bdbh\s*=>/s) && ($pod =~ /\bdbh\b/));

	# The cache builder stores the handle on the object for the next call.
	return 1 if(($body =~ /\$self\s*->\s*\{_sqlite_cache\}\s*=\s*\{/s)
		&& ($body =~ /\bdbh\s*=>/));

	# A routine that queries the documented SQLite cache reaches it through
	# the cache path, whose first call builds it and keeps the handle.
	return 1 if(($pod =~ /\b(?:SQLite\s+)?cache/i)
		&& ($body =~ /\$self\s*->\s*(?:_build_sqlite_cache|_sqlite_join|_sqlite_aggregate)\s*\(/));

	return 0;
}

# True when the routine's whole body is a croak, with nothing but simple
# assignments before it: such a method exists only to report that the
# operation is unsupported, and every call is expected to die.
sub _always_croaks
{
	my ($body) = @_;

	my $code = $body // '';
	$code = _strip_comments($code);
	$code =~ s/\A\s*sub\s+\w+[^{]*\{//;
	$code =~ s/\}\s*\z//;

	return 0 unless($code =~ /\A\s*(?:my\s+[^;]+;\s*)*(?:[A-Za-z_]\w*::)*(?:croak|confess|die)\b([^;]*);?\s*\z/s);

	# "croak '...' unless $x" may let the call through
	return (bless({}, __PACKAGE__)->_strip_literals($1) =~ /\b(?:if|unless)\b/) ? 0 : 1;
}

# True when the constructor refuses to build the package itself.  Two idioms
# are recognised: an explicit abstract-class check (Class::Abstract and
# friends), and a croak over a constructor argument that the schema does not
# describe, which the harness therefore cannot pass.
sub _constructor_refuses_direct_instantiation
{
	my ($body, $ctor_schema) = @_;

	# _find_methods() keeps the body as source text, but accept a PPI node too.
	my $content = ref($body) ? eval { $body->content } : $body;
	return 0 unless(defined($content) && length($content));

	return 1 if($content =~ /\bcheck_abstract\s*\(/);
	return 1 if(($content =~ /\bcroak\b/) && ($content =~ /\beq\s+__PACKAGE__\b/));

	my %declared = (ref($ctor_schema->{input}) eq 'HASH') ? %{$ctor_schema->{input}} : ();
	while($content =~ /\$args\{\s*(['"]?)([\w:]+)\1\s*\}\s*or\s+croak\b/sg) {
		my $key = $2;
		return 1 unless(exists($declared{$key}) && !$declared{$key}{optional});
	}

	return 0;
}

sub _ctor_representative_args {
	my ($self, $ctor_schema) = @_;

	my %REP = (
		string   => 'test',
		integer  => 42,
		number   => 3.14,
		float    => 3.14,
		boolean  => 1,
		hashref  => {},
		arrayref => [],
		any      => 'test',
	);

	my $input = $ctor_schema->{input} // {};
	my %args;
	for my $param_name (keys %$input) {
		my $spec = $input->{$param_name} // {};
		if($spec->{optional}) {
			# No requests to somebody's server while its methods are fuzzed
			$args{online} = 0 if(($param_name eq 'online') && (($spec->{type} // '') eq 'boolean'));
			next;
		}
		# A constructor that reads a *file* argument is often not buildable
		# from an arbitrary one: the file has to be a module, live under the
		# class's lib_dir, or be parseable (Mutator, SchemaExtractor).  Leave
		# it unbuilt, as before, rather than failing every method of the
		# class.  A directory is a fixture the harness can make without
		# knowing what is in it.
		if ($param_name =~ /(?:file|filename)/i) {
			return undef;
		}
		if ($param_name =~ /(?:dir|path)/i) {
			$args{$param_name} = { '_path' => 'directory' };
			next;
		}
		# A list of live objects the POD describes: the harness builds a
		# stand-in for each element instead of an empty arrayref.
		if (ref($spec->{_stub_elements}) eq 'HASH') {
			$args{$param_name} = [ { '_stub' => $spec->{_stub_elements} } ];
			next;
		}
		my $type = $spec->{type} // 'string';
		unless (exists $REP{$type}) {
			return undef;
		}
		if(($type eq 'arrayref') && ($spec->{min} // 0) >= 1) {
			$args{$param_name} = [ 'test' ];
			next;
		}
		$args{$param_name} = $REP{$type};
	}
	return \%args;
}

#             an object to be instantiated before
#             it can be called, and if so return
#             the package name to instantiate.
#
# Entry:      $method_name - name of the method.
#             $method_body - method source string.
#             $method_info - method hashref from
#                            _find_methods (optional,
#                            for backward compat).
#
# Exit:       Returns the package name string if
#             object instantiation is required.
#             Returns undef if the method is a
#             constructor, factory, singleton, or
#             pure class method.
#
# Side effects: Logs analysis decisions to stdout
#               when verbose is set.
#
# Notes:      Orchestrates five detection sub-steps:
#             factory detection, singleton detection,
#             instance method detection, inheritance
#             check, and constructor requirements.
#             Instance method detection overrides
#             factory detection when both fire.
# --------------------------------------------------
sub _needs_object_instantiation {
	my ($self, $method_name, $method_body, $method_info) = @_;

	# Allow method_info to be optional for backward compatibility
	$method_info ||= {};

	my $doc = $self->{_document};
	return undef unless $doc;

	# Get the current package name
	my $package_stmt = $doc->find_first('PPI::Statement::Package');
	my $current_package = $package_stmt ? $package_stmt->namespace : 'UNKNOWN';
	$self->{_package_name} //= $current_package;

	# Initialize result structure
	my $result = {
		package => $current_package,
		needs_object => 0,
		type => 'unknown',
		details => {},
		constructor_params => undef,
	};

	# Track whether we should explicitly skip object instantiation
	my $skip_object = 0;

	# Skip constructors and destructors
	if ($method_name eq 'new') {
		$self->_log("  OBJECT: Constructor '$method_name' detected; skipping instantiation analysis");
		return undef;
	}
	if($method_name =~ /^(create|build|construct|init|DESTROY)$/i) {
		$skip_object = 1;
	}

	# 1. Check for factory methods that return instances
	my $is_factory = $self->_detect_factory_method(
		$method_name, $method_body, $current_package, $method_info
	);

	# 2. Check for singleton patterns
	my $is_singleton = $self->_detect_singleton_pattern($method_name, $method_body);
	if ($is_singleton) {
		$result->{needs_object} = 0;	# Singleton methods return the singleton instance
		$result->{type} = 'singleton_accessor';
		$result->{details} = $is_singleton;
		$self->_log("  OBJECT: Detected singleton accessor '$method_name'");
		# Singleton accessors typically don't need object creation in tests
		# as they're called on the class, not instance
		$skip_object = 1;
	}

	# 3. Check if this is an instance method that needs an object
	my $is_instance_method = $self->_detect_instance_method($method_name, $method_body);
	if ($is_instance_method &&
	    ($is_instance_method->{explicit_self} ||
	     $is_instance_method->{shift_self} ||
	     $is_instance_method->{accesses_object_data} ||
	     ($is_instance_method->{calls_instance_methods} &&
	      scalar @{$is_instance_method->{calls_instance_methods}}))) {

		# Instance-only methods override factory detection
		if ($is_factory) {
			$self->_log(
				"  OBJECT: Instance-only method '$method_name' overrides factory detection"
			);
		}

		$result->{needs_object} = 1;
		$result->{type} = 'instance_method';
		$result->{details} = $is_instance_method;

		# 4. Check for inheritance - if parent class constructor should be used
		my $inheritance_info = $self->_check_inheritance_for_constructor(
			$current_package, $method_body
		);
		if ($inheritance_info && $inheritance_info->{use_parent_constructor}) {
			$result->{package} = $inheritance_info->{parent_class};
			$result->{details}{inheritance} = $inheritance_info;
			$self->_log(
				"  OBJECT: Method '$method_name' uses parent class constructor: $inheritance_info->{parent_class}"
			);
		}

		# 5. Check if constructor needs specific parameters
		my $constructor_needs = $self->_detect_constructor_requirements(
			$current_package, $result->{package}
		);
		if ($constructor_needs) {
			$result->{constructor_params} = $constructor_needs;
			$result->{details}{constructor_requirements} = $constructor_needs;
			$self->_log(
				"  OBJECT: Constructor for $result->{package} requires parameters"
			);
		}

		# Return the package name (or parent package) that needs instantiation
		return $result->{package};
	}

	# 6. Check for class methods that might need objects from other classes
	my $needs_other_object = $self->_detect_external_object_dependency($method_body);
	if ($needs_other_object) {
		$result->{needs_object} = 1;
		$result->{type} = 'external_dependency';
		$result->{package} = $needs_other_object->{package}
			if $needs_other_object->{package};
		$result->{details} = $needs_other_object;

		$self->_log(
			"  OBJECT: Method '$method_name' depends on external object: $needs_other_object->{package}"
		);
		return $result->{package} if $result->{package};
	}

	# Factory method only if NOT instance-based
	if ($is_factory && !$skip_object) {
		$result->{needs_object} = 0;
		$result->{type} = 'factory';
		$result->{details} = $is_factory;
		$self->_log(
			"  OBJECT: Detected factory method '$method_name' returns $is_factory->{returns_class} objects"
		) if $is_factory->{returns_class};
	}

	return undef;
}

# --------------------------------------------------
# _detect_factory_method
#
# Purpose:    Detect whether a method is a factory
#             that creates and returns object
#             instances rather than operating on
#             an existing instance.
#
# Entry:      $method_name     - method name string.
#             $method_body     - method source string.
#             $current_package - current package name.
#             $method_info     - method hashref
#                                (optional).
#
# Exit:       Returns a factory_info hashref on
#             detection, or undef if the method
#             is not a factory.
#             The hashref includes: returns_class,
#             confidence, and one of:
#             returns_blessed, returns_new,
#             returns_factory_result, pod_hint.
#
# Side effects: None.
# --------------------------------------------------
sub _detect_factory_method {
	my ($self, $method_name, $method_body, $current_package, $method_info) = @_;

	my %factory_info;

	# Check method name patterns
	if ($method_name =~ /^(create_|make_|build_|get_)/i) {
		$factory_info{name_pattern} = 1;
	}

	# Look for object creation patterns in the method body
	if ($method_body) {
		# Pattern 1: Returns a blessed reference
		if ($method_body =~ /return\s+bless\s*\{[^}]*\},\s*['"]?(\w+(?:::\w+)*|\$\w+)['"]?/s ||
			$method_body =~ /bless\s*\{[^}]*\},\s*['"]?(\w+(?:::\w+)*|\$\w+)['"]?.*return/s) {
			my $class_name = $1;

			# Handle variable class names
			if ($class_name =~ /^\$(class|self|package)$/) {
				$factory_info{returns_class} = $current_package;
			} elsif ($class_name =~ /^\$/) {
				$factory_info{returns_class} = 'VARIABLE';	# Unknown variable
			} else {
				$factory_info{returns_class} = $class_name;
			}

			$factory_info{returns_blessed} = 1;
			$factory_info{confidence} = 'high';
			return \%factory_info;
		}

		# Pattern 2: Returns ->new() call on class or $self
		if ($method_body =~ /return\s+([\$\w:]+)->new\(/s ||
			$method_body =~ /([\$\w:]+)->new\(.*return/s) {
			my $target = $1;

			# Determine what class is being instantiated
			if ($target eq '$self' || $target eq 'shift' || $target =~ /^\$/) {
				$factory_info{returns_class} = $current_package;
				$factory_info{self_new} = 1;
			} elsif ($target =~ /::/) {
				$factory_info{returns_class} = $target;
				$factory_info{external_class} = 1;
			} else {
				$factory_info{returns_class} = $target;
			}

			$factory_info{returns_new} = 1;
			$factory_info{confidence} = 'medium';
			return \%factory_info;
		}

		# Pattern 3: Returns an object from another factory method
		if ($method_body =~ /return\s+([\$\w:]+)->(create_|make_|build_|get_)/i ||
			$method_body =~ /([\$\w:]+)->(create_|make_|build_|get_).*return/si) {
			$factory_info{returns_factory_result} = 1;
			$factory_info{confidence} = 'low';
			return \%factory_info;
		}
	}

	# Check for return type hints in POD if available
	if ($method_info && ref($method_info) eq 'HASH' && $method_info->{pod}) {
		my $pod = $method_info->{pod};
		if ($pod =~ /returns?\s+(?:an?\s+)?(object|instance|new\s+\w+)/i) {
			$factory_info{pod_hint} = 1;
			$factory_info{confidence} = 'low';
			return \%factory_info;
		}
	}

	return undef;
}

# --------------------------------------------------
# _detect_singleton_pattern
#
# Purpose:    Detect singleton accessor methods
#             that return a shared instance rather
#             than creating a new object, by
#             checking the method name and body
#             for singleton patterns.
#
# Entry:      $method_name - method name string.
#             $method_body - method source string.
#
# Exit:       Returns a singleton_info hashref on
#             detection (always contains at least
#             name_pattern => 1), or undef if the
#             method name does not match the
#             singleton accessor pattern.
#
# Side effects: None.
#
# Notes:      Only fires for methods named
#             instance, get_instance, singleton,
#             or shared_instance. Methods not
#             matching these names always return
#             undef regardless of body content.
# --------------------------------------------------
sub _detect_singleton_pattern {
	my ($self, $method_name, $method_body) = @_;

	# Check method name patterns
	return undef unless $method_name =~ /^(instance|get_instance|singleton|shared_instance)$/i;

	my %singleton_info = (
		name_pattern => 1,
	);

	# Look for singleton patterns in code
	if ($method_body) {
		# Pattern 1: Static/state variable holding instance
		if ($method_body =~ /(?:my\s+)?(?:our\s+)?\$(?:instance|_instance|singleton)\b/s ||
			$method_body =~ /state\s+\$(?:instance|_instance|singleton)\b/s) {
			$singleton_info{static_variable} = 1;
			$singleton_info{confidence} = 'high';
		}

		# Pattern 2: Returns $instance if defined (with better regex)
		if ($method_body =~ /return\s+\$instance\s+if\s+(?:defined\s+)?\$instance/ ||
			$method_body =~ /unless\s+\$instance.*?=\s*.*?new/) {
			$singleton_info{returns_instance} = 1;
			$singleton_info{confidence} = 'high';
		}

		# Pattern 3: ||= new() pattern (with better regex)
		if ($method_body =~ /\$instance\s*\|\|=\s*.*?new/ ||
			$method_body =~ /\$instance\s*=\s*.*?new\s+unless\s+(?:defined\s+)?\$instance/) {
			$singleton_info{lazy_initialization} = 1;
			$singleton_info{confidence} = 'medium';
		}

		# Pattern 4: Direct return of $instance variable
		if ($method_body =~ /return\s+\$instance;/) {
			$singleton_info{returns_instance} = 1;
			$singleton_info{confidence} = 'high' unless $singleton_info{confidence};
		}
	}

	return \%singleton_info if keys %singleton_info > 0;	# Need at least name pattern

	return undef;
}

# --------------------------------------------------
# _detect_instance_method
#
# Purpose:    Detect whether a method is an
#             instance method that requires a
#             blessed object ($self) to be called,
#             through multiple detection patterns
#             of varying confidence.
#
# Entry:      $method_name - method name string.
#             $method_body - method source string.
#
# Exit:       Returns an instance_info hashref if
#             any instance method signal is found.
#             Returns undef if no signals are
#             detected.
#             The hashref may contain: explicit_self,
#             shift_self, uses_self,
#             accesses_object_data,
#             calls_instance_methods,
#             private_method, and confidence.
#
# Side effects: None.
# --------------------------------------------------
sub _detect_instance_method {
	my ($self, $method_name, $method_body) = @_;

	my %instance_info;

	# Pattern 1: my ($self, ...) = @_;
	if ($method_body =~ /my\s*\(\s*\$self\s*[,)]/) {
		$instance_info{explicit_self} = 1;
		$instance_info{confidence} = 'high';
	}

	# Pattern 1b: my $self = $_[0];  (direct-index style)
	elsif ($method_body =~ /my\s+\$self\s*=\s*\$_\[0\]/) {
		$instance_info{explicit_self} = 1;
		$instance_info{confidence} = 'high';
	}

	# Pattern 2: my $self = shift;
	elsif ($method_body =~ /my\s+\$self\s*=\s*shift/) {
		$instance_info{shift_self} = 1;
		$instance_info{confidence} = 'high';
	}

	# Pattern 3: Uses $self->something (including hash/array access)
	# This catches $self->{value} and $self->[0] as well as $self->method()
	elsif ($method_body =~ /\$self\s*->\s*(\w+|[\{\[])/) {
		$instance_info{uses_self} = 1;
		$instance_info{confidence} = 'medium';
	}

	# Pattern 4: Accesses object data: $self->{...}, $self->[...]
	if ($method_body =~ /\$self\s*->\s*[\{\[]/) {
		$instance_info{accesses_object_data} = 1;
		$instance_info{confidence} = 'high' unless $instance_info{confidence} eq 'high';
	}

	# Pattern 5: Calls other instance methods on $self
	if ($method_body =~ /\$self\s*->\s*(\w+)\s*\(/s) {
		$instance_info{calls_instance_methods} = [];
		while ($method_body =~ /\$self\s*->\s*(\w+)\s*\(/g) {
			push @{$instance_info{calls_instance_methods}}, $1;
		}
		$instance_info{confidence} = 'high' if @{$instance_info{calls_instance_methods}};
	}

	# Pattern 6: Method name suggests instance method (not perfect but helpful)
	if ($method_name =~ /^_/ && $method_name !~ /^_new/) {
		# Private methods are usually instance methods
		$instance_info{private_method} = 1;
		$instance_info{confidence} = 'low' unless exists $instance_info{confidence};
	}

	return \%instance_info if keys %instance_info;
	return undef;
}

# --------------------------------------------------
# _check_inheritance_for_constructor
#
# Purpose:    Determine whether the current package
#             uses an inherited constructor from a
#             parent class, by examining use parent,
#             use base, and @ISA declarations.
#
# Entry:      $current_package - current package
#                                name string.
#             $method_body     - method source string
#                                (checked for SUPER::
#                                calls).
#
# Exit:       Returns an inheritance_info hashref
#             if any inheritance information is
#             found, or undef otherwise.
#             The hashref may contain:
#             parent_statements, isa_array,
#             uses_super, calls_super_new,
#             has_own_constructor,
#             use_parent_constructor, parent_class.
#
# Side effects: None.
# --------------------------------------------------
sub _check_inheritance_for_constructor {
	my ($self, $current_package, $method_body) = @_;

	my $doc = $self->{_document};
	return undef unless $doc;

	my %inheritance_info;

	# 1. Look for parent/base statements
	my @parent_classes;

	# Find all 'use parent' or 'use base' statements
	my $includes = $doc->find('PPI::Statement::Include') || [];
	foreach my $inc (@$includes) {
		my $content = $inc->content;
		if ($content =~ /use\s+(parent|base)\s+['"]?([\w:]+)['"]?/) {
			push @parent_classes, $2;
			$inheritance_info{parent_statements} = \@parent_classes;
		}
		# Also check for multiple parents: use parent qw(Class1 Class2)
		if ($content =~ /use\s+(parent|base)\s+qw?[\(\[]?(.+?)[\)\]]?;/) {
			my $parents = $2;
			my @multi_parents = split /\s+/, $parents;
			push @parent_classes, @multi_parents;
			$inheritance_info{parent_statements} = \@parent_classes;
		}
	}

	# 2. Look for @ISA assignments (with or without 'our')
	my $isas = $doc->find('PPI::Statement::Variable') || [];
	foreach my $isa (@$isas) {
		my $content = $isa->content();
		# Match both "our @ISA = qw(...)" and "@ISA = qw(...)"
		if ($content =~ /(?:our\s+)?\@ISA\s*=\s*qw?[\(\[]?(.+?)[\)\]]?/) {
			my $parents = $1;
			my @isa_parents = split(/\s+/, $parents);
			push @parent_classes, @isa_parents;
			$inheritance_info{isa_array} = \@isa_parents;
		}
	}

	# Also look for @ISA in regular statements
	my $statements = $doc->find('PPI::Statement') || [];
	foreach my $stmt (@$statements) {
		my $content = $stmt->content;
		if ($content =~ /\@ISA\s*=\s*qw?[\(\[]?(.+?)[\)\]]?/) {
			my $parents = $1;
			my @isa_parents = split(/\s+/, $parents);
			push @parent_classes, @isa_parents;
			$inheritance_info{isa_array} = \@isa_parents;
		}
	}

	# 3. Check if method uses SUPER:: calls
	if ($method_body && $method_body =~ /SUPER::/) {
		$inheritance_info{uses_super} = 1;
		if ($method_body =~ /SUPER::new/) {
			$inheritance_info{calls_super_new} = 1;
		}
	}

	# 4. Check if current package has its own new method
	my $has_own_new = $doc->find(sub {
		$_[1]->isa('PPI::Statement::Sub') &&
		$_[1]->name eq 'new'
	});

	if ($has_own_new) {
		$inheritance_info{has_own_constructor} = 1;
	} elsif (@parent_classes) {
		# No own constructor, but has parents - might need parent constructor
		$inheritance_info{use_parent_constructor} = 1;
		$inheritance_info{parent_class} = $parent_classes[0];	# Use first parent
	}

	return \%inheritance_info if keys %inheritance_info;
	return undef;
}

# --------------------------------------------------
# _detect_constructor_requirements
#
# Purpose:    Analyse the new() method of the
#             current or target package to determine
#             what parameters the constructor
#             requires, including required and
#             optional parameters and their defaults.
#
# Entry:      $current_package - the package being
#                                analysed.
#             $target_package  - the package whose
#                                constructor will
#                                be called (may
#                                differ from current
#                                for inherited
#                                constructors).
#
# Exit:       Returns a requirements hashref on
#             success, or undef if no new() method
#             is found. For external classes,
#             returns a minimal hashref with
#             external_class => 1.
#
# Side effects: None.
# --------------------------------------------------
sub _detect_constructor_requirements {
	my ($self, $current_package, $target_package) = @_;

	my $doc = $self->{_document};
	return undef unless $doc;

	# If target is different from current, we can't analyze it
	# (external class, parent class in different file)
	if ($target_package ne $current_package) {
		return {
			external_class => 1,
			package => $target_package,
			note => "Constructor for external class $target_package - parameters unknown"
		};
	}

	# Find the new method in current package
	my $new_method = $doc->find_first(sub {
		$_[1]->isa('PPI::Statement::Sub') &&
		$_[1]->name eq 'new'
	});

	return undef unless $new_method;

	my %requirements;

	# Get method body
	my $body = $new_method->content;

	# Look for parameter extraction patterns - handle both $self and $class
	my @unpacking = @{ $self->_argument_unpacking(_strip_comments($body, $new_method)) };
	my ($list) = grep { ($_->{style} eq 'list') && ($_->{names}[0] =~ /\A\$(?:self|class)\z/) } @unpacking;
	if($list) {
		my @param_names = map { substr($_, 1) } grep { /\A\$/ } @{$list->{names}}[1 .. $#{$list->{names}}];

		if (@param_names) {
			$requirements{parameters} = \@param_names;
			$requirements{parameter_count} = scalar @param_names;
		}
	}

	# Look for shift patterns, without the invocant
	my @shift_params = grep { $_ !~ $INVOCANT_RE }
		map { substr($_->{names}[0], 1) } grep { $_->{style} eq 'shift' } @unpacking;

	if (@shift_params) {
		$requirements{parameters} = \@shift_params;
		$requirements{parameter_count} = scalar @shift_params;
		$requirements{shift_pattern} = 1;
	}

	# Look for validation of parameters (more flexible pattern)
	my @required_params;
	if ($body =~ /croak.*unless.*(?:defined\s+)?\$(\w+)/g) {
		push @required_params, $1;
	}
	if ($body =~ /die.*unless.*(?:defined\s+)?\$(\w+)/g) {
		push @required_params, $1;
	}

	if (@required_params) {
		$requirements{required_parameters} = \@required_params;
	}

	# Look for default values (optional parameters)
	my @optional_params;
	my %default_values;

	# Use the new _extract_default_value method
	# Check for each parameter in the constructor body
	if ($requirements{parameters}) {
		foreach my $param (@{$requirements{parameters}}) {
			my $default = $self->_extract_default_value($param, $body);
			if (defined $default) {
				push @optional_params, $param;
				$default_values{$param} = $default;
			}
		}
	}

	if (@optional_params) {
		$requirements{optional_parameters} = \@optional_params;
		$requirements{default_values} = \%default_values;
	}

	return \%requirements if keys %requirements;
	return undef;
}


# --------------------------------------------------
# _detect_external_object_dependency
#
# Purpose:    Detect whether a method creates or
#             depends on objects from classes other
#             than the current package, by scanning
#             for ->new() calls on named classes
#             and method calls on typed variables.
#
# Entry:      $method_body - method source string.
#                            May be undef.
#
# Exit:       Returns a dependency_info hashref if
#             external object usage is found, or
#             undef otherwise.
#             The hashref may contain:
#             creates_objects (arrayref of class
#             names), uses_objects (arrayref of
#             class names), and package (the primary
#             dependency class).
#
# Side effects: None.
# --------------------------------------------------
sub _detect_external_object_dependency {
	my ($self, $method_body) = @_;

	return undef unless $method_body;

	my %dependency_info;

	# Pattern 1: Creates objects of other classes with ->new() or ->create()
	# Reset pos for global match
	pos($method_body) = 0;
	while ($method_body =~ /(\w+(?:::\w+)*)->(?:new|create)\(/g) {
		my $class = $1;
		next if $class eq 'main' || $class eq '__PACKAGE__' || $class =~ /^\$/;
		push @{$dependency_info{creates_objects}}, $class;
	}

	if ($dependency_info{creates_objects}) {
		# Remove duplicates
		my %seen;
		$dependency_info{creates_objects} = [grep { !$seen{$_}++ } @{$dependency_info{creates_objects}}];
		$dependency_info{package} = $dependency_info{creates_objects}[0];
	}

	# Pattern 2: Calls methods on objects from other classes
	if ($method_body =~ /\$(\w+)->\w+\(/) {
		my %object_vars;
		# Reset pos for global match — the if check above used a
		# non-/g match so it cannot have advanced pos, but the while
		# loop's own /g matches still need to start from the beginning.
		pos($method_body) = 0;
		while ($method_body =~ /\$(\w+)->\w+\(/g) {
			$object_vars{$1}++;
		}

		# Try to determine type of object variables
		my @object_classes;
		foreach my $var (keys %object_vars) {
			# Look for type declarations or assignments
			if ($method_body =~ /my\s+\$$var\s*=\s*(\w+(?:::\w+)+)->(?:new|create)/) {
				push @object_classes, $1;
			} elsif ($method_body =~ /my\s+\$$var\s*=\s*(\w+(?:::\w+)+)->/) {
				push @object_classes, $1;
			}
		}

		if (@object_classes) {
			$dependency_info{uses_objects} = \@object_classes;
			$dependency_info{package} = $object_classes[0] unless $dependency_info{package};
		}
	}

	# Pattern 3: Receives objects as parameters (type hints in comments/POD)
	# This would need integration with parameter analysis

	return \%dependency_info if keys %dependency_info;
	return undef;
}

# --------------------------------------------------
# _get_parent_class
#
# Purpose:    Find the first parent class of the
#             current package by searching the
#             PPI document for use parent, use base,
#             or our @ISA declarations.
#
# Entry:      None (operates on $self->{_document}).
#
# Exit:       Returns the parent class name string,
#             or undef if no parent is found.
#
# Side effects: None.
# --------------------------------------------------
sub _get_parent_class {
	my $self = $_[0];

	my $doc = $self->{_document};
	return unless $doc;

	# Look for use parent statements
	my $includes = $doc->find('PPI::Statement::Include') || [];
	foreach my $include (@{$includes}) {
		next unless ($include->type eq 'use') && ($include->module =~ /^(?:parent|base)$/);
		my @arguments = grep { $_ ne '-norequire' } map {
			$_->isa('PPI::Token::QuoteLike::Words') ? $_->literal
				: $_->can('string') ? $_->string : ()
		} map { $_->isa('PPI::Node') ? @{ $_->find('PPI::Token') || [] } : $_ } $include->arguments;
		return $arguments[0] if @arguments;
	}

	# Look for @ISA assignment
	my $isa_stmt = $doc->find_first(sub {
		$_[1]->isa('PPI::Statement') &&
		$_[1]->content =~ /our\s+\@ISA\s*=\s*\(\s*['"](\w+(?:::\w+)*)['"]\s*\)/
	});
	if ($isa_stmt && $isa_stmt->content =~ /['"](\w+(?:::\w+)*)['"]/) {
		return $1;
	}

	return;
}

# --------------------------------------------------
# _get_class_for_instance_method
#
# Purpose:    Determine which class should be used
#             for object instantiation when testing
#             an instance method, preferring the
#             current package if it has a new()
#             method, falling back to the parent
#             class otherwise.
#
# Entry:      None (operates on $self->{_document}).
#
# Exit:       Returns the package name string to
#             use for instantiation. Returns
#             'UNKNOWN_PACKAGE' if no package
#             statement is found.
#
# Side effects: Stores the package name in
#               $self->{_package_name} if not
#               already set.
# --------------------------------------------------
sub _get_class_for_instance_method {
	my $self = $_[0];

	# Get the current package
	my $doc = $self->{_document};
	my $package_stmt = $doc->find_first('PPI::Statement::Package');
	return 'UNKNOWN_PACKAGE' unless $package_stmt;
	my $package_name = $package_stmt->namespace;
	$self->{_package_name} //= $package_name;

	# Check if the current package has a 'new' method
	my $has_new = $doc->find(sub {
		$_[1]->isa('PPI::Statement::Sub') && $_[1]->name eq 'new'
	});

	if ($has_new) {
		return $package_name;
	}

	# Otherwise, try to get the parent class
	my $parent = $self->_get_parent_class();
	return $parent if $parent;

	# Fallback to current package
	return $package_name;
}

# --------------------------------------------------
# _extract_default_value
#
# Purpose:    Extract a default value for a named
#             parameter from a method body by
#             matching multiple common Perl default
#             assignment idioms.
#
# Entry:      $param - parameter name string.
#             $code  - method body source string.
#
# Exit:       Returns the cleaned default value
#             scalar on success, or undef if no
#             default assignment pattern is found.
#
# Side effects: None.
#
# Notes:      Eight patterns are tried in order:
#             ||, //=, defined ternary, unless
#             defined, ||=, //, multi-line if
#             !defined, unless defined block.
#             Comment lines are stripped from the
#             code before matching to avoid false
#             positives. Delegates to
#             _clean_default_value for value
#             normalisation.
# --------------------------------------------------
sub _extract_default_value {
	my ($self, $param, $code) = @_;

	return undef unless $param && $code;

	# Clean up the code for easier pattern matching
	# Remove comments to avoid false positives
	my $clean_code = $code;
	$clean_code =~ s/#.*$//gm;
	$clean_code =~ s/^\s+|\s+$//g;

	# Pattern 1: $param = $param || 'default_value'
	# Also handles: $param = $arg || 'default'
	if ($clean_code =~ /\$$param\s*=\s*(?:\$$param|\$[a-zA-Z_]\w*)\s*\|\|\s*([^;]+)/) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 2: $param //= 'default_value'
	if ($clean_code =~ /\$$param\s*\/\/=\s*([^;]+)/) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 3: $param = defined $param ? $param : 'default'
	# Also handles: $param = defined $arg ? $arg : 'default'
	if ($clean_code =~ /\$$param\s*=\s*defined\s+(?:\$$param|\$[a-zA-Z_]\w*)\s*\?\s*(?:\$$param|\$[a-zA-Z_]\w*)\s*:\s*([^;]+)/) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 4: $param = 'default' unless defined $param;
	if ($clean_code =~ /\$$param\s*=\s*([^;]+?)\s+unless\s+defined\s+(?:\$$param|\$[a-zA-Z_]\w*)/) {
		my $default = $1;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 5: $param ||= 'default'
	if ($clean_code =~ /\$$param\s*\|\|=\s*([^;]+)/) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 6: $param = $arg // 'default'
	if ($clean_code =~ /\$$param\s*=\s*(?:\$$param|\$[a-zA-Z_]\w*)\s*\/\/\s*([^;]+)/) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 7: Multi-line: if (!defined $param) { $param = 'default'; }
	if ($clean_code =~ /if\s*\(\s*!defined\s+\$$param\s*\)\s*\{[^}]*\$$param\s*=\s*([^;]+)/s) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	# Pattern 8: unless (defined $param) { $param = 'default'; }
	if ($clean_code =~ /unless\s*\(\s*defined\s+\$$param\s*\)\s*\{[^}]*\$$param\s*=\s*([^;]+)/s) {
		my $default = $1;
		$default =~ s/\s*;\s*$//;
		$default = $self->_clean_default_value($default);
		return $default if defined $default;
	}

	return undef;
}

# --------------------------------------------------
# _extract_test_hints
#
# Purpose:    Extract structured test hints from
#             a method's code and schema, including
#             boundary values, invalid inputs, and
#             valid input examples from POD.
#
# Entry:      $method - method hashref.
#             $schema - schema hashref as built so
#                       far by _analyze_method.
#
# Exit:       Returns a hints hashref with keys:
#             boundary_values, invalid_inputs,
#             equivalence_classes, valid_inputs.
#             Keys with empty arrays are deleted
#             before returning.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_test_hints {
	my ($self, $method, $schema) = @_;

	my %hints = (
		boundary_values => [],
		invalid_inputs => [],
		equivalence_classes => [],
		valid_inputs => [],
	);

	my $code = $method->{body};
	return {} unless $code;

	$self->_extract_invalid_input_hints($code, \%hints);
	$self->_extract_boundary_value_hints($code, \%hints);

	# prune empties
	for my $k (keys %hints) {
		delete $hints{$k} unless @{$hints{$k}};
	}

	return \%hints;
}

# --------------------------------------------------
# _extract_invalid_input_hints
#
# Purpose:    Detect likely invalid input values
#             from a method body by looking for
#             defined checks, empty string checks,
#             and negative number checks.
#
# Entry:      $code  - method body source string.
#             $hints - hints hashref (modified in
#                      place via invalid_inputs key).
#
# Exit:       Returns nothing. Appends to
#             $hints->{invalid_inputs}.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_invalid_input_hints {
	my ($self, $code, $hints) = @_;

	# undef invalid
	if ($code =~ /defined\s*\(\s*\$/) {
		push @{ $hints->{invalid_inputs} }, 'undef';
	}

	# empty string invalid
	if ($code =~ /\beq\s*''/ || $code =~ /\blength\s*\(/) {
		push @{ $hints->{invalid_inputs} }, '';
	}

	# negative number invalid
	if ($code =~ /\$\w+\s*<\s*0/) {
		push @{ $hints->{invalid_inputs} }, -1;
	}
}

# --------------------------------------------------
# _extract_boundary_value_hints
#
# Purpose:    Extract numeric boundary values from
#             comparison operators in a method body,
#             adding both the boundary value and
#             the value one step either side.
#
# Entry:      $code  - method body source string.
#             $hints - hints hashref (modified in
#                      place via boundary_values key).
#
# Exit:       Returns nothing. Appends to and
#             deduplicates $hints->{boundary_values}.
#
# Side effects: None.
# --------------------------------------------------
sub _extract_boundary_value_hints {
	my ($self, $code, $hints) = @_;

	while ($code =~ /\$\w+\s*(<=|<|>=|>)\s*(\d+)/g) {
		my ($op, $n) = ($1, $2);

		if ($op eq '<') {
			push @{ $hints->{boundary_values} }, $n, $n+1;
		} elsif ($op eq '<=') {
			push @{ $hints->{boundary_values} }, $n, $n+1;
		} elsif ($op eq '>') {
			push @{ $hints->{boundary_values} }, $n, $n-1;
		} elsif ($op eq '>=') {
			push @{ $hints->{boundary_values} }, $n, $n-1;
		}
	}

	# Remove duplicates
	my %seen;
	$hints->{boundary_values} = [ grep { !$seen{$_}++ } @{ $hints->{boundary_values} } ];
}

# --------------------------------------------------
# _extract_pod_examples
#
# Purpose:    Extract example method call patterns from a method's
#             SYNOPSIS section (=head1 or =head2) and from any
#             =for example begin/end blocks, and add them as
#             valid_inputs hints for fuzzing.
#
# Entry:      $pod   - POD string for the method. May be undef.
#             $hints - hints hashref (modified in place via the
#                      valid_inputs key).
#
# Exit:       Returns $hints. Appends to $hints->{valid_inputs}.
#
# Side effects: Logs the number of examples found to stdout when
#               verbose is set.
#
# Notes:      For standalone runnable round-trip tests (not just
#             fuzzing hints) use App::Test::Generator::PodExampleExtractor
#             and bin/pod-example-tester instead.
# --------------------------------------------------
sub _extract_pod_examples {
	my ($self, $pod, $hints) = @_;

	return $hints unless $pod;

	my @examples;

	# Accept both =head1 SYNOPSIS (module-level) and =head2 SYNOPSIS (method-level)
	my $synopsis = '';
	if($pod =~ /=head[12]\s+SYNOPSIS\s*(.+?)(?=\n=head|\z)/s) {
		$synopsis = $1;
	}

	# Also collect =for example begin ... =for example end blocks
	my @for_blocks;
	while($pod =~ /=for\s+example\s+begin(.+?)=for\s+example\s+end/sg) {
		push @for_blocks, $1;
	}
	$synopsis .= join('', @for_blocks);

	return $hints unless length($synopsis);

	# Constructor examples: ->wilma(foo => 'bar', count => 5)
	while ($synopsis =~ /->([a-z_0-9A-Z]+)\s*\(\s*(.*?)\s*\)/sg) {
		my ($method, $args) = ($1, $2);
		my %kv;

		while ($args =~ /(\w+)\s*=>\s*(?:'([^']*)'|"([^"]*)"|(\d+))/g) {
			my $key = $1;
			my $val = defined $2 ? $2 : defined $3 ? $3 : $4;
			$kv{$key} = $val;
		}

		push @examples, {
			style => 'named',
			source => 'pod',
			args => \%kv,
			function => $method,	# TODO: add a sanity check this is what we expect
		} if %kv;
	}

	unless(scalar(@examples)) {
		# Positional calls: func($a, $b)
		while ($synopsis =~ /\b(\w+)\s*\(\s*(.*?)\s*\)/sg) {
			my ($func, $argstr) = ($1, $2);

			# next if $func eq 'new';	# already handled

			my @args = map { s/^\s+|\s+$//gr } split /\s*,\s*/, $argstr;

			next unless @args;

			push @examples, {
				style	=> 'positional',
				source	=> 'pod',
				function => $func,
				args	=> \@args,
			};
		}
	}

	if (scalar(@examples)) {
		$hints->{valid_inputs} ||= [];
		push @{ $hints->{valid_inputs} }, @examples;

		$self->_log("  POD: extracted " . scalar(@examples) . " example call(s)");
	}

	for my $k (qw(boundary_values invalid_inputs valid_inputs equivalence_classes)) {
		$hints->{$k} //= [];
	}

	return $hints;
}

# --------------------------------------------------
# _clean_default_value
#
# Purpose:    Normalise a raw default value string
#             extracted from code or POD into a
#             clean Perl scalar, handling quoted
#             strings, numeric literals, boolean
#             keywords, empty containers, and
#             undef.
#
# Entry:      $value     - raw value string.
#                          May be undef.
#             $from_code - true if the value was
#                          extracted from source
#                          code (affects escape
#                          sequence handling).
#
# Exit:       Returns the cleaned value:
#               undef   for undef or unparseable
#               {}      for empty hashrefs
#               []      for empty arrayrefs
#               integer for whole numbers
#               float   for decimal numbers
#               1 or 0  for boolean keywords
#               string  for everything else
#
# Side effects: None.
# --------------------------------------------------
sub _clean_default_value {
	my ($self, $value, $from_code) = @_;

	return unless defined $value;

	# Remove leading/trailing whitespace
	$value =~ s/^\s+|\s+$//g;

	# Remove parenthetical notes like "(no password)" only if there's content before them
	$value =~ s/(\S+)\s*\([^)]+\)\s*$/$1/;
	$value =~ s/^\s+|\s+$//g;

	# Handle chained || or // operators - extract the rightmost value
	# that is not inside a string, or the // of a URL
	if ($value =~ /\|\||\/{2}/) {
		my $operator = qr{\|\||(?<!:)//};
		my @parts;
		while($value =~ /\G((?>'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|(?!$operator).)*+)($operator|\z)/gs) {
			push @parts, $1;
			last unless length($2);
		}
		$value = $parts[-1];
		$value =~ s/^\s+|\s+$//g;
	}

	# Remove trailing semicolon if present
	$value =~ s/;\s*$//;

	# Text taken out of quotes is the value itself, so its brackets stay
	my $quoted = 0;

	# Handle q{}, qq{}, qw{} quotes
	if ($value =~ /^qq?\{(.*?)\}$/s) {
		$value = $1;
		$quoted = 1;
	} elsif ($value =~ /^qw\{(.*?)\}$/s) {
		$value = $1;
	} elsif ($value =~ /^q[qwx]?\s*([^a-zA-Z0-9\{\[])(.*?)\1$/s) {
		$value = $2;
	}

	# Handle quoted strings
	if ($value =~ /^(['"])(.*)\1$/s) {
		$value = $2;
		$quoted = 1;

		if ($from_code) {
			# In regex captures from source code, escape sequences are doubled
			# \\n in capture needs to become \n for the test
			$value =~ s/\\\\/\\/g;
		}

		# Only unescape the quote characters themselves
		$value =~ s/\\"/"/g;
		$value =~ s/\\'/'/g;

		# If NOT from code (i.e., from POD), interpret escape sequences
		unless ($from_code) {
			$value =~ s/\\n/\n/g;
			$value =~ s/\\r/\r/g;
			$value =~ s/\\t/\t/g;
			$value =~ s/\\\\/\\/g;
		}
	}

	# Sometimes trailing ) is left on
	if(!$quoted && ($value !~ /^\(/)) {
		$value =~ s/\)$//;
	}

	# Handle Perl empty hash (must be before numeric/boolean checks)
	if ($value =~ /^\{\s*\}$/) {
		return {};
	}

	# Handle Perl empty list/array
	if ($value =~ /^\[\s*\]$/) {
		return [];
	}

	# Handle numeric values
	if ($value =~ /^-?\d+(?:\.\d+)?$/) {
		if ($value =~ /\./) {
			return $value + 0;
		} else {
			return int($value);
		}
	}

	# Handle boolean keywords
	if ($value =~ /^(true|false)$/i) {
		return lc($1) eq 'true' ? 1 : 0;
	}

	# Handle Perl boolean constants
	if ($value eq '1') {
		return 1;
	} elsif ($value eq '0') {
		return 0;
	}

	# Handle undef
	if ($value eq 'undef') {
		return undef;
	}

	# Handle __PACKAGE__ and similar constants
	if ($value eq '__PACKAGE__') {
		return '__PACKAGE__';
	}

	return $value if $quoted;

	# Remove surrounding parentheses
	$value =~ s/^\((.+)\)$/$1/;

	# Handle expressions we can't evaluate
	if ($value =~ /^\$[a-zA-Z_]/ || $value =~ /\(.*\)/) {
		return if($value =~ /^\$|\@|\%/);	# The default is a value, so who knows its type?
		# return $value;
	}

	return $value;
}

# --------------------------------------------------
# _validate_pod_code_agreement
#
# Purpose:    Compare POD parameter documentation
#             against code-inferred parameters and
#             return a list of disagreements when
#             strict_pod mode is enabled.
#
# Entry:      $pod_params  - hashref of parameters
#                            from POD analysis.
#             $code_params - hashref of parameters
#                            from code analysis.
#             $method_name - method name string,
#                            used for context in
#                            error messages.
#
# Exit:       Returns a list of disagreement
#             strings. Returns an empty list if
#             all parameters agree.
#
# Side effects: None.
#
# Notes:      Type mismatches are classified as
#             either 'compatible' (e.g. integer vs
#             number) or 'incompatible' via
#             _types_are_compatible. $self and
#             $class are excluded from undocumented
#             parameter warnings in appropriate
#             context.
# --------------------------------------------------
sub _validate_pod_code_agreement {
	my ($self, $pod_params, $code_params, $method_name) = @_;

	my @errors;

	# Get all parameter names from both sources
	my %all_params = map { $_ => 1 } (keys %$pod_params, keys %$code_params);

	foreach my $param (sort keys %all_params) {
		my $pod = $pod_params->{$param} || {};
		my $code = $code_params->{$param} || {};

		# A =head3|4 Input formal spec is authoritative for the parameter's
		# existence, type, optionality and pattern: heuristic code analysis may
		# legitimately disagree.  Its bounds are still checked below, because a
		# formal minimum and a code maximum that do not overlap leave the merged
		# schema with no valid value.
		unless(($pod->{_source} // '') eq SOURCE_INPUT_SPEC) {
			# Check if parameter exists in both
			if (exists $pod_params->{$param} && !exists $code_params->{$param}) {
				push @errors, "Parameter '\$$param' documented in POD but not found in code signature";
				next;
			}

			if(!exists $pod_params->{$param} && exists $code_params->{$param}) {
				if($param =~ /^(class|pkg|proto|klass)$/i) {
					# class invocant, not a user-facing parameter
					next;
				}
				if($param eq 'self') {
					# instance invocant, not a user-facing parameter
					next;
				}
				push @errors, "Parameter '\$$param' found in code but not documented in POD";
				next;
			}

			# Compare types if both exist
			if ($pod->{type} && $code->{type} && $pod->{type} ne $code->{type}) {
				if (!$self->_types_are_compatible($pod->{type}, $code->{type})) {
					push @errors, "Type mismatch for '\$$param': POD says '$pod->{type}', code suggests '$code->{type}' (incompatible)";
				} else {
					push @errors, "Type difference for '\$$param': POD says '$pod->{type}', code suggests '$code->{type}' (compatible)";
				}
			}

			# Compare optional status if both exist
			if (exists $pod->{optional} && exists $code->{optional} &&
				$pod->{optional} != $code->{optional}) {
				my $pod_status = $pod->{optional} ? 'optional' : 'required';
				my $code_status = $code->{optional} ? 'optional' : 'required';
				push @errors, "Optional status mismatch for '\$$param': POD says '$pod_status', code suggests '$code_status'";
			}

			# Check regex patterns
			if ($pod->{matches} && $code->{matches} && $pod->{matches} ne $code->{matches}) {
				push @errors, "Pattern mismatch for '\$$param': POD says '$pod->{matches}', code suggests '$code->{matches}'";
			}
		}

		# Check constraints (min/max), including a formal spec's bounds.
		if (defined $pod->{min} && defined $code->{min} && $pod->{min} != $code->{min}) {
			push @errors, "Min constraint mismatch for '\$$param': POD says '$pod->{min}', code suggests '$code->{min}'";
		}

		if (defined $pod->{max} && defined $code->{max} && $pod->{max} != $code->{max}) {
			push @errors, "Max constraint mismatch for '\$$param': POD says '$pod->{max}', code suggests '$code->{max}'";
		}

		if (defined $pod->{min} && defined $code->{max} && $pod->{min} > $code->{max}) {
			push @errors, "Constraint contradiction for '\$$param': POD says min '$pod->{min}', code suggests max '$code->{max}' (no valid value)";
		}

		if (defined $code->{min} && defined $pod->{max} && $code->{min} > $pod->{max}) {
			push @errors, "Constraint contradiction for '\$$param': code suggests min '$code->{min}', POD says max '$pod->{max}' (no valid value)";
		}
	}

	# Return errors (empty array if no errors)
	return @errors;
}

# --------------------------------------------------
# _validate_strictness_level
#
# Purpose:    Validate and normalise the strict_pod
#             option value accepted by new() into
#             an integer level: 0 (off), 1 (warn),
#             or 2 (fatal).
#
# Entry:      $val - the raw value passed to
#                    strict_pod in new(). May be
#                    undef, a number, or a string.
#
# Exit:       Returns 0, 1, or 2.
#             Croaks if the value is not recognised.
#
# Side effects: None.
# --------------------------------------------------
sub _validate_strictness_level {
	my $val = $_[0];

	return 0 unless defined $val;

	# Numeric
	return 0 if $val =~ /\A(0|off|none)\z/i;
	return 1 if $val =~ /\A(1|warn|warning)\z/i;
	return 2 if $val =~ /\A(2|fatal|die|error)\z/i;

	croak("Invalid value for --strict-pod: '$val' (use off|warn|fatal)");
}

# --------------------------------------------------
# _types_are_compatible
#
# Purpose:    Determine whether two type strings
#             are compatible for POD/code agreement
#             checking, allowing semantically
#             equivalent types (e.g. 'integer' and
#             'number') to coexist without
#             triggering a strict POD warning.
#
# Entry:      $pod_type  - type string from POD.
#             $code_type - type string from code.
#
# Exit:       Returns 1 if compatible, 0 otherwise.
#
# Side effects: None.
# --------------------------------------------------
sub _types_are_compatible {
	my ($self, $pod_type, $code_type) = @_;

	# Exact match is always compatible
	return 1 if $pod_type eq $code_type;

	# Define compatibility matrix
	my %compatible_types = (
		'integer' => ['number', 'scalar'],
		'number' => ['scalar'],
		'string' => ['scalar'],
		'scalar' => ['string', 'integer', 'number'],
		'arrayref' => ['array'],
		'hashref' => ['hash'],
	);

	foreach my $pair ([ $pod_type, $code_type ], [ $code_type, $pod_type ]) {
		my ($type, $other) = @{$pair};
		return 1 if grep { $_ eq $other } @{ $compatible_types{$type} || [] };
	}

	return 0;	# Not compatible
}

=head2 generate_pod_validation_report

Make a report, for people to read, of the places where the POD and the code
disagree.

    print $extractor->generate_pod_validation_report($schemas), "\n";

=head3 Arguments

=over 4

=item * C<$schemas>

The hash reference that L</extract_all> returned.

=back

=head3 Returns

A string with several lines, or this single line if there is nothing to
report:

    POD/Code Validation: All methods passed consistency checks.

=head3 Side effects

None.

=head3 Notes

The comparison is made by L</extract_all>, and only if C<strict_pod> was C<warn>
(or 1).  If it was off, the report always says that all methods passed.  If it
was C<fatal>, C<extract_all> has already stopped the program.

=head3 EXAMPLE

    my $extractor = App::Test::Generator::SchemaExtractor->new(
        input_file => 'lib/My/Module.pm',
        strict_pod => 'warn',
    );
    my $schemas = $extractor->extract_all(no_write => 1);
    print $extractor->generate_pod_validation_report($schemas), "\n";

This can print:

    POD/Code Validation Report:
    ========================================

    Method: f
      Severity: warning
      Errors:
        - Type mismatch for '$n': POD says 'hashref', code suggests 'number' (incompatible)

=head3 MESSAGES

None.

=head3 API SPECIFICATION

=head4 input

    {
        schemas => { type => 'hashref', position => 0 },
    }

=head4 output

    { type => 'string' }

The mathematical description is in L</FORMAL SPECIFICATION>.

=cut

sub generate_pod_validation_report {
	my ($self, $schemas) = @_;

	my @reports;
	foreach my $method_name (sort keys %$schemas) {
		my $schema = $schemas->{$method_name};

		if (my $errors = $schema->{_pod_validation_errors}) {
			push @reports, "Method: $method_name";
			push @reports, "  Severity: " . ($schema->{_pod_disagreement} ? 'warning' : 'fatal');
			push @reports, "  Errors:";
			push @reports, map { "    - $_" } @$errors;
			push @reports, '';
		}
	}

	if (@reports) {
		return join("\n", "POD/Code Validation Report:", '=' x 40, '', @reports);
	} else {
		return 'POD/Code Validation: All methods passed consistency checks.';
	}
}

# --------------------------------------------------
# _log
#
# Purpose:    Print a message if verbose mode is on.
# --------------------------------------------------
sub _log {
	my($self, $msg) = @_;

	print "$msg\n" if $self->{verbose};
}

=head1 NOTES

When an Input section has only one argument, and the routine reads its
arguments by position (C<$_[0]>, C<shift> or C<my ($x) = @_>), the argument
gets position 0.  Its name in the POD can then be different from the name in
the code.  With two or more arguments, or when the routine only passes C<@_>
on to another one, the arguments are named, unless you give C<position>.

=head1 COMMON PITFALLS

=over 4

=item A schema is a good guess, not a fact

Read it before you rely on it, most of all when C<_low_confidence> is set.  The
C<process_event> example above shows two mistakes that are easy to miss.

=item A wrong option name is ignored

C<< new(input_file => $f, strict => 1) >> gives no error and no strict
checking.  The option is called C<strict_pod>.

=item C<output_dir> is checked late

C<new> does not complain when it is missing.  C<extract_all> does, after it has
read the whole file.

=item Old schema files stay

Files are replaced, never deleted.  If you rename or remove a routine, its old
F<.yml> file stays in C<output_dir>.

=item Two modules must not share an C<output_dir>

The files are named after the routine only.  If both modules have a C<new>,
the second F<new.yml> replaces the first.  Use one directory for each module.

=item POD needs a heading with the name of its routine

With a heading such as C<=head2 greet>, the POD may be anywhere in the file.
POD without such a heading is used only when it is directly above the routine.
If no POD names the routine, the POD directly above it is used, even if its
heading is about something else.

=item How C<undef> is handled

=over 4

=item * C<< new(input_file => undef) >> croaks with C<Input file '' does not
exist>, and Perl also prints two C<uninitialized> warnings.

=item * C<undef> for any other argument of C<new> gives its default.

=item * C<< strict_pod => undef >> means off, but C<< strict_pod => '' >> is an
error.

=item * C<< generate_pod_validation_report(undef) >> says that all methods
passed.  Check that C<extract_all> worked before you trust the report.

=item * A key with no information is often missing, or C<undef>.  A routine with
no arguments may have no C<input>.  Write
C<< my $input = $schema->{input} || {}; >>.

=back

=item Nested data: which part wins

The places in L</Where the information comes from> are joined one property at
a time, not one argument at a time.  An Input section that gives only C<type>
still gets C<min> or a default from the code.

A nested C<schema> is different: it is used as a whole.  Its keys describe what
is inside the argument, and they never become arguments themselves.

=item The list format of an Input section needs names from elsewhere

An Input section may also be a list, C<[ { type =E<gt> 'integer' }, ... ]>.  A
list has no names, so it is used only if the POD also lists the arguments by
name and in order:

    =head3 Arguments

      $n - integer
      $s - string

    =head4 Input

        [
            { type => 'integer' },
            { type => 'string', optional => 1 },
        ]

Without the C<Arguments> part, the list is silently ignored.  The format with
names is safer.

=item More than one package in a file

Only the first C<package> is read, and each of its schemas gets a C<skip>
reason, so nothing in that file is fuzzed.  Put each package in its own file.

=item A file with errors may still give a result

The code is read, not compiled.  A file with a missing bracket can give
schemas and no error.  Check your file with C<perl -c> first.

=back

=head1 ENCODING

The file is read as bytes.  Nothing is decoded, and C<use utf8> and
C<=encoding> in your file have no effect.

=over 4

=item * Names of routines and variables

Must be ASCII.  A file with a routine called C<naE<0x00EF>ve> cannot be read:
C<extract_all> croaks with C<Failed to parse>.

=item * POD, comments and strings in your file

Any text is safe, including UTF-8, other non-ASCII text and emojis.

=item * Values in the schemas in memory

Text copied from your file, such as a C<memberof> list, is a string of
B<bytes>.  If your file is UTF-8, call C<Encode::decode('UTF-8', $value)>
before you measure it or show it.

=item * The YAML files

Non-ASCII text looks wrong if you open the file in an editor: an accented letter
appears as two strange characters.  The value is not damaged.  When the
file is loaded with L<YAML::XS>, you get the original bytes back.  If you edit
such a value by hand, remember that it must be bytes.

=item * The C<input_file> and C<output_dir> arguments

They are passed to the operating system unchanged.  For a path that is not
ASCII, give the bytes that your file system uses, which is normally UTF-8.

=item * Line endings

Unix (C<\n>) and Windows (C<\r\n>) line endings both work.

=back

=head1 LIMITATIONS

=over 4

=item * Code that is created while the program runs cannot be seen.  This
includes string C<eval>, C<AUTOLOAD> and routines that are added to the symbol
table.

=item * Checks that depend on several arguments, or on a file or a database, are
often too complex to describe in a schema.

=item * A rule between arguments can be reported twice, or as the wrong kind.
See L</Example>.

=item * A Perl 5.38 C<class> block is not read in a file that has more than one
C<package>.

=back

=head1 TODO

Extend C<=head4 Input> parsing to cover the C<enum>/C<memberof> constraint
synonym.

=head1 SEE ALSO

=over 4

=item * L<App::Test::Generator> - makes the test programs from the schemas

=item * L<App::Test::Generator::Template> - the template for those test programs

=item * F<bin/extract-schemas> - the same job from the shell

=item * L<Params::Validate::Strict> and L<Return::Set> - the formats used in Input
and Output sections

=item * L<PPI> - reads the Perl code

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 FORMAL SPECIFICATION

This section describes each method in Z notation.  It is for readers who
want an exact, mathematical statement.  You do not need it to use the module.

How to read it: a name ending in C<?> is an input, a name ending in C<!> is
an output, and a name ending in C<'> is the value after the call.
E<0x0394> before the state name means "this call may change the object".
E<0x039E> means "this call does not change the object".

    [PATH, NAME, SCHEMA, MESSAGE]

    STRICT == { 0, 1, 2 }

    ┌─ SchemaExtractor ─────────────────────────────────
    │ input_file : PATH
    │ output_dir : PATH ∪ { undef }
    │ strict_pod : STRICT
    │ confidence_threshold : ℝ
    │ max_parameters : ℕ
    │ verbose, include_private, allow_signature_exec : BOOLEAN
    │ document : PPI_DOCUMENT ∪ { undef }
    ├───────────────────────────────────────────────────
    │ input_file ≠ undef
    └───────────────────────────────────────────────────

=head2 new

    ┌─ New ─────────────────────────────────────────────
    │ SchemaExtractor′
    │ input_file?, output_dir?, strict_pod? : VALUE
    │ result! : SchemaExtractor
    ├───────────────────────────────────────────────────
    │ pre   input_file? names an existing plain file
    │       strict_pod? ∈ dom level ∪ { undef }
    │ post  input_file′ = input_file?
    │       output_dir′ = output_dir?
    │       strict_pod′ = if strict_pod? = undef
    │                     then 0 else level(strict_pod?)
    │       each other option is its argument, or its
    │       default when the argument is undef
    │       document′ = undef
    │       result! = θ SchemaExtractor′
    └───────────────────────────────────────────────────

    level maps 0, off, none to 0;  1, warn, warning to 1;
               2, fatal, die, error to 2  (any case)

    strict_pod? ∉ dom level ∪ { undef }
        ⇒ croak 'Invalid value for --strict-pod: ...'
    input_file? is in a directory that cannot be searched
        ⇒ croak 'Cannot read input file ...'
    input_file? is not an existing file
        ⇒ croak 'Input file ... does not exist'

=head2 extract_all

    ┌─ ExtractAll ──────────────────────────────────────
    │ Δ SchemaExtractor
    │ no_write? : BOOLEAN
    │ result! : NAME ⇸ SCHEMA
    │ disagree : ℙ NAME
    ├───────────────────────────────────────────────────
    │ pre   PPI can parse input_file
    │       strict_pod = 2 ⇒ disagree = ∅
    │       ¬ no_write? ∧ dom result! ≠ ∅ ⇒ output_dir ≠ undef
    │ post  document′ = the parsed input_file
    │       dom result! = { n : routines of the first package |
    │             include_private ∨ n does not start with '_'
    │             ∨ n starts with '_new', '_init' or '_build' }
    │       ∀ n : dom result! •
    │           result!(n)._pod_validation_errors is set
    │               ⇔ strict_pod = 1 ∧ n ∈ disagree
    │       ¬ no_write? ⇒ ∀ n : dom result! •
    │           the file output_dir/n.yml holds result!(n)
    │       no_write? ⇒ no file is created or changed
    │       input_file′ = input_file ∧ output_dir′ = output_dir
    │       strict_pod′ = strict_pod
    └───────────────────────────────────────────────────

    disagree is the set of routines that have POD which does not
    agree with their code

    input_file cannot be parsed        ⇒ croak 'Failed to parse ...'
    strict_pod = 2 ∧ disagree ≠ ∅      ⇒ croak '[POD STRICT] ...'
    ¬ no_write? ∧ output_dir = undef
        ∧ dom result! ≠ ∅              ⇒ croak 'output_dir must be ...'

=head2 generate_pod_validation_report

    ┌─ GeneratePodValidationReport ─────────────────────
    │ Ξ SchemaExtractor
    │ schemas? : NAME ⇸ SCHEMA
    │ result! : STRING
    │ bad : ℙ NAME
    ├───────────────────────────────────────────────────
    │ post  bad = { n : dom schemas? |
    │               schemas?(n)._pod_validation_errors is set }
    │       bad = ∅ ⇒ result! = 'POD/Code Validation: All
    │                 methods passed consistency checks.'
    │       bad ≠ ∅ ⇒ result! lists every n ∈ bad, in name
    │                 order, with its errors
    └───────────────────────────────────────────────────

=head1 STATE DIAGRAM

The object has two states.  The state says whether the file has been read.

      new() with a missing file or a wrong strict_pod
    +--------------------------------------------------+
    |  action: croak, no object                        |
    v                                                  |
  +-------------+                                      |
  |  NO OBJECT  |--------------------------------------+
  +-------------+
        |
        | new(input_file => existing file)
        | action: store the options (the file is not read)
        v
  +---------------------+  extract_all()  [file cannot be parsed]
  |                     |-----------------------------------------+
  |       READY         |  action: croak, nothing is written      |
  |  (file not read)    |<----------------------------------------+
  |                     |
  |                     |  generate_pod_validation_report(s)
  |                     |-----------------------------------------+
  |                     |  action: return a report about s        |
  |                     |<----------------------------------------+
  +---------------------+
        |
        | extract_all()  [file can be parsed]
        | action: read the file, return the schemas,
        |         write the .yml files unless no_write
        v
  +---------------------+  extract_all()
  |                     |-----------------------------------------+
  |     EXTRACTED       |  action: read the file again, return    |
  |  (file was read)    |  new schemas, write the files again     |
  |                     |<----------------------------------------+
  |                     |
  |                     |  generate_pod_validation_report(s)
  |                     |-----------------------------------------+
  |                     |  action: return a report about s        |
  |                     |<----------------------------------------+
  +---------------------+

C<extract_all> can also croak after it has read the file: when C<strict_pod> is
C<fatal> and there is a disagreement, or when C<output_dir> is missing.  The
object is then in the state EXTRACTED, but you get no schemas and no file is
written.
If the file can no longer be parsed on a later call, that call croaks too.

Use one object for one version of a file.  If the file changes, make a new
object, because some facts about the first version are kept.

=head1 LICENCE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

Usage is subject to GPL2 licence terms.
If you use it,
please let me know.

=cut

# --------------------------------------------------
# _ppi_document
#
# Purpose:    Parse a Perl file with PPI.
#
# Entry:      $path - the file to parse.
#
# Exit:       Returns a PPI::Document, or undef when
#             the file cannot be read or parsed.
#
# Notes:      PPI takes a file name that contains a
#             newline for source code and croaks, so
#             the file is read here and passed by
#             reference.
# --------------------------------------------------
sub _ppi_document {
	my ($path) = @_;

	no autodie qw(open close);
	open(my $fh, '<:raw', $path) or return;
	my $source = do { local $/; <$fh> };
	close($fh);

	return unless defined $source;
	# PPI::Document->new clears $@
	local $@;
	return PPI::Document->new(\$source, filename => $path);
}

1;
