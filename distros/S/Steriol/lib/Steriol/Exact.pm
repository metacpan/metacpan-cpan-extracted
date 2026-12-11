package Steriol::Exact;

use v5.36;
use strict;
use warnings;
use Carp ();
use Scalar::Util qw(blessed);
use Math::BigInt ();
use Math::BigRat ();
use Math::BigFloat ();

our $VERSION = '0.002';

# The operation table of num.exact: id, OpenMath symbol, minimum and
# maximum argument count (undef: no maximum).
our @OPS = (
    [ 1,  'arith1.plus',        2, undef ],
    [ 2,  'arith1.minus',       2, 2 ],
    [ 3,  'arith1.times',       2, undef ],
    [ 4,  'arith1.divide',      2, 2 ],
    [ 5,  'arith1.power',       2, 2 ],
    [ 6,  'arith1.root',        2, 2 ],
    [ 7,  'arith1.unary_minus', 1, 1 ],
    [ 8,  'arith1.abs',         1, 1 ],
    [ 9,  'nums1.pi',           0, 0 ],
    [ 10, 'nums1.e',            0, 0 ],
    [ 11, 'transc1.ln',         1, 1 ],
    [ 12, 'transc1.exp',        1, 1 ],
    [ 13, 'nums1.gamma',        0, 0 ],
);
our (%OP_BY_ID, %OP_BY_NAME);
for my $op (@OPS) {
    my %h; @h{qw(id name min max)} = @$op;
    $OP_BY_ID{ $h{id} }     = \%h;
    $OP_BY_NAME{ $h{name} } = \%h;
}

use overload
    '""'     => sub ($self, @) { $self->as_string },
    '0+'     => \&_numeric_use,
    'bool'   => sub { 1 },
    fallback => 1;

sub _numeric_use ($self, @) {
    Carp::croak('Steriol::Exact: numeric use of the exact value ' . $self->as_string
        . ' would lose exactness; call ->approx($digits) for a Math::BigFloat');
}

# --- construction ------------------------------------------------------

sub _is_int ($x) {
    return 1 if blessed($x) && $x->isa('Math::BigInt') && !$x->isa('Math::BigFloat') && $x->is_int;
    return 0 if ref $x;
    return defined $x && $x =~ /\A-?[0-9]+\z/;
}

sub _is_rat ($x) {
    return blessed($x) && $x->isa('Math::BigRat') && !$x->is_inf && !$x->is_nan;
}

sub _is_arg ($x) {
    return _is_int($x) || _is_rat($x) || (blessed($x) && $x->isa(__PACKAGE__));
}

sub new ($class, $op, @args) {
    my $o = $OP_BY_NAME{$op} // (($op // '') =~ /\A[0-9]+\z/ ? $OP_BY_ID{$op} : undef)
        // Carp::croak("Steriol::Exact: unknown operation '" . ($op // 'undef') . "'");
    my $n = @args;
    Carp::croak("Steriol::Exact: $o->{name} takes at least $o->{min} arguments, not $n")
        if $n < $o->{min};
    Carp::croak("Steriol::Exact: $o->{name} takes at most $o->{max} arguments, not $n")
        if defined $o->{max} && $n > $o->{max};
    for my $i (0 .. $#args) {
        my $a = $args[$i];
        Carp::croak("Steriol::Exact: argument $i of $o->{name} is not an integer, a Math::BigRat or a Steriol::Exact")
            unless _is_arg($a);
    }
    if ($o->{name} eq 'arith1.power') {
        Carp::croak('Steriol::Exact: the exponent of arith1.power is an integer or a Math::BigRat')
            unless _is_int($args[1]) || _is_rat($args[1]);
    }
    if ($o->{name} eq 'arith1.root') {
        Carp::croak('Steriol::Exact: the degree of arith1.root is an integer of at least 2')
            unless _is_int($args[1]) && $args[1] >= 2;
    }
    return bless { op => $o->{id}, args => [@args] }, $class;
}

sub pi    ($class) { $class->new('nums1.pi') }
sub e     ($class) { $class->new('nums1.e') }
sub gamma ($class) { $class->new('nums1.gamma') }

sub plus        ($class, @x)     { $class->new('arith1.plus', @x) }
sub minus       ($class, $x, $y) { $class->new('arith1.minus', $x, $y) }
sub times       ($class, @x)     { $class->new('arith1.times', @x) }
sub divide      ($class, $x, $y) { $class->new('arith1.divide', $x, $y) }
sub power       ($class, $x, $q) { $class->new('arith1.power', $x, $q) }
sub root        ($class, $x, $n) { $class->new('arith1.root', $x, $n) }
sub sqrt        ($class, $x)     { $class->new('arith1.root', $x, 2) }
sub unary_minus ($class, $x)     { $class->new('arith1.unary_minus', $x) }
sub abs         ($class, $x)     { $class->new('arith1.abs', $x) }
sub exp         ($class, $x)     { $class->new('transc1.exp', $x) }
sub ln          ($class, $x)     { $class->new('transc1.ln', $x) }

# --- access -----------------------------------------------------------

sub op    ($self) { $OP_BY_ID{ $self->{op} }{name} }
sub op_id ($self) { $self->{op} }
sub args  ($self) { @{ $self->{args} } }

# --- rud1 syntax ------------------------------------------------------

# Precedence levels: 1 sum, 2 product, 3 unary minus, 4 power, 5 atom.
sub _show ($x) {
    if (blessed($x) && $x->isa(__PACKAGE__)) {
        return $x->_show_tree;
    }
    if (_is_rat($x)) {
        return ("$x", 5) if $x->is_int && $x >= 0;
        return ("$x", 3) if $x->is_int;
        return ("$x", $x < 0 ? 1 : 2);
    }
    return ("$x", $x < 0 ? 3 : 5);
}

sub _wrap ($s, $level, $min) { $level < $min ? "($s)" : $s }

sub _show_tree ($self) {
    my $name = $self->op;
    my @a    = $self->args;
    if ($name eq 'arith1.plus') {
        my ($s, $l) = _show($a[0]);
        my $out = _wrap($s, $l, 1);
        for my $x (@a[ 1 .. $#a ]) {
            my ($t, $m) = _show($x);
            $out .= ' + ' . _wrap($t, $m, 2);
        }
        return ($out, 1);
    }
    if ($name eq 'arith1.minus') {
        my ($s, $l) = _show($a[0]);
        my ($t, $m) = _show($a[1]);
        return (_wrap($s, $l, 1) . ' - ' . _wrap($t, $m, 2), 1);
    }
    if ($name eq 'arith1.times') {
        return (join(' * ', map { _wrap((_show($_))[0], (_show($_))[1], 2) } @a), 2);
    }
    if ($name eq 'arith1.divide') {
        my ($s, $l) = _show($a[0]);
        my ($t, $m) = _show($a[1]);
        return (_wrap($s, $l, 2) . ' / ' . _wrap($t, $m, 4), 2);
    }
    if ($name eq 'arith1.power') {
        my ($s, $l) = _show($a[0]);
        my ($t, $m) = _show($a[1]);
        return (_wrap($s, $l, 5) . '^' . _wrap($t, $m, 5), 4);
    }
    if ($name eq 'arith1.root') {
        my ($s) = _show($a[0]);
        return ("sqrt($s)", 5) if $a[1] == 2;
        my ($r, $l) = _show($a[0]);
        return (_wrap($r, $l, 5) . "^(1/$a[1])", 4);
    }
    if ($name eq 'arith1.unary_minus') {
        my ($s, $l) = _show($a[0]);
        return ('-' . _wrap($s, $l, 4), 3);
    }
    my %fn = ('arith1.abs' => 'abs', 'transc1.exp' => 'exp', 'transc1.ln' => 'log');
    return ($fn{$name} . '(' . (_show($a[0]))[0] . ')', 5) if $fn{$name};
    return ('Pi', 5)     if $name eq 'nums1.pi';
    return ('exp(1)', 5) if $name eq 'nums1.e';
    return ('Euler', 5)  if $name eq 'nums1.gamma';
    Carp::croak("Steriol::Exact: no rud1 spelling for $name");
}

sub as_string ($self) { ($self->_show_tree)[0] }

# --- approximation ----------------------------------------------------

sub approx ($self, $digits = 40) {
    Carp::croak('Steriol::Exact: ->approx takes a positive whole number of digits')
        unless defined $digits && $digits =~ /\A[1-9][0-9]*\z/;
    my $p = $digits + 10 + int($digits / 10);
    my $v = _approx($self, $p);
    return $v->bround($digits);
}

sub _bf ($x, $p) {
    if (_is_rat($x)) {
        return Math::BigFloat->new($x->numerator)->bdiv(Math::BigFloat->new($x->denominator), $p);
    }
    return Math::BigFloat->new("$x");
}

sub _approx ($x, $p) {
    return _bf($x, $p) unless blessed($x) && $x->isa(__PACKAGE__);
    my $name = $x->op;
    my @a    = $x->args;
    return Math::BigFloat->bpi($p)                 if $name eq 'nums1.pi';
    return Math::BigFloat->new(1)->bexp($p)        if $name eq 'nums1.e';
    return _euler_gamma($p)                        if $name eq 'nums1.gamma';
    my @v = map { _approx($_, $p) } @a;
    if ($name eq 'arith1.plus') {
        my $s = shift @v;
        $s->badd($_) for @v;
        return $s->bround($p);
    }
    return $v[0]->bsub($v[1])->bround($p) if $name eq 'arith1.minus';
    if ($name eq 'arith1.times') {
        my $s = shift @v;
        $s->bmul($_)->bround($p) for @v;
        return $s;
    }
    if ($name eq 'arith1.divide') {
        Carp::croak("Steriol::Exact: division by zero in $x") if $v[1]->is_zero;
        return $v[0]->bdiv($v[1], $p);
    }
    return $v[0]->bneg       if $name eq 'arith1.unary_minus';
    return $v[0]->babs       if $name eq 'arith1.abs';
    return $v[0]->bexp($p)   if $name eq 'transc1.exp';
    if ($name eq 'transc1.ln') {
        Carp::croak("Steriol::Exact: log of a value that is not positive in $x") unless $v[0]->is_pos;
        return $v[0]->blog(undef, $p);
    }
    if ($name eq 'arith1.root') {
        return _rat_power($v[0], Math::BigRat->new("1/$a[1]"), $p, $x);
    }
    if ($name eq 'arith1.power') {
        return _rat_power($v[0], _is_rat($a[1]) ? $a[1] : Math::BigRat->new("$a[1]"), $p, $x);
    }
    Carp::croak("Steriol::Exact: cannot approximate $name");
}

sub _rat_power ($b, $q, $p, $whole) {
    my ($n, $d) = ($q->numerator, $q->denominator);
    if ($b->is_zero) {
        Carp::croak("Steriol::Exact: zero to a power that is not positive in $whole") unless $n > 0;
        return Math::BigFloat->bzero;
    }
    my $neg = $b->is_neg;
    Carp::croak("Steriol::Exact: an even root of a negative value in $whole is not real")
        if $neg && $d->is_even;
    my $r = $b->copy->babs;
    $r = $r->broot(Math::BigFloat->new("$d"), $p) if $d > 1;
    $r = $n->is_neg
        ? Math::BigFloat->new(1)->bdiv($r->bpow(Math::BigFloat->new($n->copy->babs), $p), $p)
        : $r->bpow(Math::BigFloat->new("$n"), $p);
    $r->bneg if $neg && $n->is_odd;
    return $r;
}

# Euler's constant by the Brent-McMillan algorithm B1.
sub _euler_gamma ($p) {
    my $w  = $p + 10;
    my $n  = int($w * 2.302585093 / 4) + 2;
    my $n2 = Math::BigFloat->new($n * $n);
    my $a  = Math::BigFloat->new($n)->blog(undef, $w)->bneg;
    my $b  = Math::BigFloat->new(1);
    my ($u, $v) = ($a->copy, $b->copy);
    my $eps = Math::BigFloat->new("1e-$w");
    for my $k (1 .. 5 * $n) {
        $b = $b->copy->bmul($n2)->bdiv($k * $k, $w);
        $a = $a->copy->bmul($n2)->bdiv($k, $w)->badd($b)->bdiv($k, $w);
        $u->badd($a)->bround($w);
        $v->badd($b)->bround($w);
        last if $k > $n && $b->copy->babs->bcmp($eps->copy->bmul($v)) < 0
            && $a->copy->babs->bcmp($eps->copy->bmul($v)) < 0;
    }
    return $u->bdiv($v, $p);
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Exact - an exact real number as a tree, the value of C<num.exact>

=head1 SYNOPSIS

    use Steriol::Exact;
    use Math::BigRat;

    my $x = Steriol::Exact->sqrt(2);
    print "$x\n";                       # sqrt(2)

    my $y = Steriol::Exact->plus(
        Steriol::Exact->power(2, Math::BigRat->new('1/3')), 1);
    print "$y\n";                       # 2^(1/3) + 1
    print $y->approx(30), "\n";         # 2.25992104989487316476721060728

    my $bad = $x + 1;                   # croaks: use ->approx

=head1 DESCRIPTION

A C<Steriol::Exact> is an exact real number written as an expression tree:
an operation from the table of L<Steriol::Spec/"The EXACT operation table"> applied to
arguments that are integers (native or L<Math::BigInt>), L<Math::BigRat>
rationals or other C<Steriol::Exact> trees. It is how rud1's exact numbers
(C<sqrt(2)>, C<2^(1/3) + 1>, C<Pi>, C<exp(1/2)>, C<log(3)>, C<Euler>, ...)
travel through Steriol. The tree is carried as it is: nothing is
simplified or evaluated on the way.

The operations, with their ids and OpenMath symbols:

    id  OpenMath symbol       arguments           rud1
     1  arith1.plus           2 or more           a + b + ...
     2  arith1.minus          2                   a - b
     3  arith1.times          2 or more           a * b * ...
     4  arith1.divide         2                   a / b
     5  arith1.power          2 (base, exponent)  a^q, q an integer or rational
     6  arith1.root           2 (radicand, n)     sqrt(a), a^(1/n); n >= 2
     7  arith1.unary_minus    1                   -a
     8  arith1.abs            1                   abs(a)
     9  nums1.pi              0                   Pi
    10  nums1.e               0                   exp(1)
    11  transc1.ln            1                   log(a)
    12  transc1.exp           1                   exp(a)
    13  nums1.gamma           0                   Euler

=head2 Never silently lossy

A C<Steriol::Exact> has no numeric value in Perl: using it as a number
(C<+>, C<==>, C<sqrt>, C<0+>, ...) croaks with a message that points to
L</approx>. Stringification gives the rud1 spelling; it is exact.

=head1 CONSTRUCTORS

=head2 new

    my $x = Steriol::Exact->new('arith1.root', 2, 2);
    my $y = Steriol::Exact->new(6, 2, 2);          # the same, by op id

Checks the operation, the number of arguments and their kinds.

=head2 pi, e, gamma

The constants: C<nums1.pi>, C<nums1.e>, C<nums1.gamma> (Euler's constant).

=head2 plus, minus, times, divide, power, root, sqrt, unary_minus, abs, exp, ln

Shorthands for L</new> with the operation of the same name;
C<sqrt($x)> is C<root($x, 2)>, and C<ln> is the natural logarithm
(C<transc1.ln>, written C<log> in rud1).

=head1 METHODS

=head2 op

The OpenMath symbol of the root operation, such as C<arith1.root>.

=head2 op_id

Its id in the C<num.exact> table.

=head2 args

The list of arguments.

=head2 as_string

The rud1 spelling, also given by stringification. Parentheses are added
only where precedence needs them; C<root($x, 2)> shows as C<sqrt(x)> and
C<root($x, $n)> as C<x^(1/n)>.

=head2 approx

    my $bigfloat = $x->approx($digits);

A L<Math::BigFloat> rounded to C<$digits> significant digits (default 40).
It works with guard digits, but it is an approximation, not a certified
enclosure: a sum that nearly cancels can lose digits. Croaks on a value
that is not real (an even root or the logarithm of a negative number, a
division by zero).

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec>, the OpenMath content dictionaries
L<arith1|https://openmath.org/cd/arith1.html>,
L<transc1|https://openmath.org/cd/transc1.html> and
L<nums1|https://openmath.org/cd/nums1.html>, and
L<rud1|https://rud1-lang.org>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
