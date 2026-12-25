package PerCUDA::Parser;
use v5.40;
use Carp ();

# a parenthesized expression goes down every precedence level, so a dozen
# nested parentheses already exceed the depth of perl's recursion warning
no warnings 'recursion';

# Errors point at the caller of PerCUDA->new (or of a :GPU sub).
our @CARP_NOT = qw(PerCUDA PerCUDA::Kernel PerCUDA::Context);

# Parses the Perl subset accepted in PerCUDA kernels into an AST.
#
# Statements: { t => 'my' | 'expr' | 'if' | 'for' | 'foreach' | 'while' | 'block'
#                    | 'last' | 'next' | 'return' | 'index', ... }
# 'index' is my ($x, $y) = thread_index(); (what => 'thread') or
# my ($nx, $ny) = grid_size(); (what => 'grid'), with names => [ 'x', 'y' ]
# and func => 'thread_index()' or 'grid_size()' (for messages).
# Expressions: { t => 'num' | 'var' | 'elem' | 'bin' | 'un' | 'assign' | 'pre' | 'post'
#                     | 'cond' | 'call', ... }

my @PUNCT = sort { length $b <=> length $a } split ' ', q{
    **= ||= &&= <<= >>= <=>
    =~ !~
    ** ++ -- -> += -= *= /= %= &= |= ^= == != <= >= && || << >> ..
    + - * / % = < > ! ~ & | ^ ( ) [ ] { } ; , ? :
};
my $PUNCT_RE = join '|', map { quotemeta } @PUNCT;

my %KEYWORD = map { $_ => 1 } qw(
    my if elsif else unless for foreach while until last next return and or not
);

# The functions that give the thread index and the grid size; only
# my (...) = NAME(); can call them.
our %INDEX = (thread_index => 'thread', grid_size => 'grid');

# Functions and their number of arguments. floor and ceil are POSIX's.
our %BUILTIN = (
    sqrt   => 1,
    abs    => 1,
    int    => 1,
    exp    => 1,
    log    => 1,
    sin    => 1,
    cos    => 1,
    floor  => 1,
    ceil   => 1,
    atan2  => 2,
    random => [ 1, 4 ],    # random($seed, $key, ...): counter-based uniform in [0, 1)
);

sub new ($class, %args) {
    return bless { source => $args{source} // '' }, $class;
}

sub parse ($self) {
    $self->{tokens} = $self->_tokenize($self->{source});
    $self->{pos}    = 0;
    my @stmts;
    push @stmts, $self->_statement until $self->_peek->{type} eq 'eof';
    return { t => 'block', body => \@stmts };
}

# Integer literals are 32-bit ints: 2**31 .. 2**32 - 1 (e.g. 0xFFFFFFFF, a
# hash constant) wrap around to negative values as an unsigned 32-bit
# literal stored in an int would; larger literals are an error.
sub _int_literal ($value, $text, $line) {
    Carp::croak("PerCUDA: integer literal '$text' does not fit in 32 bits at line $line") if $value > 4294967295;
    return $value > 2147483647 ? $value - 4294967296 : $value;
}

sub _tokenize ($self, $src) {
    my @tokens;
    my $line = 1;
    pos($src) = 0;
    while (1) {
        if ($src =~ /\G([ \t\r\f]+|#[^\n]*)/gc) { next }
        if ($src =~ /\G\n/gc)                   { $line++; next }
        last if pos($src) >= length $src;
        if ($src =~ /\G\$([A-Za-z_]\w*)/gc) {
            push @tokens, { type => 'var', value => $1, line => $line };
        }
        elsif ($src =~ /\G(0[xX][0-9A-Fa-f_]+|0[bB][01_]+)/gc) {
            no warnings qw(portable overflow);    # beyond 32 (or 64) bits is an error below
            push @tokens,
                { type => 'num', value => _int_literal(oct($1 =~ tr/_//dr), $1, $line), float => 0, line => $line };
        }
        elsif ($src =~ /\G((?:\d[\d_]*(?:\.(?!\.)\d*)?|\.\d+)(?:[eE][-+]?\d+)?)/gc) {
            my $text  = $1    =~ tr/_//dr;
            my $float = $text =~ /[.eE]/ ? 1 : 0;
            my $value = $text + 0;
            if (!$float && $text =~ /\A0\d/) {    # a leading zero means octal, as in Perl
                Carp::croak("PerCUDA: illegal octal digit in '$text' at line $line") if $text =~ /[89]/;
                $value = oct $text;
            }
            $value = _int_literal($value, $text, $line) unless $float;
            push @tokens, { type => 'num', value => $value, float => $float, line => $line };
        }
        elsif ($src =~ /\G([A-Za-z_]\w*)/gc) {
            push @tokens, { type => ($KEYWORD{$1} ? 'kw' : 'ident'), value => $1, line => $line };
        }
        elsif ($src =~ /\G(?:"|'|`)/gc) {
            Carp::croak("PerCUDA: string literals are not supported in kernels at line $line");
        }
        elsif ($src =~ /\G($PUNCT_RE)/gc) {
            push @tokens, { type => 'op', value => $1, line => $line };
        }
        else {
            my $ch = substr $src, pos($src), 1;
            Carp::croak("PerCUDA: unsupported character '$ch' in kernel at line $line");
        }
    }
    push @tokens, { type => 'eof', value => '', line => $line };
    return \@tokens;
}

sub _peek ($self, $n = 0) { return $self->{tokens}[ $self->{pos} + $n ] // $self->{tokens}[-1] }
sub _next ($self)         { return $self->{tokens}[ $self->{pos}++ ] }

sub _is ($self, $type, $value = undef, $n = 0) {
    my $tok = $self->_peek($n);
    return $tok->{type} eq $type && (!defined $value || $tok->{value} eq $value);
}

sub _accept ($self, $type, $value = undef) {
    return $self->_is($type, $value) ? $self->_next : undef;
}

sub _expect ($self, $type, $value = undef) {
    my $tok = $self->_accept($type, $value);
    return $tok if $tok;
    $self->_error('expected ' . ($value // $type));
}

sub _error ($self, $msg) {
    my $tok  = $self->_peek;
    my $near = $tok->{type} eq 'eof' ? 'end of kernel' : "'$tok->{value}'";
    Carp::croak("PerCUDA: syntax error at kernel line $tok->{line} near $near: $msg");
}

# ---- statements ----

sub _block ($self) {
    $self->_expect(op => '{');
    my @stmts;
    until ($self->_accept(op => '}')) {
        $self->_error('unterminated block') if $self->_is('eof');
        push @stmts, $self->_statement;
    }
    return { t => 'block', body => \@stmts };
}

sub _statement ($self) {
    return if $self->_accept(op => q{;});    # empty statement: no node (call in list context)
    my $tok = $self->_peek;

    return $self->_block if $tok->{type} eq 'op' && $tok->{value} eq '{';

    if ($tok->{type} eq 'kw') {
        my $kw = $tok->{value};
        if ($kw eq 'if' || $kw eq 'unless') {
            $self->_next;
            my @conds;
            my $cond = $self->_paren_expr;
            $cond = { t => 'un', op => '!', e => $cond } if $kw eq 'unless';
            push @conds, [ $cond, $self->_block ];
            while ($self->_accept(kw => 'elsif')) {
                push @conds, [ $self->_paren_expr, $self->_block ];
            }
            my $else = $self->_accept(kw => 'else') ? $self->_block : undef;
            return { t => 'if', conds => \@conds, else => $else };
        }
        if ($kw eq 'while' || $kw eq 'until') {
            $self->_next;
            my $cond = $self->_paren_expr;
            $cond = { t => 'un', op => '!', e => $cond } if $kw eq 'until';
            return { t => 'while', cond => $cond, body => $self->_block };
        }
        if ($kw eq 'for' || $kw eq 'foreach') {
            $self->_next;
            return $self->_for;
        }
    }

    my $stmt = $self->_simple_statement;

    # statement modifiers: STMT if EXPR; / STMT unless EXPR;
    if (my $mod = $self->_accept(kw => 'if') // $self->_accept(kw => 'unless')) {
        Carp::croak("PerCUDA: my with a statement modifier is not supported at kernel line $mod->{line}"
                . " (perl leaves the behavior of 'my \$x if ...' undefined); declare the variable first")
            if $stmt->{t} eq 'my' || $stmt->{t} eq 'index';
        my $cond = $self->_expr;
        $cond = { t => 'un', op    => '!', e => $cond } if $mod->{value} eq 'unless';
        $stmt = { t => 'if', conds => [ [ $cond, { t => 'block', body => [$stmt] } ] ], else => undef };
    }
    $self->_expect(op => ';') unless $self->_is(op => '}') || $self->_is('eof');
    return $stmt;
}

# $in_for: the initializer of a C-style for, where my (...) = thread_index()
# is not a declaration of the kernel's index.
sub _simple_statement ($self, $in_for = 0) {
    return $self->_my($in_for) if $self->_is(kw => 'my');
    for my $kw (qw(last next return)) {
        if ($self->_accept(kw => $kw)) {
            $self->_error("'$kw' with a value is not supported")
                unless $self->_is(op => ';')
                || $self->_is(op => '}')
                || $self->_is(kw => 'if')
                || $self->_is(kw => 'unless')
                || $self->_is('eof');
            return { t => $kw };
        }
    }
    return { t => 'expr', e => $self->_expr };
}

sub _my ($self, $in_for = 0) {
    my $tok = $self->_expect(kw => 'my');
    $self->_error('my (...) is not supported in a for loop') if $in_for && $self->_is(op => '(');
    if ($self->_accept(op => '(')) {    # my ($x, $y) = thread_index();
        my @names;
        do {
            $self->_error('only scalar variables can be declared with my') unless $self->_is('var');
            push @names, $self->_next->{value};
        } while ($self->_accept(op => ','));
        $self->_expect(op => ')');
        $self->_error('my (...) is only supported as my (...) = thread_index() or my (...) = grid_size()')
            unless $self->_accept(op => '=') && $self->_is_index_call;
        return $self->_index_call(\@names, $tok->{line});
    }
    $self->_error('only scalar variables can be declared with my') unless $self->_is('var');
    my $name = $self->_next->{value};
    if (!$in_for && $self->_is(op => '=') && $self->_is_index_call(1)) {    # my $i = thread_index();
        $self->_next;
        return $self->_index_call([$name], $tok->{line});
    }
    my $init = $self->_accept(op => '=') ? $self->_assign_expr : undef;
    return { t => 'my', name => $name, init => $init, line => $tok->{line} };
}

# thread_index() or grid_size() (parentheses optional), the whole right-hand side.
sub _is_index_call ($self, $n = 0) {
    return 0 unless $self->_is('ident', undef, $n) && $INDEX{ $self->_peek($n)->{value} };
    my $after = $self->_is(op => '(', $n + 1) && $self->_is(op => ')', $n + 2) ? $n + 3 : $n + 1;
    return $self->_is(op => ';', $after) || $self->_is(op => '}', $after) || $self->_is('eof', $after);
}

sub _index_call ($self, $names, $line) {
    my $func = $self->_next->{value};
    $self->_expect(op => ')') if $self->_accept(op => '(');
    Carp::croak("PerCUDA: $func() gives at most 3 values, not " . @$names . " at kernel line $line") if @$names > 3;
    my %seen;
    $seen{$_}++ && Carp::croak("PerCUDA: \$$_ is declared twice at kernel line $line") for @$names;
    return { t => 'index', what => $INDEX{$func}, func => "$func()", names => $names, line => $line };
}

sub _for ($self) {

    # foreach style: for my $i (A .. B) { ... }
    if ($self->_is(kw => 'my') && $self->_is(var => undef, 1) && $self->_is(op => '(', 2)) {
        $self->_next;
        my $var = $self->_next;
        $self->_expect(op => '(');
        my $from = $self->_expr_no_range;
        $self->_expect(op => '..');
        my $to = $self->_expr_no_range;
        $self->_expect(op => ')');
        return {
            t    => 'foreach',
            name => $var->{value},
            from => $from,
            to   => $to,
            body => $self->_block,
            line => $var->{line}
        };
    }
    $self->_error('foreach needs a lexical loop variable (for my $i (A .. B))') unless $self->_is(op => '(');

    # C style: for (INIT; COND; STEP) { ... }
    $self->_expect(op => '(');
    my $init = $self->_is(op => ';') ? undef : $self->_simple_statement(1);
    $self->_expect(op => ';');
    my $cond = $self->_is(op => ';') ? undef : $self->_expr;
    $self->_expect(op => ';');
    my $step = $self->_is(op => ')') ? undef : $self->_expr;
    $self->_expect(op => ')');
    return { t => 'for', init => $init, cond => $cond, step => $step, body => $self->_block };
}

sub _paren_expr ($self) {
    $self->_expect(op => '(');
    my $e = $self->_expr;
    $self->_expect(op => ')');
    return $e;
}

# ---- expressions (Perl precedence, lowest first) ----

sub _expr ($self) { return $self->_low_or }

sub _low_or ($self) {
    my $l = $self->_low_and;
    while ($self->_accept(kw => 'or')) {
        $l = { t => 'bin', op => '||', l => $l, r => $self->_low_and };
    }
    return $l;
}

sub _low_and ($self) {
    my $l = $self->_low_not;
    while ($self->_accept(kw => 'and')) {
        $l = { t => 'bin', op => '&&', l => $l, r => $self->_low_not };
    }
    return $l;
}

sub _low_not ($self) {
    return { t => 'un', op => '!', e => $self->_low_not } if $self->_accept(kw => 'not');
    return $self->_assign_expr;
}

my %ASSIGN_OP = map { $_ => 1 } qw(= += -= *= /= %= **= &= |= ^= <<= >>= &&= ||=);

sub _assign_expr ($self) {
    my $l   = $self->_ternary;
    my $tok = $self->_peek;
    $self->_error("regular expression matching ($tok->{value}) is not supported")
        if $tok->{type} eq 'op' && ($tok->{value} eq '=~' || $tok->{value} eq '!~');
    if ($tok->{type} eq 'op' && $ASSIGN_OP{ $tok->{value} }) {
        $self->_error('assignment to ?: is not supported; use if/else') if $l->{t} eq 'cond';
        $self->_error('left side of assignment must be a variable or array element')
            unless $l->{t} eq 'var' || $l->{t} eq 'elem';
        $self->_next;
        return { t => 'assign', op => $tok->{value}, lhs => $l, rhs => $self->_assign_expr };
    }
    return $l;
}

sub _ternary ($self) {
    my $c = $self->_range;
    if ($self->_accept(op => '?')) {
        my $a = $self->_assign_expr;
        $self->_expect(op => ':');

        # the false branch binds tighter than assignment: perl reads
        # $c ? $p : $q = 9 as ($c ? $p : $q) = 9, which _assign_expr rejects
        my $b = $self->_ternary;
        return { t => 'cond', c => $c, a => $a, b => $b };
    }
    return $c;
}

sub _range ($self) {
    my $e = $self->_oror;
    $self->_error("range operator '..' is only supported in foreach") if $self->_is(op => '..');
    return $e;
}

sub _expr_no_range ($self) { return $self->_oror }

sub _binary_level ($self, $next, @ops) {
    my $l = $self->$next;
    OUTER: while (1) {
        for my $op (@ops) {
            if ($self->_accept(op => $op)) {
                $l = { t => 'bin', op => $op, l => $l, r => $self->$next };
                next OUTER;
            }
        }
        last;
    }
    return $l;
}

sub _oror   ($self) { return $self->_binary_level('_andand',   '||') }
sub _andand ($self) { return $self->_binary_level('_bitor',    '&&') }
sub _bitor  ($self) { return $self->_binary_level('_bitand',   '|', '^') }
sub _bitand ($self) { return $self->_binary_level('_equality', '&') }

# Perl chains comparisons (a < b < c means a < b && b < c, since 5.32);
# rather than evaluate them differently, kernels reject them.
sub _comparison_level ($self, $next, @ops) {
    my $l = $self->$next;
    for my $op (@ops) {
        next unless $self->_accept(op => $op);
        $self->_error("operator '<=>' is not supported") if $op eq '<=>';
        $l = { t => 'bin', op => $op, l => $l, r => $self->$next };
        for my $again (@ops) {
            $self->_error("chained comparisons ('$op' then '$again') are not supported; join them with &&")
                if $self->_is(op => $again);
        }
        last;
    }
    return $l;
}

sub _equality       ($self) { return $self->_comparison_level('_relational', '==', '!=', '<=>') }
sub _relational     ($self) { return $self->_comparison_level('_shift', '<=', '>=', '<', '>') }
sub _shift          ($self) { return $self->_binary_level('_additive',       '<<', '>>') }
sub _additive       ($self) { return $self->_binary_level('_multiplicative', '+',  '-') }
sub _multiplicative ($self) { return $self->_binary_level('_unary',          '*',  '/', '%') }

sub _unary ($self) {

    # where a term is expected, !~ is ! of ~ (as in perl), not a match
    return { t => 'un', op => '!', e => { t => 'un', op => '~', e => $self->_unary } } if $self->_accept(op => '!~');
    for my $op (qw(! ~ - +)) {
        if ($self->_accept(op => $op)) {
            my $e = $self->_unary;
            return $op eq '+' ? $e : { t => 'un', op => $op, e => $e };
        }
    }
    return $self->_power;
}

sub _power ($self) {
    my $base = $self->_incdec;
    if ($self->_accept(op => '**')) {

        # right associative and binds tighter than unary minus on the left only
        return { t => 'bin', op => '**', l => $base, r => $self->_unary };
    }
    return $base;
}

sub _incdec ($self) {
    for my $op (qw(++ --)) {
        if ($self->_accept(op => $op)) {
            my $e = $self->_postfix;
            $self->_error("'$op' needs a variable or array element") unless $e->{t} eq 'var' || $e->{t} eq 'elem';
            return { t => 'pre', op => $op, e => $e };
        }
    }
    my $e = $self->_postfix;
    for my $op (qw(++ --)) {
        if ($self->_accept(op => $op)) {
            $self->_error("'$op' needs a variable or array element") unless $e->{t} eq 'var' || $e->{t} eq 'elem';
            return { t => 'post', op => $op, e => $e };
        }
    }
    return $e;
}

sub _postfix ($self) {
    my $tok = $self->_peek;
    if ($tok->{type} eq 'var') {
        $self->_next;
        my @idx;
        while (1) {
            if ($self->_is(op => '->') && $self->_is(op => '[', 1)) {
                $self->_next;
            }
            elsif (!(@idx && $self->_is(op => '['))) {
                last;
            }
            $self->_expect(op => '[');
            push @idx, $self->_expr;
            $self->_expect(op => ']');
        }
        Carp::croak(
            "PerCUDA: arrays deeper than 3 dimensions are not supported (\$$tok->{value}) at kernel line $tok->{line}")
            if @idx > 3;
        return @idx
            ? { t => 'elem', name => $tok->{value}, idx => \@idx, line => $tok->{line} }
            : { t => 'var', name => $tok->{value}, line => $tok->{line} };
    }
    return $self->_primary;
}

sub _primary ($self) {
    my $tok = $self->_peek;
    if ($tok->{type} eq 'num') {
        $self->_next;
        return { t => 'num', value => $tok->{value}, float => $tok->{float} };
    }
    if ($self->_accept(op => '(')) {
        my $e = $self->_expr;
        $self->_expect(op => ')');
        return $e;
    }
    if ($tok->{type} eq 'ident') {
        $self->_next;
        Carp::croak("PerCUDA: $tok->{value}() can only be used as my (\$x, ...) = $tok->{value}();"
                . " at kernel line $tok->{line}")
            if $INDEX{ $tok->{value} };

        # a bareword that is not a function: a constant (constant => { NAME
        # => ... } or, for a kernel sub, use constant NAME => ... in its package)
        return { t => 'const', name => $tok->{value}, line => $tok->{line} }
            if !$BUILTIN{ $tok->{value} } && !$self->_is(op => '(');
        Carp::croak("PerCUDA: function '$tok->{value}' is not supported in kernels at line $tok->{line}")
            unless $BUILTIN{ $tok->{value} };
        my ($min, $max) =
            ref $BUILTIN{ $tok->{value} } ? @{ $BUILTIN{ $tok->{value} } } : ($BUILTIN{ $tok->{value} }) x 2;
        my @args;
        if ($self->_accept(op => '(')) {
            if (!$self->_accept(op => ')')) {
                push @args, $self->_assign_expr;
                while ($self->_accept(op => ',')) { push @args, $self->_assign_expr }
                $self->_expect(op => ')');
            }
        }
        elsif ($max == 1) {
            push @args, $self->_shift;    # named unary operator: sqrt $x + 1 is sqrt($x + 1)
        }
        my $count = $min == $max ? $min : "$min to $max";
        Carp::croak("PerCUDA: $tok->{value} takes $count argument" . ($max > 1 ? 's' : '') . " at line $tok->{line}")
            unless @args >= $min && @args <= $max;
        return { t => 'call', name => $tok->{value}, args => \@args, line => $tok->{line} };
    }
    $self->_error('unexpected token');
}

1;
