package Math::RiceMath::Orthopoly;

use strict;
use warnings;

use Exporter 'import';

our $VERSION = 'v0.1.2';
our @EXPORT_OK;
use Math::RiceMath::Orthopoly::FFI ();
my $error_class = 'Math::RiceMath::Orthopoly::Error';
my $ffi         = Math::RiceMath::Orthopoly::FFI::load();
my @table;
my %family_code = (
    legendre    => 0,
    chebyshev_t => 1,
    chebyshev_u => 2,
    hermite_h   => 3,
    hermite_he  => 4,
    laguerre    => 5,
    gegenbauer  => 6,
    jacobi      => 7
);

for my $family (
    qw(chebyshev_t chebyshev_u hermite_h hermite_he gegenbauer_c jacobi_p
    laguerre_l gen_laguerre_l legendre_p)
    )
{
    my @params
        = $family eq 'gegenbauer_c'   ? ('lambda')
        : $family eq 'gen_laguerre_l' ? ('alpha')
        : $family eq 'jacobi_p'       ? qw(alpha beta)
        :                               ();
    push @table, map {
        [   "$family$_", "rm_orthopoly_$family$_",
            [ ( $_ eq '_all' ? () : 'n' ), @params, 'x', ( $_ eq '_all' ? 'out' : () ) ]
        ]
    } q{}, '_with_derivative', '_all';
}
push @table,
    map { [ $_, "rm_orthopoly_$_", [qw(nodes weights)] ] } qw(gauss_chebyshev_t gauss_chebyshev_u);
push @table,
    [
    'gauss_from_recurrence', 'rm_orthopoly_gauss_from_recurrence',
    [qw(alpha beta nodes weights work)]
    ];
push @table,
    map { [ $_, "rm_orthopoly_$_", [qw(nodes weights alpha beta work)] ] } qw(stieltjes lanczos);
my %rules = (
    gauss_legendre          => [qw(nodes weights)],
    gauss_lobatto_legendre  => [qw(nodes weights)],
    gauss_radau_legendre    => [qw(nodes weights)],
    gauss_hermite           => [qw(nodes weights work)],
    gauss_hermite_e         => [qw(nodes weights work)],
    gauss_laguerre          => [qw(nodes weights work)],
    gauss_gen_laguerre      => [qw(alpha nodes weights work)],
    gauss_gegenbauer        => [qw(lambda nodes weights work)],
    gauss_jacobi            => [qw(alpha beta nodes weights work)],
    recurrence_coefficients => [qw(family k)],
    recurrence_table        => [qw(family alpha beta)],
    chebyshev_series        => [qw(coeffs x)],
    legendre_series         => [qw(coeffs x)],
);
push @table, map { [ $_, "rm_orthopoly_$_", $rules{$_} ] } sort keys %rules;

sub _family {
    my ($family) = @_;
    my ( $name, @param ) = ref $family eq 'ARRAY' ? @{$family} : ($family);
    return ( $family_code{ $name // q{} } // -1, $param[0] // 0, $param[1] // 0 );
}

sub _prepare {
    my ( $args, $list, $mode ) = @_;
    if ( exists $args->{family} ) { splice @{$list}, 0, 1, _family( $args->{family} ) }
    if ( exists $args->{out} )    { push @{$list}, _length( 'out', $args->{out} ) }
    if ( exists $args->{coeffs} ) { splice @{$list}, 1, 0, _length( 'coeffs', $args->{coeffs} ) }
    if ( $mode eq 'table' ) {
        my $len = _length( 'alpha', $args->{alpha} );
        _length( 'beta', $args->{beta}, $len );
        push @{$list}, $len;
    }
    return if !exists $args->{nodes};
    my $n = _length( 'nodes', $args->{nodes} );
    _length( 'weights', $args->{weights}, $n );
    if ( $mode eq 'discrete' ) {
        my $m = _length( 'alpha', $args->{alpha} );
        _length( 'beta', $args->{beta}, $m );
        _length( 'work', $args->{work}, 2 * $n );
        splice @{$list}, 2, 0, $n;
        splice @{$list}, 5, 0, $m;
        return;
    }
    if    ( $mode eq 'recurrence' ) { _length( $_,     $args->{$_},   $n ) for qw(alpha beta work) }
    elsif ( exists $args->{work} )  { _length( 'work', $args->{work}, $n ) }
    push @{$list}, $n;
    return;
}

sub _length {
    my ( $name, $array, $expected ) = @_;
    if ( ref $array ne 'ARRAY' ) {
        $error_class->throw(
            status => 1,
            field  => $name,
            reason => 'must be an array reference'
        );
    }
    if ( defined $expected && @{$array} != $expected ) {
        $error_class->throw(
            status => 3,
            field  => $name,
            value  => scalar @{$array},
            limit  => $expected
        );
    }
    return scalar @{$array};
}

sub _call {
    my ( $function, $names, $mode, @args ) = @_;
    if ( @args != @{$names} ) {
        $error_class->throw(
            status => 3,
            field  => 'arguments',
            value  => scalar @args,
            limit  => scalar @{$names}
        );
    }
    my %args;
    @args{ @{$names} } = @args;
    _prepare( \%args, \@args, $mode );
    my ( $value, $derivative ) = ( 0, 0 );
    my $pair = $mode eq 'pair'   || $mode eq 'coef';
    my $one  = $mode eq 'scalar' || $mode eq 'series';
    push @args, \$value if $one || $pair;
    push @args, \$derivative if $pair;
    my $detail = Math::RiceMath::Orthopoly::FFI::Detail->new();
    my $status = $function->call( @args, $detail );

    if ($status) {
        my %data = ( status => $status );
        $data{field}  = ( split /\0/xms, $detail->name )[0]   if $status >= 1 && $status <= 4;
        $data{reason} = ( split /\0/xms, $detail->reason )[0] if $status == 1 || $status == 5;
        @data{qw(value limit)} = ( $detail->value, $detail->limit )
            if $status == 2 || $status == 3;
        $error_class->throw(%data);
    }
    return { value => $value, derivative => $derivative } if $mode eq 'pair';
    return { alpha => $value, beta       => $derivative } if $mode eq 'coef';
    return $one ? $value : undef;
}

sub _mode {
    my ($name) = @_;
    return
          $name =~ /_with_derivative\z/xms        ? 'pair'
        : $name =~ /_all\z/xms                    ? 'array'
        : $name =~ /\A(?:stieltjes|lanczos)\z/xms ? 'discrete'
        : $name eq 'gauss_from_recurrence'        ? 'recurrence'
        : $name eq 'recurrence_coefficients'      ? 'coef'
        : $name eq 'recurrence_table'             ? 'table'
        : $name =~ /_series\z/xms                 ? 'series'
        : $name =~ /\Agauss_/xms                  ? 'arrays'
        :                                           'scalar';
}

sub _types {
    my ( $mode, $real, $names ) = @_;
    my $arrays = $mode =~ /\A(?:discrete|recurrence|table)\z/xms;
    my @types  = map {
              $_ eq 'n' || $_ eq 'k'                                ? 'size_t'
            : $_ eq 'family'                                        ? ( 'sint32', $real, $real )
            : /\A(?:nodes|weights|work|out|coeffs)\z/xms || $arrays ? "$real\[\]"
            : $real
    } @{$names};
    push @types, 'size_t' if $mode =~ /\A(?:array|arrays|recurrence|table)\z/xms;
    if ( $mode eq 'discrete' ) {
        splice @types, 2, 0, 'size_t';
        splice @types, 5, 0, 'size_t';
    }
    splice @types, 1, 0, 'size_t' if $mode eq 'series';
    my $outputs
        = $mode eq 'pair' || $mode eq 'coef' ? 2 : $mode =~ /\A(?:scalar|series)\z/xms ? 1 : 0;
    return ( @types, ("$real*") x $outputs );
}

sub _install {
    for my $row (@table) {
        my ( $name, $cname, $names ) = @{$row};
        for my $suffix ( q{}, '_f32' ) {
            my $real     = $suffix ? 'float' : 'double';
            my $mode     = _mode($name);
            my @types    = _types( $mode, $real, $names );
            my $function = $ffi->function( "$cname$suffix", [ @types, 'detail*' ], 'sint32' );
            push @EXPORT_OK, "$name$suffix";
            ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install only names from the fixed public function table.
            no strict 'refs';
            *{"$name$suffix"} = sub { return _call( $function, $names, $mode, @_ ) };
        }
    }

    return;
}
_install();
1;

__END__

=head1 NAME

Math::RiceMath::Orthopoly - orthogonal polynomials over the ricemath-orthopoly C library

=head1 DESCRIPTION

L<FFI::Platypus> binds the C library. Functions take positional Rust arguments.
Array references are filled in place; preallocate outputs and scratch storage.
Array routines return undef; derivatives return a C<value>, C<derivative> hash.
Each function has the listed C<_f32> twin.

=head1 FUNCTIONS

    chebyshev_t(n, x); chebyshev_t_f32
    chebyshev_t_with_derivative(n, x); chebyshev_t_with_derivative_f32
    chebyshev_t_all(x, out); chebyshev_t_all_f32
    chebyshev_u(n, x); chebyshev_u_f32
    chebyshev_u_with_derivative(n, x); chebyshev_u_with_derivative_f32
    chebyshev_u_all(x, out); chebyshev_u_all_f32
    hermite_h(n, x); hermite_h_f32
    hermite_h_with_derivative(n, x); hermite_h_with_derivative_f32
    hermite_h_all(x, out); hermite_h_all_f32
    hermite_he(n, x); hermite_he_f32
    hermite_he_with_derivative(n, x); hermite_he_with_derivative_f32
    hermite_he_all(x, out); hermite_he_all_f32
    gegenbauer_c(n, lambda, x); gegenbauer_c_f32
    gegenbauer_c_with_derivative(n, lambda, x); gegenbauer_c_with_derivative_f32
    gegenbauer_c_all(lambda, x, out); gegenbauer_c_all_f32
    jacobi_p(n, alpha, beta, x); jacobi_p_f32
    jacobi_p_with_derivative(n, alpha, beta, x); jacobi_p_with_derivative_f32
    jacobi_p_all(alpha, beta, x, out); jacobi_p_all_f32
    gauss_chebyshev_t(nodes, weights); gauss_chebyshev_t_f32
    gauss_chebyshev_u(nodes, weights); gauss_chebyshev_u_f32
    gauss_from_recurrence(alpha, beta, nodes, weights, work); gauss_from_recurrence_f32
    stieltjes(nodes, weights, alpha, beta, work); stieltjes_f32
    lanczos(nodes, weights, alpha, beta, work); lanczos_f32
    laguerre_l(n, x); laguerre_l_f32
    laguerre_l_with_derivative(n, x); laguerre_l_with_derivative_f32
    laguerre_l_all(x, out); laguerre_l_all_f32
    gen_laguerre_l(n, alpha, x); gen_laguerre_l_f32
    gen_laguerre_l_with_derivative(n, alpha, x); gen_laguerre_l_with_derivative_f32
    gen_laguerre_l_all(alpha, x, out); gen_laguerre_l_all_f32
    legendre_p(n, x); legendre_p_f32
    legendre_p_with_derivative(n, x); legendre_p_with_derivative_f32
    legendre_p_all(x, out); legendre_p_all_f32
    gauss_legendre(nodes, weights); gauss_legendre_f32
    gauss_lobatto_legendre(nodes, weights); gauss_lobatto_legendre_f32
    gauss_radau_legendre(nodes, weights); gauss_radau_legendre_f32
    recurrence_coefficients(family, k); recurrence_coefficients_f32
    recurrence_table(family, alpha, beta); recurrence_table_f32
    gauss_hermite(nodes, weights, work); gauss_hermite_f32
    gauss_hermite_e(nodes, weights, work); gauss_hermite_e_f32
    gauss_laguerre(nodes, weights, work); gauss_laguerre_f32
    gauss_gen_laguerre(alpha, nodes, weights, work); gauss_gen_laguerre_f32
    gauss_gegenbauer(lambda, nodes, weights, work); gauss_gegenbauer_f32
    gauss_jacobi(alpha, beta, nodes, weights, work); gauss_jacobi_f32
    chebyshev_series(coeffs, x); chebyshev_series_f32
    legendre_series(coeffs, x); legendre_series_f32

A family is a name (legendre, chebyshev_t, chebyshev_u, hermite_h, hermite_he,
laguerre, gegenbauer, jacobi) or an array reference of the name and its
parameters, for example C<['jacobi', alpha, beta]>. C<recurrence_coefficients>
returns a C<alpha>, C<beta> hash. An unknown name throws UnknownFamily.

=head1 ERRORS

Failures throw subclasses of L<Math::RiceMath::Orthopoly::Error>, with the C
status and populated detail fields. Invalid array lengths are rejected before
entering C. Each call owns a separate detail record. LibraryNotFound reports
the override and default paths. Set RICEMATH_ORTHOPOLY_LIB before loading.

=head1 LICENSE

MIT OR Apache-2.0

=cut
