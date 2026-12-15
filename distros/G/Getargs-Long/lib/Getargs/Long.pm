package Getargs::Long;

use 5.008001;
use strict;
use warnings;

use Carp;
use Exporter;
use Scalar::Util qw(blessed looks_like_number);
use Storable qw(dclone);

our @ISA = qw(Exporter);

our $VERSION = '1.1101';

our @EXPORT = qw(getargs cgetargs xgetargs cxgetargs);

#-----------------------------------------------------------------------------------------------------------------------

# Packages that imported us with 'ignorecase', and so get case-insensitive argument names by default
my %ignore = ();

# The argument definitions and switches parsed by cgetargs() and cxgetargs(), indexed by "file:line" of the call. Each
# is a list of _check_args()'s arguments after the first.
my %cache = ();

#-----------------------------------------------------------------------------------------------------------------------

# Handle the 'ignorecase' import tag, then let Exporter export the rest as if its import() had been called directly
sub import
{
  my $module = shift;
  my @syms = grep { $_ ne 'ignorecase' } @_;
  my $callpkg = caller;

  if (@syms == @_)
  {
    delete $ignore{$callpkg};
  }
  else
  {
    $ignore{$callpkg} = 1;
  }

  Getargs::Long->export_to_level(1, $module, @syms);

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Optional arguments with no default return undef. Mandatory arguments with a type can't be undef.
sub getargs (\@@) ## no critic (ProhibitSubroutinePrototypes)
{
  return _getargs(scalar(caller), 0, '', @_);
}

#-----------------------------------------------------------------------------------------------------------------------

# Like getargs(), but parses the argument definitions and switches on the first call, and reuses them after that. They
# are cached for the place cgetargs() is called from.
sub cgetargs (\@@) ## no critic (ProhibitSubroutinePrototypes)
{
  my (undef, $file, $line) = caller;

  return _getargs(scalar(caller), 0, "$file:$line", @_);
}

#-----------------------------------------------------------------------------------------------------------------------

# Like getargs(), but with extended specifications that can give defaults for optional arguments
sub xgetargs (\@@) ## no critic (ProhibitSubroutinePrototypes)
{
  return _getargs(scalar(caller), 1, '', @_);
}

#-----------------------------------------------------------------------------------------------------------------------

# Like cgetargs(), but with extended specifications. The defaults are deep-copied on the first call, so later changes
# to a default's value are not seen.
sub cxgetargs (\@@) ## no critic (ProhibitSubroutinePrototypes)
{
  my (undef, $file, $line) = caller;

  return _getargs(scalar(caller), 1, "$file:$line", @_);
}

#-----------------------------------------------------------------------------------------------------------------------

# The work behind the getargs() routines. The arguments are:
#
#   $callpkg     The calling package
#   $extended    True for xgetargs() and cxgetargs()
#   $cache_key   Where the parsed definitions are cached, or '' to not cache
#   $args        A reference to the argument list to parse
#   \%switches   Optional: -strict, -inplace, -ignorecase and -extra
#   @specs       The argument definitions
#
# Returns the argument values in the order of @specs, followed by any extra arguments that weren't recognized.
sub _getargs
{
  my ($callpkg, $extended, $cache_key, $args) = splice(@_, 0, 4);

  confess "First argument must be a reference to the argument list" unless ref $args eq 'ARRAY';

  if ($cache_key ne '' && $cache{$cache_key})
  {
    return _check_args($args, @{$cache{$cache_key}});
  }

  my $case_insensitive = $ignore{$callpkg} ? 1 : 0;

  my $strict = 1;
  my $inplace = 0;
  my $extra;

  if (ref $_[0] eq 'HASH')
  {
    my $swref = shift;

    my %set = (
      '-strict'     => \$strict,
      '-ignorecase' => \$case_insensitive,
      '-inplace'    => \$inplace,
      '-extra'      => \$extra,
    );

    while (my ($sw, $val) = each %$swref)
    {
      my $vset = $set{lc($sw)};
      croak "Unknown switch $sw" unless ref $vset;
      $$vset = $val;
    }

    # -extra defaults to the opposite of -strict
    $extra = $strict ? 0 : 1 unless defined $extra;

    if ($strict && $inplace)
    {
      carp "Ignoring -inplace when -strict";
      $inplace = 0;
    }

    if ($strict && $extra)
    {
      carp "Ignoring -extra when -strict";
      $extra = 0;
    }
  }

  # A single array reference lists arguments that are all optional
  my @specs;
  my $all_optional = 0;

  if (@_ == 1 && ref $_[0])
  {
    croak "Must use an array reference for optional args" unless ref $_[0] eq 'ARRAY';
    @specs = @{$_[0]};
    $all_optional = 1;
  }
  else
  {
    @specs = @_;
    croak "Must supply an even amount of arguments in extended mode" if $extended && (@specs % 2);
  }

  my @arg_specs = _parse_specs(\@specs, $extended, $all_optional, $case_insensitive);

  if ($cache_key ne '')
  {
    # Snapshot the defaults now, since the expressions that gave them won't be seen again
    $_->[3] = _copy_default($_->[3]) foreach @arg_specs;

    $cache{$cache_key} = [\@arg_specs, $case_insensitive, $strict, $inplace, $extra, 1];

    return _check_args($args, @{$cache{$cache_key}});
  }

  return _check_args($args, \@arg_specs, $case_insensitive, $strict, $inplace, $extra, 0);
}

#-----------------------------------------------------------------------------------------------------------------------

# Compile the argument definitions into a list of [name, type, is_optional, default]
sub _parse_specs
{
  my ($specs, $extended, $all_optional, $case_insensitive) = @_;

  my %seen;
  my @arg_specs;
  my $step = $extended ? 2 : 1;

  for (my $i = 0; $i < @$specs; $i += $step)
  {
    my $name = $specs->[$i];
    my ($type, $optional, $dflt);

    if ($extended)
    {
      my $spec = $specs->[$i + 1];

      # An array reference means optional, with a possible default. A plain scalar is the type of a mandatory argument.
      if (ref $spec)
      {
        croak "Specs for optional '$name' are $spec, expected ARRAY" unless ref $spec eq 'ARRAY';
        ($type, $dflt) = @$spec;
        $optional = 1;
      }
      else
      {
        $type = $spec;
        $optional = 0;
      }
    }
    else
    {
      # Either "name" or "name=Type"
      my $arg = $name;
      ($name, $type) = $arg =~ /^-?(\w+)=(\S+)/;
      $name = $arg unless defined $name;
      $optional = $all_optional;
    }

    croak "Argument name must be scalar, not $name" if ref $name;

    $name = lc($name) if $case_insensitive;
    $name =~ s/^-//;

    croak "Argument name cannot be empty" if $name eq '';
    croak "Duplicate argument definition for '$name'" if $seen{$name}++;

    push @arg_specs, [$name, $type, $optional, $dflt];
  }

  return @arg_specs;
}

#-----------------------------------------------------------------------------------------------------------------------

# Check the arguments against the argument definitions. Defaults are copied first if $copy_defaults is true, so that
# each call to a cached checker gets its own.
sub _check_args
{
  my ($args, $arg_specs, $case_insensitive, $strict, $inplace, $extra, $copy_defaults) = @_;

  # Work on a copy, unless editing the caller's arguments in place
  $args = [@$args] if $extra && !$inplace;

  _croak_for_caller("Expected an even number of arguments") if @$args % 2;

  my $i = 0;
  my %args = map { ($i++ % 2) ? $_ : _key($_, $case_insensitive) } @$args;

  _spot_dups($args, $case_insensitive) if 2 * scalar(keys %args) != @$args;

  # Where each argument is in @$args, so that it can be spliced out
  my %idx;

  if ($inplace || $extra)
  {
    for (my $j = 0; $j < @$args; $j += 2)
    {
      $idx{_key($args->[$j], $case_insensitive)} = $j;
    }
  }

  my @result;

  foreach my $arg (@$arg_specs)
  {
    my ($name, $type, $optional, $dflt) = @$arg;
    my $cur;
    my $isthere = 0;

    if (exists $args{$name})
    {
      $isthere = 1;
      my $val = delete $args{$name};
      $cur = \$val;

      if ($inplace || $extra)
      {
        my $idx = $idx{$name};
        splice(@$args, $idx, 2);

        while (my ($k, $v) = each %idx)
        {
          $idx{$k} -= 2 if $v > $idx;
        }
      }
    }
    elsif (!$optional)
    {
      _croak_for_caller("Mandatory argument '$name' missing");
    }
    elsif (defined $dflt)
    {
      $cur = $copy_defaults ? \_copy_default($dflt) : \$dflt;
    }

    push @result, defined($cur) ? $$cur : undef;

    next if !defined $type || $type eq '';

    next if $optional && !$isthere;

    _croak_for_caller("Argument '$name' cannot be undef") unless defined $$cur;

    if ($type =~ /^[isn]$/)
    {
      my $expected = _scalar_type_error($type, $$cur);
      _croak_for_caller("Argument '$name' must be $expected (type '$type') but is $$cur") if defined $expected;
      next;
    }

    my $ok = blessed($$cur) ? $$cur->isa($type) : ref $$cur eq $type;
    _croak_for_caller("Argument '$name' must be of type $type but is " . _describe_type($$cur)) unless $ok;
  }

  _spot_unknown(\%args) if $strict && scalar keys %args;

  push @result, @$args if $extra;

  return @result;
}

#-----------------------------------------------------------------------------------------------------------------------

# The argument name for an argument key: without a leading '-', and lowercased when case-insensitive
sub _key
{
  my ($key, $case_insensitive) = @_;

  $key = substr($key, 1) if $key =~ /^-/;
  $key = lc($key) if $case_insensitive;

  return $key;
}

#-----------------------------------------------------------------------------------------------------------------------

#-----------------------------------------------------------------------------------------------------------------------

# A deep copy of a default value. Values that Storable can't copy, such as code references, are shared instead.
sub _copy_default
{
  my $value = shift;

  return $value unless ref $value;

  my $copy = eval { dclone($value) };

  return defined $copy ? $copy : $value;
}

#-----------------------------------------------------------------------------------------------------------------------

# Check a value against the scalar types: 'i' for an integer, 'n' for a number, 's' for anything else that isn't a
# reference. Returns what was expected if the value doesn't match, or undef if it does.
sub _scalar_type_error
{
  my ($type, $value) = @_;

  return 'scalar' if ref $value;
  return 'an integer' if $type eq 'i' && $value !~ /\A[+-]?\d+\z/;
  return 'a number' if $type eq 'n' && !looks_like_number($value);
  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# The type of a value, for error messages
sub _describe_type
{
  my $value = shift;

  return ref $value eq '' ? 'not a reference' : ref $value;
}

#-----------------------------------------------------------------------------------------------------------------------

# Croak listing the duplicate keys in an argument list we know has some
sub _spot_dups
{
  my ($aref, $ignorecase) = @_;

  my %seen;
  my @duplicates;

  for (my $i = 0; $i < @$aref; $i += 2)
  {
    my $key = $ignorecase ? lc($aref->[$i]) : $aref->[$i];
    $key =~ s/^-//;
    push @duplicates, "-$key" if $seen{$key}++;
  }

  confess "Bug in Getargs::Long -- should have found duplicates" unless @duplicates;
  _croak_for_caller("Multiple switches given for: " . join(', ', @duplicates));

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

# Croak listing the keys of the hash as unknown switches
sub _spot_unknown
{
  my $href = shift;

  my @unprocessed = map { "-$_" } sort keys %$href;
  my $es = @unprocessed == 1 ? '' : 'es';
  _croak_for_caller("Unknown switch$es: " . join(', ', @unprocessed));

  return;
}

#-----------------------------------------------------------------------------------------------------------------------

#-----------------------------------------------------------------------------------------------------------------------

# Die with the message, reported at the place the routine whose arguments we check was called from. Carp's croak()
# would report the getargs() call inside that routine instead.
sub _croak_for_caller
{
  my $message = shift;

  # Skip our own frames, to the getargs() call
  my $level = 0;
  $level++ while (caller($level))[0] eq __PACKAGE__;

  # One frame further out, unless getargs() was called outside any subroutine
  my (undef, $file, $line) = caller($level + 1);
  (undef, $file, $line) = caller($level) unless defined $file;

  die "$message at $file line $line.\n";
}

#-----------------------------------------------------------------------------------------------------------------------

1;

__END__

=head1 NAME

Getargs::Long - Named subroutine arguments, with optional type checking

=head1 SYNOPSIS

 use Getargs::Long;                     # case sensitive
 use Getargs::Long qw(ignorecase);      # case insensitive

 # Simple, args mandatory
 my ($val, $other) = getargs(@_, qw(val other));

 # Simple, args optional (in [] means optional)
 my ($val, $other) = getargs(@_, [qw(val other)]);

 # Simple with typechecking, args mandatory
 my ($val, $other) = getargs(@_, qw(val=Class::X other=ARRAY));

 # Simple with typechecking, args optional
 my ($val, $other) = getargs(@_, [qw(val=Class::X other=ARRAY)]);

 # Faster version, parsing the argument definitions only once
 my ($val, $other) = cgetargs(@_, qw(val other));

 # Other cases, use full specs:
 my ($x, $y, $z, $a, $b, $c) = xgetargs(@_,

    # Non-mandatory, defaults to undef unless specified otherwise
    'x'     => ['i'],                   # integer, no default
    'y'     => ['ARRAY', ['a', 'b']],   # Has a default
    'z'     => [],                      # No typecheck, can be anything

    # Mandatory arguments
    'a'     => 'i',                     # integer (scalar)
    'b'     => 'TYPE',                  # TYPE or any heir of TYPE
    'c'     => undef,                   # unspecified type but mandatory
 );

 # Extract remaining unparsed args in @extra
 my ($val, $other, @extra) = getargs(@_, { -strict => 0 }, qw(val other));

 # Alter behaviour of the getargs() routines via switches in hashref
 my ($val, $other) = getargs(@_,
    {
        -strict         => 1,       # unknown switches are fatal
        -ignorecase     => 1,       # override package's global
        -inplace        => 1,       # edit @_ inplace: remove parsed args
        -extra          => 0,       # suppress return of extra arguments
    },
    qw(val other)
 );

=head1 DESCRIPTION

The C<Getargs::Long> module allows usage of named parameters in function
calls, along with optional argument type-checking.  It provides an easy
way to get at the parameters within the routine, and yields concise
descriptions for the common cases of all-mandatory and all-optional
parameter lists.

Modern Perl has other ways to do this.  See L</ALTERNATIVES>.

The getargs() family parses the argument definitions on every call, which is
fine for infrequently called routines.  The cgetargs() family parses them the
first time and caches the result, which is up to twice as fast.

Errors in the arguments are reported with die(), from the perspective of
the caller of your routine.  Errors in the argument definitions are
reported with Carp's croak(), from the perspective of the getargs() call.

=head1 EXAMPLES

Before going through the interface specification, a little example will
help illustrate both caller and callee sides.  Let's write a routine
that can be called as either:

 f(-x => 1, -y => 2, -z => 3);  # -switch form
 f(x => 1, y => 2, z => 3);     # concise form (- are optional)
 f(y => 1, x => 2);             # order changed, z may be omitted

Since we have an optional parameter I<z> but mandatory I<x> and I<y>, we
can't use the short form of getargs() and must therefore use xgetargs():

 sub f {
     my ($x, $y ,$z) = xgetargs(@_,
         -x => 'i',             # mandatory, integer
         -y => 'i',             # mandatory, integer
         -z => ['i', 0],        # optional integer, defaults to 0
     );
     # code use $x, $y, $z
 }

That's quite simple and direct if you think of [] as "optional".  Note that
we pass xgetargs() a I<reference> to @_.

If we had all arguments mandatory and wished to nonetheless benefit from the
named specification at call time to avoid having the caller remember the
exact parameter ordering, we could write:

 sub f {
     my ($x, $y ,$z) = getargs(@_, qw(x=i y=i z=i));
     # code of f
 }

Without parameter type checking, that would be even more concise.  Besides,
if f() is frequently called, it is more efficient to parse the argument
definitions once rather than letting getargs() parse the same data
structures again and again:

 sub f {
     my ($x, $y ,$z) = cgetargs(@_, qw(x y z));    # 'c' for cached
     # code of f
 }

If you call f() with an improper argument, an exception is thrown from the
perspective of the caller, i.e. pointing to the
place f() is called instead of within f() at the getargs() call, which would
be rather useless.

Here are some more examples:

Example 1 -- All mandatory:

   sub f {
       my ($port, $server) = getargs(@_,
           qw(port=i server=HTTP::Server));
   }

   f(-server => $server, port => 80);  # or -port, since - is optional
   f(port => 80, server => $server);
   f(server => $server);               # WRONG: missing mandatory -port
   f(server => 80, port => 80);        # WRONG: -server not an HTTP::Server
   f(server => undef, port => 80);     # WRONG: -server cannot be undef

Example 2 -- All optional

   sub cmd {
       my ($a, $o) = getargs(@_, [qw(a o=s)]);
   }

   cmd();                      # OK
   cmd(-a => undef);           # OK -a accepts anything, even undef
   cmd(-a => 1, -o => "..");   # OK
   cmd(-a => 1, -o => undef);  # WRONG: -o does not accept undef
   cmd(-x => 1);               # WRONG: -x is not a known argument name

Example 3  -- Mixed optional / mandatory

   sub f {
       my ($x, $z) = xgetargs(@_,
           -x  => 'i',                 # -x mandatory integer
           -z  => ['n', -20.4],        # -z optional, defaults to -20.4
       );
   }

   f(x => 1, z => {});     # WRONG: z is not a numerical value
   f(z => 1, x => -2);     # OK
   f(-z => 1);             # WRONG: mandatory x is missing
   f(-z => undef);         # WRONG: z cannot be undef

Example 4 -- Parsing options

   sub f {
       my ($x, $z) = xgetargs(@_,
           { -strict => 0, -ignorecase => 1 },
           -x  => 'i',                 # -x mandatory integer
           -z  => ['n', -20.4],        # -z optional, defaults to -20.4
       );
   }

   f(x => 1, foo => {});   # OK, -foo ignored since not strict
   f(-X => 1);             # OK, -X actually specifies -x with ignorecase

=head1 INTERFACE

All the routines take a mandatory first argument, called I<arglist>,
which is the array containing the named arguments for the routine
(i.e. a succession of I<name> => I<value> tuples).  This array is implicitly
passed as reference, and will usually be given as C<@_>.

All the routines take an optional I<options> argument which comes in the
second place.  It is an hash reference containing named options that
alter the behaviour of the routine.  More details given in the L<Options>
section.

All the routines return a list of the arguments in the order they are
specified, each I<slot> in the list being either the argument value, if
present, or C<undef> if missing (and not mandatory).

=head2 Simple Cases

Simple cases are handled by getargs(): named arguments should either be
I<all mandatory> or I<all optional>, and there is no provision for specifying
a default value for optional parameters.

The getargs() routine and its cousin cgetargs() have two different interfaces,
depending on whether the arguments are all mandatory or all optional.  We'll
only specify for getargs(), but the signature of cgetargs() is identical.

=over 4

=item getargs I<arglist>, I<options>, I<arg_spec1>, I<arg_spec2>, ...

We'll be ignoring the I<options> argument from our discussion.  See the
L<Options> section for details.

All the routine formal arguments specified by I<arg_spec1>, I<arg_spec2>,
etc... are mandatory.  If I<arg_spec1> is only a name, then it specifies
a mandatory formal argument of that name, which can be of any type, even
undef.  If the name is followed by C<=type> then C<type> specifies the
argument type: usually a reference type, unless 'i', 'n' or 's' is used
for integer, number and string scalars.  An integer is optionally signed
decimal digits, and a number is anything Perl takes as one
(L<Scalar::Util/looks_like_number>).  A string is any defined value that
isn't a reference.

For instance:

    foo               expects mandatory "foo" of "-foo" argument (undef ok)
    foo=s             idem, and argument cannot be undef or reference
    foo=i             value of argument -foo must be an integer
    foo=n             value of argument -foo must be a number
    foo=My::Package   foo is a blessed object, inheriting from My::Package
    foo=ARRAY         foo is an ARRAY reference

The rule for determining whether C<foo=X> means C<foo> is a reference C<X>
or C<foo> is an object whose class is an heir of C<X> depends on the
argument value at runtime: if it is an unblessed ref, strict reference
equality is expected.  If it is a blessed ref, type conformance is based
on inheritance, as you would expect.

Example:

    sub f {
        my ($port, $server) = getargs(@_,
            qw(port=i server=HTTP::Server));
    }

Some calls:

    f(-server => $server, port => 80);  # or -port, since - is optional
    f(port => 80, server => $server);
    f(server => $server);               # WRONG: missing mandatory -port
    f(server => 80, port => 80);        # WRONG: -server not an HTTP::Server
    f(server => undef, port => 80);     # WRONG: -server cannot be undef

By default, named argument processing is case-sensitive but there is an
option to ignore case.

=item getargs I<arglist>, I<options>, I<array_ref>

This form specifies that all the formal arguments specified in the
I<array_ref> are optional.  Think of the '[' and ']' (which you'll probably
use to supply the reference as a manifest constant) as syntactic markers
for optional things.  In the traditional Unix command line description,
something like:

    cmd [-a] [-o file]

typically denotes that options C<-a> and C<-o> are optional, and that C<-o>
takes one argument, a file name.  To specify the same things for routine
arguments using getargs():

    sub cmd {
        my ($a, $o) = getargs(@_, [qw(a o=s)]);
    }

Here however, the C<-a> argument can be anything: we're not specifying
switches, we're specifying I<named> arguments.  Big difference.

Some calls:

    cmd();                      # OK
    cmd(-a => undef);           # OK -a accepts anything, even undef
    cmd(-a => 1, -o => "..");   # OK
    cmd(-a => 1, -o => undef);  # WRONG: -o does not accept undef
    cmd(-x => 1);               # WRONG: -x is not a known argument name

It is important to note that there can only be tuples when using named
arguments, which means that the routine is called with an I<even> number
of arguments.  If you forget a C<,> separator between arguments, getargs()
will complain about an I<odd> number of arguments (provided the resulting
code still parses as valid Perl, naturally, or you'll never get a chance
to reach the execution of getargs() anyway).

=item cgetargs I<same args as getargs>

The cgetargs() routine behaves exactly as the getargs() routine: it takes
the same arguments, returns the same list.  The only difference is that
the first time it is called, it parses the argument definitions and caches
the result.

On subsequent calls to cgetargs() from the same place, the cached definitions
are re-used to check the arguments.  For frequently called routines, this
might be a win, even though Perl still needs to construct the argument list
to cgetargs() and call it.

=item cxgetargs I<same args as getargs>

Like cgetargs(), but with extended specifications allowing to specify defaults
for non-mandatory arguments. Be careful: those defaults are deep-cloned and
"frozen", so to speak.  Each call gets its own copy of a default, except for
what L<Storable> can't copy, such as code references, which are shared.

=back

=head2 Complex Cases

The xgetargs() routine and its cousin cxgetargs() (for the caching version)
allow for a more verbose description of named parameters which allows
specifying arguments that are mandatory or optional, and also give default
values to optional arguments.

=over 4

=item xgetargs I<arglist>, I<options>, I<name> => I<type>, ...

We'll be ignoring the I<options> argument from our discussion.  See L<Options>
for details.

There can be as many I<name> => I<type> tuples as necessary to describe all
the formal arguments of the routine.  The I<name> refers to the argument
name, and I<type> specifies both the mandatory nature and the expected type.
You may use I<name> or I<-name> to specify an argument called I<name>, and
the caller will also be able to spell it as he wishes.
The I<type> is encoded as follows:

    "i"      mandatory integer (scalar)
    "n"      mandatory number (scalar)
    "s"      mandatory string (scalar)
    "TYPE"   mandatory ref of type TYPE, or heir of type TYPE
    undef    unspecified type, but mandatory argument
    ["i"]    optional integer
    ["n"]    optional number
    ["s"]    optional string
    ["TYPE"] optional ref of type TYPE, or heir of type TYPE

For optional parameter, an optional second value may be inserted in the
list to specify a default value.  For instance, the tuple:

    'y' => ['HASH', { a => 1, b => 2 }]

specifies an optional named argument I<y>, which is expected to be a HASH
reference, and whose default value is the hash given.

You may specify an expression as default value instead of giving a manifest
constant, but B<BEWARE>: the cxgetargs() routine will take a snapshot of
your expression the first time it is called.  It's of no consequence
when using a manifest constant, but when using an expression, it will be
evaluated B<once> and the result of that evaluation will be taken as the
manifest constant to use subsequently (and this does B<not> mean the B<same>
reference will be returned, only the same topological structure as the one
we evaluated during caching).

Example:

    sub f {
        my ($x, $z) = cxgetargs(@_,
            -x  => 'i',                 # -x mandatory integer
            -z  => ['n', -20.4],        # -z optional, defaults to -20.4
        );
    }

    f(x => 1, z => {});     # WRONG: z is not a numerical value
    f(z => 1, x => -2);     # OK
    f(-z => 1);             # WRONG: mandatory x is missing
    f(-z => undef);         # WRONG: z cannot be undef

Remember that we are dealing with named parameters for a routine call,
not with option parsing.  Therefore, we are always expecting an I<even>
number of arguments, and those arguments are tuples I<name> => I<value>.

=back

=head2 Options

All the getargs() and xgetargs() routines take an optional hash reference as
second argument.  Keys in this hash define options that apply locally to
the call.  In the case of caching routines, e.g. cxgetargs(), the options
are only considered the first time, when the definitions are cached,
and are ignored on subsequent calls.  Therefore, it is wise to use manifest
constants when specifying options, or use the non-caching function family
instead if your options need to be dynamically computed (please, don't do that).

Options given there must be spelled out with the leading C<-> and are
case sensitive.  To enable an option, give a true value.  For instance:

    sub f {
        my ($x, $z) = cxgetargs(@_,
            { -strict => 0, -ignorecase => 1 },
            -x  => 'i',                 # -x mandatory integer
            -z  => ['n', -20.4],        # -z optional, defaults to -20.4
        );
    }

supplies two options, turning C<-ignorecase> on and C<-strict> off.

The available options are, in alphabetical order:

=over 4

=item -extra

Whether to report extra unknown arguments at the end of the argument list.
Example:

    my ($x, $y, @extra) = getargs(@_,
        { -extra => 1, -strict => 0 }, qw(x y));

Your setting is forced to false when C<-strict> is true.  The default
value is the negation of the boolean C<-strict> setting, which means
the above can be rewritten as:

    my ($x, $y, @extra) = getargs(@_, { -strict => 0 }, qw(x y));

which will implicitly set -extra to be true.  This is usually what you
want when not strict, i.e. get at the other parameters.  Assuming we
were writing the above for a function f(), calling:

    f(-x => 1, -y => 2, -other => 5);

would set:

    @extra = (-other => 5);

An alternative when you are not strict is to make use of the C<-inplace>
option to edit @_ inplace.

=item -ignorecase

Turn case-insensitive named parameters.  False by default.  Actually, if
not explicitly specified, the default setting depends on the way
C<Getargs::Long> was imported within the package scope.  If you said:

    use Getargs::Long;

then the default is indeed to be case-sensitive.  However, if you said:

    use Getargs::Long qw(ignorecase);

then the default for the package scope is to be case-insensitive.  You may
still specify the C<-ignorecase> option to force case sensitivity on a
per-routine basis, although I would never do such a thing and stick to a
uniform case sensitivity on a package basis.

=item -inplace

Whether to edit the routine's argument list inplace, removing processed
arguments as they are found and leaving unprocessed ones.  False by default.

Your setting is forced to false when C<-strict> is true, naturally, since
an unknown argument is an error.

=item -strict

Whether unknown named parameters are fatal.  True by default.
When C<-strict> is true, the C<-inplace> and C<-extra> options you may
specify are ignored and forced to false.

=back

=head1 BUGS

You must be careful in this implementation to list options and variables
in the very same order.  Some day, I will probably add another routine to
take arguments the way C<Getopt::Long> does to cope with this ordering
problem (but it forces to spell out variables twice -- once for declaration,
and once for specifying a pointer to it).

Please report bugs and suggestions at
L<https://github.com/coppit/getargs-long/issues>.

=head1 ALTERNATIVES

This module predates the common alternatives, which now cover most of what
it does.  For new code, consider:

=over 4

=item L<Type::Params>

Its C<signature_for> with C<named> and C<named_to_list> checks named
arguments against L<Type::Tiny> types (or any class name) and returns them
in order, as getargs() does.  It supports defaults, optional arguments,
unknown-argument errors and, in recent versions, a leading C<-> on names
(C<allow_dash>).  It is several times faster than cgetargs().

    use Type::Params qw(signature_for);
    use Types::Standard qw(Int Num);

    signature_for f => (
        named         => [ x => Int, z => Num, { default => -20.4 } ],
        named_to_list => 1,
    );

    sub f {
        my ($x, $z) = @_;
        ...
    }

=item L<Params::ValidationCompiler>

Its C<validation_for> with C<named_to_list> does the same with Type::Tiny,
Specio or Moose types.  The older L<Params::Validate> returns a hash
instead.

=item Subroutine signatures

Perl 5.44 added named parameters to signatures, as an experiment
(C<experimental::signature_named_parameters>):

    sub f (:$x, :$z = -20.4) { ... }

A named parameter without a default is mandatory, and unknown names are an
error, but there is no type checking.

=back

What Getargs::Long still offers is a one-line specification such as
C<qw(port=i server=HTTP::Server)>, a leading C<-> on names on any version,
case-insensitive names, and leaving unknown arguments in C<@_>
(C<-inplace>), with no dependencies outside the Perl core.

=head1 LICENSE

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself. See the file LICENSE in the distribution for
details.

=head1 AUTHOR

The original code (written before September 15, 2004) was written by
Raphael Manfredi E<lt>Raphael_Manfredi@pobox.comE<gt>.

Maintenance of this module is now being done by David Coppit
E<lt>david@coppit.orgE<gt>.

=head1 SEE ALSO

L<Type::Params>, L<Params::Validate>, L<Params::ValidationCompiler>

=cut

