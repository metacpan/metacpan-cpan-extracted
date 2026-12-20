use strict;
use warnings;

use Test::More tests => 24;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

{
  package BaseReent;
  Class::XSAccessor->import(
    class       => 'BaseReent',
    constructor => 'new',
    getters     => { get_a => 'a', get_b => 'b' },
    setters     => { set_a => 'a', set_b => 'b' },
    accessors   => { a => 'a', b => 'b' },
  );
}

{
  package SubReent;
  our @ISA = ('BaseReent');
}

{
  package AltBaseReent;
  sub get_a { return 'from_alt:' . $_[0]->{a} }
}

# 1. Warm up call site, then redefine XSUB -> pure Perl -> XSUB
{
  package RedefTarget;
  Class::XSAccessor->import(
    class   => 'RedefTarget',
    getters => { val => 'val' },
    setters => { set_val => 'val' },
  );
}

{
  my $obj = bless { val => 'xs1' }, 'RedefTarget';
  for my $i (1 .. 4) {
    is($obj->val, 'xs1', "warm up XSUB getter ($i)");
  }

  {
    no strict 'refs';
    no warnings qw(redefine once);
    *RedefTarget::val = sub { return 'pp:' . $_[0]->{val} };
  }
  is($obj->val, 'pp:xs1', 'redefined XSUB -> pure Perl at warmed call site');
  is($obj->val, 'pp:xs1', 'pure Perl remains active on subsequent call');

  # Redefine back to XSUB (setter!) at the same call site
  Class::XSAccessor->import(
    class   => 'RedefTarget',
    replace => 1,
    setters => { val => 'val' },
  );
  is($obj->val('xs2'), 'xs2', 'redefined pure Perl -> XSUB setter');
  is($obj->{val}, 'xs2', 'XSUB setter wrote new value');
}

# 2. Dynamic @ISA / mro invalidation
{
  my $sub = SubReent->new(a => 'sub_a');
  for my $i (1 .. 3) {
    is($sub->get_a, 'sub_a', "inherited XSUB warmed ($i)");
  }

  @SubReent::ISA = ('AltBaseReent');
  mro::method_changed_in('SubReent') if eval { require mro; 1 };
  is($sub->get_a, 'from_alt:sub_a', 'ISA change overrides inherited XSUB cleanly');

  @SubReent::ISA = ('BaseReent');
  mro::method_changed_in('SubReent') if defined &mro::method_changed_in;
  is($sub->get_a, 'sub_a', 'ISA restored back to BaseReent');
}

# 3. Symbolic call, coderef call, and dynamic method name mixing types
{
  my $obj = BaseReent->new(a => 'A', b => 'B');
  my $cref = $obj->can('get_a');
  for (1 .. 3) {
    is(BaseReent::get_a($obj), 'A', 'direct symbolic call after warmup');
    is($obj->$cref, 'A', 'coderef method call');
  }

  my @results;
  for my $m (qw(get_a set_b get_b get_a)) {
    if ($m eq 'set_b') {
      push @results, $obj->$m('B2');
    } else {
      push @results, $obj->$m();
    }
  }
  is_deeply(\@results, ['A', 'B2', 'B2', 'A'], 'polymorphic method call site');
}

# 4. Reentrancy + stack reallocation inside DESTROY during setter
{
  my $reent_ran = 0;
  my $deep_sum  = 0;

  {
    package StackStressGuard;
    sub new { bless { obj => $_[1] }, $_[0] }
    sub DESTROY {
      my $self = shift;
      $reent_ran++;
      my $o = $self->{obj};
      # Call other XS accessors reentrantly
      $o->set_b('from_destroy:' . $o->get_b);
      # Force Perl argument stack reallocation with a large argument list
      my $grow = sub {
        my $s = 0;
        $s += $_ for @_;
        return $s;
      };
      $deep_sum = $grow->(1 .. 500);
    }
  }

  my $o = BaseReent->new(a => 'init', b => 'b0');
  $o->set_a(StackStressGuard->new($o));
  is($o->set_a('after_reent'), 'after_reent', 'outer setter survives reentrant DESTROY + stack grow');
  is($reent_ran, 1, 'DESTROY ran once');
  is($o->get_b, 'from_destroy:b0', 'reentrant XS setter/getter inside DESTROY succeeded');
  is($deep_sum, 125250, 'stack growth call inside DESTROY succeeded');
}
