# Name of module: Math::Rmath
# Perl: Perl 5.36 or later so as to use true or false as boolean values
# Use named parameters in functions 

# What should work 
# The module should support both vectorization and zero copy semantics.
use Math::Rmath;                    

my @x = (0, 1, 1.96, 2, 3);
my $v = MathVector->from(@x);

my $c = mv(1, 2, 3, 4, 5);                          
# mv is like concatentation operator of R and creates a MathVector



my @density = dnorm(\@x);
my @prob    = pnorm(\@x);
my @quantile = qnorm(\@x);

# Combining vectors
my $a <- mv(1, 2)
my $b <- mv(3, 4)
my $combined <- mv($a, $b) # Result: 1 2 3 4

my $x = mv(1, 2, 3, 4);
my $y = mv($x, 5, 6);
my $z = mv($x, $y, 7);



# Missing data is a bitmap, NaN is a value (R semantics), use concept of validity bitmap in handling NA, NaN
# NA and NaN must remain distinguishable throughout numerical computations.
my $v = mv(1.5, undef, NaN);                   # [ 1.5, NA, NaN ]
$v->is_na;     # MathVector(0, 1, 1)   NA and NaN are "na" (R: is.na)
$v->is_nan;    # MathVector(0, 0, 1)   NA is not NaN, NaN is

# Propagate NA and NaN in computations, like R does. 
# A scalar input is treated as a vector of length one. Output should be vector.
sum(mv(1, 2, NA)) should give NA, sum(mv(1, 2, NaN)) should give NaN.


# na_rm => true	Remove NA and NaN before computation

# Methods implemented in MathVector

length, sum, sort, argsort, min, max, mean, sd, var, median, quantile


# Method chaining
# Methods on MathVector return MathVector, so you can chain them:
my $v2 = $v->dnorm(log => 1)->pnorm();

# Generators return MathVector always, doubles in one C buffer.
my $x = rnorm(100_000, mean => 2, sd => 0.5);

# Method chaining, zero Perl↔C copies at every stage:
my $p = rnorm(100_000)->dnorm(log => 1)->pnorm();
my $sum = rnorm(100_000)->dnorm(log => 1)->pnorm()-> sum();

my $y = rnorm(100_000)->inplace->dnorm;      # density overwrites the sample

my $result = rnorm(100_000)
               ->inplace
               ->dnorm
               ->pnorm;

# Scalar in → single-element Vector out (R's everything-is-a-vector model).
my $d = dnorm(0);                            

# R's parameter names, dots as underscores:
my $q = qnorm(0.975, lower_tail => 0, log_p => 1);

# Vectors as parameters, recycled like R (length must divide the longest):
my $d2 = dnorm(seq(-3, 3, length => 600), mean => mv(-1, 1));

# Generate one random observation
my $x = rnorm(1);

# Generate 10 observations
my $x = rnorm(10);

# Generate 10 observations from N(5, 2)
my $x = rnorm(
    10,
    mean => 5,
    sd   => 2
);

# Generate observations with vectorized parameters
my $x = rnorm(
    4,
    mean => [0, 1, 2, 3],
    sd   => [1, 1, 2, 2]
);

# Slicing 
my $y = rnorm(100_000)


# Indexing should be 0-based same as perl 

my $x = mv(10, 20, 30, 40, 50);
my $y = $x->slice(0, 2, 4); should give 10 30 50

# Negative indexing should be supported, -1 is last element, -2 is second last element and so on.
my $w = $x->slice(-2, -4); should give 40 20

my $range = $x->slice(1:3);     # [20 30 40] (indices 1, 2, 3)
my $step   = $x->slice(0:-1:2);  # [10 30 50] (start:end:step)
my $rev    = $x->slice(-1:0);    # [50 40 30 20 10] (reverses the array)


# Filtering 
Logical Indexing (Filtering by Condition)
# Example 1
my $x = mv(10, 20, 30, 40, 50);

my $condition = $x > 25;

my $y = $x->where($condition); should give 30, 40 , 50

# Example 2
my $ab = mv(10, 20, 30, NaN, NA, 50);

my $condition = $ab > 25;

my $y = $ab->where($condition); should give 30 NA NA 50

# Modifying Elements via Indexing

my $x = mv(10, 20, 30, 40, 50);

$x->set(
    indices => mv(1, 3),
    values  => mv(100, 300)
); should give 10, 100, 30, 300, 50

sd(mv(2, 2,3,NaN, NA), na_rm => true) should give 0.5773503
mv(2, 2,3,NaN, NA).sd(na_rm => true) should give 0.5773503

sort(mv(89,1,2, NA, NaN)) should give 1  2 89

max(mv(1, NaN, NA, 5)) should give NA

min(mv(NaN, 1, 5)) should give NaN

my $a = $v->is_na->sum; 
my $b = $v->is_nan->sum;


# Ordering should be -Inf < finite numbers < Inf < NA < NaN

sort(mv(3, NA, 6, NaN, 2, 1), na_last = true) should give 1   2   3   6  NA NaN

order(mv(3, NA, 6, NaN, 2, 1), na_last = true) should give 6 5 1 3 2 4

If na_rm => true, both NA and NaN are removed before the computation

my $x = mv(1, 2, 3, 4);

my $a = $x + 5;

my $b = $x * 2;

my $c = $x / 10;

my $d = $x ** 2;

Inf +(- Inf) should give NaN
Inf - Inf should give NaN
Inf * 0 should give NaN

sort(mv(-Inf , +Inf, NaN, NA)) should give -Inf Inf 



# Distribution functions

my $p = pnorm(0);

my $p = pnorm(
    mv(-2, -1, 0, 1, 2),
    lower_tail => false
);

# Error handling 

dnorm(c("rs","lyang", "suma")) should throw error 

Should throw an error because character values cannot be interpreted as numerical observations.

Other errors should include:
- Invalid distribution parameters.
- Incompatible vector lengths.
- Invalid argument names.
- Invalid indexing positions.
- Unsupported input types.
- Invalid quantile probabilities.
- Memory allocation failures.




# Conversion API
A vector library needs a well-defined boundary between native data and Perl data.

Recommended methods:
Method	Purpose
to_arrayref	Convert to Perl array reference
to_list	Return Perl list
to_scalar	Extract a scalar from length-one vector
as_native	Access supported native representation
copy	Explicit deep copy

Examples:
my $v = mv(1, 2, 3);

my $array = $v->to_arrayref;

my @values = $v->to_list;

my $result = dnorm(0)->to_scalar;


to_scalar should reject vectors whose length is not exactly one.

# Random number generation 

MRG32k3a is what R calls `"L'Ecuyer-CMRG"`. It is a new RNG kind inside the RNG layer you are already porting (Mersenne-Twister plus `set.seed` scrambling). Use C code for MRG32k3a from R source.

## 1. Map R's names, using your dot→underscore rule

use v5.36;
use Rmath qw(set_seed RNGkind Random_seed nextRNGStream nextRNGSubStream
             rnorm runif rbinom);

RNGkind("L'Ecuyer-CMRG");
set_seed(123);
my $x = rnorm(5);                    # MathVector, identical to R after the same two calls

my @s  = Random_seed();              # (10407, s1 .. s6), signed 32-bit, as R stores them
my @s1 = nextRNGStream(@s);          # jumps 2^127
my @s2 = nextRNGSubStream(@s1);      # jumps 2^76

RNGkind("Mersenne-Twister");
set_seed(123);
my $x = rnorm(5);  

# Other RNG kinds: "Wichmann-Hill", "Marsaglia-Multicarry", "Super-Duper", "Knuth-TAOCP-2002", "Knuth-TAOCP", "L'Ecuyer-CMRG", "user-supplied" should work accordingly 

# This should also work 

use v5.36;
use Rmath qw(rnorm runif);
use Rmath::RNG;

# Create a generator of any registered kind.
# seed => scalar    : scrambled like set.seed()
# seed => \@state   : exact full state (the .Random.seed form)
my $rng = Rmath::RNG->new(kind => "L'Ecuyer-CMRG", seed => \@s1);
my $mt  = Rmath::RNG->new(kind => "Mersenne-Twister", seed => 42);

# Pass it explicitly to any r* function
my $v = rnorm(1_000_000, mean => 1, sd => 3, rng => $rng);
my $u = runif(10, rng => $mt);

# Or scope it, the Perl analogue of a dynamic variable
{
    local $Rmath::RNG = $rng;        # everything in this scope uses $rng
    my $w = runif(10);
}

Resolution order is rng =>, then $Rmath::RNG, then the global default. This composes with the out => argument and the mv() helper.


Not every generator can jump ahead, so these are queried instead of assumed:

if ($rng->supports('streams')) {
    $rng->next_stream;        # advance 2^127 (returns self, so it chains)
    $rng->next_substream;     # advance 2^76
}

$mt->next_stream;             # croaks X::Rmath::Unsupported (Mersenne-Twister can't jump)

my @s2 = nextRNGStream(@s1);
my @s3 = nextRNGSubStream(@s2);