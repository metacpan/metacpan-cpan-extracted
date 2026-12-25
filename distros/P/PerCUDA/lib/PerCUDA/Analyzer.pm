package PerCUDA::Analyzer;
use v5.40;
use Carp ();

# Errors point at the caller of PerCUDA->new (or of a :GPU sub).
our @CARP_NOT = qw(PerCUDA PerCUDA::Kernel PerCUDA::Context);
use Exporter 'import';
use List::Util    qw(max);
use Scalar::Util  qw(refaddr);
use PerCUDA::Data qw(type_code);

# expressions are walked recursively, and a long sum (a + b + c ...) is
# already deeper than perl's recursion warning
no warnings 'recursion';

# Semantic analysis of a kernel AST (PerCUDA::Parser): decides whether each
# argument is an array or a scalar, resolves variables to symbols and infers
# the type of every local. The code generators (PerCUDA::CodeGen::CUDA and
# PerCUDA::CodeGen::Perl) and the engines work from its result.

our @EXPORT_OK =
    qw(walk infer_types index_dim declared_function substitute_constants is_pure assigned_symbols nonneg_int_literal type_max error);

my %RANK         = (i => 0, f => 1, d => 2);
my @TYPE_BY_RANK = qw(i f d);
our @AXES = qw(x y z);

sub new ($class, %args) {
    my $self = bless {
        ast       => $args{ast},
        dim       => $args{dim},
        arguments => $args{arguments},    # [ [ name, type ], ... ]
        real      => ($args{precision} // 'single') eq 'double' ? 'd' : 'f',
        next_id   => 0,
    }, $class;
    Carp::croak("PerCUDA: dim must be 1, 2 or 3") unless defined $self->{dim} && $self->{dim} =~ /\A[123]\z/;
    $self->_analyze_arguments;
    $self->_resolve;
    $self->_infer;
    $self->_analyze_writes;
    return $self;
}

sub ast  ($self) { return $self->{ast} }
sub dim  ($self) { return $self->{dim} }
sub real ($self) { return $self->{real} }
sub axes ($self) { return @AXES[ 0 .. $self->{dim} - 1 ] }

# 'thread_index()' or 'grid_size()': the declaration that gives the
# dimensions (thread_index() when there are both), for messages.
sub index_function ($self) { return $self->{index_function} }

# The names the kernel gives the thread index, one per axis (undef where it
# declares none).
sub thread_names ($self) {
    return [ map { $self->{thread_names}[$_] } 0 .. $self->{dim} - 1 ];
}

# [ { name, type, kind => array|scalar|unused, rank, read, written, covered } ] in declaration order.
# covered: the array is never read and every thread stores into its own
# element ($a->[$i][$j] = ... after my ($i, $j) = thread_index()) unconditionally,
# so when its shape is the grid, every element is overwritten.
sub args ($self) { return $self->{args} }

# True when every store into an array uses the first thread index as its
# first index, so threads in different rows never write the same element.
sub writes_own_rows ($self) { return $self->{writes_own_rows} }

sub new_id ($self) { return $self->{next_id}++ }

sub type_max (@types) {
    return $TYPE_BY_RANK[ max map { $RANK{$_} } @types ];
}

sub error ($msg, $node = undef) {
    my $where = $node && $node->{line} ? " at kernel line $node->{line}" : '';
    Carp::croak("PerCUDA: $msg$where");
}

sub walk ($node, $cb) {
    return unless ref $node;
    if (ref $node eq 'ARRAY') {
        walk($_, $cb) for @$node;
        return;
    }
    $cb->($node) if exists $node->{t};
    for my $key (sort keys %$node) {
        next                     if $key eq 'sym';
        walk($node->{$key}, $cb) if ref $node->{$key};
    }
    return;
}

# Gives each variable and array node of the kernel a key: the argument's name
# for an argument, "name#N" for each my, foreach variable and thread index, so
# that a local named like an argument is not mistaken for it. Returns
# ({ refaddr node => key }, { refaddr my/foreach node => key of the variable }).
sub _variable_keys ($ast) {
    my (%key, %declared);
    my @scopes  = ({});
    my $count   = 0;
    my $declare = sub ($node, $name) {
        my $k = "$name#" . $count++;
        $scopes[-1]{$name} = $k;
        $declared{ refaddr $node } = $k;
        return;
    };
    my $lookup = sub ($name) {
        for my $scope (reverse @scopes) { return $scope->{$name} if $scope->{$name} }
        return $name;
    };
    my $visit;
    my $scoped = sub ($node) {
        push @scopes, {};
        $visit->($node);
        pop @scopes;
        return;
    };
    $visit = sub ($n) {
        return unless ref $n;
        if (ref $n eq 'ARRAY') { $visit->($_) for @$n; return }
        my $t = $n->{t} // '';
        if ($t eq 'var' || $t eq 'elem') {
            $key{ refaddr $n } = $lookup->($n->{name});
            $visit->($n->{idx});
        }
        elsif ($t eq 'my') {
            $visit->($n->{init});
            $declare->($n, $n->{name});
        }
        elsif ($t eq 'index') {
            $declare->($n, $_) for @{ $n->{names} };
        }
        elsif ($t eq 'block') {
            $scoped->($n->{body});
        }
        elsif ($t eq 'if') {
            for my $c (@{ $n->{conds} }) { $visit->($c->[0]); $visit->($c->[1]) }
            $visit->($n->{else});
        }
        elsif ($t eq 'foreach') {
            $visit->($n->{from});
            $visit->($n->{to});
            push @scopes, {};
            $declare->($n, $n->{name});
            $visit->($n->{body});
            pop @scopes;
        }
        elsif ($t eq 'for') {
            push @scopes, {};
            $visit->($_) for @$n{qw(init cond step body)};
            pop @scopes;
        }
        else {
            $visit->($_) for map { $n->{$_} } sort keys %$n;
        }
        return;
    };
    $visit->($ast);
    return (\%key, \%declared);
}

# Default types of arguments given without one: int for a scalar used where
# CUDA needs an integer (an index, an operand of % or a bit operation, an
# argument of random(), the bound of a loop over an int, a size), otherwise
# $real (float or double, from precision). %$int_names are int as well.
#
# The scalars are told apart by symbol, not by name: a
# my variable that has the name of an argument does not change its type.
sub infer_types ($ast, $names, $real, $int_names = {}) {
    my ($key, $declared) = _variable_keys($ast);
    my $key_of = sub ($e) { return $key->{ refaddr $e } // $e->{name} };
    my %int    = %$int_names;
    my $through;
    $through = sub ($e) {    # through + - * % and bit operations only
        return unless $e;
        my $t = $e->{t};
        if    ($t eq 'var')                                          { $int{ $key_of->($e) } = 1 }
        elsif ($t eq 'bin' && $e->{op} =~ /\A(?:[-+*%&|^]|<<|>>)\z/) { $through->($e->{l}); $through->($e->{r}) }
        elsif ($t eq 'un' && $e->{op} =~ /\A[-~]\z/)                 { $through->($e->{e}) }
        elsif ($t eq 'cond')                                         { $through->($e->{a}); $through->($e->{b}) }
        return;
    };
    my $mark = sub ($e) {    # not an expression with a float literal
        return unless $e;
        my $float = 0;
        walk($e, sub ($n) { $float = 1 if $n->{t} eq 'num' && $n->{float} });
        $through->($e) unless $float;
        return;
    };
    walk(
        $ast,
        sub ($n) {
            my $t = $n->{t};
            if    ($t eq 'elem')                                          { $mark->($_) for @{ $n->{idx} } }
            elsif ($t eq 'bin' && $n->{op} =~ /\A(?:[%&|^]|<<|>>)\z/)     { $mark->($n->{l}); $mark->($n->{r}) }
            elsif ($t eq 'un' && $n->{op} eq '~')                         { $mark->($n->{e}) }
            elsif ($t eq 'assign' && $n->{op} =~ /\A(?:[%&|^]|<<|>>)=\z/) { $mark->($n->{rhs}) }
            elsif ($t eq 'call' && $n->{name} eq 'random')                { $mark->($_) for @{ $n->{args} } }
            elsif ($t eq 'foreach')                                       { $mark->($n->{from}); $mark->($n->{to}) }
            elsif ($t eq 'for' && $n->{init} && $n->{init}{t} eq 'my' && $n->{cond} && $n->{cond}{t} eq 'bin') {

                # for (my $i = <int>; $i < BOUND; ...): BOUND is an int
                my ($init, $cond) = ($n->{init}{init}, $n->{cond});
                my $i = $declared->{ refaddr $n->{init} };
                return unless $init && $init->{t} eq 'num' && !$init->{float};
                for ([ $cond->{l}, $cond->{r} ], [ $cond->{r}, $cond->{l} ]) {
                    $mark->($_->[1]) if $_->[0]{t} eq 'var' && $key_of->($_->[0]) eq $i;
                }
            }
        }
    );

    # A local that must be an int passes it on to what is assigned to it
    # (my $row = $i * $w; ... $a->[$row]: $w is an int).
    my %assigned;
    walk(
        $ast,
        sub ($n) {
            push @{ $assigned{ $declared->{ refaddr $n } } }, $n->{init} if $n->{t} eq 'my' && $n->{init};
            push @{ $assigned{ $key_of->($n->{lhs}) } }, $n->{rhs}
                if $n->{t} eq 'assign' && $n->{lhs}{t} eq 'var' && $n->{op} =~ /\A(?:[-+*]?=)\z/;
        }
    );
    my %passed;
    while (my @new = grep { $int{$_} && !$passed{$_} && $assigned{$_} } keys %int) {
        for my $name (@new) {
            $passed{$name} = 1;
            $mark->($_) for @{ $assigned{$name} };
        }
    }

    my %array;
    walk($ast, sub ($n) { $array{ $key_of->($n) } = 1 if $n->{t} eq 'elem' });
    return { map { $_ => (!$array{$_} && $int{$_} ? 'i' : $real) } @$names };
}

# Number of grid axes the kernel declares with my (...) = thread_index()
# or my (...) = grid_size() (undef without either). Each may appear once,
# among the top-level statements, and both must give the same number.
sub index_dim ($ast) {
    my %top = map { refaddr $_ => 1 } grep { $_->{t} eq 'index' } @{ $ast->{body} };
    my %found;
    walk(
        $ast,
        sub ($n) {
            return unless $n->{t} eq 'index';
            error("my (...) = $n->{func} must be a top-level statement of the kernel", $n) unless $top{ refaddr $n };
            error("$n->{func} is called twice", $n) if $found{ $n->{what} };
            $found{ $n->{what} } = $n;
        }
    );
    my ($thread, $grid) = @found{qw(thread grid)};
    error("thread_index() gives " . @{ $thread->{names} } . " value(s) but grid_size() gives " . @{ $grid->{names} },
        $grid)
        if $thread && $grid && @{ $thread->{names} } != @{ $grid->{names} };
    my $decl = $thread // $grid;
    return $decl ? scalar @{ $decl->{names} } : undef;
}

# The function whose declaration gives the dimensions, as index_dim finds
# it: 'thread_index()', else 'grid_size()', else undef.
sub declared_function ($ast) {
    my %func = map { $_->{what} => $_->{func} } grep { $_->{t} eq 'index' } @{ $ast->{body} };
    return $func{thread} // $func{grid};
}

# Replaces each $NAME of %$constants in the kernel with its value, an int
# literal when the value is an integer in 32-bit range, otherwise a float
# one: a constant is a number of the Perl side, so 3000000000 stays that
# number (a 32-bit pattern such as 0x9e3779b9 must be given as the negative
# int it stands for). Integer powers of literals are folded (fold_powers).
sub substitute_constants ($ast, $constants, $barewords = {}) {
    my (%literal, %named);    # %named: also replaces $NAME (constant => { ... })
    for my $name (sort(keys %$constants), sort(keys %$barewords)) {
        next if $literal{$name};
        $named{$name} = 1 if exists $constants->{$name};
        my $value = exists $constants->{$name} ? $constants->{$name} : $barewords->{$name};
        error("constant name '$name' is invalid") unless $name =~ /\A[A-Za-z_]\w*\z/;
        error("constant '$name' must be a finite number")
            unless defined $value
            && !ref $value
            && $value =~ /\A\s*[-+]?(?:\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+(?:[eE][-+]?\d+)?)\s*\z/
            && abs($value) < 9**9**9;
        my $is_int = $value =~ /\A\s*[-+]?\d+\s*\z/;
        my $int    = $is_int && $value > -2**31 && $value < 2**31;    # -2**31 has no positive literal
        if ($is_int && $value == -2**31) {    # -2147483648 as the parser reads it: - of the wrapped 2147483648
            $literal{$name} = { t => 'un', op => '-', e => { t => 'num', value => -2**31, float => 0 } };
            next;
        }
        my $num = { t => 'num', value => abs($value + 0), float => $int ? 0 : 1 };
        $literal{$name} = $value < 0 ? { t => 'un', op => '-', e => $num } : $num;
    }
    walk(
        $ast,
        sub ($n) {
            error("constant \$$n->{name} cannot be declared", $n)
                if ($n->{t} eq 'my' || $n->{t} eq 'foreach') && $named{ $n->{name} };
            if ($n->{t} eq 'index') {
                $named{$_} && error("constant \$$_ cannot be declared", $n) for @{ $n->{names} };
            }
            my $target = $n->{t} eq 'assign' ? $n->{lhs} : ($n->{t} eq 'pre' || $n->{t} eq 'post') ? $n->{e} : undef;
            error("constant \$$target->{name} cannot be assigned", $n)
                if $target && $target->{t} eq 'var' && $named{ $target->{name} };
            error("constant \$$n->{name} cannot be indexed", $n) if $n->{t} eq 'elem' && $named{ $n->{name} };
        }
    );
    walk(
        $ast,
        sub ($n) {
            error("unknown name '$n->{name}' (not a function or a constant)", $n)
                if $n->{t} eq 'const' && !$literal{ $n->{name} };
            return unless $n->{t} eq 'const' || ($n->{t} eq 'var' && $named{ $n->{name} });
            my $literal = $literal{ $n->{name} } or return;
            %$n = (%$literal, $literal->{e} ? (e => { %{ $literal->{e} } }) : (), line => $n->{line});
        }
    );
    fold_powers($ast);
    return;
}

# The value of an integer literal, -N included (nothing for anything else;
# call it in scalar context).
sub _int_literal_value ($e) {
    return $e->{value} if $e->{t} eq 'num' && !$e->{float};
    return -$e->{e}{value} if $e->{t} eq 'un' && $e->{op} eq '-' && $e->{e}{t} eq 'num' && !$e->{e}{float};
    return;
}

# Replaces LITERAL ** NONNEGATIVE-LITERAL (both ints) by the literal of its
# exact value, read as the parser reads integer literals: up to 2**32 - 1 an
# int (2 ** 31 wraps to -2147483648 like the literal 2147483648, so it works
# as a bit mask), beyond that a float literal instead of the parser's error
# (2 ** 32 is 4294967296, not the 0 that int arithmetic would wrap to, and
# 10 ** 10 and 1.0 / 2 ** 32 are what they look like); powers of variables
# still wrap like any int arithmetic.
sub fold_powers ($node) {
    return unless ref $node;
    if (ref $node eq 'ARRAY') {
        fold_powers($_) for @$node;
        return;
    }
    for my $key (sort keys %$node) {
        fold_powers($node->{$key}) if ref $node->{$key};
    }
    return unless ($node->{t} // '') eq 'bin' && $node->{op} eq '**';
    my $base  = _int_literal_value($node->{l});
    my $power = _int_literal_value($node->{r});
    return unless defined $base && defined $power && $power >= 0 && $power <= 4096;
    my $value = $base**$power;
    return if abs($value) >= 9**9**9;
    my $line = $node->{line};
    my %new;

    if ($value >= 2**31 && $value < 2**32 || $value == -2**31) {

        # as the parser reads the same literal (Parser::_int_literal): 2 ** 31
        # is the int 2147483648 wraps to, like the literal 2147483648
        %new = (t => 'num', value => $value == -2**31 ? $value : $value - 2**32, float => 0);
    }
    else {
        my $num = { t => 'num', value => abs($value), float => $value > -2**31 && $value < 2**31 ? 0 : 1 };
        %new = $value < 0 ? (t => 'un', op => '-', e => $num) : %$num;
    }
    %$node = %new;
    $node->{line} = $line if defined $line;
    return;
}

# Names of the barewords (constants) used in a kernel.
sub constant_names ($ast) {
    my %name;
    walk($ast, sub ($n) { $name{ $n->{name} } = 1 if $n->{t} eq 'const' });
    my @names = sort keys %name;
    return @names;
}

sub is_pure ($e) {
    my $pure = 1;
    walk($e, sub ($n) { $pure = 0 if $n->{t} eq 'assign' || $n->{t} eq 'pre' || $n->{t} eq 'post' });
    return $pure;
}

# Symbols assigned anywhere inside $node (by =, op=, ++ or --).
sub assigned_symbols ($node) {
    my %sym;
    walk(
        $node,
        sub ($n) {
            my $target = $n->{t} eq 'assign' ? $n->{lhs} : ($n->{t} eq 'pre' || $n->{t} eq 'post') ? $n->{e} : undef;
            $sym{ refaddr $target->{sym} } = 1 if $target && $target->{t} eq 'var';
        }
    );
    return \%sym;
}

# ---- argument kinds (array or scalar) are decided by how the kernel uses them ----

sub _analyze_arguments ($self) {
    my (%rank, %scalar, %written, %read);
    my %plain_store;    # elem nodes that are only stored into ($a->[$i] = ...)
    walk(
        $self->{ast},
        sub ($n) {
            my $target = $n->{t} eq 'assign' ? $n->{lhs} : ($n->{t} eq 'pre' || $n->{t} eq 'post') ? $n->{e} : undef;
            if ($target && $target->{t} eq 'elem') {
                $written{ $target->{name} } = 1;
                $plain_store{ refaddr $target } = 1 if $n->{t} eq 'assign' && $n->{op} eq '=';
            }
            if ($n->{t} eq 'elem') {
                my $r = scalar @{ $n->{idx} };
                error("array \$$n->{name} is used with $rank{$n->{name}} and $r subscripts", $n)
                    if $rank{ $n->{name} } && $rank{ $n->{name} } != $r;
                $rank{ $n->{name} } = $r;
                $read{ $n->{name} } = 1 unless $plain_store{ refaddr $n };
            }
            elsif ($n->{t} eq 'var') {
                $scalar{ $n->{name} } = 1;
            }
        }
    );

    my %seen;
    my @args;
    for my $pair (@{ $self->{arguments} }) {
        my ($name, $type_name) = @$pair;
        error("argument name '$name' is invalid") unless defined $name && $name =~ /\A[A-Za-z_]\w*\z/;
        error("argument '$name' is declared twice") if $seen{$name}++;
        my $type = type_code($type_name)
            // error("argument '$name' has unknown type '" . ($type_name // '') . "' (use int, float or double)");
        push @args,
            {
            name    => $name,
            type    => $type,
            kind    => $rank{$name} ? 'array' : $scalar{$name} ? 'scalar' : 'unused',
            rank    => $rank{$name} // 0,
            read    => $read{$name}    ? 1 : 0,
            written => $written{$name} ? 1 : 0,
            };
    }
    for my $name (sort keys %rank) {
        error("array \$$name is not an argument (kernels cannot declare arrays)") unless $seen{$name};
    }
    $self->{args} = \@args;
    return;
}

# ---- scope resolution ----

sub _new_symbol ($self, %args) { return { type => 'i', %args } }

sub _resolve ($self) {
    my %global;
    $self->{thread_syms}  = [];
    $self->{thread_names} = [];
    for my $arg (@{ $self->{args} }) {
        next if $arg->{kind} eq 'unused';
        $global{ $arg->{name} } = $self->_new_symbol(
            name  => $arg->{name},
            cname => "v_$arg->{name}",
            type  => $arg->{type},
            fixed => 1,
            array => $arg->{kind} eq 'array' ? $arg : undef,
        );
    }
    $self->{scopes} = [ \%global ];
    $self->{loops}  = [];
    $self->_resolve_block($self->{ast});
    delete @{$self}{qw(scopes loops)};

    # a name used only for locals of the same name (my $n) leaves the
    # argument unused
    my %used;
    walk($self->{ast}, sub ($n) { $used{ refaddr $n->{sym} } = 1 if $n->{t} eq 'var' });
    for my $arg (@{ $self->{args} }) {
        $arg->{kind} = 'unused' if $arg->{kind} eq 'scalar' && !$used{ refaddr $global{ $arg->{name} } };
    }
    $self->_check_sequencing;
    return;
}

# The GPU evaluates the operands of an operator, and the arguments of a
# function, in no defined order (C++ leaves it undefined when one of them
# changes a variable that another uses, and NVRTC exploits that), so a kernel
# must not change a variable (or an array) in one operand and use it in
# another: $x + $x++ is rejected rather than computed differently. && || and
# the condition of ?: come first, as in perl; an assignment may use its own
# target on its right side ($x = $x + 1), and a plain one may even change it
# there ($o->[$i] = $o->[0] = 1): C++17 completes the right side of = before
# the store, as perl does.
sub _check_sequencing ($self) {
    walk(
        $self->{ast},
        sub ($n) {
            my @full =
                  $n->{t} eq 'expr'    ? $n->{e}
                : $n->{t} eq 'my'      ? grep { defined } $n->{init}
                : $n->{t} eq 'if'      ? map  { $_->[0] } @{ $n->{conds} }
                : $n->{t} eq 'while'   ? $n->{cond}
                : $n->{t} eq 'for'     ? grep { defined } @$n{qw(cond step)}
                : $n->{t} eq 'foreach' ? { t => 'call', args => [ @$n{qw(from to)} ] }
                :                        ();
            _effects($_) for @full;
        }
    );
    return;
}

# The variables and arrays (by symbol) that $e changes and uses:
# [ { refaddr => node }, { refaddr => node } ].
sub _effects ($e) {
    my $t = $e->{t};
    if ($t eq 'var') {
        return [ {}, { refaddr $e->{sym} => $e } ];
    }
    if ($t eq 'elem') {
        my $eff = _unsequenced(@{ $e->{idx} });
        $eff->[1]{ refaddr $e->{sym} } //= $e;
        return $eff;
    }
    if ($t eq 'bin') {
        return _unsequenced($e->{l}, $e->{r}) unless $e->{op} eq '&&' || $e->{op} eq '||';
        return _union(map { _effects($_) } $e->{l}, $e->{r});
    }
    if ($t eq 'un') {
        return _effects($e->{e});
    }
    if ($t eq 'cond') {
        return _union(map { _effects($_) } @$e{qw(c a b)});
    }
    if ($t eq 'call') {
        return _unsequenced(@{ $e->{args} });
    }
    if ($t eq 'pre' || $t eq 'post' || $t eq 'assign') {
        my $target = $t eq 'assign'         ? $e->{lhs}           : $e->{e};
        my @parts  = $target->{t} eq 'elem' ? @{ $target->{idx} } : ();
        push @parts, $e->{rhs} if $t eq 'assign';
        my $eff = _unsequenced(@parts);
        my $key = refaddr $target->{sym};
        _conflict($eff->[0]{$key}) if $eff->[0]{$key} && $e->{op} ne '=';
        $eff->[0]{$key} = $target;
        $eff->[1]{$key} //= $target;
        return $eff;
    }
    return [ {}, {} ];
}

# Effects of operands evaluated in no defined order.
sub _unsequenced (@operands) {
    my @effects = map { _effects($_) } @operands;
    for my $i (0 .. $#effects) {
        for my $j (grep { $_ != $i } 0 .. $#effects) {
            for my $key (keys %{ $effects[$i][0] }) {
                _conflict($effects[$i][0]{$key}) if $effects[$j][0]{$key} || $effects[$j][1]{$key};
            }
        }
    }
    return _union(@effects);
}

sub _union (@effects) {
    my @sum = ({}, {});
    for my $eff (@effects) {
        for my $k (0, 1) { $sum[$k]{$_} //= $eff->[$k]{$_} for keys %{ $eff->[$k] } }
    }
    return \@sum;
}

sub _conflict ($node) {
    error(
        "\$$node->{name} is changed and used again in the same expression, in an order the GPU leaves undefined;"
            . ' split it into statements',
        $node
    );
}

sub _lookup ($self, $name, $node) {
    for my $scope (reverse @{ $self->{scopes} }) {
        return $scope->{$name} if $scope->{$name};
    }
    my $hint =
          $name =~ /\A[xyz]\z/      ? "; the thread index comes from my (\$x, ...) = thread_index()"
        : $name =~ /\Asize_[xyz]\z/ ? "; the grid size comes from my (\$size_x, ...) = grid_size()"
        :                             '';
    error("variable \$$name is not declared (declare it with my$hint)", $node);
}

sub _declare ($self, $node) {
    my $old = $self->{scopes}[-1]{ $node->{name} };
    error("\$$node->{name} is already declared by thread_index() or grid_size()", $node) if $old && $old->{index};
    my $id  = $self->new_id;
    my $sym = $self->_new_symbol(name => $node->{name}, cname => "l${id}_$node->{name}");
    $self->{scopes}[-1]{ $node->{name} } = $sym;
    $node->{sym} = $sym;
    return $sym;
}

sub _resolve_block ($self, $block, $bare = 0) {
    push @{ $self->{scopes} }, {};
    push @{ $self->{loops} }, 'bare' if $bare;
    $self->_resolve_stmt($_) for @{ $block->{body} };
    pop @{ $self->{loops} } if $bare;
    pop @{ $self->{scopes} };
    return;
}

sub _resolve_stmt ($self, $s) {
    my $t = $s->{t};
    if ($t eq 'my') {
        $self->_resolve_expr($s->{init}) if $s->{init};
        $self->_declare($s);
    }
    elsif ($t eq 'expr') {
        $self->_resolve_expr($s->{e});
    }
    elsif ($t eq 'index') {    # my ($x, $y) = thread_index(); (see index_dim)
        my @names = @{ $s->{names} };
        error("my (...) = $s->{func} gives " . @names . " value(s) but the grid has $self->{dim} dimension(s)", $s)
            if @names != $self->{dim};
        $self->{index_function} = $s->{func} if $s->{what} eq 'thread' || !$self->{index_function};
        for my $axis (0 .. $#names) {
            my $name = $names[$axis];
            error("\$$name has the name of an argument", $s) if $self->{scopes}[0]{$name};
            error("\$$name is already declared",         $s) if $self->{scopes}[-1]{$name};
            my $cname = $s->{what} eq 'thread' ? "percuda_$AXES[$axis]" : "percuda_size_$AXES[$axis]";
            my $sym   = $self->_new_symbol(name => $name, cname => $cname, fixed => 1, index => 1);
            $self->{scopes}[-1]{$name} = $sym;
            next unless $s->{what} eq 'thread';
            $self->{thread_syms}[$axis]  = $sym;
            $self->{thread_names}[$axis] = $name;
        }
    }
    elsif ($t eq 'block') {
        $self->_resolve_block($s, 1);
    }
    elsif ($t eq 'if') {
        for my $c (@{ $s->{conds} }) {
            $self->_resolve_expr($c->[0]);
            $self->_resolve_block($c->[1]);
        }
        $self->_resolve_block($s->{else}) if $s->{else};
    }
    elsif ($t eq 'while') {
        $self->_resolve_expr($s->{cond});
        $self->_resolve_loop_body($s->{body});
    }
    elsif ($t eq 'for') {
        push @{ $self->{scopes} }, {};
        $self->_resolve_stmt($s->{init}) if $s->{init};
        $self->_resolve_expr($s->{cond}) if $s->{cond};
        $self->_resolve_expr($s->{step}) if $s->{step};
        $self->_resolve_loop_body($s->{body});
        pop @{ $self->{scopes} };
    }
    elsif ($t eq 'foreach') {
        $self->_resolve_expr($s->{from});
        $self->_resolve_expr($s->{to});
        push @{ $self->{scopes} }, {};
        $self->_declare($s);
        $self->_resolve_loop_body($s->{body});
        pop @{ $self->{scopes} };
    }
    elsif ($t eq 'last' || $t eq 'next') {
        my $loop = $self->{loops}[-1];
        error("'$t' outside of a loop is not supported",   $s) unless $loop;
        error("'$t' inside a bare block is not supported", $s) if $loop eq 'bare';
    }
    elsif ($t ne 'return') {    # return ends the current thread
        error("unsupported statement '$t'", $s);
    }
    return;
}

sub _resolve_loop_body ($self, $body) {
    push @{ $self->{loops} }, 'loop';
    $self->_resolve_block($body);
    pop @{ $self->{loops} };
    return;
}

sub _resolve_expr ($self, $e) {
    my $t = $e->{t};
    if ($t eq 'var') {
        my $sym = $self->_lookup($e->{name}, $e);
        error("array \$$e->{name} must be used with subscripts", $e) if $sym->{array};
        $e->{sym} = $sym;
    }
    elsif ($t eq 'elem') {
        my $sym = $self->_lookup($e->{name}, $e);
        error("\$$e->{name} is not an array argument", $e) unless $sym->{array};
        $e->{sym} = $sym;
        $self->_resolve_expr($_) for @{ $e->{idx} };
    }
    elsif ($t eq 'bin') {
        $self->_resolve_expr($e->{l});
        $self->_resolve_expr($e->{r});
    }
    elsif ($t eq 'un' || $t eq 'pre' || $t eq 'post') {
        $self->_resolve_expr($e->{e});
    }
    elsif ($t eq 'assign') {
        $self->_resolve_expr($e->{rhs});
        $self->_resolve_expr($e->{lhs});
    }
    elsif ($t eq 'cond') {
        $self->_resolve_expr($e->{$_}) for qw(c a b);
    }
    elsif ($t eq 'call') {
        $self->_resolve_expr($_) for @{ $e->{args} };
    }
    elsif ($t eq 'const') {
        error("unknown name '$e->{name}' (not a function or a constant)", $e);
    }
    elsif ($t ne 'num') {
        error("unsupported expression '$t'");
    }
    return;
}

# ---- type inference: a local is int unless a float/double value is ever assigned to it ----

sub _infer ($self) {
    my @assigns;
    walk(
        $self->{ast},
        sub ($n) {
            if ($n->{t} eq 'my' && $n->{init}) {
                push @assigns, [ $n->{sym}, $n->{init} ];
            }
            elsif ($n->{t} eq 'assign' && $n->{lhs}{t} eq 'var') {
                my $op = $n->{op} =~ s/=\z//r;
                my $rhs =
                      $op eq '' || $op eq '&&' || $op eq '||'
                    ? $n->{rhs}
                    : { t => 'bin', op => $op, l => $n->{lhs}, r => $n->{rhs} };
                push @assigns, [ $n->{lhs}{sym}, $rhs ];
            }
        }
    );
    my $changed = 1;
    while ($changed) {
        $changed = 0;
        for my $a (@assigns) {
            my ($sym, $rhs) = @$a;
            next if $sym->{fixed};
            my $type = type_max($sym->{type}, $self->type_of($rhs));
            if ($type ne $sym->{type}) {
                $sym->{type} = $type;
                $changed = 1;
            }
        }
    }
    return;
}

sub type_of ($self, $e) {
    my $t = $e->{t};
    return $e->{float} ? $self->{real} : 'i'                          if $t eq 'num';
    return $e->{sym}{type}                                            if $t eq 'var' || $t eq 'elem';
    return $self->type_of($e->{lhs})                                  if $t eq 'assign';
    return $self->type_of($e->{e})                                    if $t eq 'pre' || $t eq 'post';
    return type_max($self->type_of($e->{a}), $self->type_of($e->{b})) if $t eq 'cond';
    if ($t eq 'un') {
        return $e->{op} eq '-' ? $self->type_of($e->{e}) : 'i';
    }
    if ($t eq 'call') {
        my @args = map { $self->type_of($_) } @{ $e->{args} };
        return $args[0]      if $e->{name} eq 'abs';
        return 'i'           if $e->{name} eq 'int';
        return $self->{real} if $e->{name} eq 'random';
        return type_max($self->{real}, @args);    # sqrt, exp, log, sin, cos, floor, ceil, atan2
    }
    if ($t eq 'bin') {
        my ($l, $r) = ($self->type_of($e->{l}), $self->type_of($e->{r}));
        my $op = $e->{op};
        return type_max($l, $r) if $op eq '+' || $op eq '-' || $op eq '*';
        return type_max($self->{real}, $l, $r) if $op eq '/';
        if ($op eq '**') {
            return $l if nonneg_int_literal($e->{r});
            return type_max($self->{real}, $l) if $r eq 'i';    # repeated multiplication
            return type_max($self->{real}, $l, $r);    # pow
        }
        return type_max($l, $r) if $op eq '||' || $op eq '&&';
        return 'i';
    }
    error("cannot infer type of '$t'");
}

sub nonneg_int_literal ($e) { return $e->{t} eq 'num' && !$e->{float} && $e->{value} >= 0 }

# ---- which elements the kernel writes (for skipping uploads and splitting work) ----

sub _analyze_writes ($self) {
    my @thread = @{ $self->{thread_syms} };
    my $moved  = assigned_symbols($self->{ast});
    my $fixed  = !grep { $moved->{ refaddr $_ } } @thread;    # the thread index variables are never assigned

    my $is_thread_var = sub ($e, $axis) { $e->{t} eq 'var' && $thread[$axis] && $e->{sym} == $thread[$axis] };

    my $own_rows = $fixed;
    walk(
        $self->{ast},
        sub ($n) {
            my $target = $n->{t} eq 'assign' ? $n->{lhs} : ($n->{t} eq 'pre' || $n->{t} eq 'post') ? $n->{e} : undef;
            $own_rows = 0 if $target && $target->{t} eq 'elem' && !$is_thread_var->($target->{idx}[0], 0);
        }
    );

    # An array that is written must also be read only through the thread's own
    # row: reading a row that another thread writes depends on the order of the
    # threads, which processes do not keep.
    my %stored;
    walk(
        $self->{ast},
        sub ($n) {
            my $target = $n->{t} eq 'assign' ? $n->{lhs} : ($n->{t} eq 'pre' || $n->{t} eq 'post') ? $n->{e} : undef;
            $stored{ $target->{name} } = 1 if $target && $target->{t} eq 'elem';
        }
    );
    walk(
        $self->{ast},
        sub ($n) {
            $own_rows = 0 if $n->{t} eq 'elem' && $stored{ $n->{name} } && !$is_thread_var->($n->{idx}[0], 0);
        }
    );
    $self->{writes_own_rows} = $own_rows ? 1 : 0;

    # Top-level stores reached by every thread: no return before them.
    my %covered;
    for my $stmt (@{ $self->{ast}{body} }) {
        my $returns = 0;
        walk($stmt, sub ($n) { $returns = 1 if $n->{t} eq 'return' });
        last if $returns;
        next unless $fixed && $stmt->{t} eq 'expr' && $stmt->{e}{t} eq 'assign' && $stmt->{e}{op} eq '=';
        my $lhs = $stmt->{e}{lhs};
        next unless $lhs->{t} eq 'elem' && @{ $lhs->{idx} } == $self->{dim};
        next if grep { !$is_thread_var->($lhs->{idx}[$_], $_) } 0 .. $self->{dim} - 1;
        $covered{ $lhs->{name} } = 1;
    }
    $_->{covered} = $covered{ $_->{name} } && !$_->{read} ? 1 : 0 for @{ $self->{args} };

    # thread_axes: [ [ position in the array's indices, thread axis ], ... ]
    # (a position may come with several axes: $o->[$i][$j] and $o->[$j][$i])
    # for an array that every thread stores into at its own thread index
    # (unconditionally, as for covered, but the array may also be read): the
    # array needs at least as many elements as the grid along those positions.
    my %axes;
    for my $stmt (@{ $self->{ast}{body} }) {
        my $returns = 0;
        walk($stmt, sub ($n) { $returns = 1 if $n->{t} eq 'return' });
        last if $returns;
        next unless $fixed && $stmt->{t} eq 'expr' && $stmt->{e}{t} eq 'assign';
        my $lhs = $stmt->{e}{lhs};
        next unless $lhs->{t} eq 'elem';
        for my $k (0 .. $#{ $lhs->{idx} }) {
            my ($axis) = grep { $is_thread_var->($lhs->{idx}[$k], $_) } 0 .. $self->{dim} - 1;
            $axes{ $lhs->{name} }{"$k $axis"} = [ $k, $axis ] if defined $axis;
        }
    }
    for my $arg (@{ $self->{args} }) {
        my $at = $axes{ $arg->{name} } // {};
        $arg->{thread_axes} = [ map { $at->{$_} } sort keys %$at ];
    }
    return;
}

# ---- kernel ABI shared by the C generator and the GPU engine ----
#
# Arrays are device pointers; scalars, the grid size and the inner dimensions
# of each array are passed by value:
#
#   percuda_kernel(<arrays and scalars in declaration order>,
#                  size_x [, size_y [, size_z]],
#                  offset_x [, offset_y] (all axes but the last),
#                  <inner dims of each array>)

#
# With $check (check => 1), the outermost dimension of each array follows
# too, and an int *percuda_err buffer comes last.

sub kernel_params ($self, $check = 0) {
    my @params;
    for my $i (0 .. $#{ $self->{args} }) {
        my $arg = $self->{args}[$i];
        next if $arg->{kind} eq 'unused';
        push @params, { kind => $arg->{kind}, arg => $i, type => $arg->{type}, name => $arg->{name} };
    }
    for my $d (0 .. $self->{dim} - 1) {
        push @params, { kind => 'size', axis => $d, type => 'i', name => "size_$AXES[$d]" };
    }

    # Block offsets of the axes on CUDA's y and z (all but the last Perl axis):
    # gridDim.y and gridDim.z are limited to 65535, so Engine::GPU may launch
    # a large grid in several chunks.
    for my $d (0 .. $self->{dim} - 2) {
        push @params, { kind => 'offset', axis => $d, type => 'i', name => "offset_$AXES[$d]" };
    }
    for my $i (0 .. $#{ $self->{args} }) {
        my $arg = $self->{args}[$i];
        next unless $arg->{kind} eq 'array';
        push @params, { kind => 'dim', arg => $i, axis => $_, type => 'i', name => "d_$arg->{name}_$_" }
            for ($check ? 0 : 1) .. $arg->{rank} - 1;
    }
    push @params, { kind => 'error', name => 'percuda_err' } if $check;
    return \@params;
}

1;
