package Class::XSAccessor::Array;
use 5.008;
use strict;
use warnings;
use Carp qw/croak/;
use Class::XSAccessor;
use Class::XSAccessor::Heavy;

our $VERSION = '1.27';

my %BACKEND = (
  module       => __PACKAGE__,
  slot_key     => 'index',
  capabilities => {
    getters                 => 1,
    setters                 => 1,
    accessors               => 1,
    lvalue_accessors        => 1,
    predicates              => 1,
    chained                 => 1,
    true                    => 1,
    false                   => 1,
    constructors            => 1,
    positional_constructors => 1,
    per_method_spec         => 1,
    clearers                => 1,
    weak_ref                => 1,
    lazy_default            => 1,
    lazy_builder            => 1,
  },
  slot_types => [
    [ getter          => 'getters' ],
    [ setter          => 'setters' ],
    [ accessor        => 'accessors' ],
    [ lvalue_accessor => 'lvalue_accessors' ],
    [ predicate       => 'predicates' ],
    [ clearer         => 'clearers' ],
  ],
  list_types => [
    [ constructor            => 'constructors', 'constructor' ],
    [ positional_constructor => 'positional_constructors', 'positional_constructor' ],
    [ true                   => 'true' ],
    [ false                  => 'false' ],
  ],
  validate_slot => sub {
    my ($array_index, $type, $subname) = @_;
    croak("Cannot use undef as a array index for generating an XS $type accessor. (Sub: $subname)")
      if not defined $array_index;
    croak("Invalid array index '$array_index' for generating an XS $type accessor: must be a non-negative integer between 0 and 10000000. (Sub: $subname)")
      if $array_index !~ /^[0-9]+\z/ || $array_index > 10_000_000;
  },
  install => do {
    no warnings 'redefine'; # don't warn about an explicitly requested redefine
    my %INSTALLERS = (
      getter => sub {
        my ($subname, $spec) = @_;
        if ($spec->{lazy_mode}) {
          newxs_lazy_getter($subname, $spec->{slot}, $spec->{lazy_mode}, $spec->{lazy_spec},
            Class::XSAccessor::Heavy::_spec_flags($spec));
        }
        else {
          newxs_getter($subname, $spec->{slot});
        }
      },
      lvalue_accessor => sub { newxs_lvalue_accessor($_[0], $_[1]{slot}) },
      setter          => sub {
        newxs_setter($_[0], $_[1]{slot}, $_[1]{chained}, Class::XSAccessor::Heavy::_spec_flags($_[1]));
      },
      accessor => sub {
        my ($subname, $spec) = @_;
        my $flags = Class::XSAccessor::Heavy::_spec_flags($spec);
        if ($spec->{lazy_mode}) {
          newxs_lazy_accessor($subname, $spec->{slot}, $spec->{lazy_mode}, $spec->{lazy_spec}, $flags);
        }
        else {
          newxs_accessor($subname, $spec->{slot}, $spec->{chained}, $flags);
        }
      },
      predicate              => sub { newxs_predicate($_[0], $_[1]{slot}) },
      clearer                => sub { newxs_clearer($_[0], $_[1]{slot}) },
      constructor            => sub { newxs_constructor($_[0]) },
      positional_constructor => sub { newxs_positional_constructor($_[0]) },
      true                   => sub { Class::XSAccessor::newxs_boolean($_[0], 1) },
      false                  => sub { Class::XSAccessor::newxs_boolean($_[0], 0) },
    );
    sub {
      my ($type, $subname, $spec) = @_;
      my $fn = $INSTALLERS{$type} or croak("Unknown accessor type '$type'");
      no warnings 'redefine'; # don't warn about an explicitly requested redefine
      $fn->($subname, $spec);
    };
  },
);

sub capabilities {
  return Class::XSAccessor::Heavy::capabilities_for($BACKEND{capabilities});
}

sub has_capability {
  my ($class, @caps) = @_;
  return Class::XSAccessor::Heavy::has_capability($BACKEND{capabilities}, @caps);
}

sub import {
  my $own_class = shift;
  my ($caller_pkg) = caller();

  # Support both { getters => ... } and plain getters => ...
  my %opts = ref($_[0]) eq 'HASH' ? %{$_[0]} : @_;

  Class::XSAccessor::Heavy::install_methods($caller_pkg, \%opts, \%BACKEND);
}

1;

__END__

=head1 NAME

Class::XSAccessor::Array - Generate fast XS accessors without runtime compilation

=head1 SYNOPSIS
  
  package MyClassUsingArraysAsInternalStorage;
  use Class::XSAccessor::Array
    constructor => 'new',
    getters => {
      get_foo => 0, # 0 is the array index to access
      get_bar => 1,
    },
    setters => {
      set_foo => 0,
      set_bar => 1,
    },
    accessors => { # a mutator
      buz => 2,
    },
    predicates => { # test for definedness
      has_buz => 2,
    },
    clearers => {
      clear_buz => 2,
    },
    lvalue_accessors => { # see below
      baz => 3,
    },
    true => [ 'is_token', 'is_whitespace' ],
    false => [ 'significant' ];
  
  # The imported methods are implemented in fast XS.
  
  # normal class code here.

As of version 1.05, some alternative syntax forms are available:

  package MyClass;
  
  # Options can be passed as a HASH reference if you prefer it,
  # which can also help PerlTidy to flow the statement correctly.
  use Class::XSAccessor::Array {
    getters => {
      get_foo => 0,
      get_bar => 1,
    },
  };

=head1 DESCRIPTION

The module implements fast XS accessors both for getting at and
setting an object attribute. Additionally, the module supports
mutators and simple predicates (C<has_foo()> like tests for definedness
of an attributes).
The module works only with objects
that are implemented as B<arrays>. Using it on hash-based objects is
bound to make your life miserable. Refer to L<Class::XSAccessor> for
an implementation that works with hash-based objects.

A simple benchmark showed a significant performance
advantage over writing accessors in Perl.

Since version 0.10, the module can also generate simple constructors
(implemented in XS) for you. Simply supply the
C<constructor =E<gt> 'constructor_name'> option or the
C<constructors =E<gt> ['new', 'create', 'spawn']> option.
These constructors do the equivalent of the following Perl code:

  sub new {
    my $class = shift;
    return bless [], ref($class)||$class;
  }

That means they can be called on objects and classes but will not
clone objects entirely. Note that any parameters to new() will be
discarded!

For a positional constructor that populates the array from its
arguments, use C<positional_constructor =E<gt> 'constructor_name'> or
C<positional_constructors =E<gt> ['new', 'create']>, which does the
equivalent of:

  sub new {
    my $class = shift;
    return bless [ @_ ], ref($class)||$class;
  }

While generally more obscure than hash-based objects,
objects using blessed arrays as internal representation
are a bit faster as its somewhat faster to access arrays than hashes.
Accordingly, this module is slightly faster (~10-15%) than
L<Class::XSAccessor>, which works on hash-based objects.

The method names may be fully qualified. In the example of the
synopsis, you could have written C<MyClass::get_foo> instead
of C<get_foo>. This way, you can install methods in classes other
than the current class. See also: The C<class> option below.

Since version 1.01, you can generate extremely simple methods which
just return true or false (and always do so). If that seems like a
really superfluous thing to you, then think of a large class hierarchy
with interfaces such as PPI. This is implemented as the C<true>
and C<false> options, see synopsis.

C<clearers> delete the element at the given array index (equivalent to
C<delete $self-E<gt>[$index]>), discarding the value in void context or
returning the deleted value (or C<undef>) in scalar/list context.

Slot-based methods also accept a per-method hashref specification
C<< { index =E<gt> $index, ... } >> supporting per-method C<chained>,
C<weak_ref>, and lazy C<default> (scalar or C<CODE> ref) or C<builder>
(method name) on C<getters> and C<accessors>. Note that lazy
initialization triggers when C<!exists $self-E<gt>[$index]> (sparse or
out-of-bounds), whereas C<predicates> tests C<defined>.

=head1 OPTIONS

In addition to specifying the types and names of accessors, you can add options
which modify behaviour. The options are specified as key/value pairs just as the
accessor declaration. Example:

  use Class::XSAccessor::Array
    getters => {
      get_foo => 0,
    },
    replace => 1;

The list of available options is:

=head2 replace

Set this to a true value to prevent C<Class::XSAccessor::Array> from
complaining about replacing existing subroutines.

=head2 chained

Set this to a true value to change the return value of setters
and mutators (when called with an argument).
If C<chained> is enabled, the setters and accessors/mutators will
return the object. Mutators called without an argument still
return the value of the associated attribute.

As with the other options, C<chained> affects all methods generated
in the same C<use Class::XSAccessor::Array ...> statement unless
overridden per method:

  use Class::XSAccessor::Array
    setters => {
      set_foo => 0,
      set_bar => { index => 1, chained => 1 },
    };

=head2 weak_ref

Set this to a true value (top-level or per-method) so C<setters>,
C<accessors>, and lazy C<getters> weaken any reference stored in the
attribute slot (matching C<Scalar::Util::weaken>). Storing C<undef> or
a non-reference scalar is a silent no-op.

=head2 class

By default, the accessors are generated in the calling class. Using
the C<class> option, you can explicitly specify where the methods
are to be generated.

=head1 LVALUES

Support for lvalue accessors via the keyword C<lvalue_accessors>
was added in version 1.08. At this point, B<THEY ARE CONSIDERED HIGHLY
EXPERIMENTAL>. Furthermore, their performance hasn't been benchmarked
yet.

The following example demonstrates an lvalue accessor:

  package Address;
  use Class::XSAccessor::Array
    positional_constructor => 'new',
    lvalue_accessors => { zip_code => 0 };
  
  package main;
  my $address = Address->new(2);
  print $address->zip_code, "\n"; # prints 2
  $address->zip_code = 76135; # <--- This is it!
  print $address->zip_code, "\n"; # prints 76135

=head1 ADVANCED / FRAMEWORK USERS

Framework authors can query supported features at runtime without
hardcoding version checks:

  if (Class::XSAccessor::Array->can('has_capability')
      && Class::XSAccessor::Array->has_capability('positional_constructors')) {
    ...
  }

  my $caps = Class::XSAccessor::Array->capabilities; # fresh hashref copy

C<has_capability(@caps)> returns true only when I<all> listed
capabilities are supported. For older installed versions that predate
C<capabilities()> / C<has_capability()>, guard new capabilities with
C<can('has_capability')> or snapshot C<capabilities()> at C<BEGIN> time;
see L<Class::XSAccessor/ADVANCED / FRAMEWORK USERS> for details.

=head1 CAVEATS

Objects based on I<tied> arrays are supported via automatic fallback to Perl's standard array APIs, while the fast paths target ordinary arrays.

Scary code exploiting strange XS features.

If you think writing an accessor in XS should be a laughably simple exercise, then
please contemplate how you could instantiate a new XS accessor for a new hash key
or array index that's only known at run-time. Note that compiling C code at run-time
a la Inline::C is a no go.

Threading. With version 1.00, a memory leak has been B<fixed> that would leak a small amount of
memory if you loaded C<Class::XSAccessor>-based classes in a subthread that hadn't been loaded
in the "main" thread before. If the subthread then terminated, a hash key and an int per
associated method used to be lost. Note that this mattered only if classes were B<only> loaded
in a sort of throw-away thread.

In the new implementation as of 1.00, the memory will not be released again either in the above
situation. But it will be recycled when the same class or a similar class is loaded
again in B<any> thread.

=head1 SEE ALSO

=over

=item * L<Class::XSAccessor>

=item * L<AutoXS>

=back

=head1 AUTHORS

=over

=item * Steffen Mueller E<lt>cpan@steffen-mueller.netE<gt>

=item * chocolateboy E<lt>chocolate@cpan.orgE<gt>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2008-2026 by Steffen Mueller

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.8 or,
at your option, any later version of Perl 5 you may have available.

=cut
