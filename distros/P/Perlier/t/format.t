use v5.26;
use warnings;
use feature qw(signatures);
use Test2::V0;
use Encode ();
use File::Spec;
use File::Temp ();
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

  [
    'broken: one item per line, trailing comma, no alignment',
    <<~'IN',
      my %h = (alpha   => 1, beta    => 2, gamma   => 3);
      IN
    <<~'OUT',
      my %h = (
        alpha => 1,
        beta => 2,
        gamma => 3,
      );
      OUT
  ],

  ['a hash made by map alone joins its lines where it fits', <<~'IN', <<~'OUT'],
    is_deeply {
      map { ($_ => 1) } @k
    }, $h;
    my $h = {
      a => 1
    };
    IN
    is_deeply { map { ($_ => 1) } @k }, $h;
    my $h = {
      a => 1,
    };
    OUT

  [
    'a hash written broken stays so only where it holds a pair',
    <<~'IN',
      my $h = {
        $o->settings
      };
      f({
        %defaults, a => 1
      });
      g({
        %defaults
      });
      my $l = {
        'a', 1
      };
      my $s = bless {
        a => 1
      }, $class;
      IN
    <<~'OUT',
      my $h = { $o->settings };
      f({
        %defaults,
        a => 1,
      });
      g({ %defaults });
      my $l = { 'a', 1 };
      my $s = bless {
        a => 1,
      }, $class;
      OUT
  ],

  [
    'braces after a name are a block where the call leads another',
    <<~'IN',
      is_deeply {
        $o->settings
      }, { a => 1 };
      my $e = dies {
        $o->settings
      };
      like dies {
        $o->settings
      }, qr/x/;
      IN
    <<~'OUT',
      is_deeply { $o->settings }, { a => 1 };
      my $e = dies { $o->settings };
      like dies {
        $o->settings
      }, qr/x/;
      OUT
  ],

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

  ['bless: a function of a variable is short, too', <<~'IN', <<~'OUT'],
    return bless { alpha => 1, beta => 2 }, ref $self;
    return bless { alpha => 1, beta => 2 }, shift;
    return bless { alpha => 1, beta => 2 }, ref $self->{c};
    IN
    return bless {
      alpha => 1,
      beta => 2,
    }, ref $self;
    return bless {
      alpha => 1,
      beta => 2,
    }, shift;
    return bless { alpha => 1, beta => 2 },
      ref $self->{c};
    OUT

  ['bless: a default of two short operands is short, too', <<~'IN', <<~'OUT'],
    return bless { alpha => 1, beta => 2 }, ref($self) || $self;
    return bless { alpha => 1, beta => 2 }, $class // shift;
    return bless { alpha => 1, beta => 2 }, $a || $b || $c;
    return bless { alpha => 1, beta => 2 }, $a && $b;
    return bless { alpha => 1, beta => 2 }, ref($self) || $self->{c};
    IN
    return bless {
      alpha => 1,
      beta => 2,
    }, ref($self) || $self;
    return bless {
      alpha => 1,
      beta => 2,
    }, $class // shift;
    return bless { alpha => 1, beta => 2 },
      $a || $b || $c;
    return bless { alpha => 1, beta => 2 },
      $a && $b;
    return bless { alpha => 1, beta => 2 },
      ref($self) || $self->{c};
    OUT

  [
    'bless: no hash expanded when the rest fits on lines of its own',
    <<~'IN',
      my $s = bless { log => \&_log }, 'Some::Integration::Log4perl::C', $more;
      IN
    <<~'OUT',
      my $s = bless { log => \&_log },
        'Some::Integration::Log4perl::C',
        $more;
      OUT
  ],

  [
    'bless: the hash expanded when the class overflows any line',
    <<~'IN',
      my $s = bless { log => \&_log }, 'Some::Integration::Log4perl::Appender';
      IN
    <<~'OUT',
      my $s = bless {
        log => \&_log,
      }, 'Some::Integration::Log4perl::Appender';
      OUT
  ],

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

  [
    'a hugged sub returning a hash gets no semicolon after it',
    <<~'IN',
      my $l = f(sub { { iterates => 0, probing => 0 } });
      IN
    <<~'OUT',
      my $l = f(sub {
        { iterates => 0, probing => 0 }
      });
      OUT
  ],

  ['long method chain breaks before ->', <<~'IN', <<~'OUT'],
    my $r = $self->ua->get($url)->result->json;
    IN
    my $r = $self->ua
      ->get($url)
      ->result
      ->json;
    OUT

  ['comments between calls of a chain keep its indent', <<~'IN', <<~'OUT'],
    $x->a
    # own line
    ->b;
    my $y = $x->a # ends a line
      # own line
      ->b(1, 2) # ends a line
    ->c;
    sub f {
      $self
      # before the first call
      ->a;
    }
    f($x->a
    # in a list
    ->b, 2);
    $x->m # before the arguments
    (1)->n;
    my $z = $y->a(<<E) # after a heredoc
    body
    E
    ->b;
    $x->a
    # line 42 "f"
      ->b;
    IN
    $x->a
      # own line
      ->b;
    my $y = $x->a # ends a line
      # own line
      ->b(1, 2) # ends a line
      ->c;
    sub f {
      $self
        # before the first call
        ->a;
    }
    f(
      $x->a
        # in a list
        ->b,
      2,
    );
    $x->m # before the arguments
    (1)->n;
    my $z = $y->a(<<E) # after a heredoc
    body
    E
      ->b;
    $x->a
    # line 42 "f"
    ->b;
    OUT

  [
    'a chain with simple arguments stays on its line when it fits',
    <<~'IN',
      $object->new([$d])->Sort(1)->Dump;
      $object->new([$d])->cb(sub { 1 })->Dump;
      IN
    <<~'OUT',
      $object->new([$d])->Sort(1)->Dump;
      $object
        ->new([$d])
        ->cb(sub { 1 })
        ->Dump;
      OUT
  ],

  [
    'the last item is not hugged when the one before is alike',
    <<~'IN',
      my @nets = ([AF_INET, '127.0.0.0', 8], [AF_INET6, '::1', 128]);
      IN
    <<~'OUT',
      my @nets = (
        [AF_INET, '127.0.0.0', 8],
        [AF_INET6, '::1', 128],
      );
      OUT
  ],

  [
    'a list without parentheses whose first item would break',
    <<~'IN',
      my $p = substr inet_pton(AF_INET6, '::ffff:0.0.0.0'), 0, 12;
      IN
    <<~'OUT',
      my $p = substr
        inet_pton(AF_INET6, '::ffff:0.0.0.0'),
        0,
        12;
      OUT
  ],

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

  [
    'a comment before a modifier stays on the line of the expression',
    <<~'IN',
      $SIG{__DIE__} = $old    ## no critic (Vars)
        if $ours;
      IN
    <<~'OUT',
      $SIG{__DIE__} = $old ## no critic (Vars)
        if $ours;
      OUT
  ],

  ['calls with simple arguments keep a chain on its line', <<~'IN', <<~'OUT'],
    $s->req->url->query(P->new);
    IN
    $s->req->url->query(P->new);
    OUT

  ['dies keeps its block, without a comma inside', <<~'IN', <<~'OUT'],
    like dies { Some::Class->new(fix => 0) }, qr/fix/;
    IN
    like dies {
      Some::Class->new(fix => 0)
    }, qr/fix/;
    OUT

  ['the list of a map that does not fit goes below it', <<~'IN', <<~'OUT'],
    my @m = map { f($_) } undef, '', ['no such host'];
    IN
    my @m = map { f($_) }
      undef,
      '',
      ['no such host'];
    OUT

  [
    'an assigned map that fits on a line of its own goes there',
    <<~'IN',
      my @ids = map { $_->{id} } @{ $data->{items} };
      my @ids = map {
        $_->{id}
      } @{ $data->{items} };
      IN
    <<~'OUT',
      my @ids =
        map { $_->{id} } @{$data->{items}};
      my @ids =
        map { $_->{id} } @{$data->{items}};
      OUT
  ],

  [
    'an assigned map too long for its own line breaks as before',
    <<~'IN',
      my @ids = map { $_->{id} } @{ $data->{items} || [] };
      my %by_id = map { $_->{id} => $_->{title} } @items;
      IN
    <<~'OUT',
      my @ids = map { $_->{id} } @{
        $data->{items} || []
      };
      my %by_id = map {
        $_->{id} => $_->{title}
      } @items;
      OUT
  ],

  ['a block that fits stays with dies, the rest goes below', <<~'IN', <<~'OUT'],
    like dies { $m->call(1) }, qr/a long regular expression that does not fit/;
    IN
    like dies { $m->call(1) },
      qr/a long regular expression that does not fit/;
    OUT

  ['a block written broken stays so, the rest breaks after', <<~'IN', <<~'OUT'],
    like dies {
      $m->call(1)
    }, qr/short/;
    like dies {
      $m->call(1)
    }, qr/a long regular expression/, 'name';
    IN
    like dies {
      $m->call(1)
    }, qr/short/;
    like dies {
      $m->call(1)
    },
      qr/a long regular expression/,
      'name';
    OUT

  [
    'so does one with a semicolon, which the grammar reads as a block',
    <<~'IN',
      like dies {
        $m->call(1);
      }, qr/short/;
      like dies {
        $m->call(1);
      }, qr/a long regular expression/, 'name';
      like dies { $m->call(1); }, qr/short/;
      IN
    <<~'OUT',
      like dies {
        $m->call(1);
      }, qr/short/;
      like dies {
        $m->call(1);
      },
        qr/a long regular expression/,
        'name';
      like dies { $m->call(1); }, qr/short/;
      OUT
  ],

  ['a comment after dies {...}, indents what follows', <<~'IN', <<~'OUT'],
    like dies {
      $m->call(1)
    }, # c
    qr/x/;
    like dies {
      $m->call(1);
    }, # c
    qr/x/;
    IN
    like dies {
      $m->call(1)
    }, # c
      qr/x/;
    like dies {
      $m->call(1);
    }, # c
      qr/x/;
    OUT

  [
    'a block of statements leads the list, not below its head',
    <<~'IN',
      like dies { $m->call(1); $m->call(2) }, qr/x/;
      IN
    <<~'OUT',
      like dies {
        $m->call(1);
        $m->call(2);
      }, qr/x/;
      OUT
  ],

  [
    'in parentheses, what follows dies {...} lines up with it',
    <<~'IN',
      like(dies { f($x) }, qr/a long regular expression/);
      IN
    <<~'OUT',
      like(
        dies { f($x) },
        qr/a long regular expression/,
      );
      OUT
  ],

  ['also in a parenthesized list', <<~'IN', <<~'OUT'],
    my @a = (dies { f($x) }, 'a longer string here', 3);
    IN
    my @a = (
      dies { f($x) },
      'a longer string here',
      3
    );
    OUT

  ['a block with one statement is no hash', <<~'IN', <<~'OUT'],
    is dies { my $passed = $failure || 1 }, 1;
    IN
    is dies { my $passed = $failure || 1 },
      1;
    OUT

  ['a broken block with one statement gets no comma', <<~'IN', <<~'OUT'],
    is dies { my $passed = $failure || $the_default_value }, 1;
    IN
    is dies {
      my $passed =
        $failure || $the_default_value
    }, 1;
    OUT

  ['after a block, a hash as last argument expands', <<~'IN', <<~'OUT'],
    is_deeply { X->env }, { a => 1, b => 2 };
    IN
    is_deeply { X->env }, {
      a => 1,
      b => 2,
    };
    OUT

  ['pairs and dereferences are simple arguments in a chain', <<~'IN', <<~'OUT'],
    $flags->a(k => 1)->b($r->@*)->c($h{x});
    IN
    $flags->a(k => 1)->b($r->@*)->c($h{x});
    OUT

  ['a trailing comma adds no level of nesting', <<~'IN', <<~'OUT'],
    f(@{$self->items(inside($last, '[', ']'))->{items}});
    IN
    f(
      @{$self->items(
        inside($last, '[', ']'),
      )->{items}},
    );
    OUT

  ['!! before a map or grep', <<~'IN', <<~'OUT'],
    return !! grep { $_ } 'a', 'b';
    IN
    return !!grep { $_ } 'a', 'b';
    OUT

  ['a broken hash keeps its trailing comma after a list', <<~'IN', <<~'OUT'],
    my $h = { aaaaaaaaaaaaaaaaaaaaaaa => 1, bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb => 2, %rest };
    IN
    my $h = {
      aaaaaaaaaaaaaaaaaaaaaaa => 1,
      bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb => 2,
      %rest,
    };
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
    my $x = $condition
      ? $then_value
      : $else_value;
    OUT

  ['nested ternaries break together, indented', <<~'IN', <<~'OUT'],
    my $s = $ok ? 'ok' : $code == 429 ? 'limited' : 'error';
    IN
    my $s = $ok
      ? 'ok'
      : $code == 429
        ? 'limited'
        : 'error';
    OUT

  ['ternary after an operator chain moves below the =', <<~'IN', <<~'OUT'],
    my $x = $a && $b ? $then_value : $else_value_x;
    IN
    my $x =
      $a && $b
        ? $then_value
        : $else_value_x;
    OUT

  [
    'do {...} while (COND) breaks its condition as if (COND), never below',
    <<~'IN',
      do { $x++; $y-- } while ($alpha_value && $beta_value_too);
      do { $x++ } until ($alpha_value || $beta_value_too || $gamma);
      do { $x++ } while ($alpha_vv && $beta_vv);
      do { $x++ } until $alpha_value || $beta_value_too;
      IN
    <<~'OUT',
      do {
        $x++;
        $y--;
      } while (
        $alpha_value && $beta_value_too
      );
      do { $x++ } until (
        $alpha_value ||
        $beta_value_too ||
        $gamma
      );
      do { $x++ } while (
        $alpha_vv && $beta_vv
      );
      do { $x++ } until $alpha_value ||
        $beta_value_too;
      OUT
  ],

  ['EXPR if (COND) breaks its condition as if (COND)', <<~'IN', <<~'OUT'],
    $x++ while ($alpha_value && $beta_value_too && $gamma);
    f($x) unless ($alpha_value && $beta_value_too && $gamma_value);
    f($x) if ($alpha_value && $beta_value_too);
    IN
    $x++ while (
      $alpha_value &&
      $beta_value_too &&
      $gamma
    );
    f($x) unless (
      $alpha_value &&
      $beta_value_too &&
      $gamma_value
    );
    f($x)
      if ($alpha_value && $beta_value_too);
    OUT

  ['ternary whose condition does not fit moves below the =', <<~'IN', <<~'OUT'],
    my $value = $is_enabled_for_this_long_user ? 1 : 0;
    IN
    my $value =
      $is_enabled_for_this_long_user
        ? 1
        : 0;
    OUT

  [
    'a ternary whose condition is a call breaks the call first',
    <<~'IN',
      my $x = exists($self->{things}{$key_name}) ? $then_value : $else;
      IN
    <<~'OUT',
      my $x = exists(
        $self->{things}{$key_name}
      )
        ? $then_value
        : $else;
      OUT
  ],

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

  [
    'map { { ... } }: perl may read a hash, so no semicolon goes in',
    <<~'IN',
      my @x = map { { $_->%*, c => 1 } } @l;
      IN
    <<~'OUT',
      my @x = map { { $_->%*, c => 1 } } @l;
      OUT
  ],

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

  ['a comment below the last item without comma', <<~'IN', <<~'OUT'],
    my @m = (1, 2, 3
      # c
    );
    f($x, $y # y
      # d
    );
    my %h = (a => 1
      # c
      , b => 2);
    IN
    my @m = (
      1, 2, 3,
      # c
    );
    f(
      $x,
      $y, # y
      # d
    );
    my %h = (
      a => 1,
      # c
      b => 2,
    );
    OUT

  ['a statement with a heredoc is formatted, its body kept', <<~'IN', <<~'OUT'],
    my $t = foo(<<~EOT,   1);
        keep   this
        EOT
    my %h = (a=>1);
    IN
    my $t = foo(<<~EOT, 1);
        keep   this
        EOT
    my %h = (a => 1);
    OUT

  ['each body follows the line that holds its <<', <<~'IN', <<~'OUT'],
    my %h = (a=><<"A",b=><<'B',c=><<\C,d=><<D);
    a $x
    A
    b
    B
    c
    C
    d
    D
    IN
    my %h = (
      a => <<"A",
    a $x
    A
      b => <<'B',
    b
    B
      c => <<\C,
    c
    C
      d => <<D,
    d
    D
    );
    OUT

  [
    'bodies of a line follow it in order, then the next statement',
    <<~'IN',
      $x->foo(<<E)->bar(<<F) ;  baz( );
      e
      E
      f
      F
      IN
    <<~'OUT',
      $x->foo(<<E)->bar(<<F);
      e
      E
      f
      F
      baz();
      OUT
  ],

  [
    'a heredoc before a modifier that moves to the next line',
    <<~'IN',
      print_something(<<E, $foo) if $condition_long;
      body
      E
      IN
    <<~'OUT',
      print_something(<<E, $foo)
      body
      E
        if $condition_long;
      OUT
  ],

  ['a blank line after a body is kept, none added', <<~'IN', <<~'OUT'],
    my %h = (
      aaaaaaaa => <<A,
    x
    A
      bbbbbbbbbbbbb => 1, cccccccccccccccc => 2,
      dddddddd => <<D,
    y
    D

      e => 3,
    );
    IN
    my %h = (
      aaaaaaaa => <<A,
    x
    A
      bbbbbbbbbbbbb => 1,
      cccccccccccccccc => 2,
      dddddddd => <<D,
    y
    D

      e => 3,
    );
    OUT

  [
    '<<~ bodies follow the indentation of their line, << bodies stay',
    <<~'IN',
      if ($x) {
      foo(<<~E);
        a

          b
        E
              bar(<<~E, <<F);
                  c
                  E
                  d
      F
      }
      IN
    <<~'OUT',
      if ($x) {
        foo(<<~E);
          a

            b
          E
        bar(<<~E, <<F);
            c
            E
                  d
      F
      }
      OUT
  ],

  [
    '<<~ bodies with tabs or blank-only lines stay as written',
    <<~'IN',
    if ($x) {
    	foo(<<~E);
    	  tab
    	E
        bar(<<~E);
          ws
            
          E
    }
    IN
    <<~'OUT',
    if ($x) {
      foo(<<~E);
    	  tab
    	E
      bar(<<~E);
          ws
            
          E
    }
    OUT
  ],

  [
    'a <<~ body shifts left only as far as its terminator allows',
    <<~'IN',
          foo(<<~E);
            a
       E
      IN
    <<~'OUT',
      foo(<<~E);
            a
       E
      OUT
  ],

  ['a body in the block after its token is printed once', <<~'IN', <<~'OUT'],
    if ($x eq <<E) {
    body
    E
    bar( );
    }
    foo(<<A, sub { print <<B;
    a
    A
    b
    B
    });
    IN
    if ($x eq <<E) {
    body
    E
      bar();
    }
    foo(<<A, sub {
    a
    A
      print <<B;
    b
    B
    });
    OUT

  [
    'stay as written: `<< "E"`, a parse error after the bodies',
    <<~'IN',
      push @l, << "E";
      x
      E
      print <<A; foo( );
      a
      A
      );
      IN
    <<~'OUT',
      push @l, << "E";
      x
      E
      print <<A; foo( );
      a
      A
      );
      OUT
  ],

  [
    'a heredoc beside a string over several lines stays as written',
    <<~'IN',
      foo("a
      b", <<E,  1);
      x
      E
      my %h = (a=>1);
      IN
    <<~'OUT',
      foo("a
      b", <<E,  1);
      x
      E
      my %h = (a => 1);
      OUT
  ],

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

  ['a name part may start with a digit', <<~'IN', <<~'OUT'],
    use Encode::KR::2022_KR;
    my $c = Encode::KR::2022_KR->new(1,2);
    IN
    use Encode::KR::2022_KR;
    my $c = Encode::KR::2022_KR->new(1, 2);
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
    return (
      $a || # why a
      $b ||
      # about c
      $c
    );
    OUT

  ['a comment after a string eval breaks its `or`', <<~'IN', <<~'OUT'],
    eval "$x" # no critic
      or die;
    IN
    eval "$x" or # no critic
      die;
    OUT

  ['## no critic stays on the line of the eval it follows', <<~'IN', <<~'OUT'],
    eval qq{\n#line 7 x.pl\nf(); 1}    ## no critic (ProhibitStringyEval)
      and die 'no error';
    IN
    eval qq{\n#line 7 x.pl\nf(); 1} and ## no critic (ProhibitStringyEval)
      die 'no error';
    OUT

  ['return of a chain that breaks: between parentheses', <<~'IN', <<~'OUT'],
    return $self->is_valid && $other->is_ready;
    return $self->is_valid + $other->ready_count_now;
    return ($self->is_valid && $other->is_ready_now);
    return ($x && $y);
    return $x && $y;
    return $self->is_valid_and_more_and_more && $x
      if $cond;
    IN
    return (
      $self->is_valid &&
      $other->is_ready
    );
    return (
      $self->is_valid +
      $other->ready_count_now
    );
    return (
      $self->is_valid &&
      $other->is_ready_now
    );
    return $x && $y;
    return $x && $y;
    return (
      $self->is_valid_and_more_and_more &&
      $x
    ) if $cond;
    OUT

  [
    'return: parentheses only when the operator breaks, not an operand',
    <<~'IN',
      return {
        de => 'de_de', en => 'en_us' }->{$x} || 'de_de';
      return f({ de => 'de_de', en => 'en_us', fr => 'fr_fr' }) || 'de';
      return f({ de => 'de_de', en => 'en_us' }) || 'de';
      return $self->is_valid && f(sub { g(); h() });
      return f($first_argument, $second_argument_x) || [];
      return f($first_argument, $second) || $other_value;
      return -1 - 2 if $x;
      IN
    <<~'OUT',
      return {
        de => 'de_de',
        en => 'en_us',
      }->{$x} || 'de_de';
      return f({
        de => 'de_de',
        en => 'en_us',
        fr => 'fr_fr',
      }) || 'de';
      return (
        f({ de => 'de_de', en => 'en_us' }) ||
        'de'
      );
      return $self->is_valid && f(sub {
        g();
        h();
      });
      return f(
        $first_argument,
        $second_argument_x,
      ) || [];
      return (
        f($first_argument, $second) ||
        $other_value
      );
      return -1 - 2 if $x;
      OUT
  ],

  [
    'return: what follows a broken operand must fit its closing line',
    <<~'IN',
      return f($first_argument, $second_argument_x) // X->new;
      return f($first_argument, $second_argument_x) // Some::Package::Name->new_with_defaults;
      return ok($x, $name) || diag(sprintf 'the %d of %d', $x, $y, $z);
      IN
    <<~'OUT',
      return f(
        $first_argument,
        $second_argument_x,
      ) // X->new;
      return (
        f(
          $first_argument,
          $second_argument_x,
        ) //
        Some::Package::Name->new_with_defaults
      );
      return ok($x, $name) || diag(
        sprintf 'the %d of %d', $x, $y, $z,
      );
      OUT
  ],

  [
    'return of a signed value stays signed, which the grammar misreads',
    <<~'IN',
      return -1 || $x;
      return - 1;
      return -$y // 0;
      return - -1;
      IN
    <<~'OUT',
      return -1 || $x;
      return -1;
      return -$y // 0;
      return - -1;
      OUT
  ],

  ['return of a list, a ternary or `or`: no parentheses', <<~'IN', <<~'OUT'],
    return $self->is_valid, $other->is_ready;
    return $self->is_valid ? $other->is_ready : 0;
    return $self->is_valid or $other->is_ready;
    return eval { foo(); 1 } || do { warn $@; 0 };
    IN
    return $self->is_valid,
      $other->is_ready;
    return $self->is_valid
      ? $other->is_ready
      : 0;
    return $self->is_valid or
      $other->is_ready;
    return eval {
      foo();
      1;
    } || do {
      warn $@;
      0;
    };
    OUT

  ['return of a value after a comment: between parentheses', <<~'IN', <<~'OUT'],
    return # the first
      $self->is_valid;
    return # both
      $self->is_valid, $other->is_ready;
    IN
    return (
      # the first
      $self->is_valid
    );
    return (
      # both
      $self->is_valid,
      $other->is_ready,
    );
    OUT

  ['low-precedence operator stays after a broken eval', <<~'IN', <<~'OUT'],
    my $ok = eval { foo(); 1 } or do { warn $@ };
    IN
    my $ok = eval {
      foo();
      1;
    } or do { warn $@ };
    OUT

  [
    'a lone operator stays where its broken left operand closes',
    <<~'IN',
      $self->search({ id => $id, name => $name }) // {};
      $self->search({ id => $id, name => $name }) // $self->fallback_value_for_this_one;
      IN
    <<~'OUT',
      $self->search({
        id => $id,
        name => $name,
      }) // {};
      $self->search({
        id => $id,
        name => $name,
      }) //
        $self->fallback_value_for_this_one;
      OUT
  ],

  [
    'a chain, a condition or a comment still breaks after each operator',
    <<~'IN',
      $self->search({ id => $id, name => $name }) # c
        // {};
      $self->search({ id => $id, name => $name }) // $default || [];
      if ($self->search({ id => $id, name => $name }) || $f) { 1 }
      IN
    <<~'OUT',
      $self->search({
        id => $id,
        name => $name,
      }) // # c
        {};
      $self->search({
        id => $id,
        name => $name,
      }) //
        $default ||
        [];
      if (
        $self->search({
          id => $id,
          name => $name,
        }) ||
        $f
      ) {
        1;
      }
      OUT
  ],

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
      method m($y) {
        $y;
      }
    }
    OUT

  [
    'parameters follow the name of a sub, a space after an anonymous sub',
    <<~'IN',
      sub add ($x, $y) { $x + $y }
      sub f ($$);
      my sub g :lvalue ($z) { $z }
      my $h = sub($x) { $x };
      IN
    <<~'OUT',
      sub add($x, $y) {
        $x + $y;
      }
      sub f($$);
      my sub g :lvalue ($z) {
        $z;
      }
      my $h = sub ($x) { $x };
      OUT
  ],

  [
    'a list trailing comma is dropped where the enclosing list adds one',
    <<~'IN',
      my @x = (alpha_beta(), map { $_ * 2 } sort keys %$data,);
      IN
    <<~'OUT',
      my @x = (
        alpha_beta(),
        map { $_ * 2 } sort keys %$data,
      );
      OUT
  ],

  [
    'minus before a call stays apart: -f would be a filetest',
    <<~'IN',
      $z = - f($y);
      $z = -$x;
      IN
    <<~'OUT',
      $z = - f($y);
      $z = -$x;
      OUT
  ],

  ['a filetest drops parentheses around a plain operand', <<~'IN', <<~'OUT'],
    $z = -f ($y) && -s($h{x}) > 9 || -d("a");
    $z = -t(STDIN) || -e($x->{y}[0]);
    IN
    $z = -f $y && -s $h{x} > 9 || -d 'a';
    $z = -t STDIN || -e $x->{y}[0];
    OUT

  [
    'a filetest keeps parentheses around anything else, apart',
    <<~'IN',
      $z = -f($dir . "/x") && -e($x->path);
      # perl reads -M($f * 24): the parentheses do not end the operand
      $z = -M($f) * 24;
      $z = -f($some_long_directory . "/and/file");
      IN
    <<~'OUT',
      $z = -f ($dir . '/x') && -e ($x->path);
      # perl reads -M($f * 24): the parentheses do not end the operand
      $z = -M ($f) * 24;
      $z = -f (
        $some_long_directory . '/and/file'
      );
      OUT
  ],

  ['lc(...) breaks inside its parentheses first', <<~'IN', <<~'OUT'],
    return { method => uc($request->{method} // $default) };
    IN
    return {
      method => uc(
        $request->{method} // $default
      ),
    };
    OUT

  ['a comment in lc(...) goes inside, as in a call', <<~'IN', <<~'OUT'],
    my $name = lc( # why
      $request->{method});
    IN
    my $name = lc(
      # why
      $request->{method}
    );
    OUT

  [
    'a dereference moves to its own line, then breaks in its braces',
    <<~'IN',
      push @all, @{ $self->{config}{things} || [] };
      my @ids = sort @{ $self->{config}{more_things} || [] };
      IN
    <<~'OUT',
      push @all,
        @{$self->{config}{things} || []};
      my @ids = sort @{
        $self->{config}{more_things} || []
      };
      OUT
  ],

  ['attributes of a declared list survive', <<~'IN', <<~'OUT'],
    my ($x, $y) :shared = (1, 2);
    IN
    my ($x, $y) :shared = (1, 2);
    OUT

  ['a command heredoc: the next statement follows its body', <<~'IN', <<~'OUT'],
    my $x = <<`EOC`; my $y = 2;
    echo hi
    EOC
    my $z=3;
    IN
    my $x = <<`EOC`;
    echo hi
    EOC
    my $y = 2;
    my $z = 3;
    OUT

  ['a leading semicolon marks a block, not a hash', <<~'IN', <<~'OUT'],
    my %h = map {; "$_" => 1 } @x;
    IN
    my %h = map {; "$_" => 1 } @x;
    OUT

  [
    'a bare block is broken whether or not it ends in a semicolon',
    <<~'IN',
      BLOCK: { last BLOCK if $x }
      BLOCK: { last BLOCK if $x; }
      IN
    <<~'OUT',
      BLOCK: {
        last BLOCK if $x;
      }
      BLOCK: {
        last BLOCK if $x;
      }
      OUT
  ],

  ['grouping parentheses around a chain break like a list', <<~'IN', <<~'OUT'],
    my %h = (map { $_ => 1 } grep { defined $_ } @values_of_some_length);
    IN
    my %h = (
      map { $_ => 1 }
        grep { defined $_ }
        @values_of_some_length
    );
    OUT

  [
    'a broken list without parentheses: first item beside the head',
    <<~'IN',
      return join '-', '00', $trace_id, $span_id, $sampled ? '01' : '00';
      IN
    <<~'OUT',
      return join '-',
        '00',
        $trace_id,
        $span_id,
        $sampled ? '01' : '00';
      OUT
  ],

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

  ['a semicolon below the body joins the line of <<', <<~'IN', <<~'OUT'],
    print <<"E"
     a
    E
        ;
    exit  1;
    IN
    print <<"E";
     a
    E
    exit 1;
    OUT

  ['comments in a method call\'s arguments stay with them', <<~'IN', <<~'OUT'],
    my $y = Foo->new(
      a => 1, # c
    );
    $c->m(
      a => 1,
      # own line
    );
    IN
    my $y = Foo->new(
      a => 1, # c
    );
    $c->m(
      a => 1,
      # own line
    );
    OUT

  ['-name keys keep their minus', <<~'IN', <<~'OUT'],
    my $h = {-abc => 1, -de => 2};
    IN
    my $h = { -abc => 1, -de => 2 };
    OUT

  ['operands of a chain below its key align', <<~'IN', <<~'OUT'],
    my %o = (top => $data->{teaser} || $data->{push} || 0);
    IN
    my %o = (
      top =>
        $data->{teaser} ||
        $data->{push} ||
        0,
    );
    OUT

  ['quotes go from names before =>, as Prettier does', <<~'IN', <<~'OUT'],
    my %h = ('foo' => 1, "bar" => 2, 'a-b' => 3, '1' => 4, "$v" => 5);
    IN
    my %h = (
      foo => 1,
      bar => 2,
      'a-b' => 3,
      '1' => 4,
      "$v" => 5,
    );
    OUT

  ['a string that interpolates nothing is single-quoted', <<~'IN', <<~'OUT'],
    my @s = ("abc", "", "a{b}", "it's");
    my @t = ("a\n", "$x", "a@b", qq{a});
    IN
    my @s = ('abc', '', 'a{b}', "it's");
    my @t = ("a\n", "$x", "a@b", qq{a});
    OUT

  ['an operator chain as a value moves below its key first', <<~'IN', <<~'OUT'],
    my %o = (redirect_count => ($self->option('count') || 0) + 1, x => 1);
    IN
    my %o = (
      redirect_count =>
        ($self->option('count') || 0) + 1,
      x => 1,
    );
    OUT

  [
    'v-strings and filehandles before a sign stay as perl reads them',
    <<~'IN',
      our $VERSION = 1.0.0;
      my %h = (2.16.840 => "a".1);
      print $fh -1;
      CORE::print $fh -1;
      say ${fh} +1, 2;
      my $d = $x -1;
      IN
    <<~'OUT',
      our $VERSION = 1.0.0;
      my %h = (2.16.840 => 'a' . 1);
      print $fh -1;
      CORE::print $fh -1;
      say ${fh} +1, 2;
      my $d = $x - 1;
      OUT
  ],

  [
    'a variable after print glued to .5 or << stays as written',
    <<~'IN',
      print  $fh.5, 1;
      print   $fh .5;
      say ${fh}.5;
      print $fh<<E;
      a
      E
      CORE::print $fh<<E;
      a
      E
      print   $fh <<E;
      b
      E
      print STDOUT<<E;
      c
      E
      print {$fh}.5;
      IN
    <<~'OUT',
      print  $fh.5, 1;
      print $fh .5;
      say ${fh}.5;
      print $fh<<E;
      a
      E
      CORE::print $fh<<E;
      a
      E
      print $fh <<E;
      b
      E
      print STDOUT <<E;
      c
      E
      print {$fh} .5;
      OUT
  ],

  [
    'a name and `(` after print stay apart or together as written',
    <<~'IN',
      print OUT ("x\n");
      printf OUT  ("%s", 1);
      print OUT (1) x 2, 3;
      say(OUT ("a"));
      exec PROG
        ("a");
      CORE::system PROG ("a");
      print STDERR (1);
      print STDERR(1);
      CORE::say STDERR(1);
      CORE::print {$fh}("x");
      f(OUT ("x"));
      IN
    <<~'OUT',
      print OUT ("x\n");
      printf OUT ('%s', 1);
      print OUT (1) x 2, 3;
      say(OUT ('a'));
      exec PROG ('a');
      CORE::system PROG ('a');
      print STDERR (1);
      print STDERR(1);
      CORE::say STDERR(1);
      CORE::print {$fh} ('x');
      f(OUT('x'));
      OUT
  ],

  ['a `# line` directive keeps the column perl reads it in', <<~'IN', <<~'OUT'],
    sub f {
    #line 5 "a"
      1;
        # line 7
      2;
    }
      # line 9
    g(); # line 3
    IN
    sub f {
    #line 5 "a"
      1;
        # line 7
      2;
    }
      # line 9
    g(); # line 3
    OUT

  ['for with two variables breaks like for with one', <<~'IN', <<~'OUT'],
    foreach my ( $k , $v ) ( %h ) { say $k }
    for my ($key, $value) (first($aaaa), second($bbbb)) { say $k }
    IN
    foreach my ($k, $v) (%h) {
      say $k;
    }
    for my ($key, $value) (
      first($aaaa),
      second($bbbb),
    ) {
      say $k;
    }
    OUT

  ['a modulus after print is no filehandle and a hash', <<~'IN', <<~'OUT'],
    print $x%2;
    CORE::print $x%2;
    say $x %$y, 3;
    print $fh %h;
    print STDERR %2;
    IN
    print $x % 2;
    CORE::print $x % 2;
    say $x % $y, 3;
    print $fh %h;
    print STDERR %2;
    OUT

  [
    'a hash written broken after its opening delimiter stays broken',
    <<~'IN',
      my %color = (
          red => 1, green => 2);
      my $h = {
        a => 1 };
      my $g = { a => 1,
        b => 2 };
      my @list = (
        1, 2);
      f(
        a => 1);
      IN
    <<~'OUT',
      my %color = (
        red => 1,
        green => 2,
      );
      my $h = {
        a => 1,
      };
      my $g = { a => 1, b => 2 };
      my @list = (1, 2);
      f(a => 1);
      OUT
  ],

  ['such a hash breaks what holds it', <<~'IN', <<~'OUT'],
    my $e = defined $x ? $c->from($x, {
      type => 1 }) : {};
    IN
    my $e = defined $x
      ? $c->from($x, {
        type => 1,
      })
      : {};
    OUT

  ['a modifier follows the closing line of what breaks', <<~'IN', <<~'OUT'],
    $e->{c} = { trace => { $t->%* }, $c->%* } if !$c->{trace};
    IN
    $e->{c} = {
      trace => { $t->%* },
      $c->%*,
    } if !$c->{trace};
    OUT

  [
    'an item that must break, before the last, puts all below the head',
    <<~'IN',
      is_deeply [f({
        a => 1 })], [g(1), g(2)], 'n';
      IN
    <<~'OUT',
      is_deeply
        [
          f({
            a => 1,
          }),
        ],
        [g(1), g(2)],
        'n';
      OUT
  ],

  [
    'an item that must break keeps those before it as for its length',
    <<~'IN',
      ok [x(1)], [{
        a => 1 }], 'n';
      is_deeply { $s->%{qw(a b)} }, {
        a => 1 }, 'n';
      IN
    <<~'OUT',
      ok [x(1)],
        [
          {
            a => 1,
          },
        ],
        'n';
      is_deeply { $s->%{qw(a b)} },
        {
          a => 1,
        },
        'n';
      OUT
  ],

  [
    'a map block that must break keeps its list on its closing line',
    <<~'IN',
      my @x = map { f({ a => 1, b => 2 })->{$_} } 'aa', 'bb';
      my @y = map { f({
        a => 1 })->{$_} } 'aa', 'bb';
      IN
    <<~'OUT',
      my @x = map {
        f({ a => 1, b => 2 })->{$_}
      } 'aa', 'bb';
      my @y = map {
        f({
          a => 1,
        })->{$_}
      } 'aa', 'bb';
      OUT
  ],

  ['a list after for breaks one item per line', <<~'IN', <<~'OUT'],
    f($_) for 'first item', 'second item', 'third';
    for my $x ('first item', 'second one!!') { g($x) }
    IN
    f($_)
      for 'first item',
        'second item',
        'third';
    for my $x (
      'first item',
      'second one!!',
    ) {
      g($x);
    }
    OUT

  [
    'a modifier stays on the line that closes a list or block',
    <<~'IN',
      return $o->(1, sub { g(2); h(3) }) if $cond;
      push @a, {
        a => 1, bb => 2, cc => 3 } if $y;
      IN
    <<~'OUT',
      return $o->(1, sub {
        g(2);
        h(3);
      }) if $cond;
      push @a, {
        a => 1,
        bb => 2,
        cc => 3,
      } if $y;
      OUT
  ],

  [
    'a modifier after a list that must break is measured from its closing line',
    <<~'IN',
      die { why => 'after the modifier' } if grep { $_->start > $kw } @c;
      die {
        why => 'after' } if grep { $_->start > $kw->start } @comments;
      f({
        a => 1 }) if $logentry && defined $logentry->{params};
      IN
    <<~'OUT',
      die { why => 'after the modifier' }
        if grep { $_->start > $kw } @c;
      die {
        why => 'after',
      } if grep {
        $_->start > $kw->start
      } @comments;
      f({
        a => 1,
      }) if $logentry &&
        defined $logentry->{params};
      OUT
  ],

  [
    'a modifier that breaks in its brackets starts on the line before',
    <<~'IN',
      push @l, { n => $n, v => $v } if any { my $k = $_; $k eq $n } @ok;
      push @l, { name => $name, value => $value } if any { $_ eq $name } @allowed;
      $r->add($_) for f(sub { my $x = shift; $x->ok });
      $r->add($_) for f(sub { $_[0]->ok_and_long_enough });
      $r->add($_) for f(sub { $_[0]->ok_enough });
      IN
    <<~'OUT',
      push @l, { n => $n, v => $v } if any {
        my $k = $_;
        $k eq $n;
      } @ok;
      push @l, {
        name => $name,
        value => $value,
      } if any { $_ eq $name } @allowed;
      $r->add($_) for f(sub {
        my $x = shift;
        $x->ok;
      });
      $r->add($_) for f(sub {
        $_[0]->ok_and_long_enough;
      });
      $r->add($_)
        for f(sub { $_[0]->ok_enough });
      OUT
  ],

  [
    'comments after commas on lines of their own are never merged',
    <<~'IN',
      sub t ( #c1
        $a #c2
        , #c3
        , #c4
        $b #c5
        ) { $a }
      my @x = (1, # one
        , # two
        2);
      IN
    <<~'OUT',
      sub t(
        #c1
        $a, #c2
        #c3
        #c4
        $b, #c5
      ) {
        $a;
      }
      my @x = (
        1, # one
        # two
        2,
      );
      OUT
  ],

  ['comments in a list without parentheses', <<~'IN', <<~'OUT'],
    print 1,
      # c
      2,   3;
    IN
    print 1,
      # c
      2,
      3;
    OUT

  ['qw: on one line if it fits, else filled', <<~'IN', <<~'OUT'],
    use POSIX qw(  floor
        ceil  );
    use List::Util qw(first max maxstr min minstr);
    use POSIX qw(floor ceil fmod strftime setlocale LC_ALL LC_CTYPE);
    IN
    use POSIX qw(floor ceil);
    use List::Util qw(
      first max maxstr min minstr
    );
    use POSIX qw(
      floor ceil fmod strftime setlocale
      LC_ALL LC_CTYPE
    );
    OUT

  ['qw keeps its delimiter, a # is a word', <<~'IN', <<~'OUT'],
    my @a = qw/a b  # c
      d/;
    my @e = qw(  );
    my @f = qw xa bx;
    my @g = qw {  a   b };
    my @r = qw(a\ );
    my @q = qw/alpha beta gamma delta epsilon/;
    IN
    my @a = qw/a b # c d/;
    my @e = qw();
    my @f = qw xa bx;
    my @g = qw{a b};
    my @r = qw(a\ );
    my @q = qw/
      alpha beta gamma delta epsilon
    /;
    OUT

  ['qw hugged as the last argument, in [] and in for', <<~'IN', <<~'OUT'],
    my $h = {key => [qw(alpha beta gamma delta epsilon)]};
    f($x, qw(alpha beta gamma delta epsilon));
    for my $m (qw(alpha beta gamma delta eps)) { f($m) }
    my @l = (qw(alpha beta gamma delta eps), 'c');
    my @x = ([qw(alpha beta)], [qw(gamma delta epsilon)]);
    IN
    my $h = {
      key => [qw(
        alpha beta gamma delta epsilon
      )],
    };
    f($x, qw(
      alpha beta gamma delta epsilon
    ));
    for my $m (qw(
      alpha beta gamma delta eps
    )) {
      f($m);
    }
    my @l = (
      qw(alpha beta gamma delta eps),
      'c',
    );
    my @x = (
      [qw(alpha beta)],
      [qw(gamma delta epsilon)],
    );
    OUT

  ['[qw(...)] hugs also where the array itself is hugged', <<~'IN', <<~'OUT'],
    sub f { return [qw(alpha beta gamma delta epsilon)] }
    foo($x, [qw(alpha beta gamma delta epsilon)]);
    for my $x ([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]) { g($x) }
    IN
    sub f {
      return [qw(
        alpha beta gamma delta epsilon
      )];
    }
    foo($x, [qw(
      alpha beta gamma delta epsilon
    )]);
    for my $x ([
      1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
    ]) {
      g($x);
    }
    OUT

  ['numbers fill lines, as in Prettier', <<~'IN', <<~'OUT'],
    my @a = (-1, +2, 0x1F, 0b101, 017, 1_000, 1.5e-3, .5, 7, 8, 9);
    my $b = [
      1,
      2,
    ];
    my @c = (10, 20, 30, 40, 50, 60, 70, 80, 90,
      # own line
      100, 110,

      120);
    my @d = (10, 20, 30, 40, 50, 60, 70, 80, 90, 100);
    my @e = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, # trailing
      11);
    my @f = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, undef);
    my $h = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
    IN
    my @a = (
      -1, +2, 0x1F, 0b101, 017, 1_000,
      1.5e-3, .5, 7, 8, 9,
    );
    my $b = [1, 2];
    my @c = (
      10, 20, 30, 40, 50, 60, 70, 80, 90,
      # own line
      100, 110,

      120,
    );
    my @d = (
      10, 20, 30, 40, 50, 60, 70, 80, 90,
      100,
    );
    my @e = (
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10, # trailing
      11,
    );
    my @f = (
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      undef,
    );
    my $h = {
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
      9,
      10,
      11,
      12,
    };
    OUT

  ['an array of numbers expands alone, not after others', <<~'IN', <<~'OUT'],
    f([10, 20, 30, 40, 50, 60, 70, 80, 90, 100]);
    f($x, [10, 20, 30, 40, 50, 60, 70, 80, 90]);
    ok $x, [10, 20, 30, 40, 50, 60, 70, 80, 90];
    IN
    f([
      10, 20, 30, 40, 50, 60, 70, 80, 90,
      100,
    ]);
    f(
      $x,
      [10, 20, 30, 40, 50, 60, 70, 80, 90],
    );
    ok $x,
      [10, 20, 30, 40, 50, 60, 70, 80, 90];
    OUT

  [
    'numbers of a loop fill lines, a call\'s arguments do not',
    <<~'IN',
      for my $x (10, 20, 30, 40, 50, 60, 70, 80, 90, 100) { f($x) }
      foreach (-1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13) { f($_) }
      for my $x (10, 20, 30, 40, 50, 60, 70, $y) { f($x) }
      f(10, 20, 30, 40, 50, 60, 70, 80, 90, 100);
      IN
    <<~'OUT',
      for my $x (
        10, 20, 30, 40, 50, 60, 70, 80, 90,
        100,
      ) {
        f($x);
      }
      foreach (
        -1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
        12, 13,
      ) {
        f($_);
      }
      for my $x (
        10,
        20,
        30,
        40,
        50,
        60,
        70,
        $y,
      ) {
        f($x);
      }
      f(
        10,
        20,
        30,
        40,
        50,
        60,
        70,
        80,
        90,
        100,
      );
      OUT
  ],

  [
    'qw broken with odd delimiters, brackets and backslashes',
    <<~'IN',
      my @a = qw#alpha beta gamma delta epsilon zeta#;
      my @b = qw xalpha beta gamma delta epsilon zetax;
      my @c = qw(alpha(beta gamma) delta epsilon zeta);
      my @d = qw(alpha beta gamma delta epsilon\\);
      IN
    <<~'OUT',
      my @a = qw#
        alpha beta gamma delta epsilon zeta
      #;
      my @b = qw x
        alpha beta gamma delta epsilon zeta
      x;
      my @c = qw(
        alpha(beta gamma) delta epsilon zeta
      );
      my @d = qw(
        alpha beta gamma delta epsilon\\
      );
      OUT
  ],

  [
    'a qw kept as written still counts as a literal over several lines',
    <<~'IN',
      my @e = qw #c
      (a b);
      foo($x, qw(
            a
            b\
          ), $yyyyyyyyyyyyyyyy, $zzzzzzzzzzzzzzzzzzzz);
      IN
    <<~'OUT',
      my @e = qw #c
      (a b);
      foo(
        $x,
        qw(
            a
            b\
          ),
        $yyyyyyyyyyyyyyyy,
        $zzzzzzzzzzzzzzzzzzzz,
      );
      OUT
  ],

  ['a modifier follows a broken qw', <<~'IN', <<~'OUT'],
    push @x, qw(alpha beta gamma delta epsilon zeta eta) if $y;
    IN
    push @x, qw(
      alpha beta gamma delta epsilon zeta
      eta
    ) if $y;
    OUT

  [
    'a literal over several lines breaks the list it leaves items after',
    <<~'IN',
      my @x = (["a b
        c"], 1);
      my $re = qr{
        a
      }x;
      $s =~ s{a}{
        b
      }e;
      IN
    <<~'OUT',
      my @x = (
        ['a b
        c'],
        1,
      );
      my $re = qr{
        a
      }x;
      $s =~ s{a}{
        b
      }e;
      OUT
  ],

  ['a modifier after eval or do stays on the closing line', <<~'IN', <<~'OUT'],
    return eval { g(); 1 } if $x;
    IN
    return eval {
      g();
      1;
    } if $x;
    OUT

  ['a block after a name breaks like any block', <<~'IN', <<~'OUT'],
    my $e = stderr_of { X->new(o => {@o})->run for 1 .. 2 };
    IN
    my $e = stderr_of {
      X->new(o => { @o })->run for 1 .. 2
    };
    OUT

  [
    'heredocs in nested blocks leave the blocks around formatted',
    <<~'IN',
      describe 'x' => sub {
        my %h = (a   =>  1);
        it 'y' => sub {
          my $p = <<"E";
      x
      E
          return   $p;
        };
      };
      IN
    <<~'OUT',
      describe 'x' => sub {
        my %h = (a => 1);
        it 'y' => sub {
          my $p = <<"E";
      x
      E
          return $p;
        };
      };
      OUT
  ],

  [
    'POD that starts the file stays at its start',
    "=head1 A\n\n=cut\n\nmy \$x=1;\n",
    "=head1 A\n\n=cut\n\nmy \$x = 1;\n",
  ],

  [
    'a file ending in =cut ends with a line ending, as code does',
    "my \$x=1;\n\n=head1 A\n\n=cut",
    "my \$x = 1;\n\n=head1 A\n\n=cut\n",
  ],

  [
    'quotes stay around non-ASCII keys: no names to perl without use utf8',
    qq{my %h = ("M\x{e4}r" => 1, 'b' => 2);\n},
    qq{my %h = ('M\x{e4}r' => 1, b => 2);\n},
  ],

  ['quotes go from keys of hashes only, not from arguments', <<~'IN', <<~'OUT'],
    my %h = ('a' => 1);
    f('a' => 1);
    IN
    my %h = (a => 1);
    f('a' => 1);
    OUT

  ['other modifiers too long for the line move below', <<~'IN', <<~'OUT'],
    $self->first->second_name_xyz if $flag_on;
    $x = 'a longer string here' . $o->n if $c;
    IN
    $self->first->second_name_xyz
      if $flag_on;
    $x = 'a longer string here' . $o->n
      if $c;
    OUT

  ['true and false with parens are calls', <<~'IN', <<~'OUT'],
    sub true { 1 }
    my $x   =   true( );
    my $y = false(1,2);
    IN
    sub true {
      1;
    }
    my $x = true();
    my $y = false(1, 2);
    OUT

  ['an attribute value of a blank', <<~'IN', <<~'OUT'],
    sub f :prototype( ) {   1 }
    IN
    sub f :prototype( ) {
      1;
    }
    OUT

  ['0o octals, floats of a radix and v-strings with _', <<~'IN', <<~'OUT'],
    my @n = (0o17,0x1.8p-4,  0b1.1p0);
    my $v   =   v1.2_3;
    IN
    my @n = (0o17, 0x1.8p-4, 0b1.1p0);
    my $v = v1.2_3;
    OUT

  [
    'data that starts with a fat comma stays data',
    "print   'x';\n__DATA__  \n=>   1  +  2\n",
    "print 'x';\n__DATA__\n=>   1  +  2\n",
  ],

  ['caret variables of brackets', <<~'IN', <<~'OUT'],
    my $old  =  $^] < 5.008;
    IN
    my $old = $^] < 5.008;
    OUT

  ['the > of an arrow closes no fileglob', <<~'IN', <<~'OUT'],
    if (VER < 5.009 && $op->name) {   f() }
    IN
    if (VER < 5.009 && $op->name) {
      f();
    }
    OUT

  ['a method x after an arrow closes no fileglob', <<~'IN', <<~'OUT'],
    if (VER < 5.009 && $op->x) {   f() }
    IN
    if (VER < 5.009 && $op->x) {
      f();
    }
    OUT

  ['a glob may end in - when no term follows', <<~'IN', <<~'OUT'],
    my @g   =   <$dir/*->;
    IN
    my @g = <$dir/*->;
    OUT

  ['a glob ending in - before a line end', <<~'IN', <<~'OUT'],
    my @g   =   <$dir/*->
      ;
    IN
    my @g = <$dir/*->;
    OUT

  ['an arrow before a method on the next line', <<~'IN', <<~'OUT'],
    if (VER < 5.009 && $op->
      name) {   f(a => !$b) }
    IN
    if (VER < 5.009 && $op->name) {
      f(a => !$b);
    }
    OUT

  ['a repetition glued to its count, not a word x1', <<~'IN', <<~'OUT'],
    my $s   =   "a" x10;
    has x1   =>   (is => 'ro');
    return x1   =>   1;
    IN
    my $s = 'a' x 10;
    has x1 => (is => 'ro');
    return x1 => 1;
    OUT

  ['a bareword before a spaced * multiplies', <<~'IN', <<~'OUT'],
    my $y = K   *   (3 + 1);
    my $z = K * @a;
    my $v = K * 2;
    print STDOUT *STDERR;
    IN
    my $y = K * (3 + 1);
    my $z = K * @a;
    my $v = K * 2;
    print STDOUT *STDERR;
    OUT

  ['a spaced * after a builtin filehandle opens a glob', <<~'IN', <<~'OUT'],
    print STDOUT   *   3;
    IN
    print STDOUT *3;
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
  my $in = "my \$p = _JITTER % (2 * rand() - 1);\nmy \@x = (1,2);\n";
  my ($got, $verbatim) = $perlier->format_text($in);
  is $got, "my \$p = _JITTER % (2 * rand() - 1);\nmy \@x = (1, 2);\n";
  is $verbatim, [['parse error', 1, 1]];
};

subtest 'one layout: the width is the only option' => sub {
  my $in = "my \$h = { a => [1, 2], b => { c => 3 } };\nif (\$x) { f(\$h) }\n";
  my $out =
    "my \$h = {\n  a => [1, 2],\n  b => { c => 3 },\n};\nif (\$x) {\n  f(\$h);\n}\n";
  my $narrow = Perlier->new(print_width => 20, verify => 0);
  my $crlf = $out =~ s/\n/\r\n/gr;
  is(
    [
      ($narrow->format_text($in))[0],
      ($narrow->format_text($in =~ s/\n/\r\n/gr))[0],
      ($narrow->format_text("f(1);\r\n# c\n"))[0],
      ($narrow->format_text("\tf(1);\nif (\$x) {\n\tg(1);\n}\n"))[0],
    ],
    [$out, $crlf, "f(1);\r\n# c\r\n", "f(1);\nif (\$x) {\n  g(1);\n}\n"],
    'two spaces, never tabs; lines end as the first one does',
  );
};

subtest 'fast verification: tokens, tree and safe whitespace' => sub {
  my $p = Perlier->new;
  my $same = sub ($x, $y) {
    my ($ta, $tb) = map { $p->parse($_) } $x, $y;
    return Perlier::Verify::_same_tokens(
      $ta->root_node,
      $x,
      $tb->root_node,
      $y,
    );
  };
  is(
    [
      $same->("f( 1, 2 );\n", "f(1, 2);\n"),
      $same->("f(1,\n  2,\n);\n", "f(1, 2);\n"),
      $same->("if (\$x) { g() }\n", "if (\$x) {\n  g();\n}\n"),
      $same->("my \$x =\n  1;\n", "my \$x = 1;\n"),
      $same->("print \$fh -1;\n", "print \$fh - 1;\n"),
      $same->("my \$x=1;\n", "my \$x = 1;\n"),
      $same->("f(1, 2);\n", "f(1, 3);\n"),
      $same->("use Encode::KR::2022_KR;\n", "use Encode::KR:: 2022 _KR;\n"),
      $same->("print \$fh (1);\n", "print \$fh(1);\n"),
      $same->("f(OUT (1));\n", "f(OUT(1));\n"),
    ],
    [T(), T(), T(), T(), F(), T(), F(), F(), T(), T()],
    'whitespace may change except where perl reads it, after a word',
  );
  is(
    [
      $same->("use A qw( a  b\n c );\n", "use A qw(\n  a\n  b\n  c\n);\n"),
      $same->("my \@w = qw(a b);\n", "my \@w = qw(ab);\n"),
      $same->("my \@w = qw(a\\ b);\n", "my \@w = qw(a\\b);\n"),
      $same->("my \@w = qw(a b);\n", "my \@w = qw(a, b);\n"),
      $same->("my \@w = qw(  );\n", "my \@w = qw();\n"),
      $same->("my \@w = qw {a};\n", "my \@w = qw{a};\n"),
      $same->("my \@w = qw(a);\n", "my \@w = qw[a];\n"),
      $same->("my \@w = qw xax;\n", "my \@w = qwxax;\n"),
      $same->("my \@w = qw#a#;\n", "my \@w = qw #a#;\n"),
    ],
    [T(), F(), F(), F(), T(), T(), F(), F(), F()],
    'qw compares its words, not the whitespace between them',
  );
  is(
    [
      $same->(q{f("a", 'b');}, q{f('a', "b");}),
      $same->(q{f("it's");}, q{f('it\\'s');}),
      $same->(q{f('a\\b');}, q{f("a\\b");}),
      $same->(q{f("a");}, q{f('b');}),
      $same->(q{f("$a");}, q{f('$a');}),
      $same->(q{f("a\n");}, q{f('a\n');}),
      $same->(q{s/a/"b"/e;}, q{s/a/'b'/e;}),
      $same->(q{print STDOUT"a";}, q{print STDOUT'a';}),
    ],
    [T(), T(), F(), F(), F(), F(), F(), F()],
    "'...' and \"...\" of the same value, except inside a literal",
  );
  my @grouping = (
    ["return \$a || \$b;\n", "return (\n  \$a || \$b\n);\n"],
    ["return (\$a == 1) if \$x;\n", "return \$a == 1 if \$x;\n"],
    ["return ( # c\n  \$a < 1\n);\n", "return # c\n  \$a < 1;\n"],
    ["return ((\$a) || \$b);\n", "return (\$a) || \$b;\n"],
    ["-f(\$y) && g();\n", "-f \$y && g();\n"],
    ["-d(\$h{x});\n", "-d \$h{x};\n"],
    ["-e(\$x->{y}[0]) < 1;\n", "-e \$x->{y}[0] < 1;\n"],
    ["-e(\"\$d/a\");\n", "-e \"\$d/a\";\n"],
    ["return (\$a .. \$b);\n", "return \$a .. \$b;\n"],
    ["return (\$x =~ /a/g);\n", "return \$x =~ /a/g;\n"],
    ["-f( # c\n  \$y\n);\n", "-f # c\n  \$y;\n"],
  );
  is(
    [map { $same->(@$_) } @grouping],
    [map { T() } @grouping],
    'parentheses perlier adds or drops, which perl reads as grouping only',
  );
  my @meaning = (
    # `or` ends the value of return
    ["return (\$a or \$b);\n", "return \$a or \$b;\n"],
    ["return (\$a || \$b) . 1;\n", "return \$a || \$b . 1;\n"],
    ["my \$x = (\$a || \$b) . 1;\n", "my \$x = \$a || \$b . 1;\n"],
    ["f(\$a || \$b);\n", "f \$a || \$b;\n"],
    # -f(\$y . 'z') against (-f \$y) . 'z'
    ["-f(\$y) . 'z';\n", "(-f \$y) . 'z';\n"],
    ["-f(\$y || \$z);\n", "-f \$y || \$z;\n"],
    ["-f(\$y)[0];\n", "-f \$y[0];\n"],
    # (\$y) x 3 repeats a list
    ["-f(\$y) x 3;\n", "-f \$y x 3;\n"],
    ["return (\$a || \$b), 1;\n", "return \$a || \$b, 1;\n"],
    # Without the parentheses, the tokens beside them join
    ["-e(q{a});\n", "-eq{a};\n"],
    ["return(2022 . 1);\n", "return2022 . 1;\n"],
  );
  is(
    [map { $same->(@$_) } @meaning],
    [map { F() } @meaning],
    'but not where they change what perl reads, or elsewhere',
  );
  my @read_by_perl = (
    ['our $v = 1.0.0;', 'our $v = 1.0 . 0;'],
    ['print ${fh} -1;', 'print ${fh} - 1;'],
    ['say $1 -1;', 'say $1 - 1;'],
    ['my $n = $#{x};', 'my $n = $# {x};'],
    ['my $s = "a $x b";', 'my $s = "a $x  b";'],
    ['my $s = "$x ";', 'my $s = "$x";'],
    ['my $s = qq($x,);', 'my $s = qq($x);'],
    ['s{a}{$x;};', 's{a}{$x};'],
    ['my $s = q(,);', 'my $s = q();'],
    ['my @w = qw(,);', 'my @w = qw();'],
    # A space before `(` makes the name a filehandle, else a sub
    ['print OUT ("x");', 'print OUT("x");'],
    ['print STDERR(1);', 'print STDERR (1);'],
    ['print(OUT (1));', 'print(OUT(1));'],
    ['printf OUT (1) x 2;', 'printf OUT(1) x 2;'],
    ['exec PROG ("a");', 'exec PROG("a");'],
    ['CORE::say OUT (1);', 'CORE::say OUT(1);'],
    # A heredoc, or a shift and a bareword
    ["print \$fh <<E;\na\nE", "print \$fh<<E;\na\nE"],
    ["print STDOUT <<'E';\na\nE", "print STDOUT<<'E';\na\nE"],
    ["print # c\n  OUT (1);", "print # c\n  OUT(1);"],
    # A number, or a concatenation
    ['print $fh.5;', 'print $fh .5;'],
  );
  is(
    [map { $same->("$_->[0]\n", "$_->[1]\n") } @read_by_perl],
    [map { F() } @read_by_perl],
    'not where perl reads a v-string, a filehandle, a sigil or a literal',
  );
  is($same->("f(\n", "f(\n"), F(), 'a tree with parse errors proves nothing');
  is(
    Perlier->new->format_source("use No::Such::Module;\nf( 1 );\n")->status,
    'formatted',
    'where tokens prove it, the code is not compiled',
  );
  my $body = sub ($code) {
    my $root = $p->parse($code)->root_node;
    return Perlier::Verify::_opaque_parts($root)->{heredoc_content}[0];
  };
  my $tilde = $body->("f(<<~E);\n    a\n\n      b\n    E\n");
  is(
    [
      $body->("f(<<~E);\n  a\n\n    b\n  E\n") eq $tilde,
      $body->("f(<<~E);\n  a\n\n  b\n  E\n") eq $tilde,
      $body->("f(<<E);\n  a\nE\n") eq $body->("f(<<E);\n    a\nE\n"),
    ],
    [T(), F(), F()],
    'a <<~ body compares as the string perl makes of it, a << body as written',
  );
  my $shifted = Perlier->new->format_source(
    "use No::Such::Module;\nif (\$x) {\nf(<<~E);\n  a\n  E\n}\n",
  );
  is(
    [$shifted->status, $shifted->output],
    [
      'formatted',
      "use No::Such::Module;\nif (\$x) {\n  f(<<~E);\n    a\n    E\n}\n",
    ],
    'so a shifted <<~ body needs no compiling either',
  );
};

subtest 'verification refuses what perl reads otherwise' => sub {
  my $p = Perlier->new;
  my $differences = sub ($was, $is) {
    return Perlier::Verify->new(perlier => $p)->differences(
      $was,
      $is,
      $was,
      $is,
    );
  };
  my @rewrites = (
    ["print OUT (\"x\\n\");\n", "print OUT(\"x\\n\");\n"],
    ["print STDERR(1);\n", "print STDERR (1);\n"],
    ["print # c\n  OUT (1);\n", "print # c\n  OUT(1);\n"],
    ["print \$fh.5;\n", "print \$fh .5;\n"],
  );
  is(
    [map { $differences->(@$_) } @rewrites],
    [map { 'op tree differs' } @rewrites],
    'a name before `(` after print, glued or apart, and a number after it',
  );
  my @directives = (
    ["if (\$x) {\n#line 5\n  f();\n}\n", "if (\$x) {\n  #line 5\n  f();\n}\n"],
    ["  # line 9 \"a\"\nf();\n", "# line 9 \"a\"\nf();\n"],
    ["f(); # line 9\n", "f();\n# line 9\n"],
  );
  is(
    [map { $differences->(@$_) } @directives],
    [map { 'line directive changed' } @directives],
    'a `# line` directive that moves to or from column 0',
  );
  my $list = "f(\n#line 5\n1);\n";
  is(
    [
      [$p->format_source($list)->kept],
      scalar $differences->("# lines\n", "  # lines\n"),
    ],
    [[['line directive changed', 1, 3]], undef],
    'is left as written where the formatter would move it; other comments may',
  );
  is(
    $differences->("print \$fh<<E;\na\nE\n", "print \$fh <<E;\na\nE\n"),
    'op tree differs',
    'a shift that a space before << would make a heredoc',
  );
  my $in = <<~'IN';
    print OUT  ("x\n");
    print STDERR(1);
    CORE::print  $fh -1;
    print  $fh.5;
    print $fh<<E;
    a
    E
    IN
  my $r = $p->format_source($in);
  is(
    [$r->status, $r->output, [$r->kept]],
    ['formatted', <<~'OUT', []],
      print OUT ("x\n");
      print STDERR(1);
      CORE::print $fh -1;
      print  $fh.5;
      print $fh<<E;
      a
      E
      OUT
    'and the formatter keeps them as perl reads them',
  );
};

subtest verification => sub {
  my $verified = Perlier->new;
  my $moved = $verified->format_source("my \$x = 1; my \$l = __LINE__;\n");
  is(
    [$moved->is_refused, $moved->output],
    [F(), "my \$x = 1;\nmy \$l = __LINE__;\n"],
    'a moving __LINE__ is formatted like any other code',
  );
  my $missing;
  is(
    # `$x-1` to `$x - 1`: spacing perl reads, so the code is compiled
    warnings {
      $missing = $verified->format_source(
        "use No::Such::Module;\nmy \$y = \$x-1;\n",
      );
    },
    [],
    'a short compile error warns about nothing',
  );
  like(
    $missing->reason,
    qr/\Aoriginal does not compile, cannot verify: Can't locate No\/Such\/Module\.pm in \@INC \(you may need .*\) at /,
    'and is reported without the directories searched',
  );
  like(
    $verified->format_source(
      "BEGIN { warn qq{Smartmatch is deprecated at X line 1.\\n} }\n" .
        "use No::Such::Module;\nmy \$y = \$x-1;\n",
    )->reason,
    qr/\Aoriginal does not compile, cannot verify: Can't locate No/,
    'the reason is the error, not a warning before it',
  );
  {
    # A project without lib/: its modules under their package's path
    my $root = File::Temp::tempdir(CLEANUP => 1);
    mkdir "$root/Proj";
    for (['Proj/Helper.pm', "package Proj::Helper;\nsub one { 1 }\n1;\n"]) {
      open my $fh, '>', "$root/$_->[0]" or die;
      print {$fh} $_->[1];
    }
    is(
      $verified->format_source(
        "package Proj::Main;\nuse Proj::Helper;\nmy \$y = \$x-1;\n1;\n",
        "$root/Proj/Main.pm",
      )->status,
      'formatted',
      'a module finds its neighbours under the path its package names',
    );
  }
  is(
    $verified->format_source("use autodie;\nmy %h = ('a' => 1);\n")->status,
    'formatted',
    'what autodie keeps in %^H differs from run to run, not in meaning',
  );
  is(
    $verified->format_source("f(1);   # c  \n")->status,
    'formatted',
    'spaces that end a comment may go',
  );
};

subtest 'blanks at line ends that perl reads stay' => sub {
  my $verified = Perlier->new;
  my @in = (
    "my \$x=1;\n__DATA__\none  \nlast   ",
    "my \$x=1;\n__END__  x\nlast   \n",
    "my \$x=1;\n\n=head1 A\n\nlast   ",
    "my \$x=1;\n\n=head1 A\n\nlast   \n\n",
    "my \$x=1;\r\n\r\n=head1 A\r\n\r\nlast   ",
    "format STDOUT =\n@<<<   @>>>  \n\$a,    \$b  \n.\nmy \$x=1;\n",
  );
  is(
    [
      map {
        my $r = $verified->format_source($_);
        [$r->status, $r->output, [$r->kept]];
      } @in,
    ],
    [map { ['formatted', s/\$x=1/\$x = 1/r, []] } @in],
    'in the data section, in POD that ends the file and in format pictures',
  );

  is(
    ($verified->format_source("print 1;\r\nprint 2;\n__DATA__\nx \n"))->output,
    "print 1;\r\nprint 2;\r\n__DATA__\r\nx \n",
    'the line of __DATA__ ends as the code does, the data as written',
  );
};

subtest 'statements that fail verification are left as written' => sub {
  # Under Perlier::Test::Tight, 2+3 is 6 and 2 + 3 is 5: formatted, the
  # statement compiles to something else
  my $perlier = Perlier->new(inc => [File::Spec->rel2abs('t/lib')]);
  my $result = sub ($in) {
    my $r = $perlier->format_source($in);
    return [$r->status, $r->output, [$r->kept]];
  };
  my $match = 'say 2+3';
  my $formatted = <<~"OUT";
    use v5.26;
    use Perlier::Test::Tight;
    my \$v = 1;
    $match;
    my \@x = (1, 2);
    $match;
    sub f {
      return 1 + 2;
    }
    OUT
  is(
    $result->(<<~"IN"),
      use v5.26;
      use Perlier::Test::Tight;
      my \$v   =  1;
      $match;
      my \@x = (1,2);
      $match;
      sub   f { return   1+2 }
      IN
    [
      'formatted',
      $formatted,
      [['op tree differs', 4, 4], ['op tree differs', 6, 6]],
    ],
    'the rest of the file is formatted',
  );
  is(
    $result->($formatted),
    [
      'unchanged',
      $formatted,
      [['op tree differs', 4, 4], ['op tree differs', 6, 6]],
    ],
    'and stays: the statements fail again',
  );

  my $nested = <<~"OUT";
    use v5.26;
    use Perlier::Test::Tight;
    package Foo {
      sub f {
        my \$v = 1;
        $match
      }
      sub g {
        return 2;
      }
    }
    OUT
  is(
    $result->(<<~"IN"),
      use v5.26;
      use Perlier::Test::Tight;
      package Foo {
        sub f {
          my \$v   =  1;
          $match
        }
        sub g { return   2 }
      }
      IN
    ['formatted', $nested, [['op tree differs', 6, 6]]],
    'in a package or sub, only the statement in its body',
  );

  my $missing = $perlier->format_source(
    "use No::Such::Module;\nmy \$y = \$x-1;\n",
  );
  is(
    [$missing->status, [$missing->kept]],
    ['refused', []],
    'an original that does not compile is refused as a whole',
  );

  # The next run finds them anew: a result it would change is refused
  my $input = "use v5.26;\nuse Perlier::Test::Tight;\nmy \$v = 1;\n$match;\n";
  my $again = do {
    no warnings 'redefine';
    my ($keep, $first) = (\&Perlier::_keep, 1);
    local *Perlier::_keep = sub ($self, $source, $failed) {
      my $found = $keep->($self, $source, $failed);
      return $found if !$first--;
      return { %$found, output => $found->{output} =~ s/\$v = 1/\$v=1/r };
    };
    $perlier->format_source($input);
  };
  is(
    [$again->status, $again->reason, $again->second],
    ['refused', 'not idempotent', $input],
    'the result with statements left as written is formatted again',
  );
};

subtest 'statements the grammar cannot read are left as written' => sub {
  # Perlier::Test::Match makes `match` a keyword: perl reads it, the grammar
  # recovers from errors in it and takes the next line along
  my $perlier = Perlier->new(inc => [File::Spec->rel2abs('t/lib')]);
  my $match = 'match ($v : eq) { case (1) { say 1 } default { say 2 } }';
  my $in =
    "use v5.26;\nuse Perlier::Test::Match;\nmy \$v   =  1;\n" .
    "$match\nmy \$x   =  2;\nsub f {\n  my \$y   =  3;\n  $match;\n}\n";
  my $tries = 0;
  my $r = do {
    no warnings 'redefine';
    my $try = \&Perlier::_try;
    local *Perlier::_try = sub (@args) {
      $tries++;
      $try->(@args);
    };
    $perlier->format_source($in);
  };
  is(
    [$r->status, $r->output, [$r->kept], $tries],
    [
      'formatted',
      $in =~ s/   =  3/ = 3/r =~ s/   =  1/ = 1/r,
      [['op tree differs', 4, 5], ['op tree differs', 8, 8]],
      8,
    ],
    'each as deep down as it lies, found among those the grammar cannot read',
  );

  is(
    ($perlier->format_text("my \$v=1;\n$match\nsay 3;\n"))[0],
    "my \$v = 1;\n$match\nsay 3;\n",
    'also unverified',
  );

  # The grammar reads `N % @l` as a hash, with errors in this statement
  # and the next: the formatter keeps the first, the second verifies
  my $misread = Perlier->new->format_source(<<~'IN');
    use constant { N => 2 };
    sub f {
      my @l = (1);
      my  $b = N % @l;
      for my $a (grep { ref } $l[0],
        map { $_ } @l) { $b++ }
    }
    IN
  is(
    [$misread->status, $misread->output, [$misread->kept]],
    ['formatted', <<~'OUT', []],
      use constant { N => 2 };
      sub f {
        my @l = (1);
        my  $b = N % @l;
        for my $a (grep { ref } $l[0], map { $_ } @l) {
          $b++;
        }
      }
      OUT
    'what the grammar misreads is formatted where it verifies',
  );
};

subtest 'a range: only the statements it touches' => sub {
  my $in = <<~'IN';
    my  $a=1;   # odd  spacing
    sub f {
        my $x=1;
        my $y  =  [1,2];
          return $x+$y ;
    }
    sub g { return   2 }
    my  $z=3;
    IN
  # From the first character of $from to the last of $to
  my $range = sub ($from, $to = $from) {
    my $start = index $in, $from;
    my $end = index($in, $to) + length $to;
    my ($out) = $perlier->format_text($in, range => [$start, $end]);
    return $out;
  };
  my $with = sub ($old, $new) { return $in =~ s/\Q$old\E/$new/r };
  is(
    [
      $range->('y  ='),
      do {
        my $at = index $in, 'return';
        ($perlier->format_text($in, range => [$at, $at]))[0];
      },
      $range->('x=1', 'sub g'),
      $range->("my  \$a=1;\n"),
      $range->('# odd'),
    ],
    [
      $with->('my $y  =  [1,2];', 'my $y = [1, 2];'),
      $with->('return $x+$y ;', 'return $x + $y;'),
      $with->(
        "sub f {\n    my \$x=1;\n    my \$y  =  [1,2];\n      return \$x+\$y ;\n}\nsub g { return   2 }",
        "sub f {\n  my \$x = 1;\n  my \$y = [1, 2];\n  return \$x + \$y;\n}\nsub g {\n  return 2;\n}",
      ),
      $with->('my  $a=1;', 'my $a = 1;'),
      $in,
    ],
    'inside a sub, at a position, over two subs, over a statement, over a comment',
  );
  my $ranges = sub (@pairs) {
    my @ranges = map {
      my ($from, $to) = @$_;
      [index($in, $from), index($in, $to) + length $to];
    } @pairs;
    return ($perlier->format_text($in, range => \@ranges))[0];
  };
  is(
    [
      $ranges->(['my  $a', 'my  $a'], ['my  $z', 'my  $z']),
      $ranges->(['my $y', 'my $y'], ['[1,2]', 'return']),
      $ranges->(['my $y', 'my $y'], ['sub f', 'sub f']),
    ],
    [
      $with->('my  $a=1;', 'my $a = 1;') =~ s/my  \$z=3;/my \$z = 3;/r,
      $with->(
        "my \$y  =  [1,2];\n      return \$x+\$y ;",
        "my \$y = [1, 2];\n    return \$x + \$y;",
      ),
      $with->(
        "sub f {\n    my \$x=1;\n    my \$y  =  [1,2];\n      return \$x+\$y ;\n}",
        "sub f {\n  my \$x = 1;\n  my \$y = [1, 2];\n  return \$x + \$y;\n}",
      ),
    ],
    'several ranges: apart, overlapping, one inside a statement of another',
  );
  my $at = sub ($code, @ranges) {
    return ($perlier->format_text($code, range => \@ranges))[0];
  };
  my $ignored =
    "my \$x=1;\n# perlier-ignore\nsub f {\n  my \$y   =  [1,2];\n}\n";
  my $crlf = "sub f {\r\n  print <<E;\r\nbody\r\nE\r\n  c( 3 );\r\n}\r\n";
  is(
    [
      $at->($ignored, [index($ignored, 'my $y'), index($ignored, 'my $y')]),
      $at->($ignored, [0, length($ignored) - 1]),
      $at->($crlf, [12, 12]),
      $at->("a( 1 );\nb( 2 );\n", [0, 8], [8, 8]),
    ],
    [
      $ignored,
      "my \$x = 1;\n# perlier-ignore\nsub f {\n  my \$y   =  [1,2];\n}\n",
      $crlf,
      "a(1);\nb(2);\n",
    ],
    'perlier-ignore holds in a range, a heredoc keeps its \r\n, ' .
      'a position next to a range touches what it touches alone',
  );

  # The indentation a run starts at stays as written; levels inside it are
  # two spaces
  my $tabbed =
    "sub f {\n\tmy \$y  =  [1,2];\n\tif (\$y) { g( \$y ); h() }\n}\n";
  my $odd = "sub f {\n   if (\$y) { g( \$y ); h() }\n}\n";
  is(
    [$at->($tabbed, [10, 30]), $at->($odd, [12, 12])],
    [
      "sub f {\n\tmy \$y = [1, 2];\n\tif (\$y) {\n\t  g(\$y);\n\t  h();\n\t}\n}\n",
      "sub f {\n   if (\$y) {\n     g(\$y);\n     h();\n   }\n}\n",
    ],
    'tabs before a run stay tabs, spaces stay spaces',
  );

  # 24 columns with tabs of 2, 26 of 4, 30 of 8
  my $narrow = Perlier->new(print_width => 26, verify => 0);
  my $call = "sub f {\n\tg(aaaaaaaa, bbbbbbbb);\n}\n";
  my $in_tabs = sub (@tab) {
    return ($narrow->format_text($call, range => [10, 10], @tab))[0];
  };
  is(
    [
      $in_tabs->(),
      $in_tabs->(tab_width => 4),
      $in_tabs->(tab_width => 8),
      dies { $in_tabs->(tab_width => 0) },
    ],
    [
      $call,
      $call,
      "sub f {\n\tg(\n\t  aaaaaaaa,\n\t  bbbbbbbb,\n\t);\n}\n",
      "tab_width: not a whole number from 1 to 10000\n",
    ],
    'a kept tab counts tab_width columns, 2 by default',
  );

  my $ignored_why =
    "# perlier-ignore\n# why\nsub f {\n  my \$y   =  [1,2];\n}\n";
  my $format = "format STDOUT =\n\@<<<\n\$x\n.\nprint  1;\n";
  is(
    [
      $at->($ignored_why, [24, 25]),
      $at->($ignored_why, [36, 36]),
      $at->($format, [0, 0]),
    ],
    [$ignored_why, $ignored_why, $format],
    'perlier-ignore holds over other comments; a format keeps its newline',
  );
  is(
    ($perlier->format_text(
      "my \$s=\"ä\";\nmy  \$x=1;\n",
      range => [11, 11],
    ))[0],
    "my \$s=\"ä\";\nmy \$x = 1;\n",
    'offsets count characters',
  );

  my $verified = Perlier->new(inc => [File::Spec->rel2abs('t/lib')]);
  my $match = 'say 2+3;';
  my $code =
    "use v5.26;\nuse Perlier::Test::Tight;\nmy  \$v=1;\n" .
    "sub f {\n  my  \$w=1;\n  $match\n}\nmy  \$z=3;\n";
  my $r = $verified->format_source($code, undef, range => [
    index($code, 'sub f'),
    index($code, 'my  $z'),
  ]);
  is(
    [$r->status, $r->output, [$r->kept]],
    [
      'formatted',
      $code =~ s/my  \$w=1;/my \$w = 1;/r,
      [['op tree differs', 6, 6]],
    ],
    'a statement in the range that fails stays as written',
  );

  # The body moves above the line of __END__, which keeps the rest of it;
  # __END__ and what follows it touch no statement
  my $end = "my \$x=1;\nprint(<<EOT,\nbody\nEOT\n  1);  __END__ zz\ndata\n";
  my @at = map { index $end, $_ } 'print', '1);', '__END__', 'zz';
  my $moved = "my \$x=1;\nprint(<<EOT, 1);\nbody\nEOT\n__END__ zz\ndata\n";
  # A body below the line of __END__: a range leaves its statement
  my $late = "print(<<EOT,1); __END__\nbody\nEOT\n";
  is(
    [
      map {
        my ($from, $to, $code) = (@$_, $end);
        my $r = $verified->format_source($code, undef, range => [$from, $to]);
        [$r->status, $r->output, [$r->kept]];
      } (map { [$_, $_] } @at),
        [$at[0], $at[-1]],
        [$at[2], $at[-1]],
        [0, length $end],
        [0, 0, $late],
    ],
    [
      (['formatted', $moved, []]) x 2,
      (['unchanged', $end, []]) x 2,
      ['formatted', $moved, []],
      ['unchanged', $end, []],
      ['formatted', $moved =~ s/x=1/x = 1/r, []],
      ['unchanged', $late, []],
    ],
    'a range never takes __END__ on the line where a statement with a ' .
      'heredoc ends',
  );
};

subtest 'a heredoc begun on the line of __END__' => sub {
  # perl reads the body from the line after __END__, the data from below
  # the body: __END__ moves there, on a line of its own. A statement kept
  # as written keeps it, the data after the body.
  my $verified = Perlier->new;
  my $kept = "print <<EOT, \$x  = \"a\nb\"; __END__ x\nbody\nEOT\ndata\n";
  my @code = (
    "print <<EOT;__END__\nbody\nEOT\n",
    "my \$x=1;\r\nprint(<<EOT,1);  __END__ x\r\nbody\r\nEOT\r\ndata",
    "my \$y=1;\n$kept",
  );
  is(
    [
      map {
        my $r = $verified->format_source($_);
        [$r->status, $r->output, [$r->kept]];
      } @code,
    ],
    [
      ['formatted', "print <<EOT;\nbody\nEOT\n__END__\n", []],
      [
        'formatted',
        "my \$x = 1;\r\nprint(<<EOT, 1);\r\nbody\r\nEOT\r\n__END__ x\r\ndata",
        [],
      ],
      ['formatted', "my \$y = 1;\n$kept", []],
    ],
  );
};

subtest 'Perl examples in POD' => sub {
  my $p = Perlier->new(print_width => 40);
  my $result = sub ($in, %opt) {
    my $r = $p->format_source($in, undef, %opt);
    return [$r->status, $r->output, [$r->kept], [$r->notes]];
  };
  my $in = <<~'IN';
    =head1 SYNOPSIS

        my $obj = Foo->new( name=>'x', size=>2 );


        $obj->run( $undeclared );
        ...

    =over

    =item tab

    	if ($x) { $obj->go( 1 ) }

    =back

    =cut

    1;
    IN
  my $out = <<~'OUT';
    =head1 SYNOPSIS

        my $obj = Foo->new(
          name => 'x',
          size => 2,
        );

        $obj->run($undeclared);
        ...;

    =over

    =item tab

    	if ($x) {
    	  $obj->go(1);
    	}

    =back

    =cut

    1;
    OUT
  is(
    [$result->($in), $result->($out)],
    [['formatted', $out, [], []], ['unchanged', $out, [], []]],
    'verbatim paragraphs in a row are one example, formatted at the ' .
      'width beside its indentation, which stays',
  );

  my $languages = <<~'IN';
    =for highlighter language=json

      { "a":1 }

      [ 1,2 ]

    =for highlighter Perl

      my @x = ( 1,2 );

    =for highlighter line_numbers=1

      my @y = ( 1,2 );

    =for highlighter language=perl line_numbers=1

      make test

    =begin html

      <pre>  my @z = ( 1,2 );</pre>

    =end html

    =for text
      my @z = ( 1,2 );

    =begin text

    =end html

      my @z = ( 1,2 );

    =end text

    =cut
    IN
  is(
    $result->($languages),
    [
      'formatted',
      $languages =~
        s/\@x = \( 1,2 \)/\@x = (1, 2)/r =~
        s/make test/make test;/r,
      [],
      [],
    ],
    '=for highlighter names the language of the examples after it; ' .
      'regions for other formatters stay',
  );

  my $shell =
    "=head1 INSTALL\n\n  perl Makefile.PL\n  make test\n\nOr:\n\n" .
    "  my \$x = {\n\n=cut\n";
  my $not_perl =
    'POD block is not Perl; mark it with =for highlighter language=...';
  is(
    $result->($shell),
    ['unchanged', $shell, [], [[$not_perl, 3, 4], [$not_perl, 8, 8]]],
    'what does not read as Perl stays, with a warning',
  );
  my $elided = "=pod\n\n  f(\$x, ...);\n  g(1,\n    2);\n\n  a => 1,\n\n=cut\n";
  is(
    $result->($elided),
    ['unchanged', $elided, [], []],
    'so does Perl with parts left out, or a list fragment, without one',
  );

  my $after_end = "1;\n__END__\n\n=head1 X\n\n  f( 1 );\n";
  my $data = "1;\n__DATA__\n\n=head1 X\n\n  f( 1 );\n";
  my $read = "print <DATA>;\n__END__\n\n=head1 X\n\n  f( 1 );\n";
  is(
    [map { $result->($_) } $after_end, $data, $read],
    [
      ['formatted', $after_end =~ s/f\( 1 \)/f(1)/r, [], []],
      ['unchanged', $data, [], []],
      ['unchanged', $read, [], []],
    ],
    'after __END__, unless the code reads it as DATA',
  );

  my $crlf =
    "my \$x = 1;\r\n\r\n=pod\r\n\r\n  f( 1 );\r\n  g( 2 );\r\n" .
    "  \r\n  h( 3 );\r\n\r\n=cut\r\n";
  is(
    $result->($crlf),
    [
      'formatted',
      $crlf =~ s/\( (\d) \)/($1)/gr =~ s/  \r\n  h/\r\n  h/r,
      [],
      [],
    ],
    'lines end as they did; a blank line of spaces is empty',
  );

  my $two = "=pod\n\n  f( 1 );\n\nText.\n\n  g( 2 );\n\n=cut\n";
  my $at = index $two, 'g(';
  is(
    $result->($two, range => [$at, $at]),
    ['formatted', $two =~ s/g\( 2 \)/g(2)/r, [], []],
    'a range formats the examples it touches',
  );
  my $doc = <<~'POD';
    Text before f( 1 )

    =head1 NAME

      f( 1 );

    Or:

      perlier --write lib

    =cut

      g( 2 );

    =pod

      h( 3 );
    POD
  my $narrow = Perlier->new(print_width => 40);
  is(
    [
      map {
        my $r = $narrow->format_source($doc, @$_);
        [$r->status, $r->output, [$r->kept], [$r->notes]];
      } ['m.pod'], [undef, pod => 1],
    ],
    [
      ([
        'formatted',
        $doc =~ s/  f\( 1 \)/  f(1)/r =~ s/h\( 3 \)/h(3)/r,
        [],
        [[$not_perl, 9, 9]],
      ]) x 2,
    ],
    'a POD document: only its examples change, as POD parsers read it',
  );
  my $odd =
    "\x{FEFF}=pod\r\n\r\n  f( 1 );\r\n\r\nText.\r\n=cut\r\n\r\n  g( 2 );\r\n\r\n=pod\r\n\r\n  h( 3 );";
  is(
    [
      map { $narrow->format_source(Encode::encode('UTF-8', $odd), @$_)->output }
        ['m.pod'],
        ['m.pm', pod => 1],
    ],
    [
      (Encode::encode(
        'UTF-8',
        $odd =~ s/f\( 1 \)/f(1)/r =~ s/h\( 3 \)/h(3)/r,
      )) x 2,
    ],
    'a POD document ends its POD at any =cut, keeps CRLF, needs no last newline',
  );
  is(
    $narrow->format_source(
      "\n\n=pod\n\n  f( 1 );\n",
      'm.pod',
      pod => 0,
    )->output,
    "=pod\n\n  f(1);\n",
    'pod => 0 reads a .pod file as Perl',
  );
  is(
    (Perlier->new->format_text($doc, pod => 1))[0],
    $doc =~ s/  f\( 1 \)/  f(1)/r =~ s/h\( 3 \)/h(3)/r,
    'format_text reads POD documents too',
  );
};

subtest 'verification of POD examples' => sub {
  my $p = Perlier->new;
  my $differences = sub ($was, $is, %opt) {
    return scalar Perlier::Verify->new(perlier => $p, %opt)->differences(
      $was,
      $is,
      $was,
      $is,
    );
  };
  my $pod = sub ($example, $text = 'Text.') {
    return "=pod\n\n$text\n\n$example\n\n=cut\n";
  };
  is(
    [
      $differences->($pod->('  f( 1 );'), $pod->('  f(1);')),
      $differences->($pod->('  f( 1 );'), $pod->('  f(1);', 'Other.')),
      $differences->($pod->('  f( 1 );'), $pod->('    f(1);')),
      $differences->($pod->('  print OUT ("x");'), $pod->('  print OUT("x");')),
      $differences->(
        "=for highlighter text\n\n" . $pod->('  f( 1 );'),
        "=for highlighter text\n\n" . $pod->('  f(1);'),
      ),
    ],
    [
      undef,
      'pod changed',
      'pod changed',
      'POD example: cannot verify: an example is never compiled',
      'pod changed',
    ],
    'an example may change as proven alone, nothing else in POD',
  );
  my $end = "print 1;\n__END__\n\n=pod\n\n  f( 1 );\n\n=cut\n\ndata\n";
  is(
    [
      $differences->($end, $end =~ s/f\( 1 \)/f(1)/r, full => 1),
      $differences->($end, $end =~ s/data/date/r),
      $differences->("1;\n__END__ a\nb\n", "1;\n__END__ A\nb\n"),
    ],
    [undef, ('data after __END__ changed') x 2],
    'after __END__, as DATA prints it, only POD may change',
  );
  # The data starts below the bodies of heredocs begun on its line
  my $late = "print <<E; __END__\nbody\nE\ndata\n";
  is(
    [
      $differences->($late, "print <<E;\nbody\nE\n__END__\ndata\n"),
      $differences->($late, $late =~ s/data/date/r),
      $differences->($late, $late =~ s/body/bodY/r),
      $differences->($late, "print <<E;\nbody\nE\n__END__\n\ndata\n"),
    ],
    [
      undef,
      'data after __END__ changed',
      'heredoc_content changed',
      'data after __END__ changed',
    ],
    'a heredoc begun on the line of __END__ is no data',
  );
  my $fragment = sub ($was, $is) {
    return $differences->($was, $is, fragment => 1);
  };
  is(
    [
      $fragment->("f( 1 );\n...\n", "f(1);\n...;\n"),
      $fragment->("print STDOUT (\$x);\n", "print STDOUT(\$x);\n"),
      $fragment->("# a\nf(1);\n", "# b\nf(1);\n"),
    ],
    [undef, 'cannot verify: an example is never compiled', 'comment changed'],
    'an example passes by its tokens alone: it is never compiled',
  );
  my $document = sub ($was, $is) {
    return $differences->($was, $is, document => 1);
  };
  my $pod_file = "Intro\n\n=head1 X\n\n  f( 1 );\n\n=cut\n\n  g( 2 );\n";
  is(
    [
      $document->($pod_file, $pod_file =~ s/f\( 1 \)/f(1)/r),
      $document->($pod_file, $pod_file =~ s/g\( 2 \)/g(2)/r),
      $document->($pod_file, $pod_file =~ s/Intro/intro/r),
    ],
    [undef, ('text outside POD changed') x 2],
    'a POD document: only its examples change, not what is no POD',
  );
  is(
    $document->("=pod\r\n\r\nText.\r\n", "=pod\r\n\r\nText.\n"),
    'pod changed',
    'a POD document keeps its line endings',
  );
};

# A grammar that takes __END__ and __DATA__ for words, as one did for
# `__DATA__` followed by a line starting with `=>`
package Perlier::Blind {
  our @ISA = ('Perlier');
  sub parse($self, $text) {
    return $self->SUPER::parse($text =~ s/\b__(END|DATA)__\b/__$1_x/gr);
  }
}

subtest 'data perl reads where the grammar sees code' => sub {
  my $differences = sub ($was, $is, %opt) {
    my $v = Perlier::Verify->new(perlier => Perlier::Blind->new, %opt);
    return scalar $v->differences($was, $is, $was, $is);
  };
  my @data = (
    ["print \"x\\n\";\n__DATA__\n=> 1 + 2;\n", '=> 1 + 2;', '=> 1+2;'],
    ["print 1;\n__END__\n, 1;\n", ', 1;', ',1;'],
    ["print 1;\n__DATA__\n; 1;\n", '; 1;', ';1;'],
    ["print 1;\n__END__\n|| 1 == 2;\n", '1 == 2', '1==2'],
    ["package Foo;\nprint 1;\n__END__\n=> 1 + 2;\n", '1 + 2', '1+2'],
    ["package Foo;\nprint 1;\n__DATA__\n=> 1 + 2;\n", '1 + 2', '1+2'],
    ["print 1;\r\n__DATA__\r\n=> 1 + 2;\r\n", "2;\r\n", "2;\n"],
    ["print 1;\n__END__\n=> __LINE__;\n", '__LINE__', '0'],
  );
  my @changed = map {
    my ($code, $from, $to) = @$_;
    my $is = $code =~ s/\Q$from\E(?!.*\Q$from\E)/$to/sr;
    [$code, $is];
  } @data;
  is(
    [map { [$differences->(@$_), $differences->(@$_, full => 1)] } @changed],
    [map { [('data after __END__ changed') x 2] } @changed],
    'changed data is refused, by the tokens and by the op tree',
  );
  my $line = "my \$l  =  __LINE__;\n__END__\n__LINE__ x\n";
  is(
    [
      (map { $differences->($_->[0], $_->[0], full => 1) } @changed),
      $differences->($line, $line =~ s/  =  / = /r, full => 1),
    ],
    [(undef) x (@changed + 1)],
    'unchanged data passes',
  );
  my $data = "print 1;\n__END__\n=> 1 + 2;\n";
  my @tricky = (
    "UNITCHECK { our \@d = <DATA> }\n",
    "BEGIN { \$main::{'Aa::'} = *Nohash }\npackage Foo;\n",
    "BEGIN { \$, = '-'; \$\\ = '+' }\n",
    "use open qw(:std :encoding(UTF-8));\n",
  );
  is(
    [
      map {
        my $was = "$_$data";
        $differences->($was, $was =~ s/1 \+ 2/1+2/r, full => 1);
      } @tricky,
    ],
    [
      match(qr/reads its DATA while compiled, cannot verify/),
      ('data after __END__ changed') x 3,
    ],
    'also where the code reads DATA, hides a package or sets up STDOUT',
  );
};

subtest 'a byte order mark stays, as in Prettier' => sub {
  my $p = Perlier->new;
  my $bom = "\xEF\xBB\xBF";
  is(
    [
      map { [$_->status, $_->output] }
        $p->format_source("${bom}print  1;\n"),
        $p->format_source("${bom}=pod\n\n  f( 1 );\n\n=cut\n", 'x.pod'),
        $p->format_source(
          "${bom}print  1;\nprint  2;\n",
          undef,
          range => [4, 5],
        ),
    ],
    [
      ['formatted', "${bom}print 1;\n"],
      ['formatted', "${bom}=pod\n\n  f(1);\n\n=cut\n"],
      ['formatted', "${bom}print 1;\nprint  2;\n"],
    ],
    'in code, in a POD document and in a range',
  );
  my $differences = sub ($was, $is, %opt) {
    my $v = Perlier::Verify->new(perlier => $p, %opt);
    my ($text_a, $text_b) = map { Encode::decode('UTF-8', $_) } $was, $is;
    return scalar $v->differences($text_a, $text_b, $was, $is);
  };
  my $code = "print 1;\n";
  my $doc = "=pod\n\nText.\n";
  is(
    [
      $differences->("$bom$code", $code),
      $differences->($code, "$bom$code"),
      $differences->("$bom$code", $code, full => 1),
      $differences->("$bom$doc", $doc, document => 1),
      $differences->("${bom}print  1;\n", "$bom$code", full => 1),
    ],
    [('byte order mark changed') x 4, undef],
    'verification sees it dropped or added',
  );
};

subtest 'compiling that stops early proves nothing' => sub {
  my $p = Perlier->new;
  my $differences = sub ($was, $is) {
    my $v = Perlier::Verify->new(perlier => $p, full => 1);
    return scalar $v->differences($was, $is, $was, $is);
  };
  my $stopped =
    'compiling stopped early (exit in BEGIN?), op tree not compared';
  my @exits = (
    "BEGIN { exit }\n",
    "use Test::More skip_all => 'x';\n",
    "BEGIN { fork and exit }\n",
    "BEGIN { require POSIX; POSIX::_exit(0) }\n",
  );
  my @handles = (
    "BEGIN { open STDOUT, '>', '/dev/null' }\n",
    "BEGIN { close STDOUT }\n",
    "BEGIN { select STDERR }\n",
    "BEGIN { require POSIX; POSIX::close(\$_) for 1 .. 20 }\n",
    "CHECK { exit }\n",
    "BEGIN { close STDIN }\n",
    "my \$l;\nBEGIN { \$l = <STDIN> }\n",
    "BEGIN { umask 0777 }\n",
  );
  my $check = sub ($from, $to) {
    return [
      map { $differences->("${_}print $from;\n", "${_}print $to;\n") }
        @exits,
        @handles,
    ];
  };
  is(
    $check->('1 + 2', '1 - 2'),
    [($stopped) x @exits, ('op tree differs') x @handles],
    'a change is refused where the code exits in BEGIN or uses STDIO',
  );
  is(
    $check->('1 + 2', '1+2'),
    [($stopped) x @exits, (undef) x @handles],
    'where it only uses STDIO, the same op tree still passes',
  );
  my $r = $p->format_source(
    "use Test::More skip_all => 'x';\nmy \$x  =  1;\nprint \$x-1;\n",
  );
  is(
    [$r->status, $r->output, [$r->kept]],
    [
      'formatted',
      "use Test::More skip_all => 'x';\nmy \$x = 1;\nprint \$x-1;\n",
      [[$stopped, 3, 3]],
    ],
    'skip_all: what the tokens prove is formatted, the rest left as written',
  );
};

subtest 'modules from CPAN' => sub {
  my $verified = Perlier->new;
  SKIP: {
    skip 'Syntax::Keyword::Match is not installed', 1
      if !eval { require Syntax::Keyword::Match };
    my $match = 'match ($v : eq) { case (1) { say 1 } default { say 2 } }';
    my $r = $verified->format_source(
      "use v5.26;\nuse Syntax::Keyword::Match;\nmy \$v   =  1;\n$match\n",
    );
    is(
      [$r->status, $r->output, [$r->kept]],
      [
        'formatted',
        "use v5.26;\nuse Syntax::Keyword::Match;\nmy \$v = 1;\n$match\n",
        [['formatted code does not compile', 4, 4]],
      ],
      'a keyword the grammar misreads stays as written',
    );
  }
  SKIP: {
    skip 'Object::Pad is not installed', 1 if !eval { require Object::Pad };
    # `$x-1`: spacing perl reads, so the code is compiled
    my $r = $verified->format_source(
      "use Object::Pad;\nclass P { field \$x :param :reader; method m { \$x-1 } }\n",
    );
    is(
      [$r->status, $r->reason, [$r->kept]],
      ['formatted', undef, []],
      'the address of a class\'s META differs from run to run, not in meaning',
    );
  }
};

done_testing;
