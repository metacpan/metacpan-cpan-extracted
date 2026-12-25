package Number::WithError;

use 5.008;
use strict;
use warnings;
use Math::BigFloat;
use Scalar::Util ();

our $VERSION = '1.11';

use base 'Exporter';
our @EXPORT_OK = qw(
  witherror
  witherror_big
);
our %EXPORT_TAGS = (
  all => \@EXPORT_OK,
);

our $CFloat = qr/[+-]?(?=\d|\.\d)\d*(?:\.\d*)?(?:[Ee][+-]?\d+)?/;
our $CFloatCapture = qr/([+-]?)(?=\d|\.\d)(\d*)(\.\d*)?([Ee][+-]?\d+)?/;
our $ROUNDING_MODE = 'default';

# define function "tan"
#use Math::Symbolic;
#use Math::SymbolicX::Inline <<'HERE';
#HERE
#my_tan = tan(arg0)
sub _my_tan { return CORE::sin($_[0]) / CORE::cos($_[0]) }

sub _ARRAY0 ($)
{
    return ref $_[0] eq 'ARRAY' ? $_[0] : undef;
}

sub _INSTANCE ($$)
{
    return (Scalar::Util::blessed($_[0]) and $_[0]->isa($_[1])) ? $_[0] : undef;
}

sub _is_valid_num {
    my ($v) = @_;
    return 0 unless defined $v;
    return 1 if _INSTANCE($v, 'Math::BigFloat');
    return ($v =~ /^\s*$CFloat\s*$/) ? 1 : 0;
}

sub _coerce {
    my ($o1, $o2) = @_;
    return $o2 if _INSTANCE($o2, 'Number::WithError');
    return _INSTANCE($o1->{num}, 'Math::BigFloat')
        ? $o1->new_big($o2)
        : $o1->new($o2);
}

sub _exp_val {
    my ($x) = @_;
    return _INSTANCE($x, 'Math::BigFloat') ? $x->copy->bexp() : CORE::exp($x);
}

sub _atan2_val {
    my ($y, $x) = @_;
    if (_INSTANCE($y, 'Math::BigFloat') || _INSTANCE($x, 'Math::BigFloat')) {
        my $by = _INSTANCE($y, 'Math::BigFloat') ? $y->copy() : Math::BigFloat->new($y);
        my $bx = _INSTANCE($x, 'Math::BigFloat') ? $x->copy() : Math::BigFloat->new($x);
        return Math::BigFloat::batan2($by, $bx);
    }
    return CORE::atan2($y, $x);
}

sub _has_nonzero_err {
    my ($errs) = @_;
    foreach my $e (@$errs) {
        next unless defined $e;
        if (_ARRAY0($e)) {
            return 1 if ($e->[0] || 0) != 0 || ($e->[1] || 0) != 0;
        }
        else {
            return 1 if $e != 0;
        }
    }
    return 0;
}

sub _hypot {
    my ($x, $y) = @_;
    my $ax = CORE::abs($x);
    my $ay = CORE::abs($y);
    return $ay if $ax == 0;
    return $ax if $ay == 0;
    if ($ax < $ay) {
        my $r = $ax / $ay;
        return $ay * CORE::sqrt(1 + $r * $r);
    }
    my $r = $ay / $ax;
    return $ax * CORE::sqrt(1 + $r * $r);
}

sub _prop_bin {
    my ($e1, $e2, $d1, $d2) = @_;
    my $ad1   = CORE::abs($d1);
    my $ad2   = CORE::abs($d2);
    my $flip1 = $d1 < 0 ? 1 : 0;
    my $flip2 = $d2 < 0 ? 1 : 0;

    my $l1   = $#$e1;
    my $l2   = $#$e2;
    my $len  = $l1 > $l2 ? $l1 : $l2;
    my $errs = [];

    foreach my $i (0 .. $len) {
        my $le1  = defined($e1->[$i]) ? $e1->[$i] : 0;
        my $le2  = defined($e2->[$i]) ? $e2->[$i] : 0;
        my $ary1 = _ARRAY0($le1);
        my $ary2 = _ARRAY0($le2);

        if (!$ary1 && !$ary2) {
            push @$errs, _hypot($ad1 * $le1, $ad2 * $le2);
        }
        else {
            my ($u1, $lo1) = $ary1
                ? ($flip1 ? ($le1->[1], $le1->[0]) : ($le1->[0], $le1->[1]))
                : ($le1, $le1);
            my ($u2, $lo2) = $ary2
                ? ($flip2 ? ($le2->[1], $le2->[0]) : ($le2->[0], $le2->[1]))
                : ($le2, $le2);
            push @$errs, [ _hypot($ad1 * $u1, $ad2 * $u2), _hypot($ad1 * $lo1, $ad2 * $lo2) ];
        }
    }
    return $errs;
}

sub _prop_unary {
    my ($e1, $d1) = @_;
    my $ad1  = CORE::abs($d1);
    my $flip = $d1 < 0 ? 1 : 0;
    my $errs = [];
    foreach my $le1 (@$e1) {
        my $v = defined($le1) ? $le1 : 0;
        if (_ARRAY0($v)) {
            my ($u, $l) = $flip ? ($v->[1], $v->[0]) : ($v->[0], $v->[1]);
            push @$errs, [ $ad1 * $u, $ad1 * $l ];
        }
        else {
            push @$errs, $ad1 * $v;
        }
    }
    return $errs;
}

=head1 NAME

Number::WithError - Numbers with error propagation and scientific rounding

=head1 SYNOPSIS

  use Number::WithError;
  
  my $num = Number::WithError->new(5.647, 0.31);
  print $num . "\n";
  # prints '5.65e+00 +/- 3.1e-01'
  # (I.e. it automatically does scientific rounding)
  
  my $another = $num * 3;
  print $another . "\n";
  # propagates the error assuming gaussian errors
  # prints '1.69e+01 +/- 9.3e-01'
  
  # trigonometric functions also work:
  print sin($another) . "\n";
  # prints '-9.4e-01 +/- 3.1e-01'
  
  my $third = $another ** $num;
  print $third. "\n";
  # propagates both errors into one.
  # prints '8.7e+06 +/- 8.1e+06'
  
  # shortcut for the constructor:
  use Number::WithError 'witherror';
  $num = witherror('0.00032678', ['2.5e-5', '3e-5'], 5e-6);
  # can deal with any number of errors, even with asymmetric errors
  print $num . "\n";
  # prints '3.268e-04 + 2.50e-05 - 3.00e-05 +/- 5.0e-06'
  # Note: It may be annoying that they don't all have the same
  # exponent, but they *do* all have the same significant digit!

=head1 DESCRIPTION

This class is a container class for numbers with a number of associated
symmetric and asymmetric errors. It overloads practically all common
arithmetic operations and trigonometric functions to propagate the
errors. It can do proper scientific rounding (as explained in more
detail below in the documentation of the C<significant_digit()> method).

You can use L<Math::BigFloat> objects as the internal representation
of numbers in order to support arbitrary precision calculations.

Errors are propagated using Gaussian error propagation.

With a notable exception, the test suite covers way over ninety percent of
the code. The remaining holes are mostly difficult-to-test corner cases and
sanity tests. The comparison routines are the exception
for which there will be more extensive tests in a future release.

=head1 OVERLOADED INTERFACE

This module uses L<overload> to enable the use of the ordinary Perl arithmetic
operators on objects. All overloaded operations are also available via
methods. Here is a list of overloaded operators and the equivalent methods.
The assignment forms of arithmetic operators (e.g. C<+=>) are available
if their normal counterpart is overloaded.

=over 2

=item *

Addition: C<$x + $y> implemented by the C<$x-E<gt>add($y)> method.

=item *

Increment: C<$x++> implemented by the C<$x-E<gt>add(1)> method.

=item *

Subtraction: C<$x - $y> implemented by the C<$x-E<gt>subtract($y)> method

=item *

Decrement: C<$x--> implemented by the C<$x-E<gt>subtract(1)> method.

=item *

Multiplication: C<$x * $y> implemented by the C<$x-E<gt>multiply($y)> method.

=item *

Division: C<$x / $y> implemented by the C<$x-E<gt>divide($y)> method.

=item *

Exponentiation: C<$x ** $y> implemented by the C<$x-E<gt>exponentiate($y)> method.

=item *

Sine: C<sin($x)> implemented by the C<$x-E<gt>sin()> method.

=item *

Cosine: C<cos($x)> implemented by the C<$x-E<gt>cos()> method.

=item *

Stringification C<"$x"> is implemented by the C<$x-E<gt>round()> method.

=item *

Cast to a number (i.e. numeric context) is implemented by the C<$x-E<gt>number()> method.

=item *

Boolean context is implemented via numeric context (C<0 + $x-E<gt>number()>).

=item *

Unary minus C<-$x> is implemented via subtraction from zero (C<0 - $x>).

=item *

Logical not is implemented via a boolean context.

=item *

Absolute value C<abs($x)> is implemented via C<$x-E<gt>abs()>.

=item *

Natural logarithm C<log($x)> is implemented via C<$x-E<gt>log()>.

=item *

Square Root C<sqrt($x)> is implemented via C<$x-E<gt>sqrt()>.

=item *

Two-argument arc tangent C<atan2($y, $x)> is implemented via C<$y-E<gt>atan2($x)>.

=item *

Numeric comparison operators C<$x == $y>, C<$x != $y>, etc. are implemented via C<$x-E<gt>numeric_cmp($y)>.

=item *

String comparison operators C<$x eq $y>, C<$x ne $y>, etc. are implemented via C<$x-E<gt>full_cmp($y)>. They might not do what you expect. Please read the documentation.

=back

Here's a list of overloadable operations that aren't overloaded in the context of
this module:

  << >> x . & ^ | int

=head1 CONSTRUCTORS

All constructors accept L<Math::BigFloat> objects in place of numbers.

=head2 new

This is the basic constructor for C<Number::WithError> objects.

New objects can be created in one of two ways:

=over 2

=item *

The first argument is expected to be the number itself. Then come
zero or more errors. Errors can either be a number, a reference to
an array of two numbers, or C<undef>. In the former case, the number
is treated as an uncertainty which has the same magnitude in both
directions. (I.e. C<+/- x>) In case of an array reference, the first
number is treated as the upper error boundary and the second as the
lower boundary. (I.e. C<+x, -y>) C<undef> is treated as zero error.

=item *

The second way to create objects is passing a single string to the
constructor which is efficiently parsed into a number and any number
of errors. I'll explain the format with an example:

  133.14e-5 +/- .1e-4 + 0.00002 - 1.0e-5 +/- .2e-4

In this example, the first number is parsed as the actual number.
The following number is treated as a symmetric error (C<.1e-4>)
The two following numbers are treated as the upper and lower
boundary for a single error. Then comes another ordinary error.
It is also legal to define the lower boundary of an error before
the upper boundary. (I.e. C<-1.0e-5 +0.00002>)

Whitespace is insignificant.

For the sake of completeness, I'll mention the regular expression
that is used to match numbers. It's taken from the official Perl
FAQ to match floating point numbers:

  [+-]?(?=\d|\.\d)\d*(?:\.\d*)?(?:[Ee][+-]?\d+)?

Don't worry if you don't understand it. Just run a few tests to
see if it'll accept your numbers. Or go read C<perldoc -q float>
or pick up a book on C and read up on how they define floating
point numbers.

=back

Note that trailing zeros in input strings do not imply an implicit error
magnitude; specify errors explicitly if needed.

The constructor returns a new object of this class or undef if
something went wrong.

=cut

sub new {
  my $proto = shift;
  my $class = ref($proto)||$proto;

  # clone
  if (ref($proto) and not @_) {
    my $num = $proto->{num};
    $num = $num->copy() if ref($num);
    my $err =  [];
    foreach (@{$proto->{errors}}) {
      push @$err, ref($_) eq 'ARRAY' ? [map {ref($_) ? $_->copy() : $_} @$_] : (ref($_) ? $_->copy() : $_)
    }
    return bless {num => $num, errors => $err} => $class;
  }

  return undef if not @_;

  my $num = shift;
  return undef if not defined $num;

  if (not @_) {
    if (_INSTANCE($num, 'Math::BigFloat')) {
      return bless { num => $num->copy(), errors => [] } => $class;
    }
    return _parse_string($num, $class);
  }

  return undef unless _is_valid_num($num);

  my $errors = [];
  my $self = {
    num => $num,
    errors => $errors,
  };
  bless $self => $class;


  while (@_) {
    my $err = shift;
    if (_ARRAY0($err)) {
      if (@$err == 0) {
        push @$errors, 0;
      }
      elsif (@$err == 1) {
        return undef if defined($err->[0]) && !_is_valid_num($err->[0]);
        push @$errors, defined($err->[0]) ? CORE::abs($err->[0]) : 0;
      }
      else {
        return undef if defined($err->[0]) && !_is_valid_num($err->[0]);
        return undef if defined($err->[1]) && !_is_valid_num($err->[1]);
        push @$errors, [
          defined($err->[0]) ? CORE::abs($err->[0]) : 0,
          defined($err->[1]) ? CORE::abs($err->[1]) : 0,
        ];
      }
    }
    else {
      return undef if defined($err) && !_is_valid_num($err);
      push @$errors, defined($err) ? CORE::abs($err) : 0;
    }
  }

  return $self;
}


# This parses a string into an object
sub _parse_string {
  my $str = shift;
  my $class = shift;

  return undef unless $str =~ /\G\s*($CFloat)/cg;
  my $num = $1;
  my $err = [];
  while (1) {
    if ($str =~ /\G \s* \+ \s* \/ \s* \- \s* ($CFloat)/cgx) {
      push @$err, CORE::abs($1);
    }
    elsif ($str =~ /\G \s* \+ \s* ($CFloat) \s* \- \s* ($CFloat)/cgx) {
      push @$err, [CORE::abs($1), CORE::abs($2)];
    }
    elsif ($str =~ /\G \s* \- \s* ($CFloat) \s* \+ \s* ($CFloat)/cgx) {
      push @$err, [CORE::abs($2), CORE::abs($1)];
    }
    else {
      last;
    }
  }
  return undef unless $str =~ /\G\s*\z/cg;
  return bless { num => $num, errors => $err } => $class;
}

=head2 new_big

This is an alternative constructor for C<Number::WithError>
objects. It works exactly like C<new> except that it makes all
internal numbers instances of C<Math::BigFloat> for high precision
calculations.

=cut

sub new_big {
  my $class = shift;
  if (@_ > 1) {
    my $num = shift;
    $num = Math::BigFloat->new($num)
      if defined $num and not _INSTANCE($num, 'Math::BigFloat');
    my @args = ($num);
    foreach my $e (@_) {
      if (_ARRAY0($e)) {
        push @args, [
          map {
            defined($_)
              ? (_INSTANCE($_, 'Math::BigFloat') ? $_ : Math::BigFloat->new($_))
              : undef
          } @$e
        ];
      }
      else {
        push @args, defined($e)
          ? (_INSTANCE($e, 'Math::BigFloat') ? $e : Math::BigFloat->new($e))
          : undef;
      }
    }
    return $class->new(@args);
  }

  my $obj = $class->new(@_);

  return undef if not defined $obj;

  $obj->{num} = Math::BigFloat->new($obj->{num});

  foreach my $e (@{$obj->{errors}}) {
    if (_ARRAY0($e)) {
      @$e = map { Math::BigFloat->new($_) } @$e;
    }
    else {
      $e = Math::BigFloat->new($e);
    }
  }
  return $obj;
}


=head2 witherror

This constructor is B<not> a method. It is a subroutine that
can be exported to your namespace on demand. It works exactly
as the C<new()> method except it's a subroutine and shorter.

I'm normally not for this kind of shortcut in object-oriented
code, but if you have to create a large number of
C<Number::WithError> numbers, you'll appreciate it. Trust
me.

Note to authors of subclasses: If you inherit from this module,
you'll need to implement your own C<witherror()> because otherwise,
it will still return objects of this class, not your subclass.

=cut

sub witherror {  Number::WithError->new(@_) }


=head2 witherror_big

This is also B<not> a method. It does the same as C<witherror()>.
It can also be optionally be exported to your namespace.

It uses the C<new_big> constructor instead of the C<new>
constructor used by C<witherror()>.

=cut

sub witherror_big { Number::WithError->new_big(@_) }


# This is a helper routine which applies the code ref it
# expects as last argument to the rest of its arguments after
# making sure the second argument is an object.
sub _apply {
  my $self = shift;
  my $sub  = pop;
  my $obj;
  if ( _INSTANCE($_[0], 'Number::WithError') ) {
    $obj = shift;
  }
  else {
    $obj = _INSTANCE($self->{num}, 'Math::BigFloat')
      ? $self->new_big(@_)
      : $self->new(@_);
  }
  return undef if not defined $obj;

  return $sub->($self, $obj, 0);
}


#########################################################

=head1 ARITHMETIC METHODS

All of these methods implement an arithmetic operation on the
object and the method's first parameter.

The methods aren't mutators. That means they don't modify the
object itself, but return the result of the operation as a
new object.

All of the methods accept either a plain number,
a C<Number::WithError> object or anything that
is understood by the constructors as argument,

All errors are correctly propagated using Gaussian Error
Propagation. The formulae used for this are mentioned in the
individual methods' documentation.

=head2 add

Adds the object B<a> and the argument B<b>. Returns a new object B<c>.

Formula: C<c = a + b>

Error Propagation: C<err_c = sqrt( err_a^2 + err_b^2 )>

=cut

sub add { push @_, \&_addition; goto &_apply; }

sub _addition {
  my $o1 = shift;
  my $o2 = shift;
  my $switch = shift;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my $e1 = $o1->{errors};
  my $e2 = $o2->{errors};
  my $n1 = $o1->{num};
  my $n2 = $o2->{num};

  my $res = {};
  $res->{num} = $n1 + $n2;
  my $errs = _prop_bin($e1, $e2, 1, 1);
  $res->{errors} = $errs;

  if (not defined $switch) {
    $o1->{errors} = $errs;
    $o1->{num} = $res->{num};
    return $o1;
  }
  else {
    bless $res => ref($o1);
    return $res;
  }
}

#########################################################

=head2 subtract

Subtracts the argument B<b> from the object B<a>. Returns a new object B<c>.

Formula: C<c = a - b>

Error Propagation: C<err_c = sqrt( err_a^2 + err_b^2 )>

=cut

sub subtract { push @_, \&_subtraction; goto &_apply; }

sub _subtraction {
  my $o1 = shift;
  my $o2 = shift;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my $switch = shift;

  my $e1 = $o1->{errors};
  my $e2 = $o2->{errors};
  my $n1 = $o1->{num};
  my $n2 = $o2->{num};

  my $res = {};

  if ($switch) {
    ($n1, $n2) = ($n2, $n1);
    ($e1, $e2) = ($e2, $e1);
  }
  $res->{num} = $n1 - $n2;
  my $errs = _prop_bin($e1, $e2, 1, -1);
  $res->{errors} = $errs;

  if (not defined $switch) {
    $o1->{errors} = $errs;
    $o1->{num} = $res->{num};
    return $o1;
  }
  else {
    bless $res => ref($o1);
    return $res;
  }
}

#########################################################

=head2 multiply

Multiplies the object B<a> and the argument B<b>. Returns a new object B<c>.

Formula: C<c = a * b>

Error Propagation: C<err_c = sqrt( b^2 * err_a^2 + a^2 * err_b^2 )>

=cut

sub multiply { push @_, \&_multiplication; goto &_apply; }

sub _multiplication {
  my $o1 = shift;
  my $o2 = shift;
  my $switch = shift;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my $e1 = $o1->{errors};
  my $e2 = $o2->{errors};
  my $n1 = $o1->{num};
  my $n2 = $o2->{num};

  my $res = {};
  $res->{num} = $n1 * $n2;
  my $errs = _prop_bin($e1, $e2, $n2, $n1);
  $res->{errors} = $errs;

  if (not defined $switch) {
    $o1->{errors} = $errs;
    $o1->{num} = $res->{num};
    return $o1;
  }
  else {
    bless $res => ref($o1);
    return $res;
  }
}

#########################################################

=head2 divide

Divides the object B<a> by the argument B<b>. Returns a new object B<c>,
or C<undef> if B<b> is zero or invalid.

Formula: C<c = a / b>

Error Propagation: C<err-c = sqrt( err_a^2 / b^2 + a^2 * err_b^2 / b^4 )>

=cut

sub divide { push @_, \&_division; goto &_apply; }

sub _division {
  my $o1 = shift;
  my $o2 = shift;
  my $switch = shift;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my $e1 = $o1->{errors};
  my $e2 = $o2->{errors};
  my $n1 = $o1->{num};
  my $n2 = $o2->{num};

  my $res = {};

  if ($switch) {
    ($n1, $n2) = ($n2, $n1);
    ($e1, $e2) = ($e2, $e1);
  }

  return undef if $n2 == 0;

  $res->{num} = $n1 / $n2;
  my $errs = _prop_bin($e1, $e2, 1 / $n2, -$res->{num} / $n2);
  $res->{errors} = $errs;

  if (not defined $switch) {
    $o1->{errors} = $errs;
    $o1->{num} = $res->{num};
    return $o1;
  }
  else {
    bless $res => ref($o1);
    return $res;
  }
}

###################################

=head2 exponentiate

Raises the object B<a> to the power of the argument B<b>. Returns a new object B<c>.
Returns C<undef> if B<a> is negative (unless B<b> is an exact integer with zero
error) or if B<a> is zero with a negative exponent or non-zero exponent error.

Also, please have a look at the error propagation formula below. Exponentiation and
logarithms are operations that can become numerically unstable very easily.

Formula: C<c = a ^ b>

Error Propagation: C<err-c = sqrt( b^2 * a^(2*(b-1)) * err_a^2 + ln(a)^2 * a^(2*b) * err_b^2 )>

=cut

sub exponentiate { push @_, \&_exponentiation; goto &_apply; }

sub _exponentiation {
  my $o1 = shift;
  my $o2 = shift;
  my $switch = shift;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my $e1 = $o1->{errors};
  my $e2 = $o2->{errors};
  my $n1 = $o1->{num};
  my $n2 = $o2->{num};

  my $errs = [];
  my $res = {errors => $errs};

  if ($switch) {
    ($n1, $n2) = ($n2, $n1);
    ($e1, $e2) = ($e2, $e1);
  }

  my $neg_int_pow = 0;
  if ($n1 < 0) {
    if (!_has_nonzero_err($e2) && $n2 == int($n2)) {
      $neg_int_pow = 1;
    }
    else {
      return undef;
    }
  }
  if ($n1 == 0) {
    return undef if $n2 < 0;
    return undef if _has_nonzero_err($e2);
    return undef if $n2 > 0 && $n2 < 1 && _has_nonzero_err($e1);
  }

  $res->{num} = $n1 ** $n2;

  my ($sh1, $sh2);
  if ($n1 == 0) {
    $sh1 = ($n2 == 1) ? 1 : 0;
    $sh2 = 0;
  }
  elsif ($neg_int_pow) {
    $sh1 = ($n2 == 0) ? 0 : ($n2 * $n1**($n2 - 1));
    $sh2 = 0;
  }
  else {
    $sh1 = $n2*$n1**($n2-1);
    $sh2 = CORE::log($n1)*$n1**$n2;
  }

  $errs = _prop_bin($e1, $e2, $sh1, $sh2);
  $res->{errors} = $errs;

  if (not defined $switch) {
    $o1->{errors} = $errs;
    $o1->{num} = $res->{num};
    return $o1;
  }
  else {
    bless $res => ref($o1);
    return $res;
  }

}

###################################

=head1 METHODS FOR BUILTIN FUNCTIONS

These methods calculate functions of the object and return the result
as a new object.

=head2 sqrt

Calculates the square root of the object B<a> and returns the result as a new object B<c>.
Returns undef if B<a> is negative.

Formula: C<c = sqrt(a)>

Error Propagation: C<err-c = sqrt( err-a^2 / (2*sqrt(a))^2 ) = abs( err-a / (2*sqrt(a)) )>

=cut

sub sqrt {
  my $o1 = shift;

  my $e1 = $o1->{errors};
  my $n1 = $o1->{num};

  return undef if $n1 < 0;
  return undef if $n1 == 0 && _has_nonzero_err($e1);

  my $errs = [];
  my $res = {errors => $errs};

  $res->{num} = CORE::sqrt($n1);
  $res->{errors} = ($n1 == 0) ? _prop_unary($e1, 0) : _prop_unary($e1, 1 / (2 * $res->{num}));

  bless $res => ref($o1);
  return $res;
}

######################################

=head2 log

Calculates the natural logarithm of an object B<a>. Returns a new object B<c>.
If B<a> is negative, the function returns undef.

Formula: C<c = log(a)>

Error Propagation: C<err-c = sqrt( err-a^2 / a^2 ) = abs( err-a / a )>

=cut

sub log {
  my $o1 = shift;

  my $e1 = $o1->{errors};
  my $n1 = $o1->{num};
  return undef if $n1 <= 0;

  my $errs = [];
  my $res = {errors => $errs};

  $res->{num} = CORE::log($n1);
  $res->{errors} = _prop_unary($e1, 1 / $n1);

  bless $res => ref($o1);
  return $res;
}

###################################

=head2 sin

Calculates the sine of the object B<a> and returns the result as a new object B<c>.

Formula: C<c = sin(a)>

Error Propagation: C<err-c = sqrt( cos(a)^2 * err-a^2 ) = abs( cos(a) * err-a )>

=cut

sub sin {
  my $o1 = shift;

  my $e1 = $o1->{errors};
  my $n1 = $o1->{num};

  my $errs = [];
  my $res = {errors => $errs};

  $res->{num} = CORE::sin($n1);
  $res->{errors} = _prop_unary($e1, CORE::cos($n1));

  bless $res => ref($o1);
  return $res;
}

###################################

=head2 cos

Calculates the cosine of the object B<a> and returns the result as a new object B<c>.

Formula: C<c = cos(a)>

Error Propagation: C<err-c = sqrt( sin(a)^2 * err-a^2 ) = abs( sin(a) * err-a )>

=cut

sub cos {
  my $o1 = shift;

  my $e1 = $o1->{errors};
  my $n1 = $o1->{num};

  my $errs = [];
  my $res = {errors => $errs};

  $res->{num} = CORE::cos($n1);
  $res->{errors} = _prop_unary($e1, -CORE::sin($n1));

  bless $res => ref($o1);
  return $res;
}

###################################

=head2 tan

Calculates the tangent of the object B<a> and returns the result as a new object B<c>,
or C<undef> if C<cos(a) == 0>.

Formula: C<c = tan(a)>

Error Propagation: C<err-c = sqrt( err-a^2 / cos(a)^4 ) = abs( err-a / cos(a)^2 )>

Since there is no built-in C<tan()> function, this operation is not available via
the overloaded interface.

=cut

sub tan {
  my $o1 = shift;

  my $e1 = $o1->{errors};
  my $n1 = $o1->{num};

  my $c = CORE::cos($n1);
  return undef if $c == 0;

  my $res = {};
  $res->{num} = CORE::sin($n1) / $c;
  $res->{errors} = _prop_unary($e1, 1 / ($c * $c));

  bless $res => ref($o1);
  return $res;
}

=head2 abs

Calculates the absolute value of an object B<a>. Leaves the errors untouched. Returns a new
object B<c>.

Formula: C<c = abs(a)>

Error Propagation: C<err-c = err-a>

=cut

sub abs {
  my $self = shift;

  my $new = $self->new();
  if ($new->{num} < 0) {
    $new->{num} = CORE::abs($new->{num});
    $new->{errors} = _prop_unary($new->{errors}, -1);
  }
  return $new;
}

=head2 exp

Calculates C<e**a> for the object B<a> and returns the result as a new object.

Formula: C<c = exp(a)>

Error Propagation: C<err-c = exp(a) * err-a>

=cut

sub exp {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $val = _exp_val($n1);
  return bless {
    num    => $val,
    errors => _prop_unary($o1->{errors}, $val),
  } => ref($o1);
}

=head2 log10

Calculates the base-10 logarithm of the object B<a>. Returns C<undef> if B<a>
is less than or equal to zero.

Formula: C<c = log10(a)>

Error Propagation: C<err-c = abs( err-a / (a * ln(10)) )>

=cut

sub log10 {
  my $o1 = shift;
  my $n1 = $o1->{num};
  return undef if $n1 <= 0;
  my ($val, $ln10);
  if (_INSTANCE($n1, 'Math::BigFloat')) {
    $val  = $n1->copy->blog(10);
    $ln10 = Math::BigFloat->new(10)->blog();
  }
  else {
    $ln10 = CORE::log(10);
    $val  = CORE::log($n1) / $ln10;
  }
  return bless {
    num    => $val,
    errors => _prop_unary($o1->{errors}, 1 / ($n1 * $ln10)),
  } => ref($o1);
}

=head2 asin

Calculates the arc sine of the object B<a>. Returns C<undef> if C<abs(a) E<gt> 1>,
or if C<abs(a) == 1> with non-zero errors.

Formula: C<c = asin(a)>

Error Propagation: C<err-c = abs( err-a / sqrt(1 - a^2) )>

=cut

sub asin {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $an = CORE::abs($n1);
  return undef if $an > 1;
  return undef if $an == 1 && _has_nonzero_err($o1->{errors});
  my $root = CORE::sqrt(1 - $n1 * $n1);
  my $val  = _atan2_val($n1, $root);
  my $errs = ($an == 1) ? _prop_unary($o1->{errors}, 0) : _prop_unary($o1->{errors}, 1 / $root);
  return bless { num => $val, errors => $errs } => ref($o1);
}

=head2 acos

Calculates the arc cosine of the object B<a>. Returns C<undef> if C<abs(a) E<gt> 1>,
or if C<abs(a) == 1> with non-zero errors.

Formula: C<c = acos(a)>

Error Propagation: C<err-c = abs( err-a / sqrt(1 - a^2) )>

=cut

sub acos {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $an = CORE::abs($n1);
  return undef if $an > 1;
  return undef if $an == 1 && _has_nonzero_err($o1->{errors});
  my $root = CORE::sqrt(1 - $n1 * $n1);
  my $val  = _atan2_val($root, $n1);
  my $errs = ($an == 1) ? _prop_unary($o1->{errors}, 0) : _prop_unary($o1->{errors}, -1 / $root);
  return bless { num => $val, errors => $errs } => ref($o1);
}

=head2 atan

Calculates the arc tangent of the object B<a>.

Formula: C<c = atan(a)>

Error Propagation: C<err-c = abs( err-a / (1 + a^2) )>

=cut

sub atan {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $val = _atan2_val($n1, 1);
  return bless {
    num    => $val,
    errors => _prop_unary($o1->{errors}, 1 / (1 + $n1 * $n1)),
  } => ref($o1);
}

=head2 sinh

Calculates the hyperbolic sine of the object B<a>.

Formula: C<c = sinh(a)>

Error Propagation: C<err-c = abs( cosh(a) * err-a )>

=cut

sub sinh {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $ep = _exp_val($n1);
  my $em = _exp_val(-$n1);
  my $s  = ($ep - $em) / 2;
  my $c  = ($ep + $em) / 2;
  return bless {
    num    => $s,
    errors => _prop_unary($o1->{errors}, $c),
  } => ref($o1);
}

=head2 cosh

Calculates the hyperbolic cosine of the object B<a>.

Formula: C<c = cosh(a)>

Error Propagation: C<err-c = abs( sinh(a) * err-a )>

=cut

sub cosh {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $ep = _exp_val($n1);
  my $em = _exp_val(-$n1);
  my $s  = ($ep - $em) / 2;
  my $c  = ($ep + $em) / 2;
  return bless {
    num    => $c,
    errors => _prop_unary($o1->{errors}, $s),
  } => ref($o1);
}

=head2 tanh

Calculates the hyperbolic tangent of the object B<a>.

Formula: C<c = tanh(a)>

Error Propagation: C<err-c = abs( err-a / cosh(a)^2 )>

=cut

sub tanh {
  my $o1 = shift;
  my $n1 = $o1->{num};
  my $ep = _exp_val($n1);
  my $em = _exp_val(-$n1);
  my $s  = ($ep - $em) / 2;
  my $c  = ($ep + $em) / 2;
  return bless {
    num    => $s / $c,
    errors => _prop_unary($o1->{errors}, 1 / ($c * $c)),
  } => ref($o1);
}

=head2 square

Calculates C<a^2> for the object B<a> with exact self-correlation
(C<err-c = 2 * abs(a) * err-a>), unlike C<$a * $a> which assumes
independent factors.

=cut

sub square {
  my $o1 = shift;
  my $n1 = $o1->{num};
  return bless {
    num    => $n1 * $n1,
    errors => _prop_unary($o1->{errors}, 2 * $n1),
  } => ref($o1);
}

=head2 atan2

Calculates the two-argument arc tangent C<atan2(a, b)> (where B<a> is the
object and B<b> is the argument) and returns a new object. Returns C<undef>
if B<b> is invalid or both B<a> and B<b> are zero. Also available via the
overloaded C<atan2($y, $x)> function.

=cut

sub atan2 { push @_, \&_atan2; goto &_apply; }

sub _atan2 {
  my ($o1, $o2, $switch) = @_;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my ($y, $x, $ey, $ex) = ($o1->{num}, $o2->{num}, $o1->{errors}, $o2->{errors});
  if ($switch) {
    ($y, $x)   = ($x, $y);
    ($ey, $ex) = ($ex, $ey);
  }
  return undef if $y == 0 && $x == 0;

  my $r  = _hypot($x, $y);
  my $dy = ($x / $r) / $r;
  my $dx = -($y / $r) / $r;
  return bless {
    num    => _atan2_val($y, $x),
    errors => _prop_bin($ey, $ex, $dy, $dx),
  } => ref($o1);
}

=head2 hypot

Calculates C<sqrt(a^2 + b^2)> for the object B<a> and argument B<b> in an
overflow- and underflow-safe manner. Returns C<undef> if B<b> is invalid or
if both B<a> and B<b> are zero with non-zero errors.

=cut

sub hypot {
  my ($o1, $o2) = @_;
  $o2 = _coerce($o1, $o2);
  return undef if not defined $o2;

  my ($n1, $n2, $e1, $e2) = ($o1->{num}, $o2->{num}, $o1->{errors}, $o2->{errors});
  my $r = _hypot($n1, $n2);
  if ($r == 0) {
    return undef if _has_nonzero_err($e1) || _has_nonzero_err($e2);
    return bless { num => 0, errors => _prop_bin($e1, $e2, 0, 0) } => ref($o1);
  }
  return bless {
    num    => $r,
    errors => _prop_bin($e1, $e2, $n1 / $r, $n2 / $r),
  } => ref($o1);
}




###################################

=head1 ROUNDING, STRINGIFICATION AND OUTPUT METHODS

This section documents methods dealing with the extraction of data from
the object. The methods implement rounding of numbers, stringification
of the object and extracting meta information like the significant
digit.

=cut

=head2 number

Determines the significant digit using C<significant_digit($mode)> (where
C<$mode> is optional and defaults to C<$Number::WithError::ROUNDING_MODE>),
rounds the number to that digit, and returns the rounded number.

Regardless of the internal representation of the number, this returns
an unblessed string / an unblessed floating point number.

To gain access to the raw number representation
in the object, use the C<raw_number> method.

Either way, the number will be in scientific notation. That means the first
non-zero digit comes before the decimal point and following the decimal
point and any number of digits is an exponent in C<eXXX> notation.

=cut

sub number {
  my $self = shift;
  my $mode = shift;
  my $sig = $self->significant_digit($mode);
  return round_a_number($self->{num}, $sig);
}


=head2 raw_number

This method returns the internal representation of the number in
the object. It does not round as appropriate. It does not clone
C<Math::BigFloat> objects either. So make sure you do that if
necessary!

=cut

sub raw_number {
  my $self = shift;
  return $self->{num};
}


=head2 round

Determines the significant digit using C<significant_digit($mode)> (where
C<$mode> is optional and defaults to C<$Number::WithError::ROUNDING_MODE>),
rounds the number and all associated errors to that digit, and returns the
formatted string.

Then, the method concatenates the number with its errors and returns the
resulting string. In case of symmetric errors, the string C<+/-> will
be prepended to the error. In case of asymmetric errors, a C<+> will
be prepended to the first/upper error component and a C<-> to the
second/lower error component.

Returns the previously described string.

=cut

sub round {
  my $self = shift;
  my $mode = shift;
  my $sig = $self->significant_digit($mode);

  my $str = round_a_number($self->{num}, $sig);

  foreach my $err (@{$self->{errors}}) {
    if (ref($err) eq 'ARRAY' and @$err == 2) {
      $str .= ' + ' . round_a_number($err->[0], $sig) . ' - ' . round_a_number($err->[1], $sig);
    }
    elsif (ref($err) eq 'ARRAY') {
      $str .= ' +/- ' . round_a_number($err->[0], $sig);
    }
    else {
      $str .= ' +/- ' . round_a_number($err, $sig);
    }
  }
  return $str;
}

sub _shift_sci_to_exp {
  my ($sci, $target_exp, $sig) = @_;
  return $sci unless $sci =~ /^([+-]?)(\d+)(?:\.(\d+))?[eE]([+-]?\d+)$/;
  my ($sign, $int, $frac, $e) = ($1, $2, defined($3) ? $3 : '', 0 + $4);
  my $decimals = $target_exp - $sig;
  $decimals = 0 if $decimals < 0;

  my $digits = $int . $frac;
  if ($digits =~ /^0+$/) {
    return '0' . ($decimals > 0 ? '.' . ('0' x $decimals) : '');
  }

  my $pos = length($int) + ($e - $target_exp);
  if ($pos <= 0) {
    $digits = ('0' x (1 - $pos)) . $digits;
    $pos = 1;
  }
  my $need = $pos + $decimals;
  if (length($digits) < $need) {
    $digits .= '0' x ($need - length($digits));
  }
  elsif (length($digits) > $need) {
    $digits = substr($digits, 0, $need);
  }

  my $int_part  = substr($digits, 0, $pos);
  my $frac_part = $decimals > 0 ? '.' . substr($digits, $pos, $decimals) : '';
  return $sign . $int_part . $frac_part;
}

=head2 round_shared_exponent

Like C<round()>, but factors out a common base-10 exponent across the number
and all of its errors (e.g. C<(3.268 + 0.250 - 0.300 +/- 0.050)e-04>, or
C<5.65 +/- 0.31> when the shared exponent is zero). Accepts an optional
rounding C<$mode> (C<'default'> or C<'pdg'>).

=cut

sub round_shared_exponent {
  my $self = shift;
  my $mode = shift;
  my $sig  = $self->significant_digit($mode);
  return $self->round($mode) unless defined $sig;

  my $num_sci = round_a_number($self->{num}, $sig);
  return $self->round($mode)
    unless $num_sci =~ /^([+-]?(?:\d+(?:\.\d+)?))[eE]([+-]?\d+)$/;
  my ($num_mant, $num_exp) = ($1, 0 + $2);

  my @err_parts;
  my $max_err_exp;
  foreach my $err (@{$self->{errors}}) {
    if (ref($err) eq 'ARRAY' && @$err == 2) {
      my $u = round_a_number($err->[0], $sig);
      my $l = round_a_number($err->[1], $sig);
      for my $s ($u, $l) {
        if ($s =~ /^([+-]?\d+(?:\.\d+)?)[eE]([+-]?\d+)$/ && $1 != 0) {
          my $ee = 0 + $2;
          $max_err_exp = $ee if !defined($max_err_exp) || $ee > $max_err_exp;
        }
      }
      push @err_parts, [ $u, $l ];
    }
    else {
      my $v = ref($err) eq 'ARRAY' ? $err->[0] : $err;
      my $s = round_a_number($v, $sig);
      if ($s =~ /^([+-]?\d+(?:\.\d+)?)[eE]([+-]?\d+)$/ && $1 != 0) {
        my $ee = 0 + $2;
        $max_err_exp = $ee if !defined($max_err_exp) || $ee > $max_err_exp;
      }
      push @err_parts, $s;
    }
  }

  my $shared_exp = ($num_mant != 0)
    ? $num_exp
    : (defined($max_err_exp) ? $max_err_exp : $sig);

  my $body = _shift_sci_to_exp($num_sci, $shared_exp, $sig);
  foreach my $ep (@err_parts) {
    if (ref($ep) eq 'ARRAY') {
      $body .= ' + ' . _shift_sci_to_exp($ep->[0], $shared_exp, $sig)
             . ' - ' . _shift_sci_to_exp($ep->[1], $shared_exp, $sig);
    }
    else {
      $body .= ' +/- ' . _shift_sci_to_exp($ep, $shared_exp, $sig);
    }
  }

  return $shared_exp == 0
    ? $body
    : sprintf('(%s)e%+03d', $body, $shared_exp);
}



=head2 significant_digit

This method returns the significant digit of the number it is called
on as an integer. If the number has no errors or all errors are
C<undef> or zero, this method returns C<undef>.

The return value of this method is to be interpreted as follows:
If this method returns C<-5>, the significant digit is C<1 * 10**-5>
or C<0.00001>. If it returns C<3>, the significant digit is
C<1 * 10**3> or C<1000>. If it returns C<0>, the significant digit
is C<1>.

The return value is computed by the following algorithm:
The individual significant digit of a single error is:
Take the exponent of the first non-zero digit
in the error. The digit after this first non-zero digit is the
significant one.

This method returns the minimum of the individual significant digits of
all errors.

That means:

  5 +/- 0.0132 + 0.5 - 1

Will yield a return value of C<-3> since the first error has the lowest
significant digit.

This algorithm is also used for determining the significant digit for
rounding. It is extremely important that you realize this isn't
carved in stone. B<The way the significant digit is computed in the
presence of errors is merely a convention.> In this case, it stems
from particle physics. It might well be that
in your particular scientific community, there are other conventions.
You can pass an optional rounding mode (C<'default'> or C<'pdg'>) to
C<significant_digit($mode)>, or set C<$Number::WithError::ROUNDING_MODE = 'pdg'>
to opt into the Particle Data Group 3-5-4 rule.

=cut

sub significant_digit {
  my $self = shift;
  my $mode = shift;
  $mode = $ROUNDING_MODE unless defined $mode;

  my $significant;
  foreach my $err (map {ref($_) eq 'ARRAY' ? @$_ : $_} @{$self->{errors}}) {
    next unless defined $err;
    my ($sci_exp, $d3);
    if (_INSTANCE($err, 'Math::BigFloat')) {
      next if $err->is_zero() || $err->is_nan() || $err->is_inf();
      my ($m, $e) = $err->parts();
      my $dstr = $m->copy->babs->bstr();
      $sci_exp = $e + length($dstr) - 1;
      $d3 = 0 + substr($dstr . '00', 0, 3);
    }
    else {
      next if $err == 0;
      my $sci = sprintf('%.2e', CORE::abs($err));
      next unless $sci =~ /^(\d)\.(\d{2})[eE]([+-]?\d+)$/;
      $d3 = 0 + "$1$2";
      $sci_exp = 0 + $3;
    }
    my $exp = ($mode eq 'pdg' && $d3 >= 355) ? $sci_exp : ($sci_exp - 1);
    $significant = $exp if not defined $significant or $exp < $significant;
  }
  return defined($significant) ? 0+$significant : undef;
}



=head2 error

This method returns a reference to an array of errors of the object it is
called on.

Unlike the C<raw_error()> method, this method takes proper care to copy
all objects and references to defy action at a distance. The structure
of the returned array reference is akin to that returned by
C<raw_error()>.

Furthermore, this method rounds all errors to the significant digit as
determined by C<significant_digit($mode)> (accepting an optional C<$mode>).

=cut

sub error{
  my $self = shift;
  my $mode = shift;
  my $sig = $self->significant_digit($mode);

  my $errors = [];
  foreach my $err (@{$self->{errors}}) {
    if (ref($err) eq 'ARRAY' and @$err == 2) {
      push @$errors, [ round_a_number($err->[0], $sig), round_a_number($err->[1], $sig) ];
    }
    elsif (ref($err) eq 'ARRAY') {
      push @$errors, round_a_number($err->[0], $sig);
    }
    else {
      push @$errors, round_a_number($err, $sig);
    }
  }

  return $errors;
}



=head2 raw_error

Returns the internal representation of the errors of the current object.
Note that (just like C<raw_number()>) this does not clone the data for
safe use without action at a distance. Instead, it directly returns the
internal reference to the error structure.
The structure is an array of errors. Each error may either be a
string or floating point number or a C<Math::BigFloat> object or
an array reference. In case of an array reference, it is an
asymmetric error. The inner array contains two
strings/numbers/C<Math::BigFloat>s.

Note that this practically breaks encapsulation and code relying on it
might break with future releases.

=cut

sub raw_error{
  my $self = shift;
  return $self->{errors};
}

=head2 as_array

This method returns the information stored in the object as an array
(i.e. a list in this context)
which can be passed to the C<new()> method to recreate the object.

The first element of the return list will be the number itself. If the
object uses C<Math::BigFloat> for the internal representation, this
element will be a copy of the internal object. Otherwise, it will be the
internal representation of the number with full precision.

Following the number will be all errors either as numbers, C<Math::BigFloat>
objects or arrays containing two asymmetric errors. (Either as numbers or
objects as explained above.) The data returned by this method will be
copied deeply before being returned.

=cut

sub as_array {
  my $self = shift;
  my $copy = $self->new;
  return( $copy->{num}, @{$copy->{errors}} );
}


=head2 total_error

Combines all error components in quadrature and returns the resulting total
error. Returns C<0> if the object has no errors, a scalar (or
C<Math::BigFloat>) if all errors are symmetric, or an array reference
C<[upper, lower]> if any error is asymmetric.

=cut

sub total_error {
  my $self = shift;
  my $errs = $self->{errors};
  return 0 unless @$errs;

  my $has_asym = 0;
  my ($up, $lo) = (0, 0);
  foreach my $e (@$errs) {
    my $v = defined($e) ? $e : 0;
    if (_ARRAY0($v)) {
      $has_asym = 1;
      $up = _hypot($up, $v->[0] || 0);
      $lo = _hypot($lo, $v->[1] || 0);
    }
    else {
      $up = _hypot($up, $v);
      $lo = _hypot($lo, $v);
    }
  }
  return $has_asym ? [ $up, $lo ] : $up;
}

=head2 combine_errors

Returns a new C<Number::WithError> object with the same value and a single
combined error produced by C<total_error()> (or no errors if the original
object had none).

=cut

sub combine_errors {
  my $self = shift;
  my $num = ref($self->{num}) ? $self->{num}->copy() : $self->{num};
  my $errs = @{$self->{errors}} ? [ $self->total_error() ] : [];
  return bless { num => $num, errors => $errs } => ref($self);
}

=head2 relative_error

Returns the total error divided by C<abs(raw_number)>, or C<undef> if the
number is zero. Returns an array reference C<[upper, lower]> if any error is
asymmetric.

=cut

sub relative_error {
  my $self = shift;
  return undef if $self->{num} == 0;
  my $an  = CORE::abs($self->{num});
  my $tot = $self->total_error();
  return _ARRAY0($tot) ? [ $tot->[0] / $an, $tot->[1] / $an ] : ($tot / $an);
}

=head2 z_score

Computes the signed pull C<(a - b) / sigma_combined> between the object B<a>
and the argument B<b>, where C<sigma_combined> is the quadrature sum of the
two objects' total errors (using the appropriate upper/lower sides for
asymmetric errors). Returns C<undef> if B<b> is invalid or C<sigma_combined>
is zero.

=cut

sub z_score {
  my ($self, $other) = @_;
  $other = _coerce($self, $other);
  return undef if not defined $other;

  my $diff = $self->{num} - $other->{num};
  my $e1   = $self->total_error();
  my $e2   = $other->total_error();

  my ($s1, $s2);
  if ($diff >= 0) {
    $s1 = _ARRAY0($e1) ? $e1->[1] : $e1;
    $s2 = _ARRAY0($e2) ? $e2->[0] : $e2;
  }
  else {
    $s1 = _ARRAY0($e1) ? $e1->[0] : $e1;
    $s2 = _ARRAY0($e2) ? $e2->[1] : $e2;
  }

  my $sigma = _hypot($s1, $s2);
  return undef if $sigma == 0;
  return $diff / $sigma;
}

=head2 within_sigma

Returns true if C<abs($self-E<gt>z_score($other)) E<lt>= $n_sigma> (where
C<$n_sigma> defaults to C<1>), false otherwise, or C<undef> if C<z_score()>
is undefined.

=cut

sub within_sigma {
  my ($self, $other, $n_sigma) = @_;
  $n_sigma = 1 unless defined $n_sigma;
  my $z = $self->z_score($other);
  return undef if not defined $z;
  return CORE::abs($z) <= $n_sigma ? 1 : 0;
}

=head2 interval

Returns the two-element list C<($lower, $upper)> representing the interval
C<[num - $n_sigma * err_lower, num + $n_sigma * err_upper]>, where
C<$n_sigma> defaults to C<1> and C<err_lower>/C<err_upper> come from
C<total_error()>.

=cut

sub interval {
  my ($self, $n_sigma) = @_;
  $n_sigma = 1 unless defined $n_sigma;
  my $tot = $self->total_error();
  my ($up, $lo) = _ARRAY0($tot) ? ($tot->[0], $tot->[1]) : ($tot, $tot);
  return ($self->{num} - $n_sigma * $lo, $self->{num} + $n_sigma * $up);
}

=head2 weighted_mean

Class method: C<Number::WithError-E<gt>weighted_mean(@measurements)>.
Computes the inverse-variance weighted mean of one or more measurements,
returning a new object with a single combined uncertainty. Asymmetric errors
use the average of their upper and lower bounds. Returns C<undef> if the
list is empty, any element is invalid, or any element has zero total error.

=cut

sub weighted_mean {
  my $class = shift;
  $class = ref($class) || $class;
  return undef unless @_;

  my ($sum_w, $sum_wx) = (0, 0);
  foreach my $m (@_) {
    my $obj = _INSTANCE($m, 'Number::WithError') ? $m : $class->new($m);
    return undef unless defined $obj;
    my $tot = $obj->total_error();
    my $sig = _ARRAY0($tot) ? (($tot->[0] + $tot->[1]) / 2) : $tot;
    return undef if $sig == 0;
    my $w = (1 / $sig) / $sig;
    $sum_w  += $w;
    $sum_wx += $w * $obj->{num};
  }

  return bless {
    num    => $sum_wx / $sum_w,
    errors => [ 1 / CORE::sqrt($sum_w) ],
  } => $class;
}

=head2 chi2

Class method: C<Number::WithError-E<gt>chi2(@measurements)>.
Computes the chi-squared statistic of two or more measurements with respect
to their inverse-variance weighted mean. Returns C<undef> if fewer than two
measurements are given, any element is invalid, or any element has zero total
error.

=cut

sub chi2 {
  my $class = shift;
  $class = ref($class) || $class;
  return undef if @_ < 2;

  my $wm = $class->weighted_mean(@_);
  return undef unless defined $wm;
  my $mean = $wm->{num};

  my $chi2 = 0;
  foreach my $m (@_) {
    my $obj = _INSTANCE($m, 'Number::WithError') ? $m : $class->new($m);
    my $tot = $obj->total_error();
    my $sig = _ARRAY0($tot) ? (($tot->[0] + $tot->[1]) / 2) : $tot;
    my $pull = ($obj->{num} - $mean) / $sig;
    $chi2 += $pull * $pull;
  }
  return $chi2;
}

=head2 reduced_chi2

Class method: C<Number::WithError-E<gt>reduced_chi2(@measurements)>.
Returns C<chi2(@measurements) / (@measurements - 1)>, or C<undef> if
C<chi2()> is undefined.

=cut

sub reduced_chi2 {
  my $class = shift;
  my $c2 = $class->chi2(@_);
  return undef unless defined $c2;
  return $c2 / (@_ - 1);
}


=head2 round_a_number

This is a helper B<function> which can round a number
to the specified significant digit (defined as
the return value of the C<significant_digit> method):

  my $rounded = round_a_number(12.01234567, -3);
  # $rounded is now 1.2012e01

=cut

sub round_a_number {
  my $number = shift;
  my $digit = shift;

  my $num = ref($number) ? $number->copy() : $number;

  return "$num" if not defined $digit;

  if (_INSTANCE($num, 'Math::BigFloat')) {
    return "$num" if $num->is_nan() || $num->is_inf();
    my $scale = $digit >= 0 ? $digit + 1 : $digit;
    my $r = $num->copy->ffround($scale);
    return "0e$digit" if $r->is_zero();
    my ($rm, $re) = $r->parts();
    my $sign = $rm < 0 ? '-' : '';
    my $digits = $rm->copy->babs->bstr();
    my $sci_exp = $re + length($digits) - 1;
    my $frac = $sci_exp - $digit;
    $digits .= '0' x ($frac + 1 - length($digits)) if length($digits) < $frac + 1;
    my $bef = $frac > 0
      ? $sign . substr($digits, 0, 1) . '.' . substr($digits, 1)
      : $sign . $digits;
    return sprintf('%se%+03d', $bef, $sci_exp);
  }

  return "$num" if $num =~ /^[+-]?(?:nan|inf(?:inity)?)$/i;

  my $tmp = sprintf('%e', $num);
  $tmp =~ /[eE]([+-]?\d+)$/
    or die "Error rounding number '$num'. Result '$tmp' was expected to match /[eE][+-]?\\d+/!";

  my $orig_exp = 0 + $1;
  my $exp = $orig_exp - $digit;

  my ($bef, $aft);
  if ($exp >= 0) {
    my $res = sprintf('%.'.$exp.'e', $num);
    $res =~ /^([+-]?\d+|[+-]?\d*\.\d+)[eE]([+-]?\d+)$/ or die $res;
    $bef = $1;
    my $new_exp = 0 + $2;
    $aft = sprintf('%+03d', $new_exp);
    if ($new_exp > $orig_exp) {
      $bef .= ($bef =~ /\./ ? '' : '.') . '0' x ($new_exp - $orig_exp);
    }
  }
  elsif ($exp <= -2) {
    $bef = 0;
    $aft = $digit;
  }
  else {
    # $exp == -1
    if ($num =~ /([1-9])/) {
      $bef = $1 >= 5 ? ($num < 0 ? -1 : 1) : 0;
    }
    else {
      $bef = 0;
    }
    $aft = $digit;
  }

  return "${bef}e$aft";
}



############################################

=head1 COMPARISON

This section lists methods that implement different comparisons between
objects.

=cut

=head2 numeric_cmp

This method implements a numeric comparison of two numbers.
It compares the object it is called on to the first argument
of the method. If the first argument is omitted or undefined,
the method returns C<undef>.

I<Numeric comparison> means in this case that the represented
numbers will be rounded and then compared. If you would like
a comparison that takes care of errors, please have a look at the
C<full_cmp()> method.

The method returns C<-1> if the rounded number represented by
the object is numerically less than the rounded number represented
by the first argument. It returns C<0> if they are equal and C<1>
if the object's rounded number is more than that of the argument.

This method implements the overloaded numeric comparison
operations.

=cut


sub numeric_cmp {
  my $self = shift;
  my $arg = shift;

  $arg = Number::WithError->new($arg) if not _INSTANCE($arg, 'Number::WithError');

  return undef if not defined $arg;

  my $n1 = $self->number();
  my $n2 = $arg->number();

  return $n1 <=> $n2;
}


=head2 full_cmp

This method implements a full comparison of two objects. That means,
it takes their numeric values, rounds them and compares them just like
the C<numeric_cmp()> method.

If, however, the numbers are equal, this method iterates over the errors,
rounds them and then compares them. If all errors are equal, this method
returns C<0>. If an error is found to differ, the method returns C<1> in
case the object's error is larger and C<-1> in case the argument's error is
larger.

Comparing an asymmetric error to a symmetric error is a special case.
It can never be the same error, hence the method will not return C<0>.
Instead, it guesses which error is larger by using the upper error bound
of the asymmetric error. (Well, yes, not very useful.)

=cut

sub full_cmp {
  my $self = shift;
  my $arg = shift;

  $arg = Number::WithError->new($arg) if not _INSTANCE($arg, 'Number::WithError');

  return undef if not defined $arg;

  my $sig1 = $self->significant_digit();
  my $sig2 = $arg->significant_digit();

  my $numeq = round_a_number($self->{num}, $sig1) <=> round_a_number($arg->{num}, $sig2);

  # numbers differ or undef
  if ($numeq or not defined $numeq) {
    return $numeq;
  }

  my $max = $#{$self->{errors}} > $#{$arg->{errors}} ? $#{$self->{errors}} : $#{$arg->{errors}};
  foreach my $no (0..$max) {
    my $e1 = $self->{errors}[$no];
    my $e2 = $arg->{errors}[$no];

    if (not defined $e1) {
      return -1 if defined $e2;
      next if not defined $e2;
    }
    elsif (not defined $e2) {
      return 1;
    }
    # else

    if (ref($e1) eq 'ARRAY') {
      if (ref($e2) ne 'ARRAY') {
        my $res = _full_cmp_err($e1->[0], $sig1, $e2, $sig2);
        return $res if $res;
        return 1;
      }
      else {
        for my $i (0..$#$e1) {
          my $res = _full_cmp_err($e1->[$i], $sig1, $e2->[$i], $sig2);
          return $res if $res;
        }
        next;
      }
    }
    elsif (ref($e2) eq 'ARRAY') {
      my $res = _full_cmp_err($e1, $sig1, $e2->[0], $sig2);
      return $res if $res;
      return -1;
    }
    else {
      my $res = _full_cmp_err($e1, $sig1, $e2, $sig2);
      return $res if $res;
      next;
    }
  }

  return 0;
}

sub _full_cmp_err {
  my $e1 = shift;
  my $sig1 = shift;
  my $e2 = shift;
  my $sig2 = shift;

  my $r1 = round_a_number($e1, $sig1);
  my $r2 = round_a_number($e2, $sig2);

  return $r1 <=> $r2;
}

#################################


sub _num_eq {
  my $self = shift;
  my $arg = shift;
  my $switch = shift;
  if ($switch) {
    $arg = Number::WithError->new($arg) if not _INSTANCE($arg, 'Number::WithError');
    return undef if not defined $arg;
    return $arg->numeric_cmp($self);
  }
  else {
    return $self->numeric_cmp($arg);
  }
}


sub _full_eq {
  my $self = shift;
  my $arg = shift;
  my $switch = shift;
  if ($switch) {
    $arg = Number::WithError->new($arg) if not _INSTANCE($arg, 'Number::WithError');
    return undef if not defined $arg;
    return $arg->full_cmp($self);
  }
  else {
    return $self->full_cmp($arg);
  }
}

use overload
  '+' => \&_addition,
  '-' => \&_subtraction,
  '*' => \&_multiplication,
  '/' => \&_division,
  '**' => \&_exponentiation,
  '""' => \&round,
  '0+' => \&number,
  'bool' => sub { 0 + $_[0]->number() },
  'sin' => \&sin,
  'cos' => \&cos,
  'abs' => \&abs,
  'sqrt' => \&sqrt,
  'log' => \&log,
  'atan2' => \&_atan2,
  '<=>' => \&_num_eq,
  'cmp' => \&_full_eq,
  ;

1;

__END__

=pod

=head1 ALGORITHMS AND REFERENCES

=over 2

=item *

B<Gaussian Error Propagation:> All binary and unary operations propagate
uncertainties using first-order Taylor expansion assuming uncorrelated
(zero-covariance) errors:

  sigma_f = sqrt( sum_i ( (df/dx_i) * sigma_i )^2 )

All quadrature sums use scaled C<_hypot()> to avoid intermediate overflow
and underflow. Because zero covariance is assumed, expressions such as
C<$x - $x> or C<$x / $x> combine errors in quadrature rather than cancelling
(use C<square()> for C<$x**2> with self-correlation). See JCGM 100:2008
(GUM), Section 5.1.

=item *

B<Partial Derivatives:> For C<c = f(a, b)> or C<c = f(a)>:

  a + b          df/da = 1,                 df/db = 1
  a - b          df/da = 1,                 df/db = -1
  a * b          df/da = b,                 df/db = a
  a / b          df/da = 1 / b,             df/db = -a / b^2
  a ** b         df/da = b * a^(b-1),       df/db = ln(a) * a^b
  atan2(a, b)    df/da = b / (a^2 + b^2),   df/db = -a / (a^2 + b^2)
  hypot(a, b)    df/da = a / r,             df/db = b / r   (r = hypot(a,b))
  sqrt(a)        df/da = 1 / (2 * sqrt(a))
  exp(a)         df/da = exp(a)
  log(a)         df/da = 1 / a
  log10(a)       df/da = 1 / (a * ln(10))
  sin/cos/tan    df/da = cos(a), -sin(a), 1 / cos(a)^2
  asin/acos/atan df/da = 1/sqrt(1-a^2), -1/sqrt(1-a^2), 1/(1+a^2)
  sinh/cosh/tanh df/da = cosh(a), sinh(a), 1 / cosh(a)^2

=item *

B<Asymmetric Errors:> Asymmetric errors C<[upper, lower]> are propagated
component-wise with sign-aware bound swapping when C<df/dx_i E<lt> 0>
(so a positive excursion in C<x_i> maps to the lower bound of C<f>, and
vice versa). Combining asymmetric errors in quadrature (split-Gaussian /
dimidiated Gaussian approximation) is a first-order approximation; see
R. Barlow, "Asymmetric Statistical Errors", PHYSTAT 2003
(arXiv:physics/0406120).

=item *

B<Combination and Goodness-of-Fit:> C<weighted_mean()> uses inverse-variance
weights C<w_i = 1 / sigma_i^2> (averaging C<(upper + lower) / 2> for
asymmetric errors), giving C<mean = sum(w_i * x_i) / sum(w_i)> and
C<sigma = 1 / sqrt(sum(w_i))>. C<chi2()> computes
C<sum( ((x_i - mean) / sigma_i)^2 )>, and C<z_score()> computes the signed
pull C<(a - b) / sigma_combined> using the facing bounds for asymmetric
errors.

=item *

B<Rounding Conventions:> By default (C<$ROUNDING_MODE = 'default'>), errors
are rounded to two significant digits. When C<$ROUNDING_MODE = 'pdg'> (or
C<significant_digit('pdg')> / C<round('pdg')>), the Particle Data Group
3-5-4 rule is used: three-digit mantissas in 100..354 keep two significant
digits, 355..949 keep one significant digit, and 950..999 round up to 1000
keeping two significant digits. See Particle Data Group, I<Review of Particle
Physics>, Section "Presentation of Results".

=back

=head1 SUPPORT

Bugs should be reported via the GitHub issue tracker at

L<https://github.com/tsee/p5-Number-WithError/issues>

For other issues, contact the author.

=head1 SEE ALSO

L<Number::WithError::LaTeX> provides LaTeX formatting for C<Number::WithError>
objects.

You may use L<Math::BigFloat> with this module. Also, it should be possible to
use L<Math::Symbolic> to calculate larger formulas. Just assign a
C<Number::WithError> object to the C<Math::Symbolic> variables and it should
work.

=head1 AUTHOR

Steffen Mueller E<lt>smueller@cpan.orgE<gt>, L<http://steffen-mueller.net/>

=head1 COPYRIGHT

Copyright 2006-2010, 2026 Steffen Mueller.

This program is free software; you can redistribute
it and/or modify it under the same terms as Perl itself.

=cut
