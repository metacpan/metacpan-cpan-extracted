package Replay;
use 5.020;
use strict;
use warnings;
use Carp                     qw(croak);
use Scalar::Util             qw(blessed);
use Math::RiceMath::Dynamics ();

my @names = qw(free_response central_difference rayleigh_coefficients rayleigh_ratio
    zeta_from_decay zeta_from_half_power rayleigh_damping_matrix modal_damping_matrix
    modal_damping_ratios harmonic_response resonance_peak modes_work_len modes newmark
    newmark_bilinear newmark_mdof_work_len newmark_mdof piecewise_exact piecewise_peak
    energy_history input_energy_spectrum participation srss cqc_correlation cqc modal_time_history modal_force_frf
    modal_ground_frf step_response rectangular_pulse_response ramp_step_response
    half_sine_pulse_response triangular_pulse_response response_spectrum
    response_spectrum_total ductility_demand yield_strength_for_ductility constant_ductility_spectrum);

# Each row describes protocol input, public arguments, result fields, buffers and outputs.
# Integer input positions are named n, np, dof and cycles in the input column.
my @recipes = map { [ split /;/xms, $_, -1 ] } split /\n/xms, <<'RECIPES';
sys u0 v0 t;sys u0 v0 t;u v a;;
sys dt init:pair p:rest;sys dt p init out;;out:p3;out
omega_i omega_j zeta_i zeta_j;omega_i omega_j zeta_i zeta_j;a0 a1;;
a0 a1 omega;a0 a1 omega;;;
u_first u_last cycles;u_first u_last cycles;;;
f1 f2;f1 f2;;;
a0 a1 n m:nn k:nn;a0 a1 m k n c;;c:nn;c
n m:nn phi:nn omega2:n zeta:n;m phi omega2 zeta n work c;;work:nn c:nn;c
n c:nn phi:nn omega2:n;c phi omega2 n zeta;;zeta:n;zeta
zeta r;zeta r;rd phase rv ra tr;;
zeta;zeta;r_peak rd_peak;;
n;n;;;
n k:nn m:nn;k m n omega2 phi work;;omega2:n phi:nn work:modes;omega2 phi
sys gamma beta dt init:pair p:rest;sys gamma beta dt p init out;;out:p3;out
sys yield_force hardening dt p:rest;sys yield_force hardening dt p out;;out:p4;out
n;n;;;
n dt m:nn c:nn k:nn u0:n v0:n p:rest;matrices n dt p init work out;;work:mdof out:p3;out
sys dt init:pair p:rest;sys dt p init out;;out:p3;out
sys dt p:rest;sys dt p;;;
sys dt ag:rest;sys dt ag out;;out:ag4;out
dt zeta np periods:np ag:rest;ag dt zeta periods out;;out:periods2;out
n m:nn phi:n iota:n;m n phi iota;gamma effective_mass;;
r:rest;r;;;
beta zeta;beta zeta;;;
zeta n r:n omega:n;r omega zeta;;;
zeta dt n dof omega2:n phi:nn gamma:n ag:rest;basis zeta ag dt dof work out;;work:ag3 out:ag;out
zeta w n omega2:n phi:nn force:n;omega2 phi n zeta force w out;;out:n2;out
zeta w n omega2:n phi:nn gamma:n;basis zeta w out;;out:n2;out
sys t;sys t;u v;;
sys td t;sys td t;u v;;
sys tr t;sys tr t;u v;;
sys td t;sys td t;u v;;
sys td t;sys td t;u v;;
dt zeta np periods:np ag:rest;ag dt zeta periods out;;out:periods3;out
dt zeta np periods:np ag:rest;ag dt zeta periods work out;;work:ag3 out:periods2;out
sys yield_force hardening dt ag:rest;sys yield_force hardening dt ag work;;work:ag4;
sys mu hardening dt ag:rest;sys mu hardening dt ag work;;work:ag4;
dt zeta mu hardening np periods:np ag:rest;ag dt zeta mu hardening periods work out;;work:ag4 out:periods3;out
RECIPES

sub function_names { return @names }

sub decode {
    my ($hex) = @_;
    croak "Invalid result bits: $hex" if $hex !~ /\A[0-9a-f]{16}\z/xms;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $hex;
}

sub bits {
    my ($value) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub single {
    my ($value) = @_;
    return unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value;
}

sub size_of {
    my ( $shape, $v, $a ) = @_;
    my $n     = $v->{n} // 0;
    my %sizes = (
        pair  => 2,
        n     => $n,
        nn    => $n * $n,
        n2    => 2 * $n,
        modes => 3 * $n * $n,
        mdof  => 2 * $n * $n + 2 * $n,
        np    => $v->{np},
        rest  => scalar @{$a}
    );
    return $sizes{$shape} if exists $sizes{$shape};
    my ( $key, $factor ) = $shape =~ /\A([a-z]+)([0-9])?\z/xms;
    croak "Unknown buffer shape: $shape" if !defined $key;
    return ( $factor // 1 ) * @{ $v->{$key} };
}

sub adapt {
    my ( $id, $a ) = @_;
    my ( $read, $public, $fields, $outputs, $returned ) = @{ $recipes[$id] };
    my %v;
    for my $token ( split /[ ]/xms, $read ) {
        my ( $key, $shape ) = split /:/xms, $token;
        if    ( $key eq 'sys' ) { $v{$key} = { omega => shift @{$a}, zeta => shift @{$a} } }
        elsif ($shape)          { $v{$key} = [ splice @{$a}, 0, size_of( $shape, \%v, $a ) ] }
        else {
            my $value = shift @{$a};
            if ( $key =~ /\A(?:n|np|dof|cycles)\z/xms ) {
                croak "Invalid integer argument: $key" if $value < 0 || int($value) != $value;
                $value = int $value;
            }
            $v{$key} = $value;
        }
    }
    for my $token ( split /[ ]/xms, $outputs ) {
        my ( $key, $shape ) = split /:/xms, $token;
        $v{$key} = [ (0) x size_of( $shape, \%v, $a ) ];
    }
    if ( $id == 16 ) {
        $v{matrices} = { map { $_ => $v{$_} } qw(m c k) };
        $v{init}     = [ @v{qw(u0 v0)} ];
    }
    $v{basis} = { map { $_ => $v{$_} } qw(omega2 phi n gamma) };
    return (
        [ @v{ split /[ ]/xms, $public } ],
        [ @v{ split /[ ]/xms, $returned } ],
        [ split /[ ]/xms, $fields ]
    );
}

sub invoke {
    my ( $precision, $id, $input ) = @_;
    my @values = $input eq '-' ? () : map { decode($_) } split /,/xms, $input;
    @values = map { single($_) } @values if $precision eq 'f32';
    my ( $args, $out, $fields ) = adapt( $id, \@values );
    my $name     = $names[$id] . ( $precision eq 'f32' ? '_f32' : q{} );
    my $function = Math::RiceMath::Dynamics->can($name) or croak "Missing public sub: $name";
    my ( $value, $error );
    {
        local $@ = undef;
        my $ok = eval { $value = $function->( @{$args} ); 1 };
        $error = $@ if !$ok;
    }
    if ( defined $error ) {
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Dynamics::Error');
        return ( '-', $error->status, $error->field || '-' );
    }
    my @got
        = @{$out}    ? map { @{$_} } @{$out}
        : @{$fields} ? @{$value}{ @{$fields} }
        :              ($value);
    return ( ( join q{,}, map { bits($_) } @got ) || '-', 0, '-' );
}

sub check_row {
    my ( $report, $line ) = @_;
    my @row = split /\t/xms, $line, -1;
    croak 'Expected eight R columns' if @row != 8;
    my ( $tag, $precision, $id, $label, $input, $expected, $status, $field ) = @row;
    croak 'Invalid R row'
        if $tag ne 'R'
        || $precision !~ /\Af(?:32|64)\z/xms
        || $id        !~ /\A[0-9]+\z/xms
        || $id >= @names
        || $status !~ /\A[0-9]+\z/xms;
    my ( $actual, $code, $detail ) = invoke( $precision, $id, $input );
    ++$report->{seen}{"$precision:$names[$id]"};
    ++$report->{count};
    ++$report->{statuses}{ $status == 0 ? 'success' : 'error' };

    if ( $actual ne $expected || $code != $status || $detail ne $field ) {
        ++$report->{differences};
        if ( $report->{differences} <= 10 ) {
            push @{ $report->{messages} },
                  "$precision $names[$id] $label: status $code/$status, "
                . "field $detail/$field, bits equal: "
                . ( $actual eq $expected ? 'yes' : 'no' );
        }
    }
    return;
}

sub run {
    my $path = $ENV{RICEMATH_DYNAMICS_RESULTS};
    croak 'RICEMATH_DYNAMICS_RESULTS must name the native fixture results file'
        if !defined $path || !length $path;
    open my $stream, '<', $path or croak "Cannot open RICEMATH_DYNAMICS_RESULTS=$path: $!";
    my $report = { count => 0, differences => 0, messages => [], seen => {} };
    while ( my $line = <$stream> ) {
        chomp $line;
        croak 'END must be last' if defined $report->{end};
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) { $report->{end} = 0 + $1 }
        else                                    { check_row( $report, $line ) }
    }
    close $stream or croak "Cannot close RICEMATH_DYNAMICS_RESULTS=$path: $!";
    croak 'Missing END in RICEMATH_DYNAMICS_RESULTS' if !defined $report->{end};
    return $report;
}
1;
__END__
=head1 NAME

Replay - Compare Perl binding calls with native fixture results

=head1 DESCRIPTION

C<run> reads C<RICEMATH_DYNAMICS_RESULTS> and reports row counts, function
coverage and the first ten differences in status, result bits or detail fields.
The recipe table adapts the flat protocol to public Perl calls in both precisions.

=cut
