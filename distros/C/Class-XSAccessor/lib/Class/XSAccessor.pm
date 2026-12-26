package Class::XSAccessor;
use 5.008;
use strict;
use warnings;
use Carp qw/croak/;
use Class::XSAccessor::Heavy;
use XSLoader;

our $VERSION = '1.27';

XSLoader::load('Class::XSAccessor', $VERSION);

sub _make_hash {
  my $ref = shift;

  if (ref ($ref)) {
    if (ref($ref) eq 'ARRAY') {
      $ref = { map { $_ => $_ } @$ref }
    } 
  } else {
    $ref = { $ref, $ref };
  }

  return $ref;
}

my %BACKEND = (
  module           => __PACKAGE__,
  slot_key         => 'key',
  normalize_bucket => \&_make_hash,
  capabilities     => {
    getters            => 1,
    setters            => 1,
    accessors          => 1,
    lvalue_accessors   => 1,
    defined_predicates => 1,
    exists_predicates  => 1,
    chained            => 1,
    true               => 1,
    false              => 1,
    constructors       => 1,
    per_method_spec    => 1,
    clearers           => 1,
    weak_ref           => 1,
    lazy_default       => 1,
    lazy_builder       => 1,
  },
  slot_types       => [
    [ getter          => 'getters' ],
    [ setter          => 'setters' ],
    [ accessor        => 'accessors' ],
    [ lvalue_accessor => 'lvalue_accessors' ],
    [ test            => '__tests__' ],
    [ ex_predicate    => 'exists_predicates' ],
    [ def_predicate   => 'defined_predicates' ],
    [ def_predicate   => 'predicates' ],
    [ clearer         => 'clearers' ],
  ],
  list_types => [
    [ constructor => 'constructors', 'constructor' ],
    [ true        => 'true' ],
    [ false       => 'false' ],
  ],
  validate_slot => sub {
    my ($hashkey, $type, $subname) = @_;
    croak("Cannot use undef as a hash key for generating an XS $type accessor. (Sub: $subname)")
      if not defined $hashkey;
    croak("Hash key length exceeds maximum supported length (10000000). (Sub: $subname)")
      if length($hashkey) > 10_000_000;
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
      def_predicate => sub { newxs_defined_predicate($_[0], $_[1]{slot}) },
      ex_predicate  => sub { newxs_exists_predicate($_[0], $_[1]{slot}) },
      clearer       => sub { newxs_clearer($_[0], $_[1]{slot}) },
      constructor   => sub { newxs_constructor($_[0]) },
      true          => sub { newxs_boolean($_[0], 1) },
      false         => sub { newxs_boolean($_[0], 0) },
      test          => sub { newxs_test($_[0], $_[1]{slot}) },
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

Class::XSAccessor - Generate fast XS accessors without runtime compilation

=head1 SYNOPSIS

  package MyClass;
  use Class::XSAccessor
    replace     => 1,   # Replace existing methods (if any)
    constructor => 'new',
    getters     => {
      get_foo => 'foo', # 'foo' is the hash key to access
      get_bar => 'bar',
    },
    setters => {
      set_foo => 'foo',
      set_bar => 'bar',
    },
    accessors => {
      foo => 'foo',
      bar => 'bar',
    },
    # "predicates" is an alias for "defined_predicates"
    defined_predicates => {
      defined_foo => 'foo',
      defined_bar => 'bar',
    },
    exists_predicates => {
      has_foo => 'foo',
      has_bar => 'bar',
    },
    clearers => {
      clear_foo => 'foo',
    },
    lvalue_accessors => { # see below
      baz => 'baz', # ...
    },
    true  => [ 'is_token', 'is_whitespace' ],
    false => [ 'significant' ];
  
  # The imported methods are implemented in fast XS.
  
  # normal class code here.

As of version 1.05, some alternative syntax forms are available:

  package MyClass;
  
  # Options can be passed as a HASH reference, if preferred,
  # which can also help Perl::Tidy to format the statement correctly.
  use Class::XSAccessor {
     # If the name => key values are always identical,
     # the following shorthand can be used.
     accessors => [ 'foo', 'bar' ],
  };

=head1 DESCRIPTION

Class::XSAccessor implements fast read, write and read/write accessors in XS.
Additionally, it can provide predicates such as C<has_foo()> for testing
whether the attribute C<foo> exists in the object (which is different from
"is defined within the object").
It only works with objects that are implemented as ordinary hashes.
L<Class::XSAccessor::Array> implements the same interface for objects
that use arrays for their internal representation.

Since version 0.10, the module can also generate simple constructors
(implemented in XS). Simply supply the
C<constructor =E<gt> 'constructor_name'> option or the
C<constructors =E<gt> ['new', 'create', 'spawn']> option.
These constructors do the equivalent of the following Perl code:

  sub new {
    my $class = shift;
    return bless { @_ }, ref($class)||$class;
  }

That means they can be called on objects and classes but will not
clone objects entirely. Parameters to C<new()> are added to the
object.

The XS accessor methods are between 3 and 4 times faster than typical
pure-Perl accessors in some simple benchmarking.
The lower factor applies to the potentially slightly obscure
C<sub set_foo_pp {$_[0]-E<gt>{foo} = $_[1]}>, so if you usually
write clear code, a factor of 3.5 speed-up is a good estimate.
If in doubt, do your own benchmarking!

The method names may be fully qualified. The example in the synopsis could
have been written as C<MyClass::get_foo> instead
of C<get_foo>. This way, methods can be installed in classes other
than the current class. See also: the C<class> option below.

By default, the setters return the new value that was set,
and the accessors (mutators) do the same. This behaviour can be changed
with the C<chained> option - see below. The predicates return a boolean.

Since version 1.01, C<Class::XSAccessor> can generate extremely simple methods which
just return true or false (and always do so). If that seems like a
really superfluous thing to you, then consider a large class hierarchy
with interfaces such as L<PPI>. These methods are provided by the C<true>
and C<false> options - see the synopsis.

C<defined_predicates> check whether a given object attribute is defined.
C<predicates> is an alias for C<defined_predicates> for compatibility with
older versions of C<Class::XSAccessor>. C<exists_predicates> checks
whether the given attribute exists in the object using C<exists>.

C<clearers> delete the attribute from the object hash (equivalent to
C<delete $self-E<gt>{$key}>). In void context the value is discarded;
in scalar or list context the deleted value (or C<undef>) is returned.

Slot-based methods (C<getters>, C<setters>, C<accessors>, C<clearers>,
C<predicates>, C<lvalue_accessors>) also accept a per-method hashref
specification of the form C<< { key =E<gt> $key, ... } >> to override
options or configure lazy initialization:

  use Class::XSAccessor
    getters => {
      get_a => { key => 'a', default => 'fallback' },
      get_b => { key => 'b', default => sub { [] } },
      get_c => { key => 'c', builder => '_build_c' },
    },
    accessors => {
      parent => { key => 'parent', weak_ref => 1 },
      cache  => { key => 'cache',  builder => '_build_cache', chained => 1 },
    };

Lazy C<default> (a non-reference scalar or C<CODE> reference) and
C<builder> (a method name called as C<< $self-E<gt>$builder >>) are
triggered on read only when the key does not C<exists> in the object
hash; subsequent reads hit the ~25ns fast path directly. Both compose
with C<weak_ref> and (for C<accessors>) C<chained>.

=head1 OPTIONS

In addition to specifying the types and names of accessors, additional options
can be supplied which modify behaviour. The options are specified as key/value pairs
in the same manner as the accessor declaration. For example:

  use Class::XSAccessor
    getters => {
      get_foo => 'foo',
    },
    replace => 1;

The list of available options is:

=head2 replace

Set this to a true value to prevent C<Class::XSAccessor> from
complaining about replacing existing subroutines.

=head2 chained

Set this to a true value to change the return value of setters
and mutators (when called with an argument).
If C<chained> is enabled, the setters and accessors/mutators will
return the object. Mutators called without an argument still
return the value of the associated attribute.

As with the other options, C<chained> affects all methods generated
in the same C<use Class::XSAccessor ...> statement unless overridden
per method:

  use Class::XSAccessor
    setters => {
      set_foo => 'foo',
      set_bar => { key => 'bar', chained => 1 },
    };

=head2 weak_ref

Set this to a true value (top-level or per-method) so C<setters>,
C<accessors>, and lazy C<getters> weaken any reference stored in the
attribute slot (matching C<Scalar::Util::weaken>). Storing C<undef> or
a non-reference scalar is a silent no-op.

=head2 class

By default, the accessors are generated in the calling class. The
the C<class> option allows the target class to be specified.

=head1 LVALUES

Support for lvalue accessors via the keyword C<lvalue_accessors>
was added in version 1.08. At this point, B<THEY ARE CONSIDERED HIGHLY
EXPERIMENTAL>. Furthermore, their performance hasn't been benchmarked
yet.

The following example demonstrates an lvalue accessor:

  package Address;
  use Class::XSAccessor
    constructor => 'new',
    lvalue_accessors => { zip_code => 'zip' };
  
  package main;
  my $address = Address->new(zip => 2);
  print $address->zip_code, "\n"; # prints 2
  $address->zip_code = 76135; # <--- This is it!
  print $address->zip_code, "\n"; # prints 76135

=head1 ADVANCED / FRAMEWORK USERS

Framework authors (such as C<Moo>, C<MooseX::XSAccessor>, or
C<Class::Accessor::Grouped>) can query supported features at runtime
without hardcoding fragile version checks:

  if (Class::XSAccessor->can('has_capability')
      && Class::XSAccessor->has_capability('per_method_spec')) {
    # safe to pass { key => ..., chained => ... } specs
  }

  my $caps = Class::XSAccessor->capabilities; # fresh hashref copy

C<has_capability(@caps)> returns true only when I<all> listed
capabilities are supported.

To support older installed versions of C<Class::XSAccessor> that
predate C<capabilities()> / C<has_capability()> alongside newer ones,
use C<can('has_capability')> for any newly introduced feature (since
new capabilities only exist in versions that implement
C<has_capability>), or snapshot capabilities once at C<BEGIN> time:

  my %XS_CAPS = Class::XSAccessor->can('capabilities')
    ? %{ Class::XSAccessor->capabilities }
    : do {
        my $v = eval { Class::XSAccessor->VERSION } || 0;
        (
          ($v >= 1.07 ? map { $_ => 1 } qw(getters setters accessors chained constructors) : ()),
          ($v >= 1.08 ? (lvalue_accessors => 1) : ()),
          ($v >= 1.17 ? (exists_predicates => 1, defined_predicates => 1) : ()),
        );
      };

Distinct low-level XS installers (C<newxs_*>) can also be checked
directly with C<< Class::XSAccessor->can('newxs_...') >>.

Version-to-capability history:

  1.07  getters, setters, accessors, chained, constructors
  1.08  lvalue_accessors
  1.17  exists_predicates, defined_predicates
  1.25+ capabilities / has_capability, per_method_spec, clearers,
        weak_ref, lazy_default, lazy_builder

=head1 CAVEATS

Objects based on I<tied> or restricted hashes (and tied arrays) are supported via automatic fallback to Perl's standard hash/array APIs, while the fast paths target ordinary hashes and arrays.

Scary code exploiting strange XS features.

If you think writing an accessor in XS should be a laughably simple exercise, then
please contemplate how you could instantiate a new XS accessor for a new hash key
that's only known at run-time. Note that compiling C code at run-time a la L<Inline::C|Inline::C>
is a no go.

Threading. With version 1.00, a memory leak has been B<fixed>. Previously, a small amount of
memory would leak if C<Class::XSAccessor>-based classes were loaded in a subthread without having
been loaded in the "main" thread. If the subthread then terminated, a hash key and an int per
associated method used to be lost. Note that this mattered only if classes were B<only> loaded
in a sort of throw-away thread.

In the new implementation, as of 1.00, the memory will still not be released, in the same situation,
but it will be recycled when the same class, or a similar class, is loaded again in B<any> thread.

=head1 SEE ALSO

=over

=item * L<Class::XSAccessor::Array>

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
