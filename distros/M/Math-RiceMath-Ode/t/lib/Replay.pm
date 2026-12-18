package Replay;
use strict;
use warnings;
use Carp                qw(croak);
use Math::RiceMath::Ode ();

# Function numbers follow the order of the C library; each name has a public sub and a _f32 twin.
my @NAMES = qw(error_norm initial_step hermite step work_len solve solve_with solve_dense
    solve_integral solve_event solve_event_dir solve_fixed richardson_work_len
    solve_fixed_richardson lu_factor lu_solve band_len band_lu_factor band_lu_solve lu_det
    lu_solve_transpose band_lu_det matrix_norm1 lu_rcond1 rosenbrock23_work_len fd_jacobian
    rosenbrock23_step rosenbrock23 rosenbrock23_fd_work_len rosenbrock23_fd);
my %TRIG;
my @STATS = qw(steps accepted rejected evaluations jacobians);

sub names { return @NAMES }

sub results_path {
    my ($env) = @_;
    my $path = $env->{RICEMATH_ODE_RESULTS};
    croak 'RICEMATH_ODE_RESULTS is not set: run the prove step of tools/gate.sh'
        if !defined $path || $path eq q{};
    return $path;
}

# Bit helpers: a value is 16 hex digits of its double bits.
sub to_hex   { my ($value) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $value }
sub from_hex { my ($value) = @_; return unpack 'd>', pack 'H*', $value }
sub single   { my ($value) = @_; return unpack 'f<', pack 'f<', $value }

sub hex_list {
    my @values = @_;
    return @values ? join q{,}, map { to_hex($_) } @values : q{-};
}

sub values_of {
    my ($text) = @_;
    return $text eq q{-} ? () : map { from_hex($_) } split /,/msx, $text;
}

sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    chomp @lines;
    my %file = ( rows => [], end => undef, open => [] );
    for my $line (@lines) {
        my @f = split /\t/msx, $line, -1;
        if    ( $f[0] eq 'T' ) { $TRIG{ $f[1] } = [ from_hex( $f[2] ), from_hex( $f[3] ) ]; }
        if    ( $f[0] eq 'R' ) { push @{ $file{rows} }, \@f }
        elsif ( $line =~ /^END\s(\d+)/msx ) { $file{end} = $1 }
        elsif ( $line =~ /^UNCOVERED\s?(.*)/msx ) {
            $file{open} = [ grep {length} split /,/msx, $1 ];
        }
    }
    return \%file;
}

# The test problems of the fixtures, one rounding per operation ($r rounds to the type).
sub problem {
    my ( $p, $r ) = @_;
    return sub {
        my ( $t, $y ) = @_;
        my ( $a, $b, $u, $v ) = @{$y};
        return [ -$a ]                          if $p == 0;
        return [ $b, -$a ]                      if $p == 1;
        return [ $r->( $a * $r->( 1 - $a ) ) ]  if $p == 2;
        return [ $r->( -$r->( 2 * $t ) * $a ) ] if $p == 3;
        if ( $p == 4 ) {
            my $r2 = $r->( $r->( $a * $a ) + $r->( $b * $b ) );
            my $r3 = $r->( $r2 * $r->( sqrt $r2 ) );
            return [ $u, $v, $r->( -$a / $r3 ), $r->( -$b / $r3 ) ];
        }
        return [
            $r->( $r->( -501 * $a ) + $r->( 500 * $b ) ),
            $r->( $r->( 500 * $a ) + $r->( -501 * $b ) )
            ]
            if $p == 5;
        return [
            $r->(
                      $r->( -10_000 * $r->( $a - $r->( $TRIG{ to_hex($t) }->[0] ) ) )
                    + $r->( $TRIG{ to_hex($t) }->[1] )
            )
        ];
    };
}

sub zeros { my ($count) = @_; return [ (0) x $count ] }

sub options_of {
    my @values = @_;
    my %o;
    @o{qw(rtol atol first_step max_step max_steps)} = @values;
    return \%o;
}

# Cuts a flat list into $count arrays of $n values.
sub chunks {
    my ( $n, $count, @v ) = @_;
    return map { [ splice @v, 0, $n ] } 1 .. $count;
}

sub solved {
    my ( $y, $stats ) = @_;
    return ( @{$y}, @{$stats}{@STATS} );
}

# Each entry: the positions of integer arguments, then a sub of (public sub, rounding, public name suffix, arguments).
my %TABLE = (
    error_norm => [
        [2],
        sub {
            my ( $c, $r, $s, $atol, $rtol, $n, @v ) = @_;
            return $c->( chunks( $n, 3, @v ), $atol, $rtol );
        }
    ],
    initial_step => [
        [ 0, 3, 9 ],
        sub {
            my ( $c, $r, $s, $p, $t0, $t1, $q, @rest ) = @_;
            my @o = splice @rest, 0, 5;
            my $n = shift @rest;
            my ( $y, $f0 ) = chunks( $n, 2, @rest );
            return $c->( problem( $p, $r ), $t0, $t1, $y, $f0, $q, options_of(@o),
                zeros( 2 * $n ) );
        }
    ],
    hermite => [
        [3],
        sub {
            my ( $c, $r, $s, $t, $t0, $t1, $n, @v ) = @_;
            my %step = ( t0 => $t0, t1 => $t1, n => $n );
            @step{qw(y0 y1 f0 f1)} = chunks( $n, 4, @v );
            my $out = zeros($n);
            $c->( \%step, $t, $out );
            return @{$out};
        }
    ],
    step => [
        [ 0, 1, 4 ],
        sub {
            my ( $c, $r, $s, $m, $p, $t, $h, $n, @v ) = @_;
            my ( $y, @k ) = ( [ splice @v, 0, $n ], @v );
            my ( $y_new, $err ) = ( zeros($n), zeros($n) );
            $c->( $m, problem( $p, $r ), $t, $h, $y, \@k, $y_new, $err );
            return ( @{$y_new}, @{$err} );
        }
    ],
    solve => [
        [ 0, 1, 8, 9 ],
        sub {
            my ( $c, $r, $s, $m, $p, $t0, $t1, @rest ) = @_;
            my @o     = splice @rest, 0, 5;
            my $n     = shift @rest;
            my $work  = zeros( Math::RiceMath::Ode->can("work_len$s")->( 8, $n ) );
            my $stats = $c->( $m, problem( $p, $r ), $t0, $t1, \@rest, options_of(@o), $work );
            return solved( \@rest, $stats );
        }
    ],
    solve_with => [
        [ 0, 1, 2, 9, 10 ],
        sub {
            my ( $c, $r, $s, $m, $p, $watch, $t0, $t1, @rest ) = @_;
            my @o     = splice @rest, 0, 5;
            my $n     = shift @rest;
            my $work  = zeros( Math::RiceMath::Ode->can("work_len$s")->( 8, $n ) );
            my $stats = $c->(
                $m,  problem( $p, $r ),
                $t0, $t1, \@rest, options_of(@o), $work, sub { return 0 }
            );
            return solved( \@rest, $stats );
        }
    ],
    lu_factor => [
        [0],
        sub {
            my ( $c, $r, $s, $n, @a ) = @_;
            my $pivots = zeros($n);
            $c->( \@a, $n, $pivots );
            return ( @a, @{$pivots} );
        }
    ],
    lu_solve => [
        [0],
        sub {
            my ( $c, $r, $s, $n, @v ) = @_;
            my ( $m, $p, $b ) = ( [ splice @v, 0, $n * $n ], [ splice @v, 0, $n ], \@v );
            $c->( $m, $n, $p, $b );
            return @{$b};
        }
    ],
);

# Supplementary function families share the packed native layouts.
for my $name (
    qw(work_len richardson_work_len band_len rosenbrock23_work_len rosenbrock23_fd_work_len))
{
    $TABLE{$name} = [ [], sub { my ( $c, $r, $s, @a ) = @_; return $c->(@a) } ];
}
for my $name (
    qw(band_lu_factor band_lu_solve lu_det lu_solve_transpose band_lu_det matrix_norm1 lu_rcond1))
{
    $TABLE{$name}
        = [ [], sub { my ( $c, $r, $s, @a ) = @_; return extra_matrix( $name, $c, \@a ) } ];
}
for my $name (
    qw(solve_dense solve_integral solve_event solve_event_dir solve_fixed solve_fixed_richardson fd_jacobian rosenbrock23_step rosenbrock23 rosenbrock23_fd)
    )
{
    $TABLE{$name}
        = [ [], sub { my ( $c, $r, $s, @a ) = @_; return extra_solver( $name, $c, $r, \@a ) } ];
}

sub extra_matrix {
    my ( $name, $c, $a ) = @_;
    my $n    = shift @{$a};
    my $band = $name =~ /^band_/msx;
    my ( $kl, $ku ) = $band ? ( shift @{$a}, shift @{$a} ) : ( 0, 0 );
    my $norm   = $name eq 'lu_rcond1' ? shift @{$a} : 0;
    my $matrix = [ splice @{$a}, 0, $band ? $n * ( 2 * $kl + $ku + 1 ) : $n * $n ];
    return $c->( $matrix, $n ) if $name eq 'matrix_norm1';
    my $factor = $name =~ /factor$/msx;
    my $pivots = $factor ? zeros($n) : [ splice @{$a}, 0, $n ];
    my @args   = ( $matrix, $n );
    push @args, $kl, $ku if $band;
    push @args, $pivots;
    if ($factor)               { $c->(@args);       return ( @{$matrix}, @{$pivots} ); }
    if ( $name =~ /solve/msx ) { $c->( @args, $a ); return @{$a}; }
    push @args, $norm, zeros( 2 * $n ) if $name eq 'lu_rcond1';
    return $c->(@args);
}

sub jacobian {
    my ( $p, $r ) = @_;
    return sub {
        my ( $t, $y ) = @_;
        return [ -1, 0 ]                                 if $p == 0;
        return [ 0, 1, -1, 0, 0, 0 ]                     if $p == 1;
        return [ $r->( 1 - $r->( 2 * $y->[0] ) ), 0 ]    if $p == 2;
        return [ $r->( -2 * $t ), $r->( -2 * $y->[0] ) ] if $p == 3;
        return [ -501, 500, 500, -501, 0, 0 ]            if $p == 5;
        return [
            -10_000,
            $r->(
                $r->( 10_000 * $r->( $TRIG{ to_hex($t) }->[1] ) ) - $r->( $TRIG{ to_hex($t) }->[0] )
            )
        ];
    };
}

sub extra_solver {
    my ( $name, $c, $r, $a ) = @_;
    my @head;
    push @head, shift @{$a} if $name =~ /^solve/msx;
    my $p = shift @{$a};
    push @head, problem( $p, $r );
    push @head, jacobian( shift @{$a}, $r )
        if $name eq 'rosenbrock23' || $name eq 'rosenbrock23_step';
    if ( $name eq 'solve_event' || $name eq 'solve_event_dir' ) {
        my $gp = shift @{$a};
        push @head, sub {
            my ( $t, $y ) = @_;
            return $gp == 0 ? $r->( $y->[0] - $r->(0.5) ) : $y->[ $gp == 4 ? 1 : 0 ];
        };
    }
    push @head, shift @{$a};
    push @head, shift @{$a} if $name ne 'fd_jacobian' && $name ne 'solve_dense';
    my $fixed = $name eq 'solve_fixed' || $name eq 'solve_fixed_richardson';
    my $o;
    if    ($fixed) { push @head, shift @{$a}; }
    elsif ( $name ne 'fd_jacobian' && $name ne 'rosenbrock23_step' ) {
        $o = options_of( splice @{$a}, 0, 5 );
    }
    my $direction = $name eq 'solve_event_dir' ? shift @{$a} : 0;
    return extra_run(
        {   name      => $name,
            call      => $c,
            args      => $a,
            head      => \@head,
            fixed     => $fixed,
            options   => $o,
            direction => $direction
        }
    );
}

sub extra_run {
    my ($ctx) = @_;
    my ( $name, $c, $a, $head, $fixed, $o, $direction )
        = @{$ctx}{qw(name call args head fixed options direction)};
    my @head  = @{$head};
    my $n     = shift @{$a};
    my $times = $name eq 'solve_dense' ? shift @{$a} : 0;
    my $y     = [ splice @{$a}, 0, $n ];
    my $work  = zeros( $n * $n + 16 * $n );
    if ( $name eq 'fd_jacobian' ) {
        my ( $jy, $jt ) = ( zeros( $n * $n ), zeros($n) );
        $c->( @head, $y, $a, $jy, $jt, $work );
        return ( @{$jy}, @{$jt} );
    }
    if ( $name eq 'rosenbrock23_step' ) {
        my $out = zeros( 2 * $n );
        $c->( @head, $y, $out, $work, zeros($n) );
        return @{$out};
    }
    if ( $name eq 'solve_dense' ) {
        my $out   = zeros( $n * $times );
        my $stats = $c->( @head, $y, $a, $out, $o, $work );
        return ( @{$out}, solved( $y, $stats ) );
    }
    if ( $name eq 'solve_integral' || $name eq 'solve_fixed_richardson' ) {
        my $out   = $name eq 'solve_integral' ? $a      : zeros($n);
        my @tail  = $fixed                    ? ($work) : ( $o, $work );
        my $stats = $c->( @head, $y, $out, @tail );
        return ( @{$y}, @{$out}, @{$stats}{@STATS} );
    }
    my @tail = $fixed ? ($work) : ( $o, $work );
    push @tail, zeros($n) if $name =~ /^rosenbrock/msx;
    if ( $name eq 'solve_event_dir' ) { @tail = ( { %{$o}, direction => $direction }, $work ); }
    my $out = $c->( @head, $y, @tail );
    if ( $name eq 'solve_event' || $name eq 'solve_event_dir' ) {
        return ( @{$y}, $out->{found}, $out->{t}, @{ $out->{stats} }{@STATS} );
    }
    return solved( $y, $out );
}

sub covered {
    return grep { exists $TABLE{ $NAMES[$_] } } 0 .. $#NAMES;
}

# Runs one R line through the public subs: returns (status, field, hex list of results).
sub replay {
    my ($row) = @_;
    my ( undef, $type, $number, $label, $arg_text ) = @{$row};
    my $name   = $NAMES[$number] // croak "$label: unknown function number $number";
    my $entry  = $TABLE{$name}   // croak "$label: no adapter for $name";
    my $suffix = $type eq 'f32' ? '_f32'   : q{};
    my $round  = $type eq 'f32' ? \&single : sub { return $_[0] };
    my @args   = values_of($arg_text);
    $args[$_] = int $args[$_] for @{ $entry->[0] };
    my $public = Math::RiceMath::Ode->can( $name . $suffix ) // croak "no public sub $name$suffix";
    my @got    = eval { $entry->[1]->( $public, $round, $suffix, @args ) };
    return ( 0, q{-}, hex_list(@got) ) if !$@;
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Ode::Error');
    my $field = $error->field;

    # Fixture statuses contain the kind code; compare the detail field separately.
    return ( $error->kind, ( defined $field && length $field ? $field : q{-} ), q{-} );
}

1;

__END__

=head1 NAME

Replay - helpers that replay the fixture results file through Math::RiceMath::Ode

=head1 DESCRIPTION

Reads the results file, converts values to and from their bits, and calls
the public subs for each line. Used by F<10-replay.t> only.

=cut
