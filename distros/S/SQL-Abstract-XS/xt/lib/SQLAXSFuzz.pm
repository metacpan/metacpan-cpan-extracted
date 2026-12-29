package SQLAXSFuzz;
use strict;
use warnings;

# Random method calls for a generator object, as Perl code. Most of them are valid, some are hostile. The random
# numbers are our own, so a seed means the same statements on every platform and every version of Perl.

sub new {
  my ($class, $seed) = @_;
  return bless {state => $seed % 2147483646 + 1}, $class;
}

# Park-Miller, exact in floating point
sub rand {
  my ($self, $max) = @_;
  $self->{state} = $self->{state} * 16807 % 2147483647;
  return $self->{state} / 2147483647 * ($max // 1);
}

sub pick { $_[int $_[0]->rand($#_) + 1] }

my @NAMES   = qw(id name email role active created users.id posts.title t.*);
my @HOSTILE = (
  q{'a.b.c'},          q{'*'},    q{'we"ird'}, q{'back`tick'}, q{'a]b'},  q{"n\x{e4}me"},
  q{"\x{442}\x{435}"}, q{''},     q{'a;b'},    q{'go x'},      q{"a\0b"}, q{'.a'},
  q{'a.'},             q{'..'},   q{0},        q{'a b'},       q{'-x'},   q{'x' x 300},
  q{'count(*)'},       q{"a\nb"}, q{'a\\\\b'},
);
my @OPS = (
  qw(= = = != <> < > <= >= -like -not_like -ilike -in -in -not_in -between -not_between -is -is_not @> && ~),
  q{'not like'}, q{'not in'}, q{'NOT IN'}, q{'LIKE'},
  q{'is distinct from'},
  qw(-and -or -ident -value -json),
);
my @BAD_OPS = (
  qw(-bogus -IN -not -nest -bool -func -like2 -asc -bind -is_null -op -literal -),
  q{'; drop'}, q{''}, q{"\x{e9}"}, q{"like\tx"}, q{'x' x 100},
);
my @SCALARS = (
  qw(1 23 0 1.5 -1), q{'sri'},      q{'%sri%'}, q{''}, q{'0 but true'}, q{"\x{263a}"},
  q{"caf\x{e9}"},    q{'x' x 2000}, q{"it's ? ; --"},
);
my @JUNK = (
  q{sub {1}},                 q{\*STDOUT},
  q{qr/x/},                   q{\\\\'x'},
  q{bless({}, 'Foo')},        q{bless([], 'Foo')},
  q{Str->new('o')},           q{[]},
  q{{}},                      q{[[[[]]]]},
  q{{a => {b => {c => {}}}}}, q{[undef, undef]},
  q{\undef},                  q{\''},
  q{\1},                      q{do { my @a; $#a = 3; \@a }},
  q{\['now() + ?', 1]},       q{\['?', [a => 1]]},
  q{['-and']},                q{{-and => []}},
  q{\'now()'},
);

sub ident {
  my $self = shift;
  return $self->rand < .9 ? "'" . $self->pick(@NAMES) . "'" : $self->pick(@HOSTILE);
}

sub op {
  my $self = shift;
  my $op   = $self->rand < .93 ? $self->pick(@OPS) : $self->pick(@BAD_OPS);
  return $op =~ /^['"]/ ? $op : "'$op'";
}

sub scalar_val { $_[0]->pick(@SCALARS) }
sub junk       { $_[0]->pick(@JUNK) }

sub list {
  my ($self, $max, $cb) = @_;
  join ', ', map { $cb->() } 0 .. int $self->rand($max);
}

sub val {
  my ($self, $d) = @_;
  my $r = $self->rand;
  return $self->scalar_val                                                             if $r < .4 || $d > 5;
  return 'undef'                                                                       if $r < .46;
  return '[' . $self->list(4, sub { $self->scalar_val }) . ']'                         if $r < .56;
  return '{' . $self->list(1.4, sub { $self->op . ' => ' . $self->val($d + 1) }) . '}' if $r < .76;
  return $self->pick(q{\'now()'}, q{\['lower(?)', 'X']}, q{\'(SELECT id FROM t)'}, q{\['(SELECT ?)', 1]}) if $r < .82;
  return $self->pick(
    q{{-json => {a => [1, 2]}}},
    q{{-ident => 'name'}},
    q{{-value => [1]}},
    q{{-lower => 'x'}},
    q{{-nest => undef, -lower => 'x'}},
    q{{-or => {}, -lower => 'x', -upper => 'y'}},
    q{{-and => [], -upper => 'x'}},
    q{{-lower => 'x', -upper => 'y'}},
    q{{-func => ['coalesce', \'a', 1]}}
  ) if $r < .88;
  return '[' . $self->list(3, sub { $self->val($d + 1) }) . ']' if $r < .93;
  return $self->junk;
}

sub pairs {
  my ($self, $d) = @_;
  return $self->list(
    3.3,
    sub {
      my $r = $self->rand;
      return $self->ident . ' => ' . $self->val($d)                                               if $r > .2 || $d > 5;
      return $self->pick(qw(-or -and -not -nest -not_bool -bool)) . ' => ' . $self->where($d + 1) if $r > .06;
      return $self->pick(
        q{-bool => 'active'},
        q{-not_bool => 'active'},
        q{-lower => 'x'},
        q{-ident => 'a'},
        q{-value => 1},
        q{-func => ['now']},
        q{-in => [1]},
        q{-md5 => 'x'},
        q{-and => 1},
        q{'' => 1},
        q{'=' => 1}
      );
    }
  );
}

sub where {
  my ($self, $d) = @_;
  $d //= 0;
  my $r = $self->rand;
  return $self->junk                                                     if $r < .03;
  return $self->pick('undef', q{\'a = b'}, q{\['a = ?', 1]}, '{}', '[]') if $r < .08;
  return '{' . $self->pairs($d) . '}'                                    if $r < .8 || $d > 5;
  return '[' . $self->pairs($d) . ']'                                    if $r < .9;
  return '[' . $self->list(3, sub { $self->where($d + 1) }) . ']';
}

sub table {
  my $self = shift;
  return q{'users'} if $self->rand < .6;
  return $self->pick(
    q{'public.users'},
    q{['users', 'posts']},
    q{['users', ['posts', user_id => 'id']]},
    q{['users', [-left => 'posts', 'posts.user_id' => 'users.id', kind => 'kind']]},
    q{['users', ['posts', user_id => 'id'], [-inner => 'tags', post_id => 'id']]},
    q{\'users u'},
    q{['users', ['posts']]},
    q{[['posts', 1, 2]]},
    q{['users', [bogus => 'posts', a => 'b']]},
    q{[\'users u', ['posts', a => 'b']]},
    q{['users', undef]},
    q{[]},
    $self->junk,
    $self->ident
  );
}

sub fields {
  my $self = shift;
  return $self->pick(
    'undef',                   q{'*'},
    q{'count(*)'},             q{['id', 'name']},
    q{['id', [name => 'n']]},  q{[\'count(*)']},
    q{[\['? AS x', 1], 'id']}, q{['users.*']},
    q{[[\'now()' => 'now']]},  q{[['x']]},
    q{[]},                     q{''},
    q{0},                      $self->junk,
    '[' . $self->junk . ']',   '[' . $self->list(3, sub { $self->ident }) . ']'
  );
}

sub order {
  my $self = shift;
  return $self->pick(
    q{'id'},                                 q{{-desc => 'id'}},
    q{['a', {-asc => ['b', 'c']}]},          q{\'random()'},
    q{{-DESC => 'x'}},                       q{[]},
    q{[['a', 'b'], {-desc => \'lower(c)'}]}, q{{-desc => {-asc => 'x'}}},
    q{{-asc => []}},                         q{[undef]},
    q{''},                                   q{[[['a']]]},
    q{{-asc => 'a', -desc => 'b'}},          $self->junk,
    $self->ident
  );
}

sub returning {
  my $self = shift;
  return $self->pick(q{'id'}, q{'*'}, q{['id', 'name']}, q{\'id AS x'}, 0, q{''}, 'undef', q{[]}, $self->junk,
    $self->ident);
}

# What follows the conditions of a SELECT
sub tail {
  my $self = shift;
  return $self->order if $self->rand < .15;
  return $self->junk  if $self->rand < .03;
  my @o;
  push @o, 'order_by => ' . $self->order                                                    if $self->rand < .4;
  push @o, 'limit => ' . $self->pick(10, q{'5'}, 'undef', 0, $self->junk)                   if $self->rand < .3;
  push @o, 'offset => ' . $self->pick(0, 20, $self->junk)                                   if $self->rand < .2;
  push @o, 'group_by => ' . $self->pick(q{['a', 'b']}, q{\'a'}, q{'a'}, q{[]}, $self->junk) if $self->rand < .15;
  push @o, 'having => ' . $self->where(3)                                                   if $self->rand < .1;
  push @o, 'for => ' . $self->pick(q{'update'}, q{\'share'}, q{'bogus'}, $self->junk)       if $self->rand < .1;
  push @o, 'bogus => 1'                                                                     if $self->rand < .02;
  return '{' . join(', ', @o) . '}';
}

sub options {
  my ($self, $insert) = @_;
  return $self->junk if $self->rand < .03;
  my @o;
  push @o, 'returning => ' . $self->returning if $self->rand < .4;
  push @o,
    'on_conflict => '
    . $self->pick(
    'undef',
    q{\'DO NOTHING'},
    q{\['(id) DO UPDATE SET a = ?', 1]},
    q{[id => {a => 1}]},
    q{[['a', 'b'] => {a => \'EXCLUDED.a', b => undef}]},
    '[id => {a => ' . $self->val(3) . '}]',
    q{[id => 1]},
    q{['id']},
    q{[[] => {a => 1}]},
    q{[id => {}]},
    $self->junk
    ) if $insert && $self->rand < .3;
  push @o, 'bogus => 1' if $self->rand < .02;
  return '{' . join(', ', @o) . '}';
}

sub data {
  my $self = shift;
  return $self->junk if $self->rand < .05;
  return '{' . $self->list(4, sub { ($self->rand < .97 ? $self->ident : q{'-x'}) . ' => ' . $self->val(3) }) . '}';
}

sub insert_data {
  my $self = shift;
  my $r    = $self->rand;
  return $self->data if $r < .7;
  return '[' . $self->list(3, sub { $self->data }) . ']'   if $r < .85;
  return '[' . $self->list(4, sub { $self->val(3) }) . ']' if $r < .95;
  return $self->pick(q{\'DEFAULT VALUES'}, q{\['(?, ?)', 1, 2]}, 'undef', q{'x'});
}

sub call {
  my $self = shift;
  my $r    = $self->rand;
  my @args
    = $r < .5   ? (select => $self->table, $self->fields,      $self->where, $self->tail)
    : $r < .7   ? (insert => $self->table, $self->insert_data, $self->options(1))
    : $r < .85  ? (update => $self->table, $self->data,        $self->where, $self->options)
    : $r < .95  ? (delete => $self->table, $self->where,       $self->options)
    : $r < .985 ? (where  => $self->where, $self->tail)
    :             (values => $self->data);
  my $method = shift @args;
  pop @args while @args > 1 && $self->rand < .2;
  return "$method(" . join(', ', @args) . ')';
}

# Objects with overloading, which must never be asked for a string
package Str;
use overload '""' => sub { ${$_[0]} }, fallback => 1;
sub new { my $s = $_[1]; bless \$s }

1;
