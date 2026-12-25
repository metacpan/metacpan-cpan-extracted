package PerCUDA::CodeGen::Perl;
use v5.40;
use Scalar::Util      qw(refaddr);
use PerCUDA::Analyzer qw(is_pure assigned_symbols walk error);

# expressions are walked recursively, and a long sum (a + b + c ...) is
# already deeper than perl's recursion warning
no warnings 'recursion';

# Emits the kernel as a Perl function for the perl engine. It loops over every
# thread index (Fig. 3(b) of the paper) and follows the GPU semantics where
# Perl differs: single precision values are rounded after every operation,
# integers wrap around at 32 bits, division by zero gives inf/nan, comparisons
# yield 0/1, bit operations work on 32-bit signed integers, and conversions
# truncate or round like C casts.

my %BITOP = ('&' => 'band', '|' => 'bor', '^' => 'bxor', '<<' => 'shl', '>>' => 'shr');
my %CMP   = map { $_ => 1 } qw(== != < > <= >=);

# mode: 'compat' (default) follows the GPU semantics, with Perl's own exp,
# log, sin, cos, atan2 and pow; 'exact' also takes those from PerCUDA::Math,
# as the GPU does in that mode; 'fast' skips single precision rounding and
# 32-bit integer wrapping, which cost the most.
sub new ($class, $analyzer, %opt) {
    my $mode = $opt{mode} // 'compat';
    return bless { an => $analyzer, exact => $mode ne 'fast', portable => $mode eq 'exact', check => $opt{check} },
        $class;
}

sub generate ($self) {
    my $an     = $self->{an};
    my @axes   = $an->axes;
    my @params = map {
        $_->{kind} eq 'array' ? "\$v_$_->{name}" : $_->{kind} eq 'scalar' ? "\$p_$_->{name}" : "\$unused_$_->{name}"
    } @{ $an->args };
    push @params, map { "\$percuda_size_$_" } @axes;
    push @params, '$percuda_xs';    # optional: the x indices to run (array reference)

    my $out = "sub {\n    my (" . join(', ', @params) . ") = \@_;\n";
    $out .= "    no warnings 'imprecision';\n";    # \$v++ on a large double, as the GPU does silently
    $out .= "    my \$percuda_t;\n";    # scratch of _f2i

    # scalars convert as the GPU engine passes them (see Engine::GPU::_scalar_arg)
    for my $arg (grep { $_->{kind} eq 'scalar' } @{ $an->args }) {
        my $value = "\$p_$arg->{name}";
        $value = "PerCUDA::Data::scalar_value('$arg->{type}', $value)";
        $value = "PerCUDA::Data::float32($value)" if $arg->{type} eq 'f' && $self->{exact};
        $out .= "    my \$v_$arg->{name} = $value;\n";
    }

    # A kernel that assigns its thread index or grid size variables gets its
    # own copies, as each GPU thread has (the loops must not see the change).
    my $assigned = assigned_symbols($an->ast);
    my %moved;
    walk(
        $an->ast,
        sub ($n) {
            $moved{ $n->{sym}{cname} } = 1 if $n->{t} eq 'var' && $n->{sym}{index} && $assigned->{ refaddr $n->{sym} };
        }
    );
    $self->{moved}   = \%moved;
    $self->{rows}    = [];    # per axis: the arrays whose row is looked up in its loop
    $self->{written} = { map { $_->{name} => $_->{written} } @{ $an->args } };

    # A scalar argument the kernel assigns is a private copy in each GPU thread.
    my %copied;
    walk(
        $an->ast,
        sub ($n) {
            my $sym = $n->{sym};
            $copied{ $sym->{cname} } = 1
                if $n->{t} eq 'var' && !$sym->{index} && !$sym->{array} && $sym->{fixed} && $assigned->{ refaddr $sym };
        }
    );

    my $inner = @axes + 1;
    my $body  = join '', map { _ind($inner) . "my \$$_ = \$$_;\n" } sort keys %moved, sort keys %copied;
    $body .= join '', map { $self->_stmt($_, $inner) } @{ $an->ast->{body} };

    my $level = 1;
    for my $i (0 .. $#axes) {
        my $label = $i == $#axes ? 'PERCUDA_THREAD: ' : '';
        my $range = "0 .. \$percuda_size_$axes[$i] - 1";
        $range = "\$percuda_xs ? \@\$percuda_xs : ($range)" if $i == 0;
        $out .= _ind($level++) . "${label}for my \$percuda_$axes[$i] ($range) {\n";
        for my $name (@{ $self->{rows}[$i] // [] }) {
            my $index = "[\$percuda_$axes[$i]]";
            my $row =
                 !$self->{written}{$name} ? ($i ? _row_name($name, $i) : "\$v_$name") . "->$index // []"
                : $i ? 'defined ' . _row_name($name, $i) . ' ? ' . _row_name($name, $i) . "->$index : undef"
                :      "\$v_$name\->$index";
            $out .= _ind($level) . 'my ' . _row_name($name, $i + 1) . " = $row;\n";
        }
    }
    $out .= $body;
    $out .= _ind(--$level) . "}\n" for @axes;
    return $out . "    return;\n}\n";
}

# The rows an element access reaches through the leading thread indices
# ($a->[$x][$y][$k] after my ($x, $y) = thread_index()) stay the same for the
# whole thread, so they are looked up once, in the loops over the thread
# index, instead of at every access. The last index is never hoisted, nor an
# index variable the kernel assigns. In an array the kernel only reads, an
# empty row stands in for a missing one, which leaves the array untouched.
# In an array the kernel writes, a missing row is created at the first access
# that runs (_row), as the nested access would, so that a thread that never
# touches the array (e.g. outside its bounds) does not grow it.
# Returns the number of hoisted indices.
sub _hoisted ($self, $e) {
    return 0 if $self->{check};
    my @axes = $self->{an}->axes;
    my $idx  = $e->{idx};
    my $n    = 0;
    while ($n < $#$idx && $n < @axes) {
        my $i = $idx->[$n];
        last unless $i->{t} eq 'var' && $i->{sym}{index} && $i->{sym}{cname} eq "percuda_$axes[$n]";
        last if $self->{moved}{"percuda_$axes[$n]"};
        $n++;
    }
    for my $axis (0 .. $n - 1) {
        my $rows = $self->{rows}[$axis] //= [];
        push @$rows, $e->{name} unless grep { $_ eq $e->{name} } @$rows;
    }
    return $n;
}

sub _row_name ($name, $depth) { return "\$percuda_r${depth}_$name" }

# The row at $depth for an access: the hoisted one, or for an array the
# kernel writes, the one created when it is missing.
sub _row ($self, $name, $depth) {
    return _row_name($name, $depth) unless $self->{written}{$name};
    my @axes  = $self->{an}->axes;
    my $outer = $depth > 1 ? $self->_row($name, $depth - 1) : "\$v_$name";
    return '(' . _row_name($name, $depth) . " //= $outer\->[\$percuda_$axes[$depth - 1]] //= [])";
}

sub _ind ($level) { return '    ' x $level }

sub _block ($self, $block, $level) {
    my $inner = join '', map { $self->_stmt($_, $level + 1) } @{ $block->{body} };
    return "{\n$inner" . _ind($level) . "}";
}

sub _stmt ($self, $s, $level) {
    my $ind = _ind($level);
    my $t   = $s->{t};
    return '' if $t eq 'index';    # the thread index and grid size are set before the body
    if ($t eq 'my') {
        my $init = $s->{init} ? $self->_cast($s->{sym}{type}, $s->{init}) : '0';
        return "${ind}my \$$s->{sym}{cname} = $init;\n";
    }
    return $ind . $self->_void($s->{e}) . ";\n" if $t eq 'expr';
    if ($t eq 'block') {
        return '' unless @{ $s->{body} };    # `{ }` as a statement would parse as an anonymous hash
        return $ind . $self->_block($s, $level) . "\n";
    }
    if ($t eq 'if') {
        my @parts = map { '(' . $self->_bool($_->[0]) . ') ' . $self->_block($_->[1], $level) } @{ $s->{conds} };
        my $out   = "${ind}if " . join(' elsif ', @parts);
        $out .= ' else ' . $self->_block($s->{else}, $level) if $s->{else};
        return "$out\n";
    }
    if ($t eq 'while') {
        return "${ind}while (" . $self->_bool($s->{cond}) . ') ' . $self->_block($s->{body}, $level) . "\n";
    }
    if ($t eq 'for') {
        if (my $range = $self->_counting_loop($s)) {
            return "${ind}for my \$$s->{init}{sym}{cname} ($range) " . $self->_block($s->{body}, $level) . "\n";
        }
        my $init = $s->{init} ? $self->_stmt($s->{init}, $level + 1) : '';
        my $cond = $s->{cond} ? $self->_bool($s->{cond})             : '';
        my $step = $s->{step} ? $self->_void($s->{step})             : '';
        return
              "$ind\{\n$init"
            . _ind($level + 1)
            . "for (; $cond; $step) "
            . $self->_block($s->{body}, $level + 1)
            . "\n$ind}\n";
    }
    if ($t eq 'foreach') {
        return
              "${ind}for my \$$s->{sym}{cname} ("
            . $self->_cast('i', $s->{from}, 1) . ' .. '
            . $self->_cast('i', $s->{to},   1) . ') '
            . $self->_block($s->{body}, $level) . "\n";
    }
    return "${ind}last;\n"                if $t eq 'last';
    return "${ind}next;\n"                if $t eq 'next';
    return "${ind}next PERCUDA_THREAD;\n" if $t eq 'return';
    error("unsupported statement '$t'", $s);
}

# for (my $i = A; $i < B; $i++) runs much faster in perl as for my $i (A .. B - 1).
# This is only done when it cannot change the result: everything is int, the
# body does not assign $i, and B is made of variables the loop never assigns.
sub _counting_loop ($self, $s) {
    my ($init, $cond, $step) = @$s{qw(init cond step)};
    return unless $init && $init->{t} eq 'my' && $init->{init} && $cond && $step;
    my $sym = $init->{sym};
    my $an  = $self->{an};
    return unless $sym->{type} eq 'i';
    return unless $cond->{t} eq 'bin'    && ($cond->{op} eq '<' || $cond->{op} eq '<=');
    return unless $cond->{l}{t} eq 'var' && $cond->{l}{sym} == $sym;
    my $is_inc =
           ($step->{t} eq 'pre' || $step->{t} eq 'post')
        && $step->{op} eq '++'
        && $step->{e}{t} eq 'var'
        && $step->{e}{sym} == $sym;
    return unless $is_inc;

    my $limit = $cond->{r};
    return unless $an->type_of($limit) eq 'i' && $an->type_of($init->{init}) eq 'i';

    # $i <= 2147483647 never ends on the GPU ($i wraps around), but a range
    # does: <= only with a literal limit below that
    return
           if $self->{exact}
        && $cond->{op} eq '<='
        && !($limit->{t} eq 'num' && $limit->{value} < 2147483647);
    my $simple = 1;
    my @vars;
    walk(
        $limit,
        sub ($n) {
            if    ($n->{t} eq 'var')                                                   { push @vars, $n->{sym} }
            elsif ($n->{t} ne 'num' && !($n->{t} eq 'bin' && $n->{op} =~ /\A[-+*]\z/)) { $simple = 0 }
        }
    );
    return unless $simple;
    return if grep { $_ == $sym } @vars;    # the limit changes with the variable
    my $assigned = assigned_symbols($s->{body});
    return if grep { $assigned->{ refaddr $_ } } $sym, @vars;

    my $hi = $self->_expr($limit);
    $hi = "$hi - 1" if $cond->{op} eq '<';
    return $self->_expr($init->{init}) . " .. $hi";
}

# An expression whose value is discarded: $i++ needs no copy of the old value.
sub _void ($self, $e) {

    # && and || as a statement: their value, and so its conversion, is
    # unused, and a converted deciding operand in a ?: would warn in void
    # context; perl's own operators warn only where perl itself would.
    if ($e->{t} eq 'bin' && ($e->{op} eq '||' || $e->{op} eq '&&')) {
        return '((' . $self->_expr($e->{l}) . ") $e->{op} (" . $self->_void($e->{r}) . '))';
    }
    return $self->_expr($e->{t} eq 'post' ? { %$e, t => 'pre' } : $e);
}

# Converts like a C cast: truncation to int, rounding to single precision.
# $saturate forces the saturating float to int conversion also in mode
# 'fast': the GPU always saturates, and loop bounds and check => 1 indices
# must not turn inf or nan into a perl error or a different message.
sub _cast ($self, $type, $e, $saturate = 0) {
    my $code = $self->_expr($e);
    my $from = $self->{an}->type_of($e);
    return $code                         if $from eq $type;
    return $self->_f2i($code, $saturate) if $type eq 'i';
    return $self->_round($type, $code);
}

# A float converted to int as the GPU does (percuda_f2i): truncated,
# saturated at the int range, nan as 0. Perl's int() keeps large values, inf
# and nan.
sub _f2i ($self, $code, $saturate = 0) {
    return "int($code)" unless $self->{exact} || $saturate;
    return "((\$percuda_t = $code) != \$percuda_t ? 0 : \$percuda_t >= 2147483647 ? 2147483647"
        . " : \$percuda_t <= -2147483648 ? -2147483648 : int \$percuda_t)";
}

sub _num ($self, $e) {
    return sprintf('%d', $e->{value}) unless $e->{float};
    my $value = $self->{exact} && $self->{an}->real eq 'f' ? unpack('f', pack('f', $e->{value})) : $e->{value};
    return '(9**9**9)' if $value == 9**9**9;    # beyond the range of the precision
    my $s = sprintf('%.17g', $value);
    return $s =~ /[.e]/ ? $s : "$s.0";
}

# The operands of a comparison, converted as C does: an int compared with a
# float is converted to float first (16777217 == 16777216.0 is true).
sub _compared ($self, $e) {
    my ($l, $r) = @$e{qw(l r)};
    my %type = map { $_ => $self->{an}->type_of($_) } $l, $r;
    my @code = map { $self->_expr($_) } $l, $r;
    if ($self->{exact} && $type{$l} ne $type{$r} && grep { $_ eq 'f' } values %type) {
        $code[$_] = $self->_round('f', $code[$_]) for grep { $type{ ($l, $r)[$_] } eq 'i' } 0, 1;
    }
    return @code;
}

# An element whose indices have no side effects can be evaluated twice;
# others ($a->[$i++] += 1) are evaluated once, through a reference.
sub _pure_place ($e) {
    return 1 unless $e->{t} eq 'elem';
    return !grep { !is_pure($_) } @{ $e->{idx} };
}

# Code that evaluates the place $e once, as $$ref, around $body (a code
# reference that receives the place's code and returns the expression).
sub _once ($self, $e, $body) {
    return $body->($self->_expr($e)) if _pure_place($e);
    my $ref = 'percuda_ref' . $self->{an}->new_id;
    return "do { my \$$ref = \\" . $self->_expr($e) . '; ' . $body->("\$\$$ref") . ' }';
}

# An expression whose value is only tested for truth needs no 0/1 normalization.
sub _bool ($self, $e) {
    my $t = $e->{t};
    if ($t eq 'bin' && $CMP{ $e->{op} }) {
        return '(' . join(" $e->{op} ", $self->_compared($e)) . ')';
    }
    if ($t eq 'bin' && ($e->{op} eq '&&' || $e->{op} eq '||')) {
        return '(' . $self->_bool($e->{l}) . " $e->{op} " . $self->_bool($e->{r}) . ')';
    }
    return '(!' . $self->_bool($e->{e}) . ')' if $t eq 'un' && $e->{op} eq '!';
    return $self->_expr($e);
}

sub _expr ($self, $e) {
    my $an = $self->{an};
    my $t  = $e->{t};
    return $self->_num($e) if $t eq 'num';
    return $e->{sym}{code} // "\$$e->{sym}{cname}" if $t eq 'var';    # code: a place (see _once)
    if ($t eq 'elem') {
        if ($self->{check}) {    # a reference to the element, after checking every index
            my @names  = @{ $an->thread_names };
            my @axes   = $an->axes;
            my $thread = join ', ',
                map { (defined $names[$_] ? "'$names[$_]'" : 'undef') . ", \$percuda_$axes[$_]" } 0 .. $#axes;
            return
                  "\${ PerCUDA::Runtime::at(\$v_$e->{name}, '$e->{name}', "
                . ($e->{line} // 0)
                . ", [$thread], "
                . join(', ', map { $self->_cast('i', $_, 1) } @{ $e->{idx} }) . ') }';
        }
        my $hoisted = $self->_hoisted($e);
        my @idx     = @{ $e->{idx} };
        return ($hoisted ? $self->_row($e->{name}, $hoisted) : "\$v_$e->{name}")
            . join('', map { '->[' . $self->_expr($_) . ']' } @idx[ $hoisted .. $#idx ]);
    }
    if ($t eq 'un') {
        my $inner = $self->_expr($e->{e});
        if ($e->{op} eq '-' && $e->{e}{t} eq 'num' && !$e->{e}{float}) {    # int literals are 32-bit
            my $v = $e->{e}{value};
            return sprintf '(%d)', $v == -2147483648 ? $v : -$v;
        }
        if ($e->{op} eq '-') {
            return $self->_round('i', "(-$inner)") if $an->type_of($e) eq 'i';
            return $self->_signed_zero('zneg', is_pure($e), sub ($x) { "(-$x)" }, $inner);
        }
        return '(' . $self->_bool($e->{e}) . ' ? 0 : 1)' if $e->{op} eq '!';
        return 'PerCUDA::Runtime::bnot(' . $self->_cast('i', $e->{e}) . ')';
    }
    if ($t eq 'pre' || $t eq 'post') {
        my $type = $an->type_of($e->{e});
        if (!$self->{exact}) {
            my $var = $self->_expr($e->{e});
            return $t eq 'pre' ? "($e->{op}$var)" : "($var$e->{op})";
        }
        my $op = substr $e->{op}, 0, 1;
        return $self->_once(
            $e->{e},
            sub ($var) {
                my $new = $self->_round($type, "$var $op 1", 1);
                return $t eq 'pre' ? "($var = $new)" : "do { my \$percuda_old = $var; $var = $new; \$percuda_old }";
            }
        );
    }
    if ($t eq 'cond') {
        my $type = $an->type_of($e);
        return
              '('
            . $self->_bool($e->{c}) . ' ? '
            . $self->_cast($type, $e->{a}) . ' : '
            . $self->_cast($type, $e->{b}) . ')';
    }
    if ($t eq 'assign') {
        my $type = $an->type_of($e->{lhs});
        my $op   = $e->{op};
        if ($op eq '=' || $op eq '||=' || $op eq '&&=') {    # Perl's ||= and &&= evaluate the place once
            return '(' . $self->_expr($e->{lhs}) . " $op " . $self->_cast($type, $e->{rhs}) . ')';
        }
        my $rtype  = $an->type_of($e->{rhs});
        my $native = ($type eq 'd' && !$self->{exact}) || (!$self->{exact} && ($type eq 'f' || $rtype eq 'i'));
        if (($op eq '+=' || $op eq '-=' || $op eq '*=') && $native) {
            return '(' . $self->_expr($e->{lhs}) . " $op " . $self->_expr($e->{rhs}) . ')';
        }
        return $self->_once(
            $e->{lhs},
            sub ($place) {
                my $var = { t => 'var', sym => { code => $place, type => $type } };
                my $bin = { t => 'bin', op  => ($op =~ s/=\z//r), l => $var, r => $e->{rhs} };
                return "($place = " . $self->_cast($type, $bin) . ')';
            }
        );
    }
    if ($t eq 'call') {
        my $type = $an->type_of($e);
        return $self->_cast('i', $e->{args}[0])                                 if $e->{name} eq 'int';
        return $self->_round($type, 'abs(' . $self->_expr($e->{args}[0]) . ')') if $e->{name} eq 'abs';    # abs(INT_MIN)
        my $name = $e->{name};
        if ($name eq 'random') {    # integer arithmetic only; a float argument saturates as on the GPU in every mode
            return
                "PerCUDA::Runtime::random_$type(" . join(', ', map { $self->_cast('i', $_, 1) } @{ $e->{args} }) . ')';
        }
        my $args = join ', ', map { $self->_cast($type, $_) } @{ $e->{args} };
        return "PerCUDA::Math::${name}_$type($args)"
            if $self->{portable} && grep { $_ eq $name } @PerCUDA::Math::FUNCTIONS;

        # Perl's own functions, without the errors the GPU does not raise
        my $code =
              $name eq 'floor' || $name eq 'ceil' ? "POSIX::$name($args)"
            : $name eq 'sqrt'  || $name eq 'log'  ? "PerCUDA::Runtime::safe_$name($args)"
            :                                       "$name($args)";
        return $self->_round($type, $code);
    }
    if ($t eq 'bin') {
        my $op   = $e->{op};
        my $type = $an->type_of($e);
        return '(' . $self->_bool($e) . ' ? 1 : 0)' if $CMP{$op};
        if ($op eq '||' || $op eq '&&') {

            # the deciding operand, converted to the type of the expression as on the GPU
            my ($lt, $rt) = ($self->_cast($type, $e->{l}), $self->_cast($type, $e->{r}));

            # An impure left operand is evaluated once, whatever it changes;
            # perl's own || and && give the deciding operand (a bare
            # $percuda_v in a ?: would warn in void context).
            if (!is_pure($e->{l})) {
                return "do { my \$percuda_v = $lt; \$percuda_v $op $rt }";
            }
            my $lc = $self->_expr($e->{l});

            # The condition is also the deciding operand when no conversion
            # is needed: perl's own || and && return it without a second copy.
            return "(($lc) $op ($rt))" if $lc eq $lt;
            return $op eq '||' ? "($lc ? $lt : $rt)" : "($lc ? $rt : $lt)";
        }
        if ($BITOP{$op}) {
            return
                  "PerCUDA::Runtime::$BITOP{$op}("
                . $self->_cast('i', $e->{l}) . ', '
                . $self->_cast('i', $e->{r}) . ')';
        }
        if ($op eq '**') {

            # repeated multiplication in the same order as the GPU's percuda_powi_*
            if ($an->type_of($e->{r}) eq 'i') {
                return
                      "PerCUDA::Runtime::powi_$type("
                    . $self->_cast($type, $e->{l}) . ', '
                    . $self->_expr($e->{r}) . ')';
            }
            my ($l, $r) = ($self->_cast($type, $e->{l}), $self->_cast($type, $e->{r}));
            return "PerCUDA::Math::pow_$type($l, $r)" if $self->{portable};

            # perl gives integral powers as exact integers
            my $power = sub ($l, $r) { $self->_round($type, "($l ** $r)", 1) };
            return $self->_signed_zero('zpow', is_pure($e), $power, $l, $r);
        }

        # division and modulus by zero give inf/nan and 0 as on the GPU, instead of dying
        if ($op eq '%') {
            my ($l, $r) = ($self->_expr($e->{l}), $self->_expr($e->{r}));

            # float operands are converted to 64-bit ints as on the GPU
            # (percuda_f2ll), also in mode 'fast': perl's own % keeps a
            # fraction of an operand beyond 2**64 (fmod), which an int must not
            # hold (5 % 0.5 dies)
            return "PerCUDA::Runtime::mod_f($l, $r)" if grep { $an->type_of($_) ne 'i' } $e->{l}, $e->{r};
            return "($l % $r)" if $self->_grid_size($e->{r});    # never zero inside the loops
            return "PerCUDA::Runtime::mod($l, $r)" unless is_pure($e->{r});
            return "($r ? $l % $r : 0)";
        }
        return $self->_round('i', $self->_int_sum($e)) if $type eq 'i' && ($op eq '+' || $op eq '-');
        my ($l, $r) = ($self->_cast($type, $e->{l}), $self->_cast($type, $e->{r}));
        if ($op eq '/') {
            my $divide = sub ($l, $r) {
                return $self->_round($type,
                    is_pure($e->{r})
                    ? "($r != 0 ? $l / $r : PerCUDA::Runtime::div0($l, $r))"
                    : "PerCUDA::Runtime::div($l, $r)");
            };
            return $divide->($l, $r) if $type eq 'i';
            return $self->_signed_zero('zdiv', is_pure($e), $divide, $l, $r);
        }
        my $arith = $op eq '+' || $op eq '-' || $op eq '*';
        my $apply = sub ($l, $r) { $self->_round($type, "($l $op $r)", $arith) };
        return $apply->($l, $r) if $type eq 'i';
        return $self->_signed_zero($op eq '+' ? 'zadd' : $op eq '-' ? 'zsub' : 'zmul', is_pure($e), $apply, $l, $r);
    }
    error("unsupported expression '$t'");
}

# An int sum or difference, wrapped once by the caller: wrapping at 32 bits
# commutes with + and -, and a chain of 32-bit operands stays far within
# perl's exact 64-bit integers, so the operands that are sums themselves are
# left unwrapped.
sub _int_sum ($self, $e) {
    my @operands = map {
               $_->{t} eq 'bin'
            && ($_->{op} eq '+' || $_->{op} eq '-')
            && $self->{an}->type_of($_) eq 'i'
            ? $self->_int_sum($_)
            : $self->_expr($_)
    } @$e{qw(l r)};
    return "($operands[0] $e->{op} $operands[1])";
}

# A grid size variable the kernel never assigns: at least 1 inside the loops.
sub _grid_size ($self, $e) {
    return
           $e->{t} eq 'var'
        && $e->{sym}{index}
        && $e->{sym}{cname} =~ /\Apercuda_size_/
        && !$self->{moved}{ $e->{sym}{cname} };
}

# Keeps the sign of a zero result of a float operation. Perl computes
# integral values as integers, which turns -0.0 into 0 (1.0 / (-0.0 * 1.0) is
# inf, the GPU gives -inf), so a zero result (false; inf and nan are true) is
# replaced by what PerCUDA::Runtime::$fix gives from the operands. Results
# that are not zero cost one test. $build makes the operation from operand
# code. The operands appear a second time (evaluated again only when the
# result is zero), so only short operands are repeated (nested operations
# would double the code at every level); a longer operand, and every operand
# if the expression has side effects ($pure false), is evaluated once, into a
# variable. Mode 'fast' does not promise the GPU's results.
sub _signed_zero ($self, $fix, $pure, $build, @operand) {
    return $build->(@operand) unless $self->{exact};
    my $id = $self->{an}->new_id;
    my (@name, @bind);
    for my $i (0 .. $#operand) {
        if ($pure && length $operand[$i] <= 120) {
            push @name, $operand[$i];
        }
        else {
            push @name, "\$percuda_z${id}_$i";
            push @bind, [ $name[-1], $operand[$i] ];
        }
    }
    my $code = '(' . $build->(@name) . " || PerCUDA::Runtime::$fix(" . join(', ', @name) . '))';
    return $code unless @bind;
    return 'do { my (' . join(', ', map { $_->[0] } @bind) . ') = (' . join(', ', map { $_->[1] } @bind) . "); $code }";
}

# Makes the result of an operation of $type what the GPU computes. In compat
# mode, single precision values are rounded (rounding every float result of
# + - * / and sqrt computed in double gives exactly the single precision
# result) and integers wrap around at 32 bits.
#
# $arith marks the result of + - * on doubles: Perl computes those on integral
# values as 64-bit integers, which is exact beyond what a double holds
# (123456789.0 * 123456789.0), so the exact result is rounded once to a double.
sub _round ($self, $type, $code, $arith = 0) {
    return $code unless $self->{exact};
    return "unpack('d', pack('d', $code))"                    if $arith && $type eq 'd';
    return "unpack('f', pack('f', $code))"                    if $type eq 'f';
    return "(($code + 2147483648) % 4294967296 - 2147483648)" if $type eq 'i';
    return $code;
}

1;
