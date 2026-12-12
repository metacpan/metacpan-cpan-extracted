use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
no warnings qw(experimental::signatures); # Test2::V0 turns all warnings on

use Perlier;

my $perlier = Perlier->new(print_width => 40, verify => 0);

# [name, input, expected]: each expected output must also be stable.
my @cases = (
  ['flat when it fits', <<~'IN', <<~'OUT'],
    my %h = (a=>1,b  =>  2,);
    IN
    my %h = (a => 1, b => 2);
    OUT

  ['broken: one item per line, trailing comma, no alignment', <<~'IN', <<~'OUT'],
    my %h = (alpha   => 1, beta    => 2, gamma   => 3);
    IN
    my %h = (
      alpha => 1,
      beta => 2,
      gamma => 3,
    );
    OUT

  ['hash refs keep spaces inside braces', <<~'IN', <<~'OUT'],
    my $h = {a => [1,2]};
    IN
    my $h = { a => [1, 2] };
    OUT

  ['bless: the hash expands, the class follows its brace', <<~'IN', <<~'OUT'],
    my $self = bless { name => $name, items => [] }, $class;
    IN
    my $self = bless {
      name => $name,
      items => [],
    }, $class;
    OUT

  ['last sub argument hugged', <<~'IN', <<~'OUT'],
    $app->hook(before_dispatch => sub ($c) { $c->x; $c->y });
    IN
    $app->hook(before_dispatch => sub ($c) {
      $c->x;
      $c->y;
    });
    OUT

  ['one-statement anonymous sub stays flat', <<~'IN', <<~'OUT'],
    has x => sub { [] };
    IN
    has x => sub { [] };
    OUT

  ['long method chain breaks before ->', <<~'IN', <<~'OUT'],
    my $r = $self->ua->get($url)->result->json;
    IN
    my $r = $self->ua
      ->get($url)
      ->result
      ->json;
    OUT

  ['a chain with simple arguments stays on its line when it fits', <<~'IN', <<~'OUT'],
    $object->new([$d])->Sort(1)->Dump;
    $object->new([$d])->cb(sub { 1 })->Dump;
    IN
    $object->new([$d])->Sort(1)->Dump;
    $object
      ->new([$d])
      ->cb(sub { 1 })
      ->Dump;
    OUT

  ['the last item is not hugged when the one before is alike', <<~'IN', <<~'OUT'],
    my @nets = ([AF_INET, '127.0.0.0', 8], [AF_INET6, '::1', 128]);
    IN
    my @nets = (
      [AF_INET, '127.0.0.0', 8],
      [AF_INET6, '::1', 128],
    );
    OUT

  ['a list without parentheses whose first item would break', <<~'IN', <<~'OUT'],
    my $p = substr inet_pton(AF_INET6, '::ffff:0.0.0.0'), 0, 12;
    IN
    my $p = substr
      inet_pton(AF_INET6, '::ffff:0.0.0.0'),
      0,
      12;
    OUT

  ['the list after a broken map block breaks on its own', <<~'IN', <<~'OUT'],
    my @e = map { eval { $_->(); 1 } ? () : $@ } sub { $r->[1] = 'x' }, sub { $r->@* = () };
    IN
    my @e = map {
      eval {
        $_->();
        1;
      }
        ? ()
        : $@
    } sub { $r->[1] = 'x' },
      sub { $r->@* = () };
    OUT

  ['logical chain in a condition', <<~'IN', <<~'OUT'],
    if ($alpha && $beta && $gamma && $delta) { go() }
    if ($alpha_value && $beta_value && $gamma_value) { go() }
    IN
    if (
      $alpha && $beta && $gamma && $delta
    ) {
      go();
    }
    if (
      $alpha_value &&
      $beta_value &&
      $gamma_value
    ) {
      go();
    }
    OUT

  ['ternary breaks as a whole', <<~'IN', <<~'OUT'],
    my $x = $condition ? $then_value : $else_value;
    IN
    my $x =
      $condition
        ? $then_value
        : $else_value;
    OUT

  ['nested ternaries break together, indented', <<~'IN', <<~'OUT'],
    my $s = $ok ? 'ok' : $code == 429 ? 'limited' : 'error';
    IN
    my $s =
      $ok
        ? 'ok'
        : $code == 429
          ? 'limited'
          : 'error';
    OUT

  ['postfix modifier moves to the next line', <<~'IN', <<~'OUT'],
    return $self->value_of($key) if $self->has($key);
    IN
    return $self->value_of($key)
      if $self->has($key);
    OUT

  ['cuddled else, blocks always broken', <<~'IN', <<~'OUT'],
    if ($x) { a() }
    elsif ($y) { b() } else { c() }
    IN
    if ($x) {
      a();
    } elsif ($y) {
      b();
    } else {
      c();
    }
    OUT

  ['comments stay attached, blank lines collapse to one', <<~'IN', <<~'OUT'],
    my $x = 1;    # why



    # about y
    my $y = 2;
    IN
    my $x = 1; # why

    # about y
    my $y = 2;
    OUT

  ['a bare block with a comment line', <<~'IN', <<~'OUT'],
    {
      my $x;
      # c
      my $y;
    }
    IN
    {
      my $x;
      # c
      my $y;
    }
    OUT

  ['a comment after { stays on its line', <<~'IN', <<~'OUT'],
    sub f {    ## no critic (RequireArgUnpacking)
      return @_;
    }
    sub g { # nothing yet
    }
    IN
    sub f { ## no critic (RequireArgUnpacking)
      return @_;
    }
    sub g { # nothing yet
    }
    OUT

  ['map { { ... } }: perl may read a hash, so no semicolon goes in', <<~'IN', <<~'OUT'],
    my @x = map { { $_->%*, c => 1 } } @l;
    IN
    my @x = map { { $_->%*, c => 1 } } @l;
    OUT

  ['comments inside a list', <<~'IN', <<~'OUT'],
    my @l = (
      1, # one

      # two follows
      2,
    );
    IN
    my @l = (
      1, # one

      # two follows
      2,
    );
    OUT

  ['heredoc statement kept verbatim', <<~'IN', <<~'OUT'],
    my $t = foo(<<~EOT,   1);
        keep   this
        EOT
    my %h = (a=>1);
    IN
    my $t = foo(<<~EOT,   1);
        keep   this
        EOT
    my %h = (a => 1);
    OUT

  ['perlier-ignore keeps the next statement', <<~'IN', <<~'OUT'],
    # perlier-ignore
    my @m = (1,0,
             0,1);
    my @n = (1,0);
    IN
    # perlier-ignore
    my @m = (1,0,
             0,1);
    my @n = (1, 0);
    OUT

  ['-bareword keys survive', <<~'IN', <<~'OUT'],
    use Mojo::Base 'Base', -signatures;
    IN
    use Mojo::Base 'Base', -signatures;
    OUT

  ['trailing comma after map, as after any last element', <<~'IN', <<~'OUT'],
    return { a => 1, map { ($_ => 1) } keys %h };
    IN
    return {
      a => 1,
      map { ($_ => 1) } keys %h,
    };
    OUT

  ['map/grep chain breaks one stage per line', <<~'IN', <<~'OUT'],
    return sum0 map { $_->size } grep { $_->type eq 'log' } $env->items->@*;
    IN
    return sum0 map { $_->size }
      grep { $_->type eq 'log' }
      $env->items->@*;
    OUT

  ['a broken bare list breaks all its elements', <<~'IN', <<~'OUT'],
    return first { defined } map { $_->span } $current, $isolation, $global;
    IN
    return first { defined }
      map { $_->span }
      $current, $isolation, $global;
    OUT

  ['anonymous hash in a sub gets no semicolon', <<~'IN', <<~'OUT'],
    my $cb = sub { { method => $method, url => $url } };
    IN
    my $cb = sub {
      { method => $method, url => $url }
    };
    OUT

  ['use with an anonymous hash', <<~'IN', <<~'OUT'],
    use constant { ALPHA   => 1, BETA    => 2, GAMMA   => 3 };
    IN
    use constant {
      ALPHA => 1,
      BETA => 2,
      GAMMA => 3,
    };
    OUT

  ['use with a version and a list', <<~'IN', <<~'OUT'],
    use Foo 1.2 qw(a);
    use Bar 1, 2;
    IN
    use Foo 1.2 qw(a);
    use Bar 1, 2;
    OUT

  ['comments in an operator chain', <<~'IN', <<~'OUT'],
    return $a    # why a
      || $b
      # about c
      || $c;
    IN
    return $a || # why a
      $b ||
      # about c
      $c;
    OUT

  ['low-precedence operator stays after a broken eval', <<~'IN', <<~'OUT'],
    my $ok = eval { foo(); 1 } or do { warn $@ };
    IN
    my $ok = eval {
      foo();
      1;
    } or do { warn $@ };
    OUT

  ['tokens spaced by kind, not by the source', <<~'IN', <<~'OUT'],
    LINE  :  while(1){ last  LINE }
    my %y = % $h{qw(a b)};
    my $c = $# { $r } + & $code (1) + - -1;
    for  my $x( @l ){ print  STDERR $x }
    IN
    LINE: while (1) {
      last LINE;
    }
    my %y = %$h{qw(a b)};
    my $c = $#{$r} + &$code(1) + - -1;
    for my $x (@l) {
      print STDERR $x;
    }
    OUT

  ['a bare block without semicolon may be a hash', <<~'IN', <<~'OUT'],
    has [keys %{ { __PACKAGE__->fields } }];
    { local $x = 1; foo() }
    IN
    has [keys %{{ __PACKAGE__->fields }}];
    {
      local $x = 1;
      foo();
    }
    OUT

  ['format kept as written', <<~'IN', <<~'OUT'],
    format STDOUT =
    @<<<   @>>>
    $a,    $b
    .
    my $x=1;
    IN
    format STDOUT =
    @<<<   @>>>
    $a,    $b
    .
    my $x = 1;
    OUT

  ['lexical subs, methods and class attributes', <<~'IN', <<~'OUT'],
    my sub inner { 1 }
    class Foo :isa(Bar) { field $x :param = 1; method m ($y) { $y } }
    IN
    my sub inner {
      1;
    }
    class Foo :isa(Bar) {
      field $x :param = 1;
      method m ($y) {
        $y;
      }
    }
    OUT

  ['a list trailing comma is dropped where the enclosing list adds one', <<~'IN', <<~'OUT'],
    my @x = (alpha_beta(), map { $_ * 2 } sort keys %$data,);
    IN
    my @x = (
      alpha_beta(),
      map { $_ * 2 } sort keys %$data,
    );
    OUT

  ['minus before a call stays apart: -f would be a filetest', <<~'IN', <<~'OUT'],
    $z = - f($y);
    $z = -$x;
    IN
    $z = - f($y);
    $z = -$x;
    OUT

  ['attributes of a declared list survive', <<~'IN', <<~'OUT'],
    my ($x, $y) :shared = (1, 2);
    IN
    my ($x, $y) :shared = (1, 2);
    OUT

  ['command heredoc keeps its statement', <<~'IN', <<~'OUT'],
    my $x = <<`EOC`; my $y = 2;
    echo hi
    EOC
    my $z=3;
    IN
    my $x = <<`EOC`; my $y = 2;
    echo hi
    EOC
    my $z = 3;
    OUT

  ['a leading semicolon marks a block, not a hash', <<~'IN', <<~'OUT'],
    my %h = map {; "$_" => 1 } @x;
    IN
    my %h = map {; "$_" => 1 } @x;
    OUT

  ['a bare block is broken whether or not it ends in a semicolon', <<~'IN', <<~'OUT'],
    BLOCK: { last BLOCK if $x }
    BLOCK: { last BLOCK if $x; }
    IN
    BLOCK: {
      last BLOCK if $x;
    }
    BLOCK: {
      last BLOCK if $x;
    }
    OUT

  ['grouping parentheses around a chain break like a list', <<~'IN', <<~'OUT'],
    my %h = (map { $_ => 1 } grep { defined $_ } @values_of_some_length);
    IN
    my %h = (
      map { $_ => 1 }
        grep { defined $_ }
        @values_of_some_length
    );
    OUT

  ['a broken list without parentheses: first item beside the head', <<~'IN', <<~'OUT'],
    return join '-', '00', $trace_id, $span_id, $sampled ? '01' : '00';
    IN
    return join '-',
      '00',
      $trace_id,
      $span_id,
      $sampled ? '01' : '00';
    OUT

  ['POD stays at column 0, untouched', <<~'IN', <<~'OUT'],
    sub f {1}

    =head1  NAME

      indented   verbatim

    =cut

    1;
    IN
    sub f {
      1;
    }

    =head1  NAME

      indented   verbatim

    =cut

    1;
    OUT
);

for my $case (@cases) {
  my ($name, $in, $want) = @$case;
  my ($got) = $perlier->format_text($in);
  is $got, $want, $name;
  my ($again) = $perlier->format_text($got);
  is $again, $got, "$name: idempotent";
}

# Spellings of the same code with and without whitespace between tokens
my @same = (
  ['$x-1', '$x - 1'],
  ['- -1', '-  -1'],
  ['$h->{a}[0]', '$h -> {a} [0]'],
  ['foo(1,2)', 'foo (1 , 2)'],
  ['@{$r}', '@{ $r }'],
  ['! $x', '!$x'],
  ['$a.$b', '$a . $b'],
  ['$a=~/x/', '$a =~ /x/'],
  ['my($x)=@_', 'my ( $x ) = @_'],
  ['$#{$r}', '$# { $r }'],
  ['\\&foo', '\\ &foo'],
);
for my $pair (@same) {
  my ($got_a) = $perlier->format_text("$pair->[0];\n");
  my ($got_b) = $perlier->format_text("$pair->[1];\n");
  is $got_a, $got_b, "same code, same output: $pair->[0]";
}

subtest 'a statement the grammar cannot parse is left as written' => sub {
  my $in = "my \$p = _JITTER * (2 * rand() - 1);\nmy \@x = (1,2);\n";
  my ($got, $verbatim) = $perlier->format_text($in);
  is $got, "my \$p = _JITTER * (2 * rand() - 1);\nmy \@x = (1, 2);\n";
  is $verbatim, [['parse error', 1, 1]];
};

subtest "Prettier's options" => sub {
  my $in = "my \$h = { a => [1, 2], b => { c => 3 } };\nif (\$x) { f(\$h) }\n";
  my %out = map {
    my ($name, %opt) = @$_;
    (
      $name => (Perlier->new(print_width => 20, verify => 0, %opt)->format_text(
        $in,
      ))[0],
    );
  } (
    ['default'],
    ['tab_width 4', tab_width => 4],
    ['use_tabs', use_tabs => 1, tab_width => 4],
    [
      'no trailing comma, no bracket spacing',
      trailing_comma => 'none',
      bracket_spacing => 0,
    ],
    ['crlf', end_of_line => 'crlf'],
  );
  is(\%out, {
    'default' => "my \$h = {\n  a => [1, 2],\n  b => { c => 3 },\n};\nif (\$x) {\n  f(\$h);\n}\n",
    'tab_width 4' => "my \$h = {\n    a => [1, 2],\n    b => { c => 3 },\n};\nif (\$x) {\n    f(\$h);\n}\n",
    'use_tabs' => "my \$h = {\n\ta => [1, 2],\n\tb => { c => 3 },\n};\nif (\$x) {\n\tf(\$h);\n}\n",
    'no trailing comma, no bracket spacing' => "my \$h = {\n  a => [1, 2],\n  b => {c => 3}\n};\nif (\$x) {\n  f(\$h);\n}\n",
    'crlf' => "my \$h = {\r\n  a => [1, 2],\r\n  b => { c => 3 },\r\n};\r\nif (\$x) {\r\n  f(\$h);\r\n}\r\n",
  });
  my ($auto) = Perlier->new(end_of_line => 'auto', verify => 0)->format_text(
    "f(1);\r\n# c\r\n",
  );
  is($auto, "f(1);\r\n# c\r\n", 'auto keeps the line ending of the first line');
  like(
    dies { Perlier->new(trailing_comma => 'some') },
      qr/^trailingComma: one of: all, es5, none/,
  );
};

subtest 'verification' => sub {
  my $verified = Perlier->new;
  my $moved = $verified->format_source("my \$x = 1; my \$l = __LINE__;\n");
  is(
    [$moved->is_refused, $moved->reason],
    [1, '__LINE__ on line 1 would become 2'],
    '__LINE__ keeps its value or the file is refused',
  );
  my $kept = $verified->format_source("my \$l = __LINE__;\nf(\$l);\n");
  is(
    [$kept->is_refused, $kept->changed],
    [F(), F()],
    'an unmoved __LINE__ is fine',
  );
};

done_testing;
