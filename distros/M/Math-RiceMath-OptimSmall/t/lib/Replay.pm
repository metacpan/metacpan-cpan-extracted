package Replay;
use 5.020;
use strict;
use warnings;
use Carp       qw(croak);
use English    qw(-no_match_vars);
use File::Temp qw(tempdir);
use File::Spec;
use JSON::PP       qw(decode_json);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use Math::RiceMath::OptimSmall;

my %functions = (
    0  => [ 'golden',                 [ 0, 8, 9 ] ],
    1  => [ 'brent_min',              [ 0, 8, 9 ] ],
    2  => [ 'bracket_min',            [ 0, 8, 9 ] ],
    3  => [ 'cholesky_factor',        [0] ],
    4  => [ 'cholesky_solve',         [ 0, 1 ] ],
    5  => [ 'covariance',             [ 0, 1 ] ],
    6  => [ 'gradient_fd',            [0] ],
    7  => [ 'jacobian_fd',            [ 0, 1 ] ],
    8  => [ 'nelder_mead',            [ 0, 6, 7 ] ],
    9  => [ 'powell',                 [ 0, 6, 7 ] ],
    10 => [ 'levenberg_marquardt',    [ 0, 1, 2, 8, 9 ] ],
    11 => [ 'levenberg_marquardt_fd', [ 0, 1, 7, 8 ] ],
    18 => [ 'cholesky_logdet',        [0] ],
    19 => [ 'cholesky_inverse',       [0] ],
    20 => [ 'cholesky_rank1_update',  [ 0, 1 ] ],
    21 => [ 'covariance_unscaled',    [ 0, 1 ] ],
    22 => [ 'standard_errors',        [0] ],
    23 => [ 'correlation',            [0] ],
);

sub function_ids {
    my @ids = sort { $a <=> $b } keys %functions;
    return @ids;
}

sub decode_bits {
    my ($words) = @_;
    return [] if $words eq '-';
    return [ map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $_ } split /,/xms, $words ];
}

sub encode_bits {
    my (@values) = @_;
    return '-' if !@values;
    return join q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @values;
}

sub single_bits {
    my ($value) = @_;
    return unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value;
}

sub load_rows {
    my $path = $ENV{RICEMATH_OPTIM_SMALL_RESULTS};
    croak 'RICEMATH_OPTIM_SMALL_RESULTS must name the Rust fixture results' if !$path;
    open my $input, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    my @lines = <$input>;
    close $input or croak $OS_ERROR;
    my ( @rows, $end );
    for my $line (@lines) {
        croak 'Unexpected line after END' if defined $end;
        my @fields = split /\s+/xms, $line;
        if ( @fields == 2 && $fields[0] eq 'END' && $fields[1] =~ /\A\d+\z/xms ) {
            $end = $fields[1];
            next;
        }
        croak "Malformed reference line: $line" if @fields != 8 || shift(@fields) ne 'R';
        croak "Unknown precision: $line"        if $fields[0] !~ /\Af(?:32|64)\z/xms;
        croak "Unknown function: $line"         if !exists $functions{ $fields[1] };
        for my $words ( @fields[ 3, 4 ] ) {
            croak "Malformed bits: $line"
                if $words !~ /\A(?:-|[0-9a-f]{16}(?:,[0-9a-f]{16})*)\z/xms;
        }
        croak "Malformed status: $line" if $fields[5] !~ /\A\d+\z/xms;
        push @rows, \@fields;
    }
    croak 'Missing END or empty reference' if !defined $end || !@rows;
    return ( \@rows, $end );
}

# The callback evaluator uses libm and native precision, independently of the solvers.
# Compile in a temporary directory; no generated source becomes a distribution file.
my ( $native, %callbacks );

sub native_callbacks {
    return if $native;
    require FFI::Platypus;
    my $root = abs_path( dirname(__FILE__) . '/../../..' );
    open my $build, '-|', 'nice', '-n', '10', 'cargo', 'build', '--offline', '--locked',
        '-j', '2', '--package=libm', '--message-format=json', '--manifest-path', "$root/Cargo.toml"
        or croak "Cannot build callback libm: $OS_ERROR";
    my @messages = <$build>;
    close $build or croak 'Cannot build callback libm';
    my @libm;
    for my $line (@messages) {
        my $message = decode_json($line);
        push @libm, grep {/[.]rlib\z/xms} @{ $message->{filenames} // [] };
    }
    croak 'Expected one libm artifact' if @libm != 1;
    my $directory = tempdir( CLEANUP => 1 );
    my $library   = File::Spec->catfile( $directory,
        'callbacks.' . ( $OSNAME eq 'darwin' ? 'dylib' : 'so' ) );
    my $source = <<'RUST';
macro_rules! evaluator { ($name:ident, $t:ty, $exp:ident, $cos:ident, $sqrt:ident) => {
#[unsafe(no_mangle)]
pub unsafe extern "C" fn $name(p: u32, mode: u32, x: *const $t, n: usize, out: *mut $t, m: usize) -> $t {
    // SAFETY: the Perl FFI passes live arrays of exactly n input and m output elements.
    let (x, out) = unsafe { (std::slice::from_raw_parts(x,n), std::slice::from_raw_parts_mut(out,m)) };
    let c = |v: f64| v as $t;
    let a = x.first().copied().unwrap_or(<$t>::NAN);
    let b = x.get(1).copied().unwrap_or(<$t>::NAN);
    let d = x.get(2).copied().unwrap_or(<$t>::NAN);
    let sq = |v: $t| v*v;
    let circle = [(4.,2.1),(3.1,4.2),(1.,5.),(-1.9,2.9),(-2.1,0.8),(1.2,-1.)];
    if mode == 0 { return match p {
        0 => sq(a-c(2.)), 1 => libm::$cos(a), 2 => libm::$exp(a)-c(2.)*a,
        3 => a+c(1.)/a, 4 => c(1000.)+sq(a-c(0.3)), 5 => sq(a-c(1000.25)), 6 => a,
        7 => sq(a-c(1.))+sq(b+c(2.))+sq(d-c(0.5)),
        8 => {let (u,v)=(b-a*a,c(1.)-a); c(100.)*(u*u)+v*v},
        9 => {let u=c(1.5)-a+a*b; let v=c(2.25)-a+a*(b*b); let w=c(2.625)-a+a*(b*b*b); u*u+v*v+w*w},
        10 => {let (u,v)=(a+c(2.)*b-c(7.),c(2.)*a+b-c(5.)); u*u+v*v},
        11 => x.iter().zip([(1.,1.),(10.,-1.),(100.,2.),(1000.,0.5)]).fold(c(0.),|s,(v,(w,z))|s+c(w)*((*v-c(z))*(*v-c(z)))),
        12 => (a-c(100.5))*(a-c(100.5))+c(2.)*((b+c(50.25))*(b+c(50.25))),
        13 => c(100.)+((a-c(0.5))*(a-c(0.5))+(b-c(0.25))*(b-c(0.25))), _ => <$t>::NAN
    }; }
    if mode == 1 { for (k,r) in out.iter_mut().enumerate() {let t=c(k as f64); *r=match p {
        14 => if k==0 {c(10.)*(b-a*a)} else {c(1.)-a},
        15 => a*libm::$exp(b*t)-c([2.05,1.18,0.75,0.43,0.29,0.15,0.10,0.06][k]),
        16 => a+t*(b+t*d)-c([1.1,1.9,3.2,4.8,7.1,9.9][k]),
        17 => {let (px,py)=circle[k]; let (dx,dy)=(c(px)-a,c(py)-b); libm::$sqrt(dx*dx+dy*dy)-d},
        _ => <$t>::NAN
    }; }} else {for (k,row) in out.chunks_exact_mut(n.max(1)).enumerate() {
        let t=c(k as f64); let e=libm::$exp(b*t);
        let vals=match p {
            14 => if k==0 {[-c(20.)*a,c(10.),<$t>::NAN]} else {[-c(1.),c(0.),<$t>::NAN]},
            15 => [e,a*t*e,<$t>::NAN], 16 => [c(1.),t,t*t],
            17 => {let (px,py)=circle[k]; let (dx,dy)=(c(px)-a,c(py)-b); let r=libm::$sqrt(dx*dx+dy*dy); [-dx/r,-dy/r,-c(1.)]},
            _ => [<$t>::NAN;3]
        }; for (v,z) in row.iter_mut().zip(vals) {*v=z;}
    }}
    c(0.)
}}; }
evaluator!(evaluate, f64, exp, cos, sqrt);
evaluator!(evaluate_f32, f32, expf, cosf, sqrtf);
RUST
    open my $compiler, '|-', 'nice', '-n', '10', 'rustc', '--edition=2024',
        '--crate-type=cdylib', '--crate-name=replay_callbacks', '--extern', "libm=$libm[0]",
        '-o', $library, '-'
        or croak "Cannot start rustc: $OS_ERROR";
    print {$compiler} $source or croak $OS_ERROR;
    close $compiler           or croak 'Cannot compile reference callback arithmetic';
    $native = FFI::Platypus->new( api => 2 );
    $native->lib($library);

    for my $single ( 0, 1 ) {
        my $type = $single ? 'float' : 'double';
        $callbacks{$single} = $native->function( 'evaluate' . ( $single ? '_f32' : q{} ),
            [ 'uint32', 'uint32', "$type\[\]", 'size_t', "$type\[\]", 'size_t' ], $type );
    }
    return;
}

sub callback {
    my ( $problem, $single, $mode ) = @_;
    native_callbacks();
    my @names = qw(parabola cosine exp_lin recip offset far edge sphere3 rosenbrock beale booth
        ellipse4 far2 offset2 rosen_ls exp_fit quad_fit circle);
    my %ids;
    @ids{@names} = 0 .. $#names;
    my $id = $ids{$problem} // 99;
    return sub {
        my ( $x, $out ) = @_;
        $x = [$x] if ref $x ne 'ARRAY';
        $out //= [];
        my $result = $callbacks{$single}->call(
            $id, $mode,
            @{$x} ? $x : [0],
            scalar @{$x},
            @{$out} ? $out : [0],
            scalar @{$out}
        );
        return $single ? single_bits($result) : $result;
    };
}

sub options {
    my (@values) = @_;
    my %options;
    @options{qw(xtol_abs xtol_rel ftol_abs ftol_rel gtol max_iter max_evals)} = @values;
    return \%options;
}

sub matrix_arguments {
    my ( $id, $values ) = @_;
    my @a = @{$values};
    my ( $args, $out );
    my $n = $a[0];
    $out = [ (0) x ( $id == 22 ? $n : $n * $n ) ];
    my %layouts = (
        3 => sub { return [ [ @a[ 1 .. $#a ] ], $n ]; },
        4 => sub { return [ [ @a[ 2 .. 1 + $a[1] ] ], $n, [ @a[ 2 + $a[1] .. $#a ] ] ]; },
        5 => sub {
            return [
                [ @a[ 3 .. $#a ] ],
                $n, $a[1], $a[2],
                [ (0) x ( $a[1]**2 ) ],
                [ (0) x ( $a[1]**2 + $a[1] ) ]
            ];
        },
        18 => sub { return [ [ @a[ 1 .. $#a ] ],       $n ]; },
        19 => sub { return [ [ @a[ 1 .. $#a ] ],       $n, $out ]; },
        20 => sub { return [ [ @a[ 2 .. 1 + $a[1] ] ], $n, [ @a[ 2 + $a[1] .. $#a ] ] ]; },
        21 => sub {
            return [
                [ @a[ 2 .. $#a ] ],
                $n, $a[1],
                [ (0) x ( $a[1]**2 ) ],
                [ (0) x ( $a[1]**2 + $a[1] ) ]
            ];
        },
        22 => sub { return [ [ @a[ 1 .. $#a ] ], $n, $out ]; },
        23 => sub { return [ [ @a[ 1 .. $#a ] ], $n, $out ]; },
    );
    $args = $layouts{$id}->();
    $out  = $args->[0]  if $id == 3 || $id == 20;
    $out  = $args->[-1] if $id == 4;
    $out  = $args->[-2] if $id == 5 || $id == 21;
    $out  = []          if $id == 18;
    return ( $args, $out );
}

sub prepare {
    my ($row) = @_;
    my ( $precision, $id, $problem, $words ) = @{$row};
    my ( $name, $integers ) = @{ $functions{$id} };
    my @inputs = @{ decode_bits($words) };
    for my $index ( @{$integers} ) { $inputs[$index] = int $inputs[$index]; }
    my $single = $precision eq 'f32' ? 1 : 0;
    my ( $args, $out ) = ( [], [] );
    if ( $id <= 2 ) {
        $args = [ callback( $problem, $single, 0 ), @inputs[ 1, 2 ], options( @inputs[ 3 .. 9 ] ) ];
        return ( Math::RiceMath::OptimSmall->can( $name . ( $single ? '_f32' : q{} ) ),
            $args, $out );
    }
    if ( $id == 6 ) {
        my $x = [ @inputs[ 1 .. $#inputs ] ];
        $out  = [ (0) x @{$x} ];
        $args = [ callback( $problem, $single, 0 ), $x, $out ];
        return ( Math::RiceMath::OptimSmall->can( $name . ( $single ? '_f32' : q{} ) ),
            $args, $out );
    }
    if ( $id == 7 ) {
        my $n = $inputs[1];
        my $x = [ @inputs[ 2 .. 1 + $n ] ];
        my $r = [ @inputs[ 2 + $n .. $#inputs ] ];
        $out  = [ (0) x ( $n * @{$r} ) ];
        $args = [ callback( $problem, $single, 1 ), $x, $r, $out, [ (0) x @{$r} ] ];
        return ( Math::RiceMath::OptimSmall->can( $name . ( $single ? '_f32' : q{} ) ),
            $args, $out );
    }
    if ( $id >= 8 && $id <= 11 ) {
        my $offset = $id == 10 ? 3 : $id == 11 ? 2 : 1;
        my $o      = options( @inputs[ $offset .. $offset + 6 ] );
        $out = [ @inputs[ $offset + 7 .. $#inputs ] ];
        my $n = @{$out};
        if ( $id <= 9 ) {
            my $work
                = $id == 8
                ? Math::RiceMath::OptimSmall::nelder_mead_work_len($n)
                : Math::RiceMath::OptimSmall::powell_work_len($n);
            $args = [ callback( $problem, $single, 0 ), $out, $o, [ (0) x $work ] ];
        }
        else {
            my $m    = $inputs[ $offset - 1 ];
            my $work = Math::RiceMath::OptimSmall::lm_work_len( $m, $n );
            $args = [ callback( $problem, $single, 1 ), $out, $m, $o, [ (0) x $work ] ];
            splice @{$args}, 1, 0, callback( $problem, $single, 2 ) if $id == 10;
        }
    }
    else {
        ( $args, $out ) = matrix_arguments( $id, \@inputs );
    }
    return ( Math::RiceMath::OptimSmall->can( $name . ( $single ? '_f32' : q{} ) ), $args, $out );
}

sub compare_call {
    my ($row) = @_;
    my ( $precision, $id, $problem, $arguments, $expected, $status, $field ) = @{$row};
    my ( $call, $args, $out ) = prepare($row);
    my $result;
    my $ok    = eval { $result = $call->( @{$args} ); 1; };
    my $error = $EVAL_ERROR;
    if ( !$ok ) {
        return "Unexpected exception: $error"
            if !ref $error || !$error->isa('Math::RiceMath::OptimSmall::Error');
        return 'status or detail field differs: ' . $error->status . q{ } . ( $error->field || '-' )
            if $error->status != $status || ( $error->field || '-' ) ne $field;

        # Result bits are checked on success; IterationLimit payloads are unavailable.
        return;
    }
    return "Expected status $status field $field; got success" if $status || $field ne '-';
    my @values;
    if ( ref $result eq 'HASH' ) {
        my @keys
            = $id == 2 ? qw(a b c fa fb fc evaluations)
            : $id <= 1 ? qw(x value lo hi iterations evaluations stop)
            :            qw(value iterations evaluations jacobians stop);
        @values = @{$result}{@keys};
        push @values, @{$out} if $id >= 8 && $id <= 11;
    }
    else {
        @values = ( defined $result ? ($result) : (), @{$out} );
        push @values, @{ $args->[-1] } if $id == 20;
    }
    my $actual = encode_bits(@values);
    return "bits expected $expected; got $actual" if $actual ne $expected;
    return;
}
1;
__END__
=head1 NAME

Replay - Exact wire-result checks through the public Perl API

=head1 DESCRIPTION

Reads R records and their END count. Callback problems use the same libm dependency
and operation order as the Rust fixture evaluator, including f32 arithmetic.
Only the callbacks use the temporary native helper; every solver call uses the
public Math::RiceMath::OptimSmall subroutine.

=cut
