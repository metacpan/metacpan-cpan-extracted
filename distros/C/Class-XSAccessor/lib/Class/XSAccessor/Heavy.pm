package # hide from PAUSE
    Class::XSAccessor::Heavy;

use 5.008;
use strict;
use warnings;
use Carp;

our $VERSION  = '1.27';
our @CARP_NOT = qw(
        Class::XSAccessor
        Class::XSAccessor::Array
);

# TODO Move more duplicated code from XSA and XSA::Array here


use constant {
  CXSA_FLAG_CHAINED  => 1,
  CXSA_FLAG_WEAK_REF => 2,
  CXSA_LAZY_STATIC   => 1,
  CXSA_LAZY_CODE     => 2,
  CXSA_LAZY_BUILDER  => 3,
};

my %NON_CHAINABLE_TYPES = map { $_ => 1 } qw(
  getter lvalue_accessor def_predicate ex_predicate predicate clearer test
);

my %NON_WEAKABLE_TYPES = map { $_ => 1 } qw(
  getter lvalue_accessor def_predicate ex_predicate predicate clearer test
);

my $SET_SUBNAME;
sub _set_subname {
  my ($name, $code) = @_;
  if (!defined $SET_SUBNAME) {
    local $@;
    $SET_SUBNAME = eval { require Sub::Util; Sub::Util->can('set_subname') } || 0;
  }
  $SET_SUBNAME->($name, $code) if $SET_SUBNAME;
}

sub capabilities_for {
  my ($caps) = @_;
  return { %{ $caps || {} } };
}

sub has_capability {
  my ($table, @caps) = @_;
  return 0 if !@caps || !$table;
  for my $cap (@caps) {
    return 0 if !defined($cap) || !$table->{$cap};
  }
  return 1;
}

sub _spec_flags {
  my ($spec) = @_;
  return ($spec->{chained}  ? CXSA_FLAG_CHAINED  : 0)
       | ($spec->{weak_ref} ? CXSA_FLAG_WEAK_REF : 0);
}

sub _normalize_slot_spec {
  my ($val, $type, $subname, $opts, $backend) = @_;
  my $slot_key = $backend->{slot_key};

  if (ref($val) eq 'HASH') {
    for my $k (keys %$val) {
      if ($k ne $slot_key && $k ne 'chained' && $k ne 'weak_ref' && $k ne 'default' && $k ne 'builder') {
        croak("Unknown option '$k' for XS $type accessor. (Sub: $subname)");
      }
    }
    my $has_default = exists $val->{default};
    my $has_builder = exists $val->{builder};
    if ($has_default && $has_builder) {
      croak("Cannot specify both 'default' and 'builder' for XS $type accessor. (Sub: $subname)");
    }
    my $is_lazy = $has_default || $has_builder;
    if ($is_lazy && $type ne 'getter' && $type ne 'accessor') {
      croak("Options 'default' and 'builder' are not supported for XS $type accessor. (Sub: $subname)");
    }
    if (exists $val->{chained} && $NON_CHAINABLE_TYPES{$type}) {
      croak("Option 'chained' is not supported for XS $type accessor. (Sub: $subname)");
    }
    if (exists $val->{weak_ref} && $NON_WEAKABLE_TYPES{$type} && !($type eq 'getter' && $is_lazy)) {
      croak("Option 'weak_ref' is not supported for XS $type accessor. (Sub: $subname)");
    }

    my ($lazy_mode, $lazy_spec) = (0, undef);
    if ($has_default) {
      my $def = $val->{default};
      if (ref($def)) {
        croak("Invalid 'default' for XS $type accessor: expected scalar or CODE ref. (Sub: $subname)")
          if ref($def) ne 'CODE';
        ($lazy_mode, $lazy_spec) = (CXSA_LAZY_CODE, $def);
      }
      else {
        ($lazy_mode, $lazy_spec) = (CXSA_LAZY_STATIC, $def);
      }
    }
    elsif ($has_builder) {
      my $bld = $val->{builder};
      croak("Invalid 'builder' for XS $type accessor: expected non-empty method name. (Sub: $subname)")
        if !defined($bld) || ref($bld) || $bld eq '';
      croak("Builder method name contains embedded NUL byte. (Sub: $subname)")
        if index($bld, "\0") != -1;
      ($lazy_mode, $lazy_spec) = (CXSA_LAZY_BUILDER, $bld);
    }

    my $slot = $val->{$slot_key};
    $backend->{validate_slot}->($slot, $type, $subname);
    my $chained  = exists $val->{chained}  ? ($val->{chained}  ? 1 : 0) : ($opts->{chained}  || 0);
    my $weak_ref = exists $val->{weak_ref} ? ($val->{weak_ref} ? 1 : 0) : ($opts->{weak_ref} || 0);
    return {
      slot      => $slot,
      chained   => $chained,
      weak_ref  => $weak_ref,
      lazy_mode => $lazy_mode,
      lazy_spec => $lazy_spec,
    };
  }

  $backend->{validate_slot}->($val, $type, $subname);
  return {
    slot      => $val,
    chained   => ($opts->{chained}  || 0),
    weak_ref  => ($opts->{weak_ref} || 0),
    lazy_mode => 0,
    lazy_spec => undef,
  };
}

sub _install_one {
  my ($caller_pkg, $subname, $spec, $opts, $type, $backend) = @_;

  if (index($subname, "\0") != -1) {
    croak("Subroutine name contains embedded NUL byte");
  }

  $subname = "${caller_pkg}::$subname" if $subname !~ /::/ && $subname !~ /'/;
  $subname =~ s/'/::/g;

  check_sub_existence($subname, $backend->{module}) if not $opts->{replace};
  no warnings 'redefine'; # don't warn about an explicitly requested redefine

  $backend->{install}->($type, $subname, $spec);
}

sub install_methods {
  my ($caller_pkg, $opts, $backend) = @_;
  $caller_pkg = $opts->{class} if defined $opts->{class};

  for my $entry (@{ $backend->{slot_types} }) {
    my ($type, $opt_key) = @$entry;
    my $raw = $opts->{$opt_key} || {};
    my $subs = $backend->{normalize_bucket} ? $backend->{normalize_bucket}->($raw) : $raw;
    for my $subname (keys %$subs) {
      my $spec = _normalize_slot_spec($subs->{$subname}, $type, $subname, $opts, $backend);
      _install_one($caller_pkg, $subname, $spec, $opts, $type, $backend);
    }
  }

  for my $entry (@{ $backend->{list_types} }) {
    my ($type, $opt_key, $fallback_key) = @$entry;
    my $subs = $opts->{$opt_key}
      || (defined($fallback_key) && defined($opts->{$fallback_key}) ? [ $opts->{$fallback_key} ] : []);
    for my $subname (@$subs) {
      _install_one($caller_pkg, $subname, {}, $opts, $type, $backend);
    }
  }
}

sub check_sub_existence {
  my ($subname, $module) = @_;
  $module = (caller())[0] unless defined $module;

  if (index($subname, "\0") != -1) {
    Carp::croak("Subroutine name contains embedded NUL byte");
  }

  $subname =~ s/'/::/g;
  my $sub_package = $subname;
  $sub_package =~ s/([^:]+)$// or die;
  my $bare_subname = $1;
    
  my $sym;
  {
    no strict 'refs';
    $sym = \%{"$sub_package"};
  }
  no warnings;
  local *s = $sym->{$bare_subname};
  my $coderef = *s{CODE};
  if ($coderef) {
    $sub_package =~ s/::$//;
    Carp::croak("Cannot replace existing subroutine '$bare_subname' in package '$sub_package' with an XS implementation. If you wish to force a replacement, add the 'replace => 1' parameter to the arguments of 'use $module'.");
  }
}

1;

__END__

=head1 NAME

Class::XSAccessor::Heavy - Guts you don't care about

=head1 SYNOPSIS
  
  use Class::XSAccessor!

=head1 DESCRIPTION

Common guts for Class::XSAccessor and Class::XSAccessor::Array.
No user-serviceable parts inside!

=head1 SEE ALSO

L<Class::XSAccessor>
L<Class::XSAccessor::Array>

=head1 AUTHORS

=over

=item * Steffen Mueller E<lt>cpan@steffen-mueller.netE<gt>

=item * chocolateboy, E<lt>chocolate@cpan.orgE<gt>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2008-2026 by Steffen Mueller

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.8 or,
at your option, any later version of Perl 5 you may have available.

=cut

