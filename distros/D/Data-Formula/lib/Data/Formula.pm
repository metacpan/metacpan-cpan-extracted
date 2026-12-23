package Data::Formula;

use warnings;
use strict;
use utf8;
use 5.010;

use List::MoreUtils qw(any);
use Moose;
use MooseX::StrictConstructor;
use Carp qw(croak);
use Config;
use Math::BigInt 1.88 ();
use POSIX ();
use Scalar::Util qw(blessed looks_like_number);

our $VERSION = '0.03';
our @CARP_NOT;

my %operators = (
    '+' => {
        method => 'plus',
        calc   => 'plus',
        prio   => 10,
    },
    '-' => {
        method => 'minus',
        calc   => 'minus',
        prio   => 10,
    },
    '*' => {
        method => 'multiply',
        calc   => 'multiply',
        prio   => 50,
    },
    '/' => {
        method => 'divide',
        calc   => 'divide',
        prio   => 50,
    },
    '(' => {method => 'bracket_left',},
    ')' => {method => 'bracket_right',},
);
my $operator_chars = join('', map {quotemeta($_)} keys %operators);

has 'variables'      => (is => 'rw', isa => 'ArrayRef', default    => sub {[]});
has 'formula'        => (is => 'ro', isa => 'Str',      required   => 1,);
has '_tokens'        => (is => 'ro', isa => 'ArrayRef', lazy_build => 1,);
has '_rpn'           => (is => 'ro', isa => 'ArrayRef', lazy_build => 1,);
has 'used_variables' => (is => 'ro', isa => 'ArrayRef', lazy_build => 1,);

has 'arithmetic' => (
    is        => 'ro',
    lazy      => 1,
    predicate => '_has_arithmetic',
    default   => sub { $_[0]->_has_max_abs ? 'binary64' : 'native' },
);
has 'max_abs' => (is => 'ro', predicate => '_has_max_abs');
has '_limit' => (is => 'ro', writer => '_set_limit', init_arg => undef);

has 'on_error' => (
    is        => 'rw',
    predicate => 'has_on_error',
    clearer   => 'clear_on_error',
);
has 'on_missing_token' => (
    is        => 'rw',
    predicate => 'has_on_missing_token',
    clearer   => 'clear_on_missing_token',
);

sub BUILD {
    my ($self) = @_;
    my $explicit_mode = $self->_has_arithmetic;
    my $mode = $self->arithmetic;
    croak "arithmetic must be 'binary64' or 'bigint'"
        if $explicit_mode && (!defined($mode) || ref($mode) || ($mode ne 'binary64' && $mode ne 'bigint'));
    return if $mode eq 'native';

    unless ($self->_has_max_abs) {
        croak 'binary64 arithmetic requires max_abs' if $mode eq 'binary64';
        return;
    }

    eval {
        my $limit;
        if ($mode eq 'bigint') {
            $limit = _bigint_value($self->max_abs, 'max_abs');
            die "max_abs must be positive\n" unless $limit->bcmp(0) > 0;
        }
        else {
            $self->_check_binary64_runtime();
            $limit = _binary64_value($self->max_abs, 'max_abs');
            die "max_abs must be positive\n" unless $limit > 0;
        }
        $self->_set_limit($limit);
        1;
    } or croak $@;
}

sub _check_binary64_runtime {
    my ($self) = @_;
    die "Unsupported Perl build for binary64 arithmetic\n"
        unless $Config{nvtype} eq 'double' && $Config{nvsize} == 8
        && pack('d>', 1) eq pack('H*', '3ff0000000000000')
        && POSIX->can('fegetround') && POSIX->can('isfinite')
        && POSIX->can('fma') && POSIX->can('signbit');
    my $half_ulp = 1 / 9007199254740992;
    # A C rounding mode query alone can miss a change to the SIMD control register.
    die "Binary64 arithmetic requires round-to-nearest\n"
        unless POSIX::fegetround() == POSIX::FE_TONEAREST()
        && POSIX::fma(1, $half_ulp, 1) == 1
        && POSIX::fma(-1, $half_ulp, -1) == -1
        && POSIX::fma(3, $half_ulp, 1) == 1 + 4 * $half_ulp;

    my ($smallest, $next) = unpack('d>d>', pack('H*', '00000000000000010000000000000002'));
    die "Binary64 arithmetic requires gradual underflow\n"
        unless $smallest > 0 && POSIX::fma($smallest, 2, -0.0) == $next && $next / 2 == $smallest;

    # Division can use a different rounding control from fma. The third quotient
    # also changes by one ULP when first rounded to an x87 extended significand.
    for my $probe (
        [1, 3, '3fd5555555555555'],
        [-1, 3, 'bfd5555555555555'],
        [5262695964514146, 6686905332390333, '3fe92f3a724a0705'],
    ) {
        my ($numerator, $denominator, $expected) = @$probe;
        my @division = unpack('d>d>', pack('d>d>', $numerator, $denominator));
        $self->_rpn_calc_divide(\@division);
        die "Unsupported runtime for binary64 division\n"
            unless pack('d>', $division[0]) eq pack('H*', $expected);
    }
}

sub _binary64_value {
    my ($value, $label) = @_;
    die "$label is not numeric\n" unless !ref($value) && looks_like_number($value);

    my $double = unpack('d>', pack('d>', $value));
    die "$label is not finite\n" unless POSIX::isfinite($double);
    return $double;
}

sub _with_exact_bigint {
    my ($operation) = @_;
    local $Math::BigInt::accuracy;
    local $Math::BigInt::precision;
    local $Math::BigInt::upgrade;
    local $Math::BigInt::downgrade;
    return $operation->();
}

sub _bigint_value {
    my ($value, $label) = @_;
    # Construct from the stored digits to discard any per-object rounding settings.
    $value = $value->bstr if blessed($value) && $value->isa('Math::BigInt');
    die "$label must be a finite decimal integer\n"
        unless defined($value) && !ref($value) && $value =~ /\A[+-]?[0-9]+\z/;
    return _with_exact_bigint(sub { Math::BigInt->new($value) });
}

sub _build__rpn {
    my ($self) = @_;

    my $rpn = [];
    my $ops = [];
    my $depth = 0;
    my $expect_operand = 1;
    foreach my $token (@{$self->_tokens}) {
        if ($token eq '(') {
            die "Invalid formula: expected an operator before '('\n"
                unless $expect_operand;
            ++$depth;
        }
        elsif ($token eq ')') {
            die "Invalid formula: unmatched ')'\n" unless $depth;
            die "Invalid formula: expected an operand before ')'\n"
                if $expect_operand;
            --$depth;
        }
        elsif ($token eq '-' && $expect_operand) {
            # Stack prefix operators without popping so they associate right to left.
            push(@$ops, {name => '-', calc => 'negate', prio => 70 + $depth * 100});
        }
        elsif ($operators{$token}) {
            die "Invalid formula: expected an operand before '$token'\n"
                if $expect_operand;
            ($rpn, $ops) = $self->rpn_standard_operator($token, $rpn, $ops, $depth);
            $expect_operand = 1;
        }
        else {
            die "Invalid formula: expected an operator before '$token'\n"
                unless $expect_operand;
            push(@$rpn, $token);
            $expect_operand = 0;
        }
    }

    die "Invalid formula: unmatched '('\n" if $depth;
    die "Invalid formula: expected an operand\n" if $expect_operand;
    return [@$rpn, reverse(@$ops)];
}

sub rpn_standard_operator {
    my ($self, $token, $rpn, $ops, $depth) = @_;
    # Operators inside a group outrank the operators enclosing it.
    my $priority = $operators{$token}->{prio} + (($depth // 0) * 100);
    while (@$ops && $ops->[-1]->{prio} >= $priority) {
        push(@$rpn, pop(@$ops));
    }
    push(@$ops, {name => $token, %{$operators{$token}}, prio => $priority});
    return ($rpn, $ops);
}

sub _build_used_variables {
    my ($self) = @_;

    return [
        grep {!$operators{$_} && !_is_number($_)} @{$self->_tokens}
    ];
}

sub _is_number {
    my ($token) = @_;
    return $token =~ /\A(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/;
}

sub _build__tokens {
    my ($self) = @_;

    return [$self->formula =~ /([$operator_chars]|[^\s$operator_chars]+)/g];
}

sub _rpn_calc_plus {
    my ($self, $rpn) = @_;

    die 'not enough parameters left on stack'
        unless @$rpn > 1;

    my $val2 = pop(@$rpn);
    my $val1 = pop(@$rpn);

    # Use a binary64 operation even when Perl could use its integer path.
    my $value = $self->arithmetic eq 'binary64' ? POSIX::fma($val1, 1, $val2) : $val1 + $val2;
    push(@$rpn, $value);
    return $rpn;
}

sub _rpn_calc_minus {
    my ($self, $rpn) = @_;

    die 'not enough parameters left on stack'
        unless @$rpn > 1;

    my $val2 = pop(@$rpn);
    my $val1 = pop(@$rpn);

    my $value = $self->arithmetic eq 'binary64' ? POSIX::fma(-1, $val2, $val1) : $val1 - $val2;
    push(@$rpn, $value);
    return $rpn;
}

sub _rpn_calc_multiply {
    my ($self, $rpn) = @_;

    die 'not enough parameters left on stack'
        unless @$rpn > 1;

    my $val2 = pop(@$rpn);
    my $val1 = pop(@$rpn);

    # Adding negative zero preserves the sign of a zero product in round-to-nearest.
    my $value = $self->arithmetic eq 'binary64' ? POSIX::fma($val1, $val2, -0.0) : $val1 * $val2;
    push(@$rpn, $value);
    return $rpn;
}

sub _rpn_calc_divide {
    my ($self, $rpn) = @_;

    die 'not enough parameters left on stack'
        unless @$rpn > 1;

    my $val2 = pop(@$rpn);
    my $val1 = pop(@$rpn);

    die "Illegal division by zero\n"
        unless $val2;

    if ($self->arithmetic eq 'bigint') {
        my ($quotient, $remainder) = $val1->bdiv($val2);
        die "BigInt arithmetic requires exact division\n" unless $remainder->is_zero;
        push(@$rpn, $quotient);
    }
    else {
        my $value = $val1 / $val2;
        if ($self->arithmetic eq 'binary64' && $value == 0) {
            $value = POSIX::signbit($val1) != POSIX::signbit($val2) ? -0.0 : 0.0;
        }
        push(@$rpn, $value);
    }
    return $rpn;
}

sub _rpn_calc_negate {
    my ($self, $rpn) = @_;
    die 'not enough parameters left on stack' unless @$rpn;

    my $operand = $rpn->[-1];
    $rpn->[-1] = $self->arithmetic eq 'binary64' ? POSIX::fma(-1, $operand, -0.0) : -$operand;
    return $rpn;
}

sub syntax_error {
    my ($self) = @_;
    my $rpn = eval { $self->_rpn };
    return undef if defined $rpn;

    my $error = $@;
    chomp $error;
    return $error;
}

sub calculate {
    my ($self, %variables) = @_;

    if (@{$self->variables} == 0) {
        $self->variables([keys %variables]);
    }

    my $rpn = eval {$self->_rpn};
    return $self->_report_error($@) unless defined($rpn);

    my $mode = $self->arithmetic;
    my $binary64 = $mode eq 'binary64';
    my $bigint = $mode eq 'bigint';
    my $limit = $self->_limit;
    if ($binary64) {
        eval { $self->_check_binary64_runtime(); 1 } or return $self->_report_error($@);
    }

    my $stack = [];
    foreach my $token (@$rpn) {
        my $operator = ref($token) eq 'HASH';
        if ($operator) {
            my $rpn_method = '_rpn_calc_' . $token->{calc};
            my $result = eval {
                $bigint
                    ? _with_exact_bigint(sub { $self->$rpn_method($stack) })
                    : $self->$rpn_method($stack);
            };
            return $self->_report_error($@) unless defined($result);
            $stack = $result;
        }
        elsif (_is_number($token)) {
            push(@$stack, $mode eq 'native' ? 0 + $token : $token);
        }
        elsif (exists($variables{$token})) {
            push(@$stack, $variables{$token} // 0);
        }
        elsif ($self->has_on_missing_token) {
            my $on_missing = $self->on_missing_token;
            my $value = ref($on_missing) eq 'CODE' ? $on_missing->($token) : $on_missing;
            if ($binary64 && ref($on_missing) eq 'CODE') {
                eval { $self->_check_binary64_runtime(); 1 } or return $self->_report_error($@);
            }
            push(@$stack, $value);
        }
        else {
            return $self->_report_error('"' . $token . '" is not a literal number, not a valid token');
        }
        next if $mode eq 'native';
        my $label = $operator ? 'Result' : 'Operand';
        if ($binary64 || !$operator) {
            my $raw = $stack->[-1] // 0;
            my $converted = eval {
                $binary64 ? _binary64_value($raw, $label) : _bigint_value($raw, $label);
            };
            return $self->_report_error($@) unless defined $converted;
            $stack->[-1] = $converted;
        }
        if (defined $limit) {
            my $value = $stack->[-1];
            my $exceeds_limit = $binary64 ? abs($value) > $limit : $value->bacmp($limit) > 0;
            return $self->_report_error("$label exceeds max_abs") if $exceeds_limit;
        }
    }

    return $self->_report_error('Invalid formula: expected a single result')
        unless @$stack == 1;
    return $stack->[0];
}

sub _report_error {
    my ($self, $err) = @_;
    local @CARP_NOT = __PACKAGE__;
    chomp($err);
    if ($self->has_on_error) {
        my $on_err = $self->on_error;
        return ref($on_err) eq 'CODE' ? scalar($on_err->($err)) : $on_err;
    }
    croak($err);
}

1;

__END__

=encoding utf8

=head1 NAME

Data::Formula - evaluate arithmetic formulas with variables

=head1 SYNOPSIS

    my $df = Data::Formula->new(
        formula   => 'var212 - var213 * var314 + var354',
    );
    my $val = $df->calculate(
        var212 => 5,
        var213 => 10,
        var314 => 7,
        var354 => 100
    );
    # 5-(10*7)+100

    my $df = Data::Formula->new(
        variables        => [qw( var212 var213 n274 n294 var314 var334 var354 var374 var394 )],
        formula          => 'var212 - var213 + var314 * (var354 + var394) - 10',
        on_error         => undef,
        on_missing_token => 0,
    );
    my $used_variables = $df->used_variables;
    # [ var212 var213 var314 var354 var394 ]

    my $val = $df->calculate(
        var212 => 5,
        var213 => 10,
        var314 => 2,
        var354 => 3,
        var394 => 9,
    );
    # 5-10+2*(3+9)-10

=head1 DESCRIPTION

Evaluate arithmetic formulas with variables, such as
C<var212 - var213 + var314 * (var354 + var394) - 10>.
Formulas support the binary operators C<+>, C<->, C<*>, and C</>, with
parentheses for grouping. Unary C<-> binds more tightly than multiplication
and division and can be repeated, as in C<--a>. The sign is an operator,
so C<a * -1> multiplies C<a> by the negation of the literal C<1>.
Operands can be variable names or unsigned integer and decimal literals.
Whitespace can separate tokens.

=head2 Choosing arithmetic

The default uses Perl's native arithmetic. Perl can retain exact signed
or unsigned integers within its native integer range and use floating point
when an operation needs it. Those limits depend on the Perl build. See
L<perlnumber>.

Set L</max_abs> to use checked IEEE 754 binary64. This mode handles fractional
division and checks every operand and result against an inclusive bound.
Use C<max_abs =E<gt> 9007199254740991> for the portable safe-integer range.
Operations on integers give exact results when their mathematical result
is an integer within that range. For example, C<12 / 3> gives C<4> and
C<1 / 2> gives C<0.5>.

Use C<arithmetic =E<gt> 'bigint'> when every operand must be an integer
and you need exact digits beyond the native integer range. A large
intermediate can lose digits in native arithmetic even if the final
result is small. On a common 64-bit Perl build, C<(a + 1) - a> can give
C<0> once C<a + 1> exceeds the native unsigned range. BigInt gives C<1>.
Pass large integers as decimal strings to preserve their input digits.

    my $exact = Data::Formula->new(
        formula    => '(a + 1) - a',
        arithmetic => 'bigint',
    );
    my $result = $exact->calculate(a => '18446744073709551615');
    print $result->bstr, "\n";  # 1

=head2 Binary64 runtime requirements

Checked binary64 requires Perl 5.22 or later with an IEEE binary64 C<double>
as its native floating-point type, gradual underflow, and POSIX
floating-point support. Set the runtime to round to nearest with ties to
even and keep floating-point exceptions masked. An enabled floating-point
trap can terminate the process before L</on_error> runs. The constructor
checks the format, rounding, division and gradual underflow before
converting the bound. Evaluation checks the runtime again before arithmetic
and after a missing-variable callback. A failed runtime check during
evaluation follows L</on_error> handling.

=head1 ACCESSORS

=head2 formula

The formula to evaluate. Required.

=head2 arithmetic

Use C<'binary64'> with L</max_abs> or C<'bigint'> for exact integer
arithmetic. When omitted, a supplied limit selects binary64 and a formula
without a limit uses native arithmetic.

BigInt mode accepts integer literals, signed or unsigned decimal digit
strings, and finite L<Math::BigInt> values. It returns a L<Math::BigInt>
object. Use C<bstr()> for decimal text. Division requires a zero
remainder, so C<12 / 3> succeeds and C<3 / 2> follows L</on_error>
handling. Use binary64 when the formula requires fractional results.

=head2 max_abs

Sets the inclusive magnitude limit for each operand and result. In
binary64 mode, the limit must be positive and finite. The check compares
binary64 values after conversion or arithmetic. In BigInt mode, an
optional limit must be a positive decimal integer or finite BigInt.
Omit it to use arbitrary-precision integer arithmetic without a
magnitude limit.

Invalid constructor options and unsupported binary64 construction
conditions raise exceptions.

=head2 on_error

Sets the result of L</calculate()> when it encounters a syntax, arithmetic,
or missing-variable error.

Supply a scalar value, such as C<0> or C<undef>, or a code reference that
receives the error message. L</calculate()> stops at the first error and
returns the configured value or the callback's result.

When this option is omitted, L</calculate()> throws an exception.

=head2 on_missing_token

Specifies a replacement for a variable whose value was omitted from
L</calculate()>. Supply a scalar value or a code reference that receives
the variable name and returns the replacement value.

When the option is omitted, missing variables follow L</on_error> handling.

=head1 METHODS

=head2 new()

Creates a formula object.

    my $df = Data::Formula->new(
        formula   => 'var212 - var213 * var314 + var354',
    );

=head2 used_variables()

Returns an array reference of variable tokens in formula order, including
repeated occurrences. It scans the tokens even when the formula has a
syntax error.

=head2 syntax_error()

Returns C<undef> for valid syntax or the same syntax error message that
L</calculate()> passes to its error handler. It parses the formula without
evaluating it, looking up variables, or calling the error handler.

=head2 calculate()

Evaluates the formula using the supplied variable values and returns the
result. Numeric literals take precedence over variable names. An explicitly
supplied C<undef> variable value counts as zero. See L</on_error> and
L</on_missing_token> for error handling and missing variables.

=head1 AUTHOR

Jozef Kutej, C<< <jkutej at cpan.org> >>

=head1 CONTRIBUTORS

The following people have contributed to Data::Formula by committing code,
sending patches, reporting bugs, asking questions, offering advice, nitpicking,
chatting on IRC, or commenting on my blog (in no particular order).

    Andrea Pavlovic
    Thomas Klausner

=head1 THANKS

Thanks to L<VÖV - Verband Österreichischer Volkshochschulen|http://www.vhs.or.at/>
for sponsoring the development of this module.

=head1 LICENSE AND COPYRIGHT

This program is free software. You can redistribute it, modify it, or both
under either the terms of the GNU General Public License as published by the
Free Software Foundation or the terms of the Artistic License.

See http://dev.perl.org/licenses/ for more information.

=cut
