use strict;
use warnings;

use Test::More tests => 19;
use Tie::Array ();
use Class::XSAccessor::Array ();

{
  package CountingTieArray;
  our @ISA = ('Tie::StdArray');

  sub TIEARRAY {
    my ($class, $counts) = @_;
    bless { data => [], counts => $counts }, $class;
  }
  sub FETCH {
    my ($self, $idx) = @_;
    $self->{counts}{FETCH}++;
    return $self->{data}[$idx];
  }
  sub STORE {
    my ($self, $idx, $val) = @_;
    $self->{counts}{STORE}++;
    return $self->{data}[$idx] = $val;
  }
  sub FETCHSIZE {
    my $self = shift;
    $self->{counts}{FETCHSIZE}++;
    return scalar @{$self->{data}};
  }
  sub STORESIZE {
    my ($self, $count) = @_;
    $self->{counts}{STORESIZE}++;
    $#{$self->{data}} = $count - 1;
  }
}

{
  package TiedArrayObj;
  Class::XSAccessor::Array->import(
    class            => 'TiedArrayObj',
    getters          => { get_0 => 0 },
    setters          => { set_0 => 0 },
    accessors        => { acc_0 => 0 },
    predicates       => { has_0 => 0 },
    lvalue_accessors => { lv_0  => 0 },
  );
  Class::XSAccessor::Array->import(
    class     => 'TiedArrayObj',
    chained   => 1,
    setters   => { cset_0 => 0 },
    accessors => { cacc_0 => 0 },
  );
}

{
  my %counts;
  my @arr;
  tie @arr, 'CountingTieArray', \%counts;
  my $obj = bless \@arr, 'TiedArrayObj';

  ok(!$obj->has_0, 'tied array: predicate false initially');
  cmp_ok($counts{FETCH} || 0, '>=', 1, 'tied array: FETCH invoked');

  is($obj->set_0('a1'), 'a1', 'tied array: setter returns value');
  is($counts{STORE}, 1, 'tied array: STORE invoked once');
  is($obj->get_0, 'a1', 'tied array: getter returns stored value');
  ok($obj->has_0, 'tied array: predicate true after store');

  is($obj->cset_0('a2'), $obj, 'tied array: chained_setter returns $obj');
  is($obj->acc_0, 'a2', 'tied array: accessor read');
  is($obj->acc_0('a3'), 'a3', 'tied array: accessor write');
  is($obj->cacc_0('a4'), $obj, 'tied array: chained_accessor write returns $obj');
  is($obj->cacc_0, 'a4', 'tied array: chained_accessor read');

  $obj->set_0(undef);
  ok(!$obj->has_0, 'tied array: predicate false for undef');

  eval { $obj->lv_0 = 'a5' };
  is($@, '', 'tied array: lvalue_accessor assignment does not die');
  is($obj->get_0, 'a5', 'tied array: lvalue_accessor assignment visible via getter');
}

# Also test Tie::StdArray directly
{
  my @arr;
  tie @arr, 'Tie::StdArray';
  my $obj = bless \@arr, 'TiedArrayObj';

  is($obj->set_0('std1'), 'std1', 'Tie::StdArray: setter');
  is($obj->get_0, 'std1', 'Tie::StdArray: getter');
  is($obj->acc_0('std2'), 'std2', 'Tie::StdArray: accessor write');
  is($obj->acc_0, 'std2', 'Tie::StdArray: accessor read');
  ok($obj->has_0, 'Tie::StdArray: predicate true');
}
