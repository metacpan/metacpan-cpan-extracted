package Params::Validate::Strict;

use strict;
use warnings;

use Carp ();
use Exporter qw(import);	# Required for @EXPORT_OK
use Encode qw(decode_utf8);
use List::Util 1.33 qw(all any);	# Required for memberof/matches validation
use Readonly::Values::Boolean;
use Scalar::Util;

our @ISA = qw(Exporter);
our @EXPORT_OK = qw(validate_strict compile_schema);

=head1 NAME

Params::Validate::Strict - Validates a set of parameters against a schema

=head1 VERSION

Version 0.44

=cut

our $VERSION = '0.44';

# Recursion depth counter - localised on every entry so it unwinds automatically.
# Protects against mutations (or bugs) that turn the pipe-normalisation guard into
# an infinite loop through the union-type ARRAY handler.
our $_depth = 0;

# Type codes used by compiled schemas (see _compile_schema).  Numeric codes
# keep the per-call dispatch to integer comparisons.
use constant {
	_T_STRING => 1,
	_T_INT => 2,
	_T_NUM => 3,
	_T_BOOL => 4,
	_T_ARRAY => 5,
	_T_HASH => 6,
	_T_SCALAR => 7,
	_T_CODE => 8,
	_T_OBJECT => 9,
};

=head1 SYNOPSIS

    my $schema = {
        username => { type => 'string', min => 3, max => 50 },
        age => { type => 'integer', min => 0, max => 150 },
    };

    my $input = {
         username => 'john_doe',
         age => '30',	# Will be coerced to integer
    };

    my $validated_input = validate_strict(schema => $schema, input => $input);

    if(defined($validated_input)) {
        print "Example 1: Validation successful!\n";
        print 'Username: ', $validated_input->{username}, "\n";
        print 'Age: ', $validated_input->{age}, "\n";	# It's an integer now
    } else {
        print "Example 1: Validation failed: $@\n";
    }

Upon first reading this may seem overly complex and full of scope creep in a sledgehammer to crack a nut sort of way,
however two use cases make use of the extensive logic that comes with this code
and I have a couple of other reasons for writing it.

=over 4

=item * Black Box Testing

The schema can be plumbed into L<App::Test::Generator> to automatically create a set of black-box test cases.

=item * WAF

The schema can be plumbed into a WAF,
e.g., L<VWF|https://github.com/nigelhorne/VWF/>,
to protect from random user input.

=item * Improved API Documentation

Even if you don't use this module,
the specification syntax can help with documentation.

=item * I like it

I found it fun to write this,
even if nobody else finds it useful,
though I hope you will.

=back

=head1	METHODS

=head2 validate_strict

Validates a set of parameters against a schema.

This function takes two mandatory arguments:

=over 4

=item * C<schema> || C<members>

A reference to a hash that defines the validation rules for each parameter.
The keys of the hash are the parameter names, and the values are either a string representing the parameter type or a reference to a hash containing more detailed rules.

As an alternative the schema may be supplied as an B<arrayref of parameter hashrefs>,
where every element describes one parameter and carries a mandatory
C<name> key:

  $schema = [
    { name => 'username', type => 'string', min => 3, max => 50 },
    { name => 'age',      type => 'integer', min => 0, max => 150 },
    { name => 'role',     type => 'string', optional => 1, default => 'user' },
  ];

The arrayref form is normalised to the standard hashref form before any further
processing.  It is particularly useful when declaration order matters (e.g.
for positional or mixed calling conventions used by some CPAN modules).  The
C<name> key is consumed during normalisation and does not appear as a
validation rule.

For some sort of compatibility with L<Data::Processor>,
it is possible to wrap the schema within a hash like this:

  $schema = {
    description => 'Describe what this schema does',
    error_msg => 'An error message',
    schema => {
      # ... schema goes here
    }
  }

=item * C<args> || C<input>

A reference to a hash containing the parameters to be validated.
The keys of the hash are the parameter names, and the values are the parameter values.

=back

It takes optional arguments:

=over 4

=item * C<description>

What the schema does,
used in error messages.

=item * C<error_msg>

Overrides the default message when something doesn't validate.

=item * C<unknown_parameter_handler>

This parameter describes what to do when a parameter is given that is not in the schema of valid parameters.
It must be one of C<die>, C<warn>, or C<ignore>.

It defaults to C<die> unless C<carp_on_warn> is given, in which case it defaults to C<warn>.

=item * C<logger>

A logging object that understands messages such as C<error> and C<warn>.

=item * C<custom_types>

A reference to a hash that defines reusable custom types.
Custom types allow you to define validation rules once and reuse them throughout your schema,
making your validation logic more maintainable and readable.

Each custom type is defined as a hash reference containing the same validation rules available for regular parameters
(C<type>, C<min>, C<max>, C<matches>, C<memberof>, C<values>, C<enum>, C<notmemberof>, C<callback>, etc.).

  my $custom_types = {
    email => {
      type => 'string',
      matches => qr/^[^@\s]+\@[^@\s]+\.[^@\s]+$/,
      error_msg => 'Invalid email address format'
    }, phone => {
      type => 'string',
      matches => qr/^\+?[1-9]\d{1,14}$/,
      min => 10,
      max => 15
    }, percentage => {
      type => 'number',
      min => 0,
      max => 100
    }, status => {
      type => 'string',
      memberof => ['draft', 'published', 'archived']
    }
  };

  my $schema = {
    user_email => { type => 'email' },
    contact_number => { type => 'phone', optional => 1 },
    completion => { type => 'percentage' },
    post_status => { type => 'status' }
  };

  my $validated = validate_strict(
    schema => $schema,
    input => $input,
    custom_types => $custom_types
  );

Custom types can be extended or overridden in the schema by specifying additional constraints:

  my $schema = {
    admin_username => {
      type => 'username',  # Uses custom type definition
      min => 5,            # Overrides custom type's min value
      max => 15            # Overrides custom type's max value
    }
  };

Custom types work seamlessly with nested schema, optional parameters, and all other validation features.

=back

The schema can define the following rules for each parameter:

=over 4

=item * C<type>

The data type of the parameter.
Valid types are C<string>, C<integer>, C<number>, C<float>, C<boolean>, C<scalar>, C<scalarref>, C<stringref>, C<hashref>, C<arrayref>, C<object>, C<coderef>, C<regex>, C<handle>, C<arraylike>, C<hashlike>, C<codelike>, C<invocant> and C<void>.
C<scalar> accepts any plain scalar value (string, number, boolean, etc.) but rejects references (arrayrefs, hashrefs, coderefs, objects).
C<scalarref> accepts a reference to a scalar value (e.g. C<\$var>) but rejects plain scalars, arrayrefs, hashrefs, coderefs, and objects.
C<stringref> accepts a reference to a scalar that contains a plain string (e.g. C<\$str>) and rejects plain scalars, references-to-references, arrayrefs, hashrefs, coderefs, and objects.
C<void> asserts that the parameter value is C<undef> (the parameter represents a void return or absent output).
When C<void> is used the schema must contain exactly one parameter.
The C<min>/C<max> constraints apply to the B<length> (in characters) of the referenced string.
All other string rules (C<matches>, C<nomatch>, C<memberof>, etc.) operate on the dereferenced string value.
The validated return value is the dereferenced plain string.
C<regex> accepts a compiled regular expression (C<qr//> object); the value is returned unchanged.
C<handle> accepts a file handle: a glob reference with a defined C<fileno>, an C<IO::Handle> subclass instance, or any value for which C<fileno> returns a defined value.
C<arraylike> accepts an array reference or a blessed object that overloads C<@{}> array dereferencing.
C<hashlike> accepts a hash reference or a blessed object that overloads C<%{}> hash dereferencing.
C<codelike> accepts a code reference or a blessed object that overloads C<&{}> code dereferencing.
C<invocant> accepts either a blessed object instance or a plain string that is a syntactically valid Perl class name (e.g. C<'MyApp::Widget'>).

A type can be an arrayref when a parameter could have different types (e.g. a string or an object).

  $schema = {
    username => [
      { type => 'string', min => 3, max => 50 },	# Name
      { type => 'integer', 'min' => 1 },	# UID that isn't root
    ]
  };

As a shorthand, C<type> itself may be an arrayref of type name strings (a I<union type>),
or a pipe-separated string, when all other constraints are shared between the alternatives:

  $schema = {
    data => { type => ['string', 'arrayref'] },
    id   => { type => 'string|integer', optional => 1 },
  };

This is equivalent to the full array-of-rules form but more concise.
Whitespace around the C<|> is ignored, so C<'string | arrayref'> is the same as C<'string|arrayref'>.
Every other key in the rule hash (C<optional>, C<min>, C<max>, C<matches>, etc.)
is inherited by each candidate type and validated independently against it.
Type names are tried left-to-right; the first match wins and its coercion
(e.g. numeric types) is propagated back to the caller.
If the value fails all candidate types, validation croaks with a message
listing the union members.

=item * C<can>

The parameter must be an object, or with C<type =E<gt> 'invocant'> an object or a class name,
that understands the method C<can>.
C<can> can be a simple scalar string of a method name,
or an arrayref of a list of method names, all of which must be supported by the object.

   $schema = {
     gedcom => { type => object, can => 'get_individual' }
   }

=item * C<isa>

The parameter must be an object of type C<isa>.
Requires C<type =E<gt> 'object'>.

=item * C<does>

The parameter must be a blessed object that satisfies the role via C<-E<gt>DOES>.
Requires C<type =E<gt> 'object'>.

  handler => { type => 'object', does => 'My::Role::Printable' }

=item * C<classcan>

The parameter must be a string holding a syntactically valid Perl class name
whose class understands the given method (or every method in an arrayref).
The check is always a C<-E<gt>can> method call, so an overridden C<can> is respected.
The class must already be loaded.
Symmetric with C<classisa> and C<classdoes>.

  backend => { type => 'string', classcan => ['connect', 'disconnect'] }

=item * C<element_isa>

Requires C<type =E<gt> 'arrayref'>.
Every element must be a blessed object that passes C<-E<gt>isa('Base::Class')>.
An empty arrayref is accepted; add C<min =E<gt> 1> to require at least one element.
Unlike C<element_type =E<gt> 'object'>, this checks the inheritance chain, not just blessedness.

  handlers => { type => 'arrayref', min => 1, element_isa => 'My::Handler' }

=item * C<needs>

A parameter name, or an arrayref of names, that must also be given whenever this parameter is.
A shorthand for one C<dependency> relationship per name (see C<relationships>).

  user => { type => 'string', optional => 1, needs => ['password', 'realm'] }

=item * C<classisa>

The parameter must be a string holding a syntactically valid Perl class name
that passes C<-E<gt>isa('Base::Class')>.
The class must already be loaded (its C<@ISA> must be reachable).
Does not accept blessed object references; use C<isa> for those.

  backend => { type => 'string', classisa => 'My::Backend::Base' }

=item * C<subclass>

Like C<classisa>, but requires a I<strict> subclass: the value must not equal
the base class name itself.

  plugin => { type => 'string', subclass => 'My::Plugin::Base' }

=item * C<classdoes>

Like C<classisa>, but tests C<-E<gt>DOES> (role consumption) instead of C<-E<gt>isa>.

  consumer => { type => 'string', classdoes => 'My::Role::Loggable' }

=item * C<driver>

The parameter must be a valid class name that: (1) can be loaded via C<require>,
and (2) passes C<-E<gt>isa('Base::Class')>.
The module is actually loaded as a side effect of validation.

  store => { type => 'string', driver => 'Cache::Store' }

=item * C<memberof>

The parameter must be a member of the given arrayref.

  status => {
    type => 'string',
    memberof => ['draft', 'published', 'archived']
  }

  priority => {
    type => 'integer',
    memberof => [1, 2, 3, 4, 5]
  }

For string types, the comparison is case-sensitive by default. Use the C<case_sensitive>
flag to control this behavior:

  # Case-sensitive (default) - must be exact match
  code => {
    type => 'string',
    memberof => ['ABC', 'DEF', 'GHI']
    # 'abc' will fail
  }

  # Case-insensitive - any case accepted
  code => {
    type => 'string',
    memberof => ['ABC', 'DEF', 'GHI'],
    case_sensitive => 0
    # 'abc', 'Abc', 'ABC' all pass, original case preserved
  }

For numeric types (C<integer>, C<number>, C<float>), the comparison uses numeric
equality (C<==> operator):

  rating => {
    type => 'number',
    memberof => [0.5, 1.0, 1.5, 2.0]
  }

Note that C<memberof> cannot be combined with C<min> or C<max> constraints as they
serve conflicting purposes - C<memberof> defines an explicit whitelist while C<min>/C<max>
define ranges.

=item * C<enum>

Same as C<memberof>.

=item * C<values>

Same as C<memberof>.

=item * C<notmemberof>

The parameter must not be a member of the given arrayref (blacklist).
This is the inverse of C<memberof>.

  username => {
    type => 'string',
    notmemberof => ['admin', 'root', 'system', 'administrator']
  }

  port => {
    type => 'integer',
    notmemberof => [22, 23, 25, 80, 443]  # Reserved ports
  }

Like C<memberof>, string comparisons are case-sensitive by default but can be controlled
with the C<case_sensitive> flag:

  # Case-sensitive (default)
  username => {
    type => 'string',
    notmemberof => ['Admin', 'Root']
    # 'admin' would pass, 'Admin' would fail
  }

  # Case-insensitive
  username => {
    type => 'string',
    notmemberof => ['Admin', 'Root'],
    case_sensitive => 0
    # 'admin', 'ADMIN', 'Admin' all fail
  }

The blacklist is checked after any C<transform> rules are applied, allowing you to
normalize input before checking:

  username => {
    type => 'string',
    transform => sub { lc($_[0]) },  # Normalize to lowercase
    notmemberof => ['admin', 'root', 'system']
  }

C<notmemberof> can be combined with other validation rules:

  username => {
    type => 'string',
    notmemberof => ['admin', 'root', 'system'],
    min => 3,
    max => 20,
    matches => qr/^[a-z0-9_]+$/
  }

=item * C<case_sensitive>

A boolean value indicating whether string comparisons should be case-sensitive.
This flag affects the C<memberof> and C<notmemberof> validation rules.
The default value is C<1> (case-sensitive).

When set to C<0>, string comparisons are performed case-insensitively, allowing values
with different casing to match. The original case of the input value is preserved in
the validated output.

  # Case-sensitive (default)
  status => {
    type => 'string',
    memberof => ['Draft', 'Published', 'Archived'] # Input 'draft' will fail - must match exact case
  }

  # Case-insensitive
  status => {
    type => 'string',
    memberof => ['Draft', 'Published', 'Archived'],
    case_sensitive => 0 # Input 'draft', 'DRAFT', or 'DrAfT' will all pass
  }

  country_code => {
    type => 'string',
    memberof => ['US', 'UK', 'CA', 'FR'],
    case_sensitive => 0  # Accept 'us', 'US', 'Us', etc.
  }

This flag has no effect on numeric types (C<integer>, C<number>, C<float>) as numbers
do not have case.

=item * C<min>/C<minimum>

The minimum length (for strings in characters not bytes), value (for numbers) or number of keys (for hashrefs).

=item * C<max>

The maximum length (for strings in characters not bytes), value (for numbers) or number of keys (for hashrefs).

=item * C<matches>

A regular expression that the parameter value must match.
Checks all members of arrayrefs.

=item * C<nomatch>

A regular expression that the parameter value must not match.
Checks all members of arrayrefs.

=item * C<bnf>

An arrayref of BNF grammar lines that defines the set of strings the
parameter value must belong to.
The first rule in the grammar is the start rule; the value must match it
exactly (anchored).

Each element is either a rule definition (C<< <name> ::= ... >>) or a
continuation of the previous rule.  Terminals are double-quoted; non-terminals
use angle brackets.  Alternatives are separated by C<|>.

  $schema = {
    na_tel_no => {
      type => 'string',
      bnf  => [
        '<telephone-number> ::= <country-code-opt> <area-code> <separator-opt>',
        '<central-office-code> <separator-opt> <station-code>',
        '<country-code-opt> ::= "" | "+1" | "1"',
        '<separator-opt>    ::= "" | "-" | " " | "."',
        '<area-code>        ::= <digit2-9> <digit0-9> <digit0-9>',
        '<central-office-code> ::= <digit2-9> <digit0-9> <digit0-9>',
        '<station-code>     ::= <digit0-9> <digit0-9> <digit0-9> <digit0-9>',
        '<digit0-9> ::= "0"|"1"|"2"|"3"|"4"|"5"|"6"|"7"|"8"|"9"',
        '<digit2-9> ::= "2"|"3"|"4"|"5"|"6"|"7"|"8"|"9"',
      ],
    },
  };

Implemented by L<Params::Validate::Strict::BNF>.  Recursive grammars are not
supported.

=item * C<position>

For routines and methods that take positional args,
this integer value defines which position the argument will be in.
If this is set for all arguments,
C<validate_strict> will return a reference to an array, rather than a reference to a hash.

=item * C<slurp>

Valid only in positional-argument schemas (those where every parameter has a
C<position> value).  When C<slurp =E<gt> 1> is set, this parameter collects
I<all> remaining positional arguments starting from C<position> into an
arrayref, rather than taking only the single element at that index.

  # sub log_message($level, @messages)
  my $schema = {
    level    => { type => 'string',   position => 0 },
    messages => { type => 'arrayref', position => 1, slurp => 1 },
  };

The slurp parameter is implicitly optional: if there are no arguments at or
beyond C<position>, the value is an empty arrayref.  Combine with C<min =E<gt>
1> to require at least one element:

  messages => { type => 'arrayref', position => 1, slurp => 1, min => 1 }

At most one slurp parameter may be defined per schema, and it must have the
highest C<position> value.  The return value at that position is an arrayref.

=item * C<aliases>

An arrayref of alternative input-key names that are also accepted for this
parameter.  When any alias is found in the input the parameter is stored
under its canonical schema key; if both the canonical name and an alias are
present the canonical name takes precedence.  Aliases are not treated as
unknown parameters regardless of the C<unknown_parameter_handler> setting.

  colour => {
    type    => 'string',
    aliases => ['color'],
    memberof => ['red', 'green', 'blue'],
  }

Only named (hashref) input supports aliases; positional (arrayref) input
ignores them.

=item * C<regex>

Synonym of matches

=item * C<description>

The description of the rule

=item * C<callback>

A code reference to a subroutine that performs custom validation logic.
The subroutine is called with four arguments: the parameter value, the argument list, the schema and the name of the parameter being validated
(the canonical name, even if the value was supplied under an alias).
It should return true if the value is valid, false otherwise.
The name lets one callback be shared between several parameters.

Use this to test more complex examples:

  my $schema = {
    even_number => {
      type => 'integer',
      callback => sub { $_[0] % 2 == 0 }
  };

  # Specify the arguments for a routine which has a second, optional argument, which, if given, must be less than or equal to the first
  my $schema = {
    first => {
      type => 'integer'
    }, second => {
      type => 'integer',
      optional => 1,
      callback => sub {
        my($value, $args) = @_;
	# The 'defined' is needed in case 'second' is evaluated before 'first'
	return (defined($args->{first}) && $value <= $args->{first}) ? 1 : 0
      }
    }
  };

=item * C<optional>

A boolean value indicating whether the parameter is optional.
If true, the parameter is not required.
If false or omitted, the parameter is required.

It can be a reference to a code snippet that will return true or false,
to determine if the parameter is optional or not.
The code will be called with two arguments: the value of the parameter and hash ref of all parameters:

  my $schema = {
    optional_field => {
      type => 'string',
      optional => sub {
        my ($value, $all_params) = @_;
        return $all_params->{make_optional} ? 1 : 0;
      }
    },
    make_optional => { type => 'boolean' }
  };

  my $result = validate_strict(schema => $schema, input => { make_optional => 1 });

If the parameter is not optional, it can be passed an undef value, which will not flag an error.
This is by design.
So this will not say that the required parameter 's' is missing:

    validate_strict(
        schema => { s => { type => 'string' } },
        input  => { s => undef },
    );

=item * C<default>

Populate missing optional parameters with the specified value.
Note that this value is not validated.

  username => {
    type => 'string',
    optional => 1,
    default => 'guest'
  }

=item * C<element_type>

Extends the validation to individual elements of arrays.

  tags => {
    type => 'arrayref',
    element_type => 'number',	# Float means the same
    min => 1,	# this is the length of the array, not the min value for each of the numbers. For that, add a C<schema> rule
    max => 5
  }

=item * C<error_msg>

The custom error message to be used in the event of a validation failure.

  age => {
    type => 'integer',
    min => 18,
    error_msg => 'You must be at least 18 years old'
  }

=item * C<nullable>

Like optional,
though this cannot be a coderef,
only a flag.

=item * C<schema>

You can validate nested hashrefs and arrayrefs using the C<schema> property:

    my $schema = {
        user => {	# 'user' is a hashref
            type => 'hashref',
            schema => {	# Specify what the elements of the hash should be
                name => { type => 'string' },
                age => { type => 'integer', min => 0 },
                hobbies => {	# 'hobbies' is an array ref that this user has
                    type => 'arrayref',
                    schema => { type => 'string' }, # Validate each hobby
                    min => 1 # At least one hobby
                }
            }
        }, metadata => {
            type => 'hashref',
            schema => {
                created => { type => 'string' },
                tags => {
                    type => 'arrayref',
                    schema => {
                        type => 'string',
                        matches => qr/^[a-z]+$/	# Or you can say matches => '^[a-z]+$'
                    }
                }
            }
        }
    };

=item * C<validate>

A snippet of code that validates the input.
It's passed the input arguments,
and return a string containing a reason for rejection,
or undef if it's allowed.

    my $schema = {
      user => {
        type => 'string',
	validate => sub {
	  if($_[0]->{'password'} eq 'bar') {
	    return undef;
	  }
	  return 'Invalid password, try again';
	}
      }, password => {
         type => 'string'
      }
    };

=item * C<transform>

A code reference to a subroutine that transforms/sanitizes the parameter value before validation.
The subroutine should accept the parameter value as an argument and return the transformed value.
The transformation is applied before any validation rules are checked, allowing you to normalize
or clean data before it is validated.

Common use cases include trimming whitespace, normalizing case, formatting phone numbers,
sanitizing user input, and converting between data formats.

  # Simple string transformations
  username => {
    type => 'string',
    transform => sub { lc(trim($_[0])) },  # lowercase and trim
    matches => qr/^[a-z0-9_]+$/
  }

  email => {
    type => 'string',
    transform => sub { lc(trim($_[0])) },  # normalize email
    matches => qr/^[^@\s]+\@[^@\s]+\.[^@\s]+$/
  }

  # Array transformations
  tags => {
    type => 'arrayref',
    transform => sub { [map { lc($_) } @{$_[0]}] },  # lowercase all elements
    element_type => 'string'
  }

  keywords => {
    type => 'arrayref',
    transform => sub {
      my @arr = map { lc(trim($_)) } @{$_[0]};
      my %seen;
      return [grep { !$seen{$_}++ } @arr];  # remove duplicates
    }
  }

  # Numeric transformations
  quantity => {
    type => 'integer',
    transform => sub { int($_[0] + 0.5) },  # round to nearest integer
    min => 1
  }

  # Sanitization
  slug => {
    type => 'string',
    transform => sub {
      my $str = lc(trim($_[0]));
      $str =~ s/[^\w\s-]//g;  # remove special characters
      $str =~ s/\s+/-/g;      # replace spaces with hyphens
      return $str;
    },
    matches => qr/^[a-z0-9-]+$/
  }

  phone => {
    type => 'string',
    transform => sub {
      my $str = $_[0];
      $str =~ s/\D//g;  # remove all non-digits
      return $str;
    },
    matches => qr/^\d{10}$/
  }

The C<transform> function is applied to the value before any validation checks (C<min>/C<minimum>, C<max>,
C<matches>, C<callback>, etc.), ensuring that validation rules are checked against the cleaned data.

Transformations work with all parameter types including nested structures:

  user => {
    type => 'hashref',
    schema => {
      name => {
        type => 'string',
        transform => sub { trim($_[0]) }
      }, email => {
        type => 'string',
        transform => sub { lc(trim($_[0])) }
      }
    }
  }

Transformations can also be defined in custom types for reusability:

  my $custom_types = {
    email => {
      type => 'string',
      transform => sub { lc(trim($_[0])) },
      matches => qr/^[^@\s]+\@[^@\s]+\.[^@\s]+$/
    }
  };

Note that the transformed value is what gets returned in the validated result and is what
subsequent validation rules will check against. If a transformation might fail, ensure it
handles edge cases appropriately.
It is the responsibility of the transformer to ensure that the type of the returned value is correct,
since that is what will be validated.

Many validators also allow a code ref to be passed so that you can create your own, conditional validation rule, e.g.:

  $schema = {
    age => {
      type => 'integer',
      min => sub {
          my ($value, $all_params) = @_;
          return $all_params->{country} eq 'US' ? 21 : 18;
      }
    }
  }

=item * C<validator>

A synonym of C<validate>, for compatibility with L<Data::Processor>.

=item * C<cross_validation>

A reference to a hash that defines validation rules that depend on more than one parameter.
Cross-field validations are performed after all individual parameter validations have passed,
allowing you to enforce business logic that requires checking relationships between different fields.

Each cross-validation rule is a key-value pair where the key is a descriptive name for the validation
and the value is a code reference that accepts a hash reference of all validated parameters.
The subroutine should return C<undef> if the validation passes, or an error message string if it fails.

  my $schema = {
    password => { type => 'string', min => 8 },
    password_confirm => { type => 'string' }
  };

  my $cross_validation = {
    passwords_match => sub {
      my $params = shift;
      return $params->{password} eq $params->{password_confirm}
        ? undef : "Passwords don't match";
    }
  };

  my $validated = validate_strict(
    schema => $schema,
    input => $input,
    cross_validation => $cross_validation
  );

Common use cases include password confirmation, date range validation, numeric comparisons,
and conditional requirements:

  # Date range validation
  my $cross_validation = {
    date_range_valid => sub {
      my $params = shift;
      return $params->{start_date} le $params->{end_date}
        ? undef : "Start date must be before or equal to end date";
    }
  };

  # Price range validation
  my $cross_validation = {
    price_range_valid => sub {
      my $params = shift;
      return $params->{min_price} <= $params->{max_price}
        ? undef : "Minimum price must be less than or equal to maximum price";
    }
  };

  # Conditional required field
  my $cross_validation = {
    address_required_for_delivery => sub {
      my $params = shift;
      if ($params->{shipping_method} eq 'delivery' && !$params->{delivery_address}) {
        return "Delivery address is required when shipping method is 'delivery'";
      }
      return undef;
    }
  };

Multiple cross-validations can be defined in the same hash, and they are all checked in order.
If any cross-validation fails, the function will C<croak> with the error message returned by the validation:

  my $cross_validation = {
    passwords_match => sub {
      my $params = shift;
      return $params->{password} eq $params->{password_confirm}
        ? undef : "Passwords don't match";
    },
    emails_match => sub {
      my $params = shift;
      return $params->{email} eq $params->{email_confirm}
        ? undef : "Email addresses don't match";
    },
    age_matches_birth_year => sub {
      my $params = shift;
      my $current_year = (localtime)[5] + 1900;
      my $calculated_age = $current_year - $params->{birth_year};
      return abs($calculated_age - $params->{age}) <= 1
        ? undef : "Age doesn't match birth year";
    }
  };

Cross-validations receive the parameters after individual validation and transformation have been applied,
so you can rely on the data being in the correct format and type:

  my $schema = {
    email => {
      type => 'string',
      transform => sub { lc($_[0]) }  # Lowercased before cross-validation
    },
    email_confirm => {
      type => 'string',
      transform => sub { lc($_[0]) }
    }
  };

  my $cross_validation = {
    emails_match => sub {
      my $params = shift;
      # Both emails are already lowercased at this point
      return $params->{email} eq $params->{email_confirm}
        ? undef : "Email addresses don't match";
    }
  };

Cross-validations can access nested structures and optional fields:

  my $cross_validation = {
    guardian_required_for_minors => sub {
      my $params = shift;
      if ($params->{user}{age} < 18 && !$params->{guardian}) {
        return "Guardian information required for users under 18";
      }
      return undef;
    }
  };

All cross-validations must pass for the overall validation to succeed.

=item * metadata

Fields starting with <_> are generated by L<App::Test::Generator::SchemaExtractor>,
and are currently ignored.

=item * C<semantic>

A hint about the semantic meaning of the parameter value.
Supported values: C<unix_timestamp>, C<identifier>, C<class_name>, C<filename>.

  ts     => { type => 'integer', semantic => 'unix_timestamp' }
  func   => { type => 'string',  semantic => 'identifier' }
  module => { type => 'string',  semantic => 'class_name' }
  file   => { type => 'string',  semantic => 'filename' }

When C<semantic> is C<unix_timestamp>, the value must be a non-negative integer no greater than
C<2147483647> (i.e. a valid 32-bit Unix epoch timestamp).
Values outside this range cause the function to C<croak>.

When C<semantic> is C<identifier>, the value must match C</\A[A-Za-z_]\w*\z/>, a single
valid Perl bareword identifier.  Package separators (C<::>) are not permitted; use
C<class_name> for those.

When C<semantic> is C<class_name>, the value must match
C</\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/>, a syntactically valid Perl class name such
as C<'Foo'> or C<'Foo::Bar::Baz'>.  The class does not need to be loaded.

When C<semantic> is C<filename>, the value must be a single path component:
non-empty, not C<.> or C<..>, containing neither C</> nor a NUL byte, and at most 255
bytes long when encoded as UTF-8.  Directory parts are rejected, so it is safe against
path traversal such as C<../../etc/passwd>.  It does not check that the file exists, and
it does not reject characters that are only illegal on some platforms (such as C<:> on Windows).

Unknown semantic values emit a warning but do not cause an error.

=item * C<relationships>

A reference to an array that defines validation rules based on relationships between parameters.
Relationship validations are performed after all individual parameter validations have passed,
but before cross-validations.

Each relationship is a hash reference with a C<type> field and additional fields depending on the type:

=over 4

=item * B<mutually_exclusive>

Parameters that cannot be specified together.

  relationships => [
    {
      type => 'mutually_exclusive',
      params => ['file', 'content'],
      description => 'Cannot specify both file and content'
    }
  ]

=item * B<required_group>

At least one parameter from the group must be specified.

  relationships => [
    {
      type => 'required_group',
      params => ['id', 'name'],
      logic => 'or',
      description => 'Must specify either id or name'
    }
  ]

=item * B<conditional_requirement>

If one parameter is specified, another becomes required.

  relationships => [
    {
      type => 'conditional_requirement',
      if => 'async',
      then_required => 'callback',
      description => 'When async is specified, callback is required'
    }
  ]

=item * B<dependency>

One parameter requires another to be present.

  relationships => [
    {
      type => 'dependency',
      param => 'port',
      requires => 'host',
      description => 'port requires host to be specified'
    }
  ]

=item * B<value_constraint>

Specific value requirements between parameters.

  relationships => [
    {
      type => 'value_constraint',
      if => 'ssl',
      then => 'port',
      operator => '==',
      value => 443,
      description => 'When ssl is specified, port must equal 443'
    }
  ]

=item * B<value_conditional>

Parameter required when another has a specific value.

  relationships => [
    {
      type => 'value_conditional',
      if => 'mode',
      equals => 'secure',
      then_required => 'key',
      description => "When mode equals 'secure', key is required"
    }
  ]

=back

If a parameter is optional and its value is C<undef>,
validation will be skipped for that parameter.

If the validation fails, the function will C<croak> with an error message describing the validation failure.

If the validation is successful, the function will return a reference to a new hash containing the validated and (where applicable) coerced parameters.  Integer and number parameters will be coerced to their respective types.

The C<description> field is optional but recommended for clearer error messages.

=back

=head3 API SPECIFICATION

=head4 Input

  {
      schema                    => { type => ['hashref', 'arrayref'] },   # or members
      input                     => { type => ['hashref', 'arrayref'] },   # or args
      description               => { type => 'string',  optional => 1 },
      custom_types              => { type => 'hashref', optional => 1 },
      unknown_parameter_handler => { type => 'string',  optional => 1,
                                     memberof => ['die', 'warn', 'ignore'] },
      logger                    => { type => 'object',  optional => 1, can => ['error', 'warn'] },
      relationships             => { type => 'arrayref', optional => 1 },
      cross_validation          => { type => 'hashref', optional => 1 },
  }

The arguments may be passed as a list of key/value pairs or as a single hashref.
A hashref C<input> is validated as named parameters; an arrayref C<input> is validated as
positional parameters, in which case every parameter in the schema needs a C<position>.

=head4 Output

  { type => 'hashref' }

A new hashref of the validated and coerced parameters, keyed by canonical parameter name.
It croaks (or calls C<< $logger->error >> and then croaks) on the first validation failure.

=head2 Example Usage

  my $schema = {
    host => { type => 'string' },
    port => { type => 'integer' },
    ssl => { type => 'boolean' },
    file => { type => 'string', optional => 1 },
    content => { type => 'string', optional => 1 }
  };

  my $relationships = [
    {
      type => 'mutually_exclusive',
      params => ['file', 'content']
    }, {
      type => 'required_group',
      params => ['host', 'file']
    },
    {
      type => 'dependency',
      param => 'port',
      requires => 'host'
    },
    {
      type => 'value_constraint',
      if => 'ssl',
      then => 'port',
      operator => '==',
      value => 443
    }
  ];

  my $validated = validate_strict(
    schema => $schema,
    input => $input,
    relationships => $relationships
  );

=head1 MIGRATION FROM LEGACY VALIDATORS

=head2 From L<Params::Validate>

    # Old style
    validate(@_, {
        name => { type => SCALAR },
        age => { type => SCALAR, regex => qr/^\d+$/ }
    });

    # New style
    validate_strict(
        schema => {	# or "members"
            name => 'string',
            age => { type => 'integer', min => 0 }
        },
        args => { @_ }
    );

=head2 From L<Type::Params>

    # Old style
    my ($name, $age) = validate_positional \@_, Str, Int;

    # New style - requires converting to named parameters first
    my %args = (name => $_[0], age => $_[1]);
    my $validated = validate_strict(
        schema => { name => 'string', age => 'integer' },
        args => \%args
    );

=cut

sub validate_strict
{
	local $_depth = $_depth + 1;
	Carp::croak('validate_strict: maximum call depth exceeded - possible infinite recursion in union-type schema')
		if $_depth > 20;

	# $params is only ever read, so a hashref argument need not be copied
	my $params = (ref($_[0]) eq 'HASH') ? $_[0] : { @_ };

	my $schema = $params->{'schema'} || $params->{'members'};
	my $args = $params->{'args'} || $params->{'input'};
	my $logger = $params->{'logger'};
	my $custom_types = $params->{'custom_types'};
	my $unknown_parameter_handler = $params->{'unknown_parameter_handler'};
	if(!defined($unknown_parameter_handler)) {
		if($params->{'carp_on_warn'}) {
			$unknown_parameter_handler = 'warn';
		} else {
			$unknown_parameter_handler = 'die';
		}
	}

	return $args if(!defined($schema));	# No schema, allow all arguments

	# Accept arrayref schema: [{ name=>'param', type=>'...', ... }, ...]
	# Normalise to the standard named-parameter hashref form before further processing.
	if(ref($schema) eq 'ARRAY') {
		$schema = _schema_from_arrayref($schema, $logger);
	}

	# Check if schema and args are references to hashes
	if(ref($schema) ne 'HASH') {
		_error($logger, 'validate_strict: schema must be a hash reference');
	}

	# Inspired by Data::Processor
	my $schema_description = $params->{'description'} || 'validate_strict';
	my $error_msg = $params->{'error_msg'};

	if($schema->{'members'} && ($schema->{'description'} || $schema->{'error_msg'})) {
		$schema_description = $schema->{'description'};
		$error_msg = $schema->{'error_msg'};
		$schema = $schema->{'members'};
		# The members value may also be in arrayref form
		if(ref($schema) eq 'ARRAY') {
			$schema = _schema_from_arrayref($schema, $logger);
		}
	}

	if(exists($params->{'args'}) && (!defined($args))) {
		$args = {};
	} elsif((ref($args) ne 'HASH') && (ref($args) ne 'ARRAY')) {
		_error($logger, $error_msg || "$schema_description: args must be a hash or array reference");
	}

	# A schema prepared by compile_schema carries pre-computed per-field records
	# that let simple fields bypass the generic rule interpreter below.  It is
	# honoured only when it describes exactly the schema now in hand and the
	# input is a named-argument hash.
	my $compiled = $params->{'_compiled'};
	my $fields;
	if($compiled && ref($args) eq 'HASH' && $schema == $compiled->{'schema'}) {
		$fields = $compiled->{'fields'};
	} else {
		$compiled = undef;
	}

	if(ref($args) eq 'HASH') {
		# Named args: build alias reverse-map first so aliased keys are not
		# treated as unknown parameters.  A compiled schema already knows
		# whether it has any aliases.
		my %_alias_to_canonical;
		if(!$compiled || $compiled->{'has_aliases'}) {
			foreach my $canonical (keys %{$schema}) {
				my $r = $schema->{$canonical};
				if(ref($r) eq 'HASH' && ref($r->{'aliases'}) eq 'ARRAY') {
					$_alias_to_canonical{$_} = $canonical for @{$r->{'aliases'}};
				}
			}
		}

		foreach my $key (keys %{$args}) {
			if(!exists($schema->{$key}) && !exists($_alias_to_canonical{$key})) {
				if($unknown_parameter_handler eq 'die') {
					_error($logger, "$schema_description: Unknown parameter '$key'");
				} elsif($unknown_parameter_handler eq 'warn') {
					_warn($logger, "$schema_description: Unknown parameter '$key'");
					next;
				} elsif($unknown_parameter_handler eq 'ignore') {
					if($logger) {
						$logger->debug(__PACKAGE__ . ": $schema_description: Unknown parameter '$key'");
					}
					next;
				} else {
					_error($logger, "$schema_description: '$unknown_parameter_handler' unknown_parameter_handler must be one of die, warn, ignore");
				}
			}
		}
	}

	# Find out if this routine takes positional arguments
	my $are_positional_args = -1;
	# compile_schema only prepares schemas that are not positional, so a compiled
	# schema supplies the answer and the detection loop has nothing to do.
	$are_positional_args = $compiled->{'positional'} if($compiled);
	foreach my $key ($compiled ? () : keys %{$schema}) {
		if(defined(my $rules = $schema->{$key})) {
			if(ref($rules) eq 'HASH') {
				if($rules->{'slurp'} && !defined($rules->{'position'})) {
					_error($logger, "::validate_strict: slurp parameter '$key' requires a 'position'");
				}
				if(!defined($rules->{'position'})) {
					if($are_positional_args == 1) {
						_error($logger, "::validate_strict: $key is missing position value");
					}
					$are_positional_args = 0;
					last;
				}
				$are_positional_args = 1;
			} else {
				$are_positional_args = 0;
				last;
			}
		} else {
			$are_positional_args = 0;
			last;
		}
	}

	my %validated_args;
	my %invalid_args;
	my $has_needs = 0;	# true if any parameter has a 'needs' rule
	foreach my $key (keys %{$schema}) {
		# Fast path: a field that compile_schema fully understood is validated
		# here without the generic interpreter.  It must produce exactly the same
		# result and error messages as the generic code below; t/compile_schema.t
		# checks the two against each other.  Fields it does not understand have no
		# record and fall through.
		if($fields && (my $f = $fields->{$key})) {
			my $value = $args->{$key};

			if(!exists($args->{$key})) {
				if($f->{'opt'}) {
					$validated_args{$key} //= $f->{'default'} if($f->{'has_default'});
					next;
				}
				_error($logger, "$schema_description: Required parameter $f->{label} is missing");
			}

			my $label = $f->{'label'};
			my $frules = $f->{'rules'};
			my $t = $f->{'t'};

			if($t == _T_STRING) {
				if(ref($value)) {
					_rule_error($logger, $frules, "$schema_description: Parameter $label must be a string");
				}
			} elsif($t == _T_INT) {
				if(defined($value)) {
					if(!Scalar::Util::looks_like_number($value) || ($value - $value) != 0 || $value != int($value)) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label ($value) must be an integer");
					}
					$value = int($value);
				}
			} elsif($t == _T_NUM) {
				if(defined($value)) {
					if(!Scalar::Util::looks_like_number($value)) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label must be a number");
					}
					$value = 0 + $value;
				}
			} elsif($t == _T_BOOL) {
				if(defined($value)) {
					if(defined(my $b = $Readonly::Values::Boolean::booleans{$value})) {
						$value = $b;
					} else {
						_rule_error($logger, $frules, "$schema_description: Parameter $label ($value) must be a boolean");
					}
				}
			} elsif($t == _T_ARRAY) {
				if(defined($value) && ref($value) ne 'ARRAY') {
					_rule_error($logger, $frules, "$schema_description: Parameter $label must be an arrayref, not " . ref($value));
				}
			} elsif($t == _T_HASH) {
				if(defined($value) && ref($value) ne 'HASH') {
					_rule_error($logger, $frules, "$schema_description: Parameter $label must be an hashref");
				}
			} elsif($t == _T_SCALAR) {
				if(defined($value) && ref($value)) {
					_rule_error($logger, $frules, "$schema_description: Parameter $label must be a scalar, not a " . ref($value) . ' reference');
				}
			} elsif($t == _T_CODE) {
				if(defined($value) && ref($value) ne 'CODE') {
					_rule_error($logger, $frules, "$schema_description: Parameter $label must be a coderef, not a ref to " . ref($value));
				}
			} else {	# _T_OBJECT
				if(defined($value) && !Scalar::Util::blessed($value)) {
					_rule_error($logger, $frules, "$schema_description: Parameter $label must be an object");
				}
			}

			my $chars;	# the character count, computed at most once for min and max
			if(defined(my $min = $f->{'min'})) {
				my $mk = $f->{'mk'};
				if($mk eq 's') {
					if(!defined($value)) {
						if($min > 0 && !$f->{'opt'}) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label is undefined, but must be at least $min character" . ($min == 1 ? '' : 's'));
						}
					} elsif(defined(my $len = ($chars = _number_of_characters($value)))) {
						if($len < $min) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label too short, ($len characters), must be at least $min characters");
						}
					} else {
						_rule_error($logger, $frules, "$schema_description: Parameter $label can't be decoded");
					}
				} elsif($mk eq 'a') {
					if(!defined($value)) {
						if($min > 0 && !$f->{'opt'}) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label is undefined, but must have at least $min member" . ($min > 1 ? 's' : ''));
						}
					} elsif(scalar(@{$value}) < $min) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label must have at least $min member" . (($min > 1) ? 's' : ''));
					}
				} elsif($mk eq 'h') {
					if(!defined($value)) {
						if($min > 0 && !$f->{'opt'}) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label is undefined, but must contain at least $min keys");
						}
					} elsif(scalar(keys(%{$value})) < $min) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label must contain at least $min keys");
					}
				} else {	# 'n': integer, number or float
					if(!defined($value)) {
						if($min > 0 && !$f->{'opt'}) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label is undefined, but must be at least $min");
						}
					} elsif(Scalar::Util::looks_like_number($value)) {
						if($value < $min) {
							if($frules->{'error_msg'}) {
								_error($logger, $frules->{'error_msg'});
							} elsif(($f->{'tname'} eq 'integer') && ($value == 0)) {
								_error($logger, "$schema_description: Parameter $label ($value) must be a positive number");
							} elsif(($f->{'tname'} eq 'integer') && ($value == 1)) {
								_error($logger, "$schema_description: Parameter $label ($value) must be a positive, non-zero number");
							} else {
								_error($logger, "$schema_description: Parameter $label ($value) must be at least $min");
							}
						}
					} else {
						_rule_error($logger, $frules, "$schema_description: Parameter $label ($value) must be a number");
					}
				}
			}

			if(defined(my $max = $f->{'max'}) && defined($value)) {
				my $mk = $f->{'mk'};
				if($mk eq 's') {
					if(defined(my $len = $chars // _number_of_characters($value))) {
						if($len > $max) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label too long, ($len characters), must be no longer than $max");
						}
					} else {
						_rule_error($logger, $frules, "$schema_description: Parameter $label can't be decoded");
					}
				} elsif($mk eq 'a') {
					if(scalar(@{$value}) > $max) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label must contain no more than $max items");
					}
				} elsif($mk eq 'h') {
					if(scalar(keys(%{$value})) > $max) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label must contain no more than $max keys");
					}
				} else {	# 'n': integer, number or float
					if(Scalar::Util::looks_like_number($value)) {
						if($value > $max) {
							if($frules->{'error_msg'}) {
								_error($logger, $frules->{'error_msg'});
							} elsif(($f->{'tname'} eq 'integer') && ($value == 0)) {
								_error($logger, "$schema_description: Parameter $label ($value) must be a negative number");
							} elsif(($f->{'tname'} eq 'integer') && ($value == -1)) {
								_error($logger, "$schema_description: Parameter $label ($value) must be a negative, non-zero number");
							} else {
								_error($logger, "$schema_description: Parameter $label ($value) must be no more than $max");
							}
						}
					} else {
						_rule_error($logger, $frules, "$schema_description: Parameter $label ($value) must be a number");
					}
				}
			}

			if(defined($value)) {
				if(my $re = $f->{'re'}) {
					# As in the generic 'matches' handler, a failed match is raised
					# inside an eval and then re-raised wrapped, so the messages agree.
					eval {
						if($value !~ $re) {
							_rule_error($logger, $frules, "$schema_description: Parameter $label ($value) must match pattern '$re'");
						}
						1;
					};
					if($@) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label regex '$f->{match_src}' error: $@");
					}
				}
				if(my $list = $f->{'list'}) {
					unless(_value_in_list($value, $list, $f->{'type'}, $frules->{'case_sensitive'})) {
						_rule_error($logger, $frules, "$schema_description: Parameter $label ($value) must be one of ", join(', ', @{$list}));
					}
				}
			}

			$validated_args{$key} = $value;
			next;
		}

		my $rules = $schema->{$key};

		# For named-arg schemas: resolve which input key provides this parameter.
		# If the canonical name is absent, try each alias in order.
		my $lookup_key = $key;
		if($are_positional_args != 1 && ref($rules) eq 'HASH'
		   && ref($rules->{'aliases'}) eq 'ARRAY'
		   && !exists($args->{$key})) {
			for my $alias (@{$rules->{'aliases'}}) {
				if(exists($args->{$alias})) {
					$lookup_key = $alias;
					last;
				}
			}
		}

		my $value;
		if($are_positional_args == 1) {
			if(ref($args) ne 'ARRAY') {
				_error($logger, "::validate_strict: position $rules->{position} given for '$key', but args isn't an array");
			}
			if(ref($rules) eq 'HASH' && $rules->{'slurp'}) {
				my $pos = $rules->{'position'};
				$value = [@{$args}[$pos .. $#$args]];
			} else {
				$value = $args->[$rules->{'position'}];
			}
		} else {
			$value = $args->{$lookup_key};
		}

		if(!defined($rules)) {	# Allow anything
			$validated_args{$key} = $value;
			next;
		}

		# If rules are a simple type string
		if(ref($rules) eq '') {
			$rules = { type => $rules };
		}

		$has_needs = 1 if(ref($rules) eq 'HASH' && defined($rules->{'needs'}));

		my $is_optional = 0;

		my $rule_description = $schema_description;	# Can be overridden in each element
		my $param_label = "'$key'";

		if(ref($rules) eq 'HASH') {
			if(exists($rules->{'description'})) {
				$param_label = "'$key' ($rules->{description})";
			}
			# For stringref: validate and dereference before transform so that
			# transform (and all subsequent rule handlers) see the plain string.
			# Preserve the original ref so optional => CODE receives what the caller passed.
			my $pre_deref_value = $value;
			my $is_stringref_type = defined($value) && defined($rules->{'type'}) && !ref($rules->{'type'}) && lc($rules->{'type'}) eq 'stringref';
			if($is_stringref_type) {
				if(ref($value) ne 'SCALAR') {
					my $got = ref($value) ? 'a ' . ref($value) . ' reference' : 'a plain scalar';
					_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a string reference, not $got");
				}
				$value = ${$value};
			}
			if($rules->{'transform'} && defined($value)) {
				if(ref($rules->{'transform'}) eq 'CODE') {
					$value = &{$rules->{'transform'}}($value);
				} else {
					_error($logger, "$rule_description: transforms must be a code ref");
				}
			}
			if(exists($rules->{optional})) {
				if(ref($rules->{'optional'}) eq 'CODE') {
					# For stringref the coderef receives the original SCALAR ref (what
					# the caller supplied), not the internally-dereferenced plain string.
					# For all other types the post-transform value is passed, as before.
					my $opt_arg = $is_stringref_type ? $pre_deref_value : $value;
					$is_optional = &{$rules->{optional}}($opt_arg, $args);
				} else {
					$is_optional = $rules->{'optional'};
				}
			} elsif($rules->{nullable}) {
				$is_optional = $rules->{'nullable'};
			} elsif(defined($rules->{'type'}) && !ref($rules->{'type'}) && lc($rules->{'type'}) eq 'void') {
				$is_optional = 1;
			} elsif($rules->{'slurp'}) {
				$is_optional = 1;
			}
		}

		# Handle optional parameters
		if((ref($rules) eq 'HASH') && $is_optional) {
			my $missing;
			if($are_positional_args == 1) {
				# A slurp parameter is never missing: at worst it yields an empty arrayref.
				$missing = $rules->{'slurp'} ? 0 : !defined($args->[$rules->{position}]);
			} else {
				$missing = !exists($args->{$lookup_key});
			}
			if($missing) {
				if($are_positional_args == 1) {
					if(scalar(@{$args}) < $rules->{'position'}) {
						# arg array is too short, so it must be missing
						_error($logger, "$rule_description: Required parameter $param_label is missing");
						_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
					}
				}
				if(exists($rules->{'default'})) {
					# Populate missing optional parameters with the specified output values
					$validated_args{$key} //= $rules->{'default'};
					next;	# default wins; do not fall through to the schema branch
				}

				if($rules->{'schema'}) {
					$value = _apply_nested_defaults({}, $rules->{'schema'});
					next unless scalar(%{$value});
					# The nested schema has a default value
				} else {
					next;	# optional and missing
				}
			}
		} elsif((ref($args) eq 'HASH') && !exists($args->{$lookup_key})) {
			# The parameter is required
			# Use exists rather than defined, so that an undefined value can be passed, but the key is there
			_error($logger, "$rule_description: Required parameter $param_label is missing");
		}

		# Normalise union type shorthand: { type => ['string', 'integer'], ... }
		# or pipe-separated string { type => 'string|integer' }
		# into the array-of-rules form that the ARRAY handler below already supports.
		# Each candidate type inherits all other constraints from the parent rule
		# (min, max, matches, optional, etc.) so they are each fully validated.
		# Must run after optional/transform handling above but before rule dispatch below.
		if(ref($rules) eq 'HASH' && !ref($rules->{'type'}) && defined($rules->{'type'}) && index($rules->{'type'}, '|') >= 0) {
			$rules = { %$rules, type => [ split /\s*\|\s*/, $rules->{'type'} ] };
		}
		if(ref($rules) eq 'HASH' && ref($rules->{'type'}) eq 'ARRAY') {
			my %base = %{$rules};
			my @type_list = @{delete $base{'type'}};
			if(!@type_list) {
				_error($logger, "$rule_description: Parameter $param_label: union type list must not be empty");
			}
			# Expand into one full rule hash per candidate type
			$rules = [ map { { %base, type => $_ } } @type_list ];
		}

		# Validate based on rules
		if(ref($rules) eq 'HASH') {
			if(defined(my $min = $rules->{'min'} // $rules->{'minimum'}) && defined(my $max = $rules->{'max'})) {
				if($min > $max) {
					_error($logger, "validate_strict($key): min must be <= max ($min > $max)");
				}
			}

			# memberof and its synonym enum cannot be combined with min or max
			if($rules->{'memberof'} || $rules->{'enum'} || $rules->{'values'}) {
				if(defined(my $min = $rules->{'min'} // $rules->{'minimum'})) {
					_error($logger, "validate_strict($key): min ($min) makes no sense with memberof/enum/values");
				}
				if(defined(my $max = $rules->{'max'})) {
					_error($logger, "validate_strict($key): max ($max) makes no sense with memberof/enum/values");
				}
			}

			foreach my $rule_name ('type', grep { $_ ne 'type' } keys %$rules) {
				my $rule_value = $rules->{$rule_name};

				if((ref($rule_value) eq 'CODE')
					&& ($rule_name ne 'validate')
					&& ($rule_name ne 'callback')
					&& ($rule_name ne 'validator')
					&& ($rule_name ne 'transform')	# already applied before this loop
					&& ($rule_name ne 'optional')) {	# already applied before this loop
					$rule_value = &{$rule_value}($value, $args);
				}

				# Better OOP, the routine has been given an object rather than a scalar
				if(ref($rule_value) && Scalar::Util::blessed($rule_value) && $rule_value->can('as_string')) {
					$rule_value = $rule_value->as_string();
				}

				if($rule_name eq 'type') {
					my $type = lc($rule_value);

					if(($type eq 'string') || ($type eq 'str')) {
						if(ref($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a string");
						}
						unless((ref($value) eq '') || (defined($value) && length($value))) {	# Allow undef for optional strings
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a string");
						}
					} elsif(($type eq 'integer') || ($type eq 'int')) {
						if(!defined($value)) {
							next;	# Skip if number is undefined
						}
						if(!Scalar::Util::looks_like_number($value) || ($value - $value) != 0 || $value != int($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must be an integer");
						}
						$value = int($value); # Coerce to integer
					} elsif(($type eq 'number') || ($type eq 'float') || ($type eq 'num') || ($type eq 'double')) {
						if(!defined($value)) {
							next;	# Skip if number is undefined
						}
						if(!Scalar::Util::looks_like_number($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a number");
						}
						# $value = eval $value; # Coerce to number (be careful with eval)
						$value = 0 + $value;	# Numeric coercion
					} elsif($type eq 'arrayref') {
						if(!defined($value)) {
							next;	# Skip if arrayref is undefined
						}
						if(ref($value) ne 'ARRAY') {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be an arrayref, not " . ref($value));
						}
					} elsif($type eq 'hashref') {
						if(!defined($value)) {
							next;	# Skip if hashref is undefined
						}
						if(ref($value) ne 'HASH') {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be an hashref");
						}
					} elsif($type eq 'scalar') {
						if(!defined($value)) {
							next;	# Skip if undefined
						}
						if(ref($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a scalar, not a " . ref($value) . ' reference');
						}
					} elsif($type eq 'scalarref') {
						if(!defined($value)) {
							next;	# Skip if undefined
						}
						if(ref($value) ne 'SCALAR') {
							my $got = ref($value) ? 'a ' . ref($value) . ' reference' : 'a plain scalar';
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a scalar reference, not $got");
						}
					} elsif($type eq 'stringref') {
						if(!defined($value)) {
							next;	# Skip if undefined
						}
						# The early-deref block validated the SCALAR ref and set $value to the
						# plain string.  If transform subsequently returned a reference, reject it.
						if(ref($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label stringref transform must return a plain string, not a " . ref($value) . ' reference');
						}
					} elsif($type eq 'void') {
						if(scalar(keys %{$schema}) != 1) {
							_error($logger, "$rule_description: type 'void' requires exactly one parameter in the schema");
						}
						if(defined($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be undef (void type accepts no value)");
						}
					} elsif(($type eq 'boolean') || ($type eq 'bool')) {
						if(!defined($value)) {
							next;	# Skip if bool is undefined
						}
						if(defined(my $b = $Readonly::Values::Boolean::booleans{$value})) {
							$value = $b;
						} else {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must be a boolean");
						}
					} elsif($type eq 'coderef') {
						if(!defined($value)) {
							next;	# Skip if code is undefined
						}
						if(ref($value) ne 'CODE') {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a coderef, not a ref to " . ref($value));
						}
					} elsif($type eq 'regex') {
						if(!defined($value)) {
							next;
						}
						if(ref($value) ne 'Regexp') {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a compiled regex (qr//)" .
								(ref($value) ? ", not a " . ref($value) . " reference" : ", not a plain scalar"));
						}
					} elsif($type eq 'handle') {
						if(!defined($value)) {
							next;
						}
						my $is_handle = 0;
						if(ref($value) eq 'GLOB' && defined(fileno($value))) {
							$is_handle = 1;
						} elsif(Scalar::Util::blessed($value) && $value->isa('IO::Handle')) {
							$is_handle = 1;
						} else {
							$is_handle = defined(eval { fileno($value) });
						}
						unless($is_handle) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a file handle");
						}
					} elsif($type eq 'arraylike') {
						if(!defined($value)) {
							next;
						}
						unless(ref($value) eq 'ARRAY' || (Scalar::Util::blessed($value) && overload::Method($value, '@{}'))) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be an array reference or array-like object");
						}
					} elsif($type eq 'hashlike') {
						if(!defined($value)) {
							next;
						}
						unless(ref($value) eq 'HASH' || (Scalar::Util::blessed($value) && overload::Method($value, '%{}'))) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a hash reference or hash-like object");
						}
					} elsif($type eq 'codelike') {
						if(!defined($value)) {
							next;
						}
						unless(ref($value) eq 'CODE' || (Scalar::Util::blessed($value) && overload::Method($value, '&{}'))) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a code reference or code-like object");
						}
					} elsif($type eq 'invocant') {
						if(!defined($value)) {
							next;
						}
						unless(Scalar::Util::blessed($value) || (!ref($value) && $value =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be a blessed object or a class name");
						}
					} elsif($type eq 'object') {
						if(!defined($value)) {
							next;	# Skip if object is undefined
						}
						if(!Scalar::Util::blessed($value)) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must be an object");
						}
					} elsif(my $custom_type = $custom_types->{$type}) {
						if($custom_type->{'transform'}) {
							# The custom type has a transform embedded within it
							if(ref($custom_type->{'transform'}) eq 'CODE') {
								$value = &{$custom_type->{'transform'}}($value);
							} else {
								_error($logger, "$rule_description: transforms must be a code ref");
							}
						}
						validate_strict({ input => { $key => $value }, schema => { $key => $custom_type }, custom_types => $custom_types });
					} else {
						_error($logger, "$rule_description: Unknown type '$type'");
					}
				} elsif(($rule_name eq 'min') || ($rule_name eq 'minimum')) {
					if(!defined($rules->{'type'})) {
						_error($logger, "$rule_description: Don't know type of $param_label to determine its minimum value $rule_value");
					}
					my $type = lc($rules->{'type'});
					if(exists($custom_types->{$type}->{'min'}) || exists($custom_types->{$type}->{minimum})) {
						$rule_value = $custom_types->{$type}->{'min'} // $custom_types->{$type}->{minimum};
						$type = $custom_types->{$type}->{'type'};
					}
					if(($type eq 'string') || ($type eq 'str') || ($type eq 'stringref')) {
						if($rule_value < 0) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label has meaningless minimum value that is less than zero");
						}
						if(!defined($value)) {
							if($rule_value > 0 && !$is_optional) {
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label is undefined, but must be at least $rule_value character" . ($rule_value == 1 ? '' : 's'));
								$invalid_args{$key} = 1;
							}
							next;
						}
						if(defined(my $len = _number_of_characters($value))) {
							if($len < $rule_value) {
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label too short, ($len characters), must be at least $rule_value characters");
								$invalid_args{$key} = 1;
							}
						} else {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label can't be decoded");
							$invalid_args{$key} = 1;
						}
					} elsif($type eq 'arrayref') {
						if(!defined($value)) {
							if($rule_value > 0 && !$is_optional) {
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label is undefined, but must have at least $rule_value member" . ($rule_value > 1 ? 's' : ''));
								$invalid_args{$key} = 1;
							}
							next;
						}
						if(scalar(@{$value}) < $rule_value) {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label must have at least $rule_value member" . (($rule_value > 1) ? 's' : ''));
						$invalid_args{$key} = 1;
					}
					} elsif($type eq 'hashref') {
						if(!defined($value)) {
							if($rule_value > 0 && !$is_optional) {
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label is undefined, but must contain at least $rule_value keys");
								$invalid_args{$key} = 1;
							}
							next;
						}
						if(scalar(keys(%{$value})) < $rule_value) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must contain at least $rule_value keys");
							$invalid_args{$key} = 1;
						}
					} elsif(($type eq 'integer') || ($type eq 'number') || ($type eq 'float')) {
						if(!defined($value)) {
							if($rule_value > 0 && !$is_optional) {
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label is undefined, but must be at least $rule_value");
								$invalid_args{$key} = 1;
							}
							next;
						}
						if(Scalar::Util::looks_like_number($value)) {
							if($value < $rule_value) {
								if($rules->{'error_msg'}) {
									_error($logger, $rules->{'error_msg'});
								} elsif(($type eq 'integer') && ($value == 0)) {
									_error($logger, "$rule_description: Parameter $param_label ($value) must be a positive number");
								} elsif(($type eq 'integer') && ($value == 1)) {
									_error($logger, "$rule_description: Parameter $param_label ($value) must be a positive, non-zero number");
								} else {
									_error($logger, "$rule_description: Parameter $param_label ($value) must be at least $rule_value");
								}
								$invalid_args{$key} = 1;
								next;
							}
						} else {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must be a number");
							_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label of type '$type' has meaningless min value $rule_value");
					}
				} elsif($rule_name eq 'max') {
					if(!defined($rules->{'type'})) {
						_error($logger, "$rule_description: Don't know type of $param_label to determine its maximum value $rule_value");
					}
					my $type = lc($rules->{'type'});
					if(exists($custom_types->{$type}->{'max'})) {
						$rule_value = $custom_types->{$type}->{'max'};
						$type = $custom_types->{$type}->{'type'};
					}
					if(($type eq 'string') || ($type eq 'str') || ($type eq 'stringref')) {
						if(!defined($value)) {
							next;	# Skip if string is undefined
						}
						if(defined(my $len = _number_of_characters($value))) {
							if($len > $rule_value) {
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label too long, ($len characters), must be no longer than $rule_value");
								$invalid_args{$key} = 1;
							}
						} else {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label can't be decoded");
							$invalid_args{$key} = 1;
						}
					} elsif($type eq 'arrayref') {
						if(!defined($value)) {
							next;	# Skip if string is undefined
						}
						if(scalar(@{$value}) > $rule_value) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must contain no more than $rule_value items");
							$invalid_args{$key} = 1;
						}
					} elsif($type eq 'hashref') {
						if(!defined($value)) {
							next;	# Skip if hash is undefined
						}
						if(scalar(keys(%{$value})) > $rule_value) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label must contain no more than $rule_value keys");
							$invalid_args{$key} = 1;
						}
					} elsif(($type eq 'integer') || ($type eq 'number') || ($type eq 'float')) {
						if(!defined($value)) {
							next;	# Skip if hash is undefined
						}
						if(Scalar::Util::looks_like_number($value)) {
							if($value > $rule_value) {
								if($rules->{'error_msg'}) {
									_error($logger, $rules->{'error_msg'});
								} elsif(($type eq 'integer') && ($value == 0)) {
									_error($logger, "$rule_description: Parameter $param_label ($value) must be a negative number");
								} elsif(($type eq 'integer') && ($value == -1)) {
									_error($logger, "$rule_description: Parameter $param_label ($value) must be a negative, non-zero number");
								} else {
									_error($logger, "$rule_description: Parameter $param_label ($value) must be no more than $rule_value");
								}
								$invalid_args{$key} = 1;
								next;
							}
						} else {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must be a number");
							_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label of type '$type' has meaningless max value $rule_value");
					}
				} elsif(($rule_name eq 'matches') || ($rule_name eq 'regex')) {
					if(!defined($value)) {
						next;	# Skip if string is undefined
					}
					eval {
						my $re = (ref($rule_value) eq 'Regexp') ? $rule_value : qr/\Q$rule_value\E/;
						if(($rules->{'type'} eq 'arrayref') || ($rules->{'type'} eq 'ArrayRef')) {
							# all{} short-circuits on first failure and allocates no temp array
							unless(all { $_ =~ $re } @{$value}) {
								_rule_error($logger, $rules, "$rule_description: All members of parameter $param_label [", join(', ', @{$value}), "] must match pattern '$rule_value'");
							}
						} elsif($value !~ $re) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must match pattern '$re'");
						}
						1;
					};
					if($@) {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label regex '$rule_value' error: $@");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'nomatch') {
					if(!defined($value)) {
						next;	# Skip if string is undefined
					}
					# Compile string patterns with \Q...\E so metacharacters are
					# treated as literals, matching the behaviour of 'matches'.
					my $re = (ref($rule_value) eq 'Regexp') ? $rule_value : qr/\Q$rule_value\E/;
					eval {
						if(($rules->{'type'} eq 'arrayref') || ($rules->{'type'} eq 'ArrayRef')) {
							# any{} short-circuits on first match and allocates no temp array
							if(any { $_ =~ $re } @{$value}) {
								_rule_error($logger, $rules, "$rule_description: No member of parameter $param_label [", join(', ', @{$value}), "] must match pattern '$rule_value'");
							}
						} elsif($value =~ $re) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must not match pattern '$rule_value'");
							$invalid_args{$key} = 1;
						}
						1;
					};
					if($@) {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label regex '$rule_value' error: $@");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'bnf') {
					if(!defined($value)) {
						next;	# Skip if value is undefined
					}
					if(ref($rule_value) ne 'ARRAY') {
						_error($logger, "$rule_description: Parameter $param_label 'bnf' rule must be an arrayref of grammar lines");
					}
					require Params::Validate::Strict::BNF;
					my $matcher = Params::Validate::Strict::BNF::bnf_to_matcher($rule_value);
					unless($matcher->($value)) {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) does not match the BNF grammar");
						$invalid_args{$key} = 1;
					}
				} elsif(($rule_name eq 'memberof') || ($rule_name eq 'enum') || ($rule_name eq 'values')) {
					if(!defined($value)) {
						next;	# Skip if string is undefined
					}
					if(ref($rule_value) eq 'ARRAY') {
						unless(_value_in_list($value, $rule_value, $rules->{'type'} // '', $rules->{'case_sensitive'})) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must be one of ", join(', ', @{$rule_value}));
							$invalid_args{$key} = 1;
						}
					} else {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label rule ($rule_value) must be an array reference");
					}
				} elsif($rule_name eq 'notmemberof') {
					if(!defined($value)) {
						next;	# Skip if string is undefined
					}
					if(ref($rule_value) eq 'ARRAY') {
						if(_value_in_list($value, $rule_value, $rules->{'type'} // '', $rules->{'case_sensitive'})) {
							_rule_error($logger, $rules, "$rule_description: Parameter $param_label ($value) must not be one of ", join(', ', @{$rule_value}));
							$invalid_args{$key} = 1;
						}
					} else {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label rule ($rule_value) must be an array reference");
					}
				} elsif($rule_name eq 'isa') {
					if(!defined($value)) {
						next;	# Skip if object not given
					}
					if($rules->{'type'} eq 'object') {
						if(!$value->isa($rule_value)) {
							_error($logger, "$rule_description: Parameter $param_label must be a '$rule_value' object got a " . (ref($value) ? ref($value) : $value) . ' object instead');
							$invalid_args{$key} = 1;
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label has meaningless isa value $rule_value");
					}
				} elsif($rule_name eq 'can') {
					if(!defined($value)) {
						next;	# Skip if object not given
					}
					if(($rules->{'type'} eq 'object') || ($rules->{'type'} eq 'invocant')) {
						if(ref($rule_value) eq 'ARRAY') {
							# List of methods
							foreach my $method(@{$rule_value}) {
								if(!$value->can($method)) {
									_error($logger, "$rule_description: Parameter $param_label must be an object that understands the $method method");
									$invalid_args{$key} = 1;
								}
							}
						} elsif(!ref($rule_value)) {
							if(!$value->can($rule_value)) {
								_error($logger, "$rule_description: Parameter $param_label must be an object that understands the $rule_value method");
								$invalid_args{$key} = 1;
							}
						} else {
							_error($logger, "$rule_description: 'can' rule for Parameter $param_label must be either a scalar or an arrayref");
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label has meaningless can value '$rule_value' for parameter type $rules->{type}");
					}
				} elsif($rule_name eq 'classcan') {
					if(!defined($value)) {
						next;
					}
					if(ref($rule_value) && ref($rule_value) ne 'ARRAY') {
						_error($logger, "$rule_description: 'classcan' rule for Parameter $param_label must be either a scalar or an arrayref");
					}
					unless(!ref($value) && $value =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/) {
						$invalid_args{$key} = 1;
						_error($logger, "$rule_description: Parameter $param_label must be a valid class name");
						_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
					}
					foreach my $method (ref($rule_value) ? @{$rule_value} : ($rule_value)) {
						# Always a method call, so an overridden can() is respected
						unless($value->can($method)) {
							_error($logger, "$rule_description: Parameter $param_label ($value) must be a class that understands the $method method");
							$invalid_args{$key} = 1;
						}
					}
				} elsif($rule_name eq 'does') {
					if(!defined($value)) {
						next;	# Skip if object not given
					}
					if($rules->{'type'} eq 'object') {
						unless(Scalar::Util::blessed($value) && $value->DOES($rule_value)) {
							_error($logger, "$rule_description: Parameter $param_label must be an object that does '$rule_value'");
							$invalid_args{$key} = 1;
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label has meaningless does value '$rule_value' for parameter type $rules->{type}");
					}
				} elsif($rule_name eq 'classisa') {
					if(!defined($value)) {
						next;
					}
					unless(!ref($value) && $value =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/ && $value->isa($rule_value)) {
						_error($logger, "$rule_description: Parameter $param_label ($value) must be a class that isa '$rule_value'");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'subclass') {
					if(!defined($value)) {
						next;
					}
					unless(!ref($value) && $value =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/
						&& $value ne $rule_value && $value->isa($rule_value)) {
						_error($logger, "$rule_description: Parameter $param_label ($value) must be a strict subclass of '$rule_value'");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'classdoes') {
					if(!defined($value)) {
						next;
					}
					unless(!ref($value) && $value =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/ && $value->DOES($rule_value)) {
						_error($logger, "$rule_description: Parameter $param_label ($value) must be a class that does '$rule_value'");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'driver') {
					if(!defined($value)) {
						next;
					}
					unless(!ref($value) && $value =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/) {
						$invalid_args{$key} = 1;
						_error($logger, "$rule_description: Parameter $param_label must be a valid class name");
						_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
					}
					(my $file = $value) =~ s{::}{/}g;
					$file .= '.pm';
					eval { require $file };
					if($@) {
						$invalid_args{$key} = 1;
						_error($logger, "$rule_description: Parameter $param_label ($value) could not be loaded: $@");
						_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
					}
					unless($value->isa($rule_value)) {
						_error($logger, "$rule_description: Parameter $param_label ($value) must be a class that isa '$rule_value'");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'element_type') {
					if(($rules->{'type'} eq 'arrayref') || ($rules->{'type'} eq 'ArrayRef')) {
						my $type = $rule_value;
						my $custom_type = $custom_types->{$rule_value};
						if($custom_type && $custom_type->{'type'}) {
							$type = $custom_type->{'type'};
						}
						foreach my $member(@{$value}) {
							if($custom_type && $custom_type->{'transform'}) {
								# The custom type has a transform embedded within it
								if(ref($custom_type->{'transform'}) eq 'CODE') {
									$member = &{$custom_type->{'transform'}}($member);
								} else {
									_error($logger, "$rule_description: transforms must be a code ref");
								}
							}
							if(($type eq 'string') || ($type eq 'Str')) {
								if(ref($member)) {
									_rule_error($logger, $rules, "$param_label can only contain strings");
									$invalid_args{$key} = 1;
								}
							} elsif($type eq 'integer') {
								if(ref($member) || ($member =~ /\D/)) {
									_rule_error($logger, $rules, "$param_label can only contain integers (found $member)");
									$invalid_args{$key} = 1;
								}
							} elsif(($type eq 'number') || ($rule_value eq 'float')) {
								if(ref($member) || ($member !~ /^[-+]?(?:\d+(?:\.\d*)?|\.\d+)$/)) {
									_rule_error($logger, $rules, "$param_label can only contain numbers (found $member)");
									$invalid_args{$key} = 1;
								}
							} elsif($type eq 'object') {
								if(!Scalar::Util::blessed($member)) {
									_rule_error($logger, $rules, "$param_label can only contain objects (found $member)");
									$invalid_args{$key} = 1;
								}
							} else {
								_error($logger, "BUG: Add $type to element_type list");
							}
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label has meaningless element_type value $rule_value");
					}
				} elsif($rule_name eq 'element_isa') {
					if(($rules->{'type'} eq 'arrayref') || ($rules->{'type'} eq 'ArrayRef')) {
						foreach my $member (@{$value}) {
							unless(Scalar::Util::blessed($member) && $member->isa($rule_value)) {
								$invalid_args{$key} = 1;
								_rule_error($logger, $rules, "$rule_description: Parameter $param_label can only contain '$rule_value' objects");
								_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
							}
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label has meaningless element_isa value $rule_value");
					}
				} elsif($rule_name eq 'needs') {
					# Desugared into dependency relationships before validation finishes
				} elsif($rule_name eq 'optional') {
					# Already handled at the beginning of the loop
				} elsif($rule_name eq 'nullable') {
					# Already handled at the beginning of the loop (same as optional)
				} elsif($rule_name eq 'default') {
					# Handled earlier
				} elsif($rule_name eq 'error_msg') {
					# Handled inline
				} elsif($rule_name eq 'transform') {
					# Handled before the loop
				} elsif($rule_name eq 'case_sensitive') {
					# Handled inline
				} elsif($rule_name eq 'description') {
					# A la, Data::Processor
				} elsif($rule_name =~ /^_/) {
					# Ignore internal/metadata fields from schema extraction
				} elsif($rule_name eq 'semantic') {
					if($rule_value eq 'unix_timestamp') {
						if($value < 0 || $value > 2147483647) {
							_error($logger, "Invalid Unix timestamp: $value");
						}
					} elsif($rule_value eq 'identifier') {
						if(defined($value) && $value !~ /\A[A-Za-z_]\w*\z/) {
							_error($logger, "Invalid Perl identifier: $value");
						}
					} elsif($rule_value eq 'class_name') {
						if(defined($value) && $value !~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/) {
							_error($logger, "Invalid Perl class name: $value");
						}
					} elsif($rule_value eq 'filename') {
						if(defined($value)) {
							# A single path component, at most 255 bytes when encoded as UTF-8
							my $bytes = $value;
							utf8::encode($bytes);
							if(($value eq '') || ($value eq '.') || ($value eq '..')
							   || ($value =~ m{[/\0]}) || (length($bytes) > 255)) {
								_error($logger, "Invalid filename: $value");
							}
						}
					} else {
						_warn($logger, "semantic type $rule_value is not yet supported");
					}
				} elsif($rule_name eq 'schema') {
					# Nested schema Run the given schema against each element of the array
					if(($rules->{'type'} eq 'arrayref') || ($rules->{'type'} eq 'ArrayRef')) {
						if(ref($value) eq 'ARRAY') {
							foreach my $member(@{$value}) {
								# Distinguish two schema forms:
								# (a) Rule hash   - has a top-level 'type' key, e.g. { type=>'string', matches=>qr/.../ }
								#     => validate each element against that rule directly.
								# (b) Field-schema hash - keys are field names whose values are rule hashes,
								#     e.g. { name=>{type=>'string'}, age=>{type=>'integer'} }
								#     => validate each hashref element against the field schema directly.
								my $is_field_schema = (ref($rule_value) eq 'HASH') && !exists($rule_value->{'type'});
								my %inner = (custom_types => $custom_types);
								if($is_field_schema) {
									$inner{input}  = $member;
									$inner{schema} = $rule_value;
								} else {
									$inner{input}  = { $key => $member };
									$inner{schema} = { $key => $rule_value };
								}
								if(!validate_strict(\%inner)) {
									$invalid_args{$key} = 1;
								}
							}
						} elsif(defined($value)) {	# Allow undef for optional values
							_error($logger, "$rule_description: nested schema: Parameter '$value' must be an arrayref");
						}
					} elsif($rules->{'type'} eq 'hashref') {
						if(ref($rule_value) eq 'HASH') {
							# Apply nested defaults before validation
							my $nested_with_defaults = _apply_nested_defaults($value, $rule_value);
							if(scalar keys(%{$nested_with_defaults})) {
								if(my $new_args = validate_strict({ input => $nested_with_defaults, schema => $rule_value, custom_types => $custom_types })) {
									$value = $new_args;
								} else {
									$invalid_args{$key} = 1;
								}
							}
						} else {
							_error($logger, "$rule_description: nested schema: Parameter '$value' must be an hashref");
						}
					} else {
						_error($logger, "$rule_description: Parameter $param_label: 'schema' only supports arrayref and hashref, not $rules->{type}");
					}
				} elsif(($rule_name eq 'validate') || ($rule_name eq 'validator')) {
					if(ref($rule_value) eq 'CODE') {
						if(my $error = &{$rule_value}($args)) {
							_error($logger, "$rule_description: $param_label not valid: $error");
							$invalid_args{$key} = 1;
						}
					} else {
						# _error($logger, "$rule_description: Parameter $param_label: 'validate' only supports coderef, not $value");
						_error($logger, "$rule_description: Parameter $param_label: 'validate' only supports coderef, not " . ref($rule_value) // $rule_value);
					}
				} elsif ($rule_name eq 'callback') {
					# Custom validation code
					unless (defined &$rule_value) {
						_error($logger, "$rule_description: callback for $param_label must be a code reference");
					}
					my $res = $rule_value->($value, $args, $schema, $key);
					unless ($res) {
						_rule_error($logger, $rules, "$rule_description: Parameter $param_label failed custom validation");
						$invalid_args{$key} = 1;
					}
				} elsif($rule_name eq 'position') {
					if($rule_value < 0) {
						# A negative number always contains a non-digit ('-'), so the
						# /\D/ check below (and the positional detection) catch it first.
						_unreachable($logger);
					}
					if($rule_value =~ /\D/) {
						_error($logger, "$rule_description: Parameter $param_label: 'position' must be a positive integer");
					}
				} elsif($rule_name eq 'slurp') {
					if($rule_value && $are_positional_args != 1) {
						_error($logger, "$rule_description: Parameter $param_label: 'slurp' is only valid in positional-argument schemas (all parameters need a 'position')");
					}
					# Pre-processed: value was already collected as arrayref of remaining positional args
				} elsif($rule_name eq 'aliases') {
					# Pre-processed: alternative input-key names resolved during value fetch
				} else {
					_error($logger, "$rule_description: Unknown rule '$rule_name'");
				}
			}
		} elsif(ref($rules) eq 'ARRAY') {
			if(scalar(@{$rules})) {
				# An argument can be one of several different types.
				# This path handles both explicit array-of-rules schemas and the
				# normalised form of union type shorthand (type => ['a', 'b', ...]).
				my $rc = 0;
				my @types;
				foreach my $rule(@{$rules}) {
					if(ref($rule) ne 'HASH') {
						_error($logger, "$rule_description: Parameter $param_label rules must be a hash reference");
					}
					if(!defined($rule->{'type'})) {
						_error($logger, "$rule_description: Parameter $param_label is missing a type in an alternative");
					}
					push @types, $rule->{'type'};
					my $result;
					eval {
						$result = validate_strict({ input => { $key => $value }, schema => { $key => $rule }, logger => undef, custom_types => $custom_types });
					};
					if(!$@) {
						# Capture coercion performed by the successful sub-validation
						# (e.g. integer/number coercion) so the outer scope sees it.
						$value = $result->{$key} if(defined($result));
						$rc = 1;
						last;
					}
				}
				if(!$rc) {
					_error($logger, "$rule_description: Parameter $param_label must be one of " . join(', ', @types));
					$invalid_args{$key} = 1;
				}
			} else {
				_error($logger, "$rule_description: Parameter $param_label schema is empty arrayref");
			}
		} elsif(ref($rules)) {
			_error($logger, 'rules must be a hash reference or string');
		}

		$validated_args{$key} = $value;
	}

	# Validate parameter relationships
	my @relationships = ref($params->{'relationships'}) eq 'ARRAY' ? @{$params->{'relationships'}} : ();

	# Desugar per-parameter 'needs' into dependency relationships
	# (the sort, which keeps the relationship order stable, is only needed when
	# some parameter actually has a 'needs' rule)
	foreach my $name ($has_needs ? sort(keys %{$schema}) : ()) {
		my $rules = $schema->{$name};
		next unless(ref($rules) eq 'HASH' && defined($rules->{'needs'}));
		my $needs = $rules->{'needs'};
		if(ref($needs) && ref($needs) ne 'ARRAY') {
			_error($logger, "$schema_description: 'needs' for parameter '$name' must be a string or an arrayref");
		}
		foreach my $required (ref($needs) ? @{$needs} : ($needs)) {
			push @relationships, { type => 'dependency', param => $name, requires => $required };
		}
	}

	if(@relationships) {
		_validate_relationships(\%validated_args, \@relationships, $logger, $schema_description);
	}

	if(my $cross_validation = $params->{'cross_validation'}) {
		foreach my $validator_name(keys %{$cross_validation}) {
			my $validator = $cross_validation->{$validator_name};
			if((!ref($validator)) || (ref($validator) ne 'CODE')) {
				_error($logger, "$schema_description: cross_validation $validator is not a code snippet");
				_unreachable($logger);	# Defensive: _error always croaks, so this is never reached.
			}
			if(my $error = &{$validator}(\%validated_args, $validator)) {
				_error($logger, $error);
				# We have no idea which parameters are still valid, so let's invalidate them all
				return;
			}
		}
	}

	foreach my $key(keys %invalid_args) {
		delete $validated_args{$key};
	}

	if($are_positional_args == 1) {
		my @rc;
		foreach my $key (keys %{$schema}) {
			# Use exists() rather than if(my $value = ...) so that falsy but
			# valid coerced values (integer 0, empty string, undef from an
			# absent optional) are not silently dropped from the return array.
			if(exists $validated_args{$key}) {
				my $value = delete $validated_args{$key};
				my $position = $schema->{$key}->{'position'};
				if(defined($rc[$position])) {
					_error($logger, "$schema_description: $key: position $position appears twice");
				}
				$rc[$position] = $value;
			}
		}
		return \@rc;
	}
	return \%validated_args;
}

=head2 compile_schema

  my $validator = compile_schema(\%schema);
  my $result    = $validator->(\%input);

  # with optional keyword args
  my $validator = compile_schema(\%schema,
      description            => 'User registration',
      custom_types           => \%types,
      unknown_parameter_handler => 'warn',
  );

Pre-captures a schema (and any optional keyword arguments accepted by
C<validate_strict>) into a reusable validator closure.  Calling the returned
coderef is equivalent to:

  validate_strict(schema => \%schema, input => \%input, %opts);

but the schema is analysed once, when C<compile_schema> is called, rather than
on every call - useful when the same schema is applied repeatedly in a hot
path.  The result, the errors raised, the warnings and the logger calls are
exactly those of C<validate_strict>; only the speed differs.

Fields that use a built-in type (C<string>, C<integer>, C<number>, C<boolean>,
C<arrayref>, C<hashref>, C<scalar>, C<coderef>, C<object> and their synonyms)
with any of the rules C<min>, C<max>, C<optional>, C<nullable>, C<default>,
C<description>, C<error_msg>, C<matches>, C<memberof> (also C<enum> and
C<values>) and C<case_sensitive> are validated by a fast path.  Any other
field - one that uses C<callback>, C<transform>, union types, C<aliases>,
C<needs>, nested C<schema>, custom types, the class and element rules, and so
on - is validated by the general code, as before, so using such a rule never
changes behaviour; it just does not get faster.  Positional schemas (those with
C<position>) are not precompiled.  On a typical five-field schema a compiled
validator runs about three times faster than calling C<validate_strict>
directly.

B<The schema must not be modified after it has been compiled>, since what was
learnt about it is kept.  Compile a new validator instead.

=head3 Arguments

=over 4

=item * C<\%schema> (required)

The validation schema as a hashref or arrayref, identical to the C<schema>
argument of C<validate_strict>.

=item * C<%opts> (optional)

Any keyword arguments accepted by C<validate_strict> other than C<schema>
and C<input>: C<description>, C<custom_types>,
C<unknown_parameter_handler>, C<logger>, C<relationships>,
C<cross_validation>, etc.

=back

=head3 Returns

A code reference C<sub ($input) -E<gt> \%validated>.

=head3 API SPECIFICATION

=head4 Input

  {
      schema => { type => ['hashref', 'arrayref'] },
      opts   => { type => 'hashref', optional => 1 },   # passed as trailing key/value pairs
  }

=head4 Output

  { type => 'coderef' }

The returned coderef has the signature C<sub ($input) -E<gt> \%validated>,
and croaks in the same way as C<validate_strict>.

=cut

sub compile_schema
{
	my ($schema, %opts) = @_;
	unless(ref($schema) eq 'HASH' || ref($schema) eq 'ARRAY') {
		Carp::croak('compile_schema: schema must be a hash or array reference');
	}

	# Options that would override the schema or input are left to
	# validate_strict to resolve, exactly as before, with nothing precompiled.
	if(grep { exists($opts{$_}) } qw(schema input args _compiled)) {
		return sub {
			my $input = shift;
			return validate_strict(schema => $schema, input => $input, %opts);
		};
	}

	# An arrayref schema is normalised once here rather than on every call.  Any
	# error it would raise is left to surface at call time, as before.
	if(ref($schema) eq 'ARRAY') {
		my $normalised = eval { _schema_from_arrayref($schema, undef) };
		$schema = $normalised if($normalised);
	}

	my $compiled = _compile_schema($schema, $opts{'custom_types'});
	my %params = (schema => $schema, %opts);
	$params{'_compiled'} = $compiled if($compiled);

	return sub {
		# Setting input in place avoids copying the option hash on every call.
		# local restores it on exit, so re-entrant and recursive use is safe.
		local $params{'input'} = shift;
		return validate_strict(\%params);
	};
}

# _compile_schema($schema, $custom_types)
#
# Pre-compute everything about a named-parameter schema that does not depend on
# the input, for use by compile_schema.  Returns undef when the schema is not
# suitable (positional, wrapped in 'members', and so on), in which case
# validate_strict simply interprets it as usual.
#
# For each field whose rules are *fully* understood - a plain built-in type and
# a small set of common rules - a record is stored in {fields}; validate_strict
# validates such fields without the generic rule interpreter.  Anything unusual
# (callbacks, transforms, unions, aliases, nested schemas, custom types, bad
# constraint values, ...) is left out and so takes the generic path, which keeps
# a single implementation of the complicated rules and of every error path.
sub _compile_schema
{
	my ($schema, $custom_types) = @_;

	return unless(ref($schema) eq 'HASH');
	return if(exists($schema->{'members'}));	# 'members' may denote a wrapper

	my %type_info = (
		string => [_T_STRING, 's'], str => [_T_STRING, 's'],
		integer => [_T_INT, 'n'], int => [_T_INT, undef],
		number => [_T_NUM, 'n'], float => [_T_NUM, 'n'],
		num => [_T_NUM, undef], double => [_T_NUM, undef],
		boolean => [_T_BOOL, undef], bool => [_T_BOOL, undef],
		arrayref => [_T_ARRAY, 'a'], hashref => [_T_HASH, 'h'],
		scalar => [_T_SCALAR, undef], coderef => [_T_CODE, undef],
		object => [_T_OBJECT, undef],
	);
	# Types whose values are plain scalars, so that 'matches' behaves simply
	my %scalar_like = map { $_ => 1 } qw(string str integer int number float num double boolean bool scalar);
	my %allowed = map { $_ => 1 } qw(type min max optional nullable default description error_msg
		matches memberof enum values case_sensitive);

	my $has_aliases = 0;
	my $has_needs = 0;
	my %fields;

	foreach my $key (keys %{$schema}) {
		my $rules = $schema->{$key};
		next unless(defined($rules));

		if(ref($rules) eq 'HASH') {
			# Positional schemas are not compiled, and a slurp rule is an error
			# when there is no position; leave both to the generic code.
			return if(exists($rules->{'position'}) || exists($rules->{'slurp'}));
			$has_aliases = 1 if(ref($rules->{'aliases'}) eq 'ARRAY');
			$has_needs = 1 if(defined($rules->{'needs'}));
		} elsif(ref($rules) eq '') {
			$rules = { type => $rules };	# as the generic code does
		} else {
			next;
		}

		my $f = _compile_field($key, $rules, \%type_info, \%scalar_like, \%allowed, $custom_types);
		$fields{$key} = $f if($f);
	}

	return {
		schema => $schema,
		fields => \%fields,
		has_aliases => $has_aliases,
		has_needs => $has_needs,
		positional => (%{$schema} ? 0 : -1),
	};
}

# _compile_field($key, \%rules, ...)
#
# Return the record for one field, or undef if its rules are not entirely within
# what the fast path in validate_strict reproduces.  When in any doubt, undef.
sub _compile_field
{
	my ($key, $rules, $type_info, $scalar_like, $allowed, $custom_types) = @_;

	return if(grep { !$allowed->{$_} } keys %{$rules});

	# Every value must be a plain scalar, apart from the two that may be refs
	foreach my $name (keys %{$rules}) {
		next if($name eq 'default');
		my $v = $rules->{$name};
		if(ref($v)) {
			next if($name eq 'matches' && ref($v) eq 'Regexp');
			next if(($name eq 'memberof' || $name eq 'enum' || $name eq 'values') && ref($v) eq 'ARRAY');
			return;
		}
	}

	my $type = $rules->{'type'};
	return unless(defined($type) && !ref($type));
	my $info = $type_info->{lc($type)} or return;
	return if(ref($custom_types) eq 'HASH' && exists($custom_types->{lc($type)}));

	my $label = "'$key'";
	if(exists($rules->{'description'})) {
		return unless(defined($rules->{'description'}));
		$label = "'$key' ($rules->{description})";
	}

	my %f = (
		rules => $rules,
		type => $type,
		tname => lc($type),
		t => $info->[0],
		mk => $info->[1],
		label => $label,
		opt => 0,
		has_default => exists($rules->{'default'}) ? 1 : 0,
		default => $rules->{'default'},
	);

	# optional wins over nullable if both are present, as in validate_strict
	if(exists($rules->{'optional'})) {
		$f{'opt'} = $rules->{'optional'} ? 1 : 0;
	} elsif($rules->{'nullable'}) {
		$f{'opt'} = 1;
	}

	foreach my $bound (qw(min max)) {
		next unless(exists($rules->{$bound}));
		my $v = $rules->{$bound};
		return unless(defined($v) && $info->[1] && Scalar::Util::looks_like_number($v));
		return if($bound eq 'min' && $info->[1] eq 's' && $v < 0);	# meaningless; generic code reports it
		$f{$bound} = $v;
	}
	return if(defined($f{'min'}) && defined($f{'max'}) && $f{'min'} > $f{'max'});

	if(exists($rules->{'matches'})) {
		return unless($scalar_like->{lc($type)});
		my $m = $rules->{'matches'};
		return unless(defined($m));
		$f{'re'} = (ref($m) eq 'Regexp') ? $m : qr/\Q$m\E/;
		$f{'match_src'} = $m;
	}

	my @list_names = grep { exists($rules->{$_}) } qw(memberof enum values);
	if(@list_names) {
		# exactly one, and not combined with min/max (which is an error)
		return if(@list_names > 1 || exists($rules->{'min'}) || exists($rules->{'max'}));
		return unless(ref($rules->{$list_names[0]}) eq 'ARRAY');
		$f{'list'} = $rules->{$list_names[0]};
	} elsif(exists($rules->{'case_sensitive'})) {
		return;	# meaningless without a list; leave it to the generic code
	}

	return \%f;
}

# _schema_from_arrayref($arrayref, $logger)
#
# Normalise an arrayref schema:
#   [ { name => 'param', type => 'string', ... }, ... ]
# to the standard named-parameter hashref form:
#   { param => { type => 'string', ... }, ... }
#
# The 'name' key is consumed during conversion and does not become a rule.
# Croaks if any element is not a hashref, is missing 'name', or if a name
# appears more than once.
sub _schema_from_arrayref
{
	my ($arrayref, $logger) = @_;

	my %schema;
	foreach my $spec (@{$arrayref}) {
		_error($logger, "validate_strict: each arrayref schema element must be a hashref")
			unless ref($spec) eq 'HASH';
		_error($logger, "validate_strict: arrayref schema element must have a 'name' key")
			unless exists($spec->{'name'});
		my %rule = %{$spec};
		my $name = delete $rule{'name'};
		_error($logger, "validate_strict: duplicate parameter '$name' in arrayref schema")
			if exists($schema{$name});
		$schema{$name} = \%rule;
	}
	return \%schema;
}

# Return number of visible characters not number of bytes
# Ensure string is decoded into Perl characters
sub _number_of_characters
{
	my $value = $_[0];

	return if(!defined($value));

	if($value !~ /[^[:ascii:]]/) {
		return length($value);
	}
	# Decode only if it's not already a Perl character string
	$value = decode_utf8($value) unless utf8::is_utf8($value);

	# Count grapheme clusters (visible characters).
	# \X matches one extended grapheme cluster; Perl's Unicode tables are kept
	# current with each release, correctly handling ZWJ sequences and emoji
	# modifier sequences that Unicode::GCString 2013.10 could not.
	# Before Perl 5.26 the tables split emoji sequences into several clusters.
	return scalar(() = $value =~ /\X/g);
}

sub _apply_nested_defaults {
	my ($input, $schema) = @_;
	my %result = %$input;

	foreach my $key (keys %$schema) {
		my $rules = $schema->{$key};

		if (ref $rules eq 'HASH' && exists $rules->{default} && !exists $result{$key}) {
			$result{$key} //= $rules->{default};
		}

		# Recursively handle nested schema
		if((ref $rules eq 'HASH') && $rules->{schema} && (ref $result{$key} eq 'HASH')) {
			$result{$key} = _apply_nested_defaults($result{$key}, $rules->{schema});
		}
	}

	return \%result;
}

sub _validate_relationships {
	my ($validated_args, $relationships, $logger, $description) = @_;

	return unless ref($relationships) eq 'ARRAY';

	foreach my $rel (@$relationships) {
		my $type = $rel->{type} or next;

		if ($type eq 'mutually_exclusive') {
			_validate_mutually_exclusive($validated_args, $rel, $logger, $description);
		} elsif ($type eq 'required_group') {
			_validate_required_group($validated_args, $rel, $logger, $description);
		} elsif ($type eq 'conditional_requirement') {
			_validate_conditional_requirement($validated_args, $rel, $logger, $description);
		} elsif ($type eq 'dependency') {
			_validate_dependency($validated_args, $rel, $logger, $description);
		} elsif ($type eq 'value_constraint') {
			_validate_value_constraint($validated_args, $rel, $logger, $description);
		} elsif ($type eq 'value_conditional') {
			_validate_value_conditional($validated_args, $rel, $logger, $description);
		} else {
			_error($logger, "Unknown relationship type $type");
		}
	}
}

sub _validate_mutually_exclusive {
	my ($args, $rel, $logger, $description) = @_;

	my @params = @{$rel->{params} || []};
	return unless @params >= 2;

	my @present = grep { _param_defined($args, $_) } @params;

	if (@present > 1) {
		my $msg = $rel->{description} || 'Cannot specify both ' . join(' and ', @present);
		_error($logger, "$description: $msg");
	}
}

sub _validate_required_group {
	my ($args, $rel, $logger, $description) = @_;

	my @params = @{$rel->{params} || []};
	return unless @params >= 2;

	my @present = grep { _param_defined($args, $_) } @params;

	if (@present == 0) {
		my $msg = $rel->{description} ||
			'Must specify at least one of: ' . join(', ', @params);
		_error($logger, "$description: $msg");
	}
}

sub _validate_conditional_requirement {
	my ($args, $rel, $logger, $description) = @_;

	my $if_param = $rel->{if} or return;
	my $then_param = $rel->{then_required} or return;

	# If the condition parameter is present and defined
	if (_param_defined($args, $if_param)) {
		# Check if it's truthy (for booleans and general values)
		if ($args->{$if_param}) {
			# Then the required parameter must also be present
			unless (_param_defined($args, $then_param)) {
				my $msg = $rel->{description} || "When $if_param is specified, $then_param is required";
				_error($logger, "$description: $msg");
			}
		}
	}
}

sub _validate_dependency {
	my ($args, $rel, $logger, $description) = @_;

	my $param = $rel->{param} or return;
	my $requires = $rel->{requires} or return;

	# If param is present, requires must also be present
	if (_param_defined($args, $param)) {
		unless (_param_defined($args, $requires)) {
			my $msg = $rel->{description} || "$param requires $requires to be specified";
			_error($logger, "$description: $msg");
		}
	}
}

sub _validate_value_constraint {
	my ($args, $rel, $logger, $description) = @_;

	my $if_param = $rel->{if} or return;
	my $then_param = $rel->{then} or return;
	my $operator = $rel->{operator} or return;
	my $value = $rel->{value};
	return unless defined $value;

	# If the condition parameter is present and truthy
	if (_param_defined($args, $if_param) && $args->{$if_param}) {
		# Check if the then parameter exists
		if (_param_defined($args, $then_param)) {
			my $actual = $args->{$then_param};
			my $valid = 0;

			if ($operator eq '==') {
				$valid = ($actual == $value);
			} elsif ($operator eq '!=') {
				$valid = ($actual != $value);
			} elsif ($operator eq '<') {
				$valid = ($actual < $value);
			} elsif ($operator eq '<=') {
				$valid = ($actual <= $value);
			} elsif ($operator eq '>') {
				$valid = ($actual > $value);
			} elsif ($operator eq '>=') {
				$valid = ($actual >= $value);
			}

			unless ($valid) {
				my $msg = $rel->{description} || "When $if_param is specified, $then_param must be $operator $value (got $actual)";
				_error($logger, "$description: $msg");
			}
		}
	}
}

sub _validate_value_conditional {
	my ($args, $rel, $logger, $description) = @_;

	my $if_param = $rel->{if} or return;
	my $equals = $rel->{equals};
	my $then_param = $rel->{then_required} or return;
	return unless defined $equals;

	# If the parameter has the specific value
	if (_param_defined($args, $if_param)) {
		if ($args->{$if_param} eq $equals) {
			# Then the required parameter must be present
			unless (_param_defined($args, $then_param)) {
				my $msg = $rel->{description} ||
					"When $if_param equals '$equals', $then_param is required";
				_error($logger, "$description: $msg");
			}
		}
	}
}

# Emit either the rule's custom error_msg or the supplied default message.
# Accepts a list for @default_parts so callers can pass join() fragments
# without pre-allocating a concatenated string.
sub _rule_error
{
	my ($logger, $rules, @default_parts) = @_;
	_error($logger, $rules->{'error_msg'} || join('', @default_parts));
}

# Package-level cache: maps "refaddr(list):mode" -> [weak_list_ref, lookup_hash].
# Each entry holds a WEAK reference to the original list arrayref alongside the
# compiled lookup hash.  When the list goes out of scope and is freed, the weak
# reference becomes undef; the next access detects the stale entry and rebuilds,
# preventing false cache hits after address reuse.
my %_pvs_memberof_cache;

# Return true if $value is present in $list, respecting numeric vs string
# comparison and the case_sensitive flag.  Used by both memberof and notmemberof.
# On the first call for a given ($list, mode) pair the lookup hash is built
# (O(k)); subsequent calls with the same live list object are O(1).
sub _value_in_list
{
	my ($value, $list, $type, $case_sensitive) = @_;
	my $is_numeric = ($type eq 'integer') || ($type eq 'number') || ($type eq 'float');
	my $is_icase   = !$is_numeric && defined($case_sensitive) && !$case_sensitive;

	# Key combines address and comparison mode so the same list object can be
	# cached under multiple modes without collision.
	my $ckey = Scalar::Util::refaddr($list) . ($is_numeric ? 'n' : $is_icase ? 'i' : 's');
	my $entry = $_pvs_memberof_cache{$ckey};

	# Stale check: if the weak ref is dead the list was freed and its address
	# may have been reused by a different list - discard the cached hash.
	if(defined($entry) && !defined($entry->[0])) {
		delete $_pvs_memberof_cache{$ckey};
		$entry = undef;
	}

	unless(defined $entry) {
		my $lookup;
		if($is_numeric) {
			# Normalise to numeric value so "1" and "1.0" hash identically.
			$lookup = { map { ($_ + 0) => 1 } @{$list} };
		} elsif($is_icase) {
			$lookup = { map { lc($_) => 1 } @{$list} };
		} else {
			$lookup = { map { $_ => 1 } @{$list} };
		}
		# Store [weak_ref_to_list, lookup_hash] - weak ref does not prevent GC.
		my $weak = $list;
		Scalar::Util::weaken($weak);
		$_pvs_memberof_cache{$ckey} = [$weak, $lookup];
		$entry = $_pvs_memberof_cache{$ckey};
	}

	my $lookup = $entry->[1];
	return $is_numeric ? exists($lookup->{$value + 0})
	     : $is_icase   ? exists($lookup->{lc($value)})
	     :               exists($lookup->{$value});
}

# Return true when $args->{$param} is both present (exists) and defined.
sub _param_defined
{
	my ($args, $param) = @_;
	return exists($args->{$param}) && defined($args->{$param});
}

# Called from code paths that path analysis shows can never run.  If one ever
# does, fail loudly rather than carry on with undefined behaviour.
sub _unreachable
{
	my $logger = shift;
	my @call_details = caller(0);
	my $message = 'BUG: this code should not be reachable.  Please report it to the maintainer';

	if($logger) {
		$logger->error(__PACKAGE__, ' line ', $call_details[2], ": $message");
	}
	Carp::croak(__PACKAGE__, ' line ', $call_details[2], ": $message");
}

# Helper to log error or croak
sub _error
{
	my $logger = shift;
	my $message = join('', @_);
	# Strip ASCII control characters to prevent log-injection / CRLF attacks
	# when user-supplied values appear in the message.
	$message =~ s/[[:cntrl:]]/ /g;

	my @call_details = caller(0);
	if($logger) {
		$logger->error(__PACKAGE__, ' line ', $call_details[2], ": $message");
	}
	Carp::croak(__PACKAGE__, ' line ', $call_details[2], ": $message");
}

# Helper to log warning or carp
sub _warn
{
	my $logger = shift;
	my $message = join('', @_);
	# Strip ASCII control characters to prevent log-injection / CRLF attacks.
	$message =~ s/[[:cntrl:]]/ /g;

	if($logger) {
		$logger->warn(__PACKAGE__, ": $message");
	} else {
		Carp::carp(__PACKAGE__, ": $message");
	}
}

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=encoding utf-8

=head1 FORMAL SPECIFICATION

    [PARAM_NAME, VALUE, TYPE_NAME, CONSTRAINT_VALUE]

    ValidationRule ::= SimpleType | ComplexRule | UnionType

    SimpleType ::= string | integer | number | float | boolean | scalar
               | scalarref | stringref | arrayref | hashref | coderef
               | object | void | regex | handle
               | arraylike | hashlike | codelike | invocant

    UnionType ::= seq SimpleType    -- at least two members; written as type => ['a', 'b']

    ComplexRule == [
        type: SimpleType | UnionType;
        min: ℕ₁;
        max: ℕ₁;
        optional: 𝔹;
        matches: REGEX;
        regex: REGEX;
        nomatch: REGEX;
        memberof: seq VALUE;
        enum: seq VALUE;
        values: seq VALUE;
        notmemberof: seq VALUE;
        callback: FUNCTION;
        isa: TYPE_NAME;
        does: ROLE_NAME;
        can: METHOD_NAME | seq METHOD_NAME;
        classisa: TYPE_NAME;
        subclass: TYPE_NAME;
        classdoes: ROLE_NAME;
        classcan: METHOD_NAME | seq METHOD_NAME;
        element_isa: TYPE_NAME;
        needs: PARAM_NAME | seq PARAM_NAME;
        driver: TYPE_NAME;
        semantic: 'unix_timestamp' | 'identifier' | 'class_name' | 'filename';
        aliases: seq PARAM_NAME;
        slurp: 𝔹;
        position: ℕ₀;
        default: VALUE;
        transform: FUNCTION;
        error_msg: STRING
    ]

    Schema == PARAM_NAME ⇸ ValidationRule

    Arguments == PARAM_NAME ⇸ VALUE

    ValidatedResult == PARAM_NAME ⇸ VALUE

    ∀ rule: ComplexRule •
      rule.min ≤ rule.max ∧
      ¬((rule.memberof ∨ rule.enum ∨ rule.values) ∧ rule.min) ∧
      ¬((rule.memberof ∨ rule.enum ∨ rule.values) ∧ rule.max) ∧
      ¬(rule.notmemberof ∧ rule.min) ∧
      ¬(rule.notmemberof ∧ rule.max)

    ∀ schema: Schema; args: Arguments •
      dom(validate_strict(schema, args)) ⊆ dom(schema) ∪ dom(args)

    validate_strict: Schema × Arguments → ValidatedResult

    ∀ schema: Schema; args: Arguments •
      let result == validate_strict(schema, args) •
        (∀ name: dom(schema) ∩ dom(args) •
          name ∈ dom(result) ⇒
          type_matches(result(name), schema(name))) ∧
        (∀ name: dom(schema) •
          ¬optional(schema(name)) ⇒ name ∈ dom(args))

    type_matches: VALUE × ValidationRule → 𝔹

=head1 EXAMPLE

    use Params::Get;
    use Params::Validate::Strict;

    sub where_am_i
    {
        my $params = Params::Validate::Strict::validate_strict({
            args => Params::Get::get_params(undef, \@_),
	    description => 'Print a string of latitude and longitude',
	    error_msg => 'Latitude is a number between +/- 90, longitude is a number between +/- 180',
            members => {
                'latitude' => {
                    type => 'number',
                    min => -90,
                    max => 90
                }, 'longitude' => {
                    type => 'number',
                    min => -180,
                    max => 180
                }
            }
        });

        print 'You are at ', $params->{'latitude'}, ', ', $params->{'longitude'}, "\n";
    }

    where_am_i({ latitude => 3.14, longitude => -155 });

=head1 BUGS

Known limitations:

=over 4

=item * C<semantic =E<gt> 'filename'> checks for a single path component only.
It does not reject characters that are illegal only on some platforms,
such as C<:> or C<\> on Windows, and does not check that the file exists.

=item * C<classisa>, C<subclass>, C<classdoes> and C<classcan> require the class to be loaded already;
use C<driver> to load it first.

=item * Grammars passed to C<bnf> are cached for the life of the process and never evicted.

=back

Please report any other bugs as described in L</SUPPORT>.

=head1 SECURITY

=head2 Taint mode

This module does B<not> untaint its return values.
When running under Perl's taint mode (C<-T>), any value that was derived from
tainted external input (C<$ENV{}>, C<STDIN>, etc.) will remain tainted in the
validated result, even if the module accepted it.
Callers that require untainted values must perform their own regex capture after
validation, for example:

    my $validated = validate_strict(%args);
    my ($safe_name) = ($validated->{name} =~ /\A([\w\s]+)\z/);

=head2 User-supplied regex patterns

The C<matches> rule accepts pre-compiled C<qr//> objects supplied by the caller.
A pathologically constructed pattern (e.g. C<qr/(a+)+b/>) can cause catastrophic
backtracking and peg a CPU core when matched against a hostile input value.
Use possessive quantifiers (C<++>) or atomic groups (C<< (?>...) >>) in any
C<matches> pattern that will be applied to untrusted data.

=head2 Error message content

Error and warning messages produced by this module may include the parameter
value supplied by the caller.
The module strips ASCII control characters (including CR and LF) from all
messages before passing them to the logger or croaking, to prevent log-injection
and HTTP response-splitting attacks.
Callers should nevertheless apply their own output encoding before including any
validated value in an HTTP response, HTML page, or structured log entry.

=head1 SEE ALSO

=over 4

=item * L<Test Dashboard|https://nigelhorne.github.io/Params-Validate-Strict/coverage/>

=item * L<Data::Processor>

=item * L<Params::Get>

=item * L<Params::Smart>

This is where the ideas for C<aliases>, C<slurp> and C<compile_schema> came from.

=item * L<Params::Util>

This is where the ideas for C<regex>, C<handle>, C<arraylike>, C<hashlike>, C<codelike>, C<invocant> came from.

=item * L<Params::SomeUtil>

A maintained fork of L<Params::Util> 1.07 with bug fixes.  The same type-predicate ideas apply.

=item * L<Params::Validate>

=item * L<Return::Set>

=item * L<App::Test::Generator>

=back

=head1 SUPPORT

This module is provided as-is without any warranty.

Please report any bugs or feature requests to C<bug-params-validate-strict at rt.cpan.org>,
or through the web interface at
L<http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Params-Validate-Strict>.
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

You can find documentation for this module with the perldoc command.

    perldoc Params::Validate::Strict

You can also look for information at:

=over 4

=item * MetaCPAN

L<https://metacpan.org/dist/Params-Validate-Strict>

=item * RT: CPAN's request tracker

L<https://rt.cpan.org/NoAuth/Bugs.html?Dist=Params-Validate-Strict>

=item * CPAN Testers' Matrix

L<http://matrix.cpantesters.org/?dist=Params-Validate-Strict>

=item * CPAN Testers Dependencies

L<http://deps.cpantesters.org/?module=Params::Validate::Strict>

=back

=head1 LICENSE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

This program is released under the following licence: GPL2.
If you use it,
please let me know.

=cut

1;

__END__
