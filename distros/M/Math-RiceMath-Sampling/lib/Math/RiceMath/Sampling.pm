package Math::RiceMath::Sampling;

use 5.020;
use strict;
use warnings;

use Exporter                        qw(import);
use Math::RiceMath::Sampling::Error ();

our $VERSION = 'v0.1.2';

# Loaded when this module runs, not when it compiles (a syntax check needs no FFI::Platypus).
require Math::RiceMath::Sampling::FFI;

# Row: Perl name, C name, argument names, tokens in C order (T float, u uint64, s size_t, r source;
# <x read only, =x array in place, &x scalar reference, >x result; x is T u i z b). A twin _f32 uses float for T.
my @TABLE = (
    [ 'uniform_open',  'uniform_open',  'bits',                                 'u >T' ],
    [ 'uniform_fine',  'uniform_fine',  'rng',                                  'r >T' ],
    [ 'uniform_below', 'uniform_below', 'n rng',                                'u r >u' ],
    [ 'shuffle',       'shuffle_u64',   'items rng',                            '=u r' ],
    [ 'alias_build',   'alias_build',   'weights threshold alias work',         '<u =u =i =i >u' ],
    [ 'alias_sample',  'alias_sample',  'threshold alias total rng',            '<u <i u r >z' ],
    [ 'alias_weights_from_float', 'alias_weights_from_float', 'weights scaled', '<T =u >i' ],
    [   'alias_build_float',                   'alias_build_float',
        'weights scaled threshold alias work', '<T =u =u =i =i >u'
    ],
    [ 'exponential',         'exponential',      'rate rng',                      'T r >T' ],
    [ 'weibull',             'weibull',          'shape scale rng',               'T T r >T' ],
    [ 'gumbel',              'gumbel',           'location scale rng',            'T T r >T' ],
    [ 'logistic',            'logistic',         'location scale rng',            'T T r >T' ],
    [ 'cauchy',              'cauchy',           'location scale rng',            'T T r >T' ],
    [ 'pareto',              'pareto',           'shape scale rng',               'T T r >T' ],
    [ 'standard_normal',     'standard_normal',  'rng',                           'r >T' ],
    [ 'normal',              'normal',           'mean standard_deviation rng',   'T T r >T' ],
    [ 'normal_tail',         'normal_tail',      'a rng',                         'T r >T' ],
    [ 'normal_truncated',    'normal_truncated', 'lower upper rng',               'T T r >T' ],
    [ 'normal_between',      'normal_between',   'mean std_dev lower upper rng',  'T T T T r >T' ],
    [ 'cholesky_lower',      'cholesky_lower',   'covariance n lower',            '<T s =T' ],
    [ 'multivariate_normal', 'multivariate_normal', 'mean lower out rng',         '<T <T =T r' ],
    [ 'unit_sphere',         'unit_sphere',         'out rng',                    '=T r' ],
    [ 'unit_ball',           'unit_ball',           'out rng',                    '=T r' ],
    [ 'gamma',               'gamma',               'shape scale rng',            'T T r >T' ],
    [ 'beta',                'beta',                'a b rng',                    'T T r >T' ],
    [ 'chi_squared',         'chi_squared',         'degrees_of_freedom rng',     'T r >T' ],
    [ 'student_t',           'student_t',           'degrees_of_freedom rng',     'T r >T' ],
    [ 'dirichlet',           'dirichlet',           'alpha out rng',              '<T =T r' ],
    [ 'fisher_f',            'fisher_f',            'd1 d2 rng',                  'T T >T r' ],
    [ 'poisson',             'poisson',             'mean rng',                   'T >u r' ],
    [ 'binomial',            'binomial',            'n p rng',                    'u T >u r' ],
    [ 'bernoulli',           'bernoulli',           'p rng',                      'T r >b' ],
    [ 'bernoulli_ratio',     'bernoulli_ratio',     'numerator denominator rng',  'u u r >b' ],
    [ 'geometric',           'geometric',           'p rng',                      'T r >u' ],
    [ 'hypergeometric',      'hypergeometric',  'population successes draws rng', 'u u u >u r' ],
    [ 'multinomial',         'multinomial',     'n weights out rng',              'u <T =u r' ],
    [ 'stratified',          'stratified',      'out rng',                        '=T r' ],
    [ 'latin_hypercube',     'latin_hypercube', 'n out perm rng',                 's =T =i r' ],
    [ 'latin_hypercube_centered', 'latin_hypercube_centered', 'n out perm rng',      's =T =i r' ],
    [ 'jittered_grid',            'jittered_grid',            'k d out rng',         'i s =T r' ],
    [ 'choose_sorted',            'choose_sorted',            'n out rng',           'u =u r' ],
    [ 'reservoir_offer',          'reservoir_offer',          'items seen item rng', '=u &u u r' ],
    [ 'reservoir_skip_start',     'reservoir_skip_start',     'k rng',               'u >T r' ],
    [ 'reservoir_skip_next',      'reservoir_skip_next',      'k w rng', 'u &T >u >u r' ],
    [   'weighted_reservoir_offer',       'weighted_reservoir_offer',
        'items keys len item weight rng', '=u =T &z u T r'
    ],
);

# The C library has no float twin for these; the _f32 name calls the same C function.
my %NO_NATIVE_F32 = map { $_ => 1 }
    qw(uniform_below shuffle alias_build alias_sample bernoulli_ratio hypergeometric choose_sorted reservoir_offer);
my %C_TYPE      = ( u => 'uint64', s => 'size_t', i => 'uint32', z => 'size_t', b => 'sint32' );
my %PACK        = ( u => 'Q', i => 'L', z => 'J', b => 'l' );
my @DETAIL_BITS = (
    [ 1,  'expected' ],
    [ 2,  'found' ],
    [ 4,  'index' ],
    [ 8,  'expected_value' ],
    [ 16, 'found_value' ]
);
our ( @EXPORT_OK, %ARGUMENTS );    # %ARGUMENTS: the argument names of each function, for the tests
sub _token { my ($token) = @_; return length $token == 1 ? ( q{}, $token ) : split //msx, $token }

sub _type_of {
    my ( $token, $type ) = @_;
    my ( $m,     $k )    = _token($token);
    return ( 'next_u64', 'opaque' ) if $k eq 'r';
    return $type->{$k}              if $m eq q{};
    return ( $m eq '>' || $m eq '&' ) ? 'opaque' : ( 'opaque', 'size_t' );
}

sub _types_for {
    my ( $tokens, $float ) = @_;
    my %type  = ( %C_TYPE, T => $float );
    my @types = map { _type_of( $_, \%type ) } @{$tokens};
    return \@types;
}

sub _word_source {
    my ( $rng, $failures ) = @_;
    return sub {
        my $word = eval {
            ref $rng eq 'CODE' ? $rng->() : ( shift @{$rng} // die "random source is exhausted\n" );
        };
        return $word if defined $word;
        push @{$failures}, $@ || "random source gave no word\n";
        return 1 << 63;
    };
}

# Pack the buffers; return the C arguments, the packed buffers, the in-place ones and the result.
sub _arguments {
    my ( $tokens, $values, $pack, $source ) = @_;
    my ( @c_args, @keep, @changed, @result );
    my @values = @{$values};
    for my $token ( @{$tokens} ) {
        my ( $mode, $kind ) = _token($token);
        if ( $kind eq 'r' ) { push @c_args, $source, undef; next }
        if ( $mode eq q{} ) { push @c_args, shift @values; next }
        my $value = $mode eq '>' ? [0]           : shift @values;
        my $array = $mode eq '&' ? [ ${$value} ] : $value;
        push @keep,    pack $pack->{$kind} . q{*}, @{$array};
        push @c_args,  Math::RiceMath::Sampling::FFI::buffer_pointer( $keep[-1] );
        push @c_args,  scalar @{$array}                   if $mode ne '>' && $mode ne '&';
        push @changed, [ $value, $#keep, $pack->{$kind} ] if $mode eq q{=} || $mode eq '&';
        push @result,  [ $#keep, $pack->{$kind} ]         if $mode eq '>';
    }
    return ( \@c_args, \@keep, \@changed, \@result );
}
sub _text { my ($text) = @_; $text //= q{}; $text =~ s/\0.*//msx; return $text }

sub _throw {
    my ( $code, $detail ) = @_;
    my %fields = (
        status    => $code,
        kind      => Math::RiceMath::Sampling::FFI::kind($code),
        kind_name => Math::RiceMath::Sampling::FFI::kind_name($code),
        field     => _text( $detail->field ),
        reason    => _text( $detail->reason ),
        position  => ( $code >> 8 ) ? ( $code >> 8 ) - 1 : undef,
    );
    for my $bit (@DETAIL_BITS) {
        $fields{ $bit->[1] } = $detail->${ \$bit->[1] } if $detail->set & $bit->[0];
    }
    Math::RiceMath::Sampling::Error->class_for_kind( $fields{kind} )->throw(%fields);
    return;
}

sub _make {
    my ( $c_name, $names, $spec, $suffix, $native_suffix ) = @_;
    my @tokens = split q{ }, $spec;
    my $pack   = { %PACK, T => $suffix ? 'f' : 'd' };
    my $types  = _types_for( \@tokens, $suffix ? 'float' : 'double' );
    my $call
        = Math::RiceMath::Sampling::FFI::function( "rm_sampling_$c_name$native_suffix", $types );
    my @names = split q{ }, $names;
    return sub {
        die 'expected ' . scalar(@names) . " arguments ($names)\n" if @_ != @names;
        my ( @failures, %arg );
        @arg{@names} = @_;
        my $source
            = exists $arg{rng}
            ? Math::RiceMath::Sampling::FFI::callback( _word_source( $arg{rng}, \@failures ) )
            : undef;
        my ( $c_args, $keep, $changed, $result )
            = _arguments( \@tokens, [ map { $arg{$_} } grep { $_ ne 'rng' } @names ], $pack,
            $source );
        my $detail = Math::RiceMath::Sampling::FFI::Detail->new;
        my $code   = $call->call( @{$c_args}, $detail->pointer );
        for my $buffer ( @{$changed} ) {
            my @values = unpack $buffer->[2] . q{*}, $keep->[ $buffer->[1] ];
            if   ( ref $buffer->[0] eq 'SCALAR' ) { ${ $buffer->[0] } = $values[0] }
            else                                  { @{ $buffer->[0] } = @values }
        }
        die $failures[0]         if @failures;    ## no critic (ErrorHandling::RequireCarping) -- rethrows the source's own error unchanged
        _throw( $code, $detail ) if $code;
        my @values = map { unpack $_->[1], $keep->[ $_->[0] ] } @{$result};
        return @values if @values > 1;
        return $values[0];
    };
}

for my $row (@TABLE) {
    my ( $name, $c_name, $names, $spec ) = @{$row};
    $ARGUMENTS{$name} = $names;
    for my $suffix ( q{}, '_f32' ) {
        no strict 'refs';                         ## no critic (TestingAndDebugging::ProhibitNoStrict) -- one table builds every public sub
        *{ __PACKAGE__ . "::$name$suffix" }
            = _make( $c_name, $names, $spec, $suffix, $NO_NATIVE_F32{$name} ? q{} : $suffix );
        push @EXPORT_OK, "$name$suffix";
    }
}

# Deprecated spellings forward to the public canonical entry points in both precisions.
for my $suffix ( q{}, '_f32' ) {
    my $canonical = __PACKAGE__->can("latin_hypercube_centered$suffix");
    my $name      = "latin_hypercube_centred$suffix";
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- install the deprecated forwarding aliases
    *{ __PACKAGE__ . "::$name" } = sub { return $canonical->(@_) };
    $ARGUMENTS{$name} = $ARGUMENTS{latin_hypercube_centered} if $suffix eq q{};
    push @EXPORT_OK, $name;
}

1;

__END__

=head1 NAME

Math::RiceMath::Sampling - Sampling through the RiceMath C library

=head1 DESCRIPTION

Binding of the RiceMath sampling C library (FFI::Platypus). A C<$rng> is a code reference
that returns one 64-bit word per call, or an array reference of words. An array reference
that the C function fills is changed in place. The scalar result is the return value.

=head1 FUNCTIONS

=over 4

=item uniform_open, uniform_open_f32

=item uniform_fine, uniform_fine_f32

=item uniform_below, uniform_below_f32

=item shuffle, shuffle_f32

=item alias_build, alias_build_f32

=item alias_sample, alias_sample_f32

=item alias_weights_from_float, alias_weights_from_float_f32

=item alias_build_float, alias_build_float_f32

=item exponential, exponential_f32

=item weibull, weibull_f32

=item gumbel, gumbel_f32

=item logistic, logistic_f32

=item cauchy, cauchy_f32

=item pareto, pareto_f32

=item standard_normal, standard_normal_f32

=item normal, normal_f32

=item normal_tail, normal_tail_f32

=item normal_truncated, normal_truncated_f32

=item normal_between, normal_between_f32

=item cholesky_lower, cholesky_lower_f32

=item multivariate_normal, multivariate_normal_f32

=item unit_sphere, unit_sphere_f32

=item unit_ball, unit_ball_f32

=item gamma, gamma_f32

=item beta, beta_f32

=item chi_squared, chi_squared_f32

=item student_t, student_t_f32

=item dirichlet, dirichlet_f32

=item fisher_f, fisher_f_f32

=item poisson, poisson_f32

=item binomial, binomial_f32

=item bernoulli, bernoulli_f32

=item bernoulli_ratio, bernoulli_ratio_f32

=item geometric, geometric_f32

=item hypergeometric, hypergeometric_f32

=item multinomial, multinomial_f32

=item stratified, stratified_f32

=item latin_hypercube, latin_hypercube_f32

=item latin_hypercube_centered, latin_hypercube_centered_f32

Canonical centered Latin hypercube samplers.

=item latin_hypercube_centred, latin_hypercube_centred_f32

Deprecated: use C<latin_hypercube_centered> and C<latin_hypercube_centered_f32>.
These aliases forward to the corresponding canonical functions.

=item jittered_grid, jittered_grid_f32

=item choose_sorted, choose_sorted_f32

=item reservoir_offer, reservoir_offer_f32

=item reservoir_skip_start, reservoir_skip_start_f32

=item reservoir_skip_next, reservoir_skip_next_f32

=item weighted_reservoir_offer, weighted_reservoir_offer_f32

Each has a C<_f32> twin. The arguments are those of the Rust functions of the same name.
C<seen>, C<len> and C<w> are scalar references, updated in place. C<reservoir_skip_next>
returns the list C<($skip, $slot)>; other scalar results are returned directly.
The integer-only functions use the same C export for both names.

=back

=head1 ERRORS

A non-zero C code throws an object of a subclass of L<Math::RiceMath::Sampling::Error>
with the fields of the C detail. A die in a random source is thrown again after the call.

=cut
