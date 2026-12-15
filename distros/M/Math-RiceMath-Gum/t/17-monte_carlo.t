package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture qw(read_rows num check_error check_value);
use Math::RiceMath::Gum
    qw(effective_degrees_of_freedom type_b_degrees_of_freedom type_b_rectangular type_b_triangular type_b_arcsine type_b_trapezoidal type_b_curvilinear_trapezoidal uncertainty_budget uncertainty_contributions contribution_shares relative_uncertainty_power_model);
my $R = Math::RiceMath::Gum::Combine->can('_round');
my $EPS;
my %FIELD
    = qw(uc combined_standard_uncertainty nu_eff effective_degrees_of_freedom k coverage_factor U expanded_uncertainty);

sub nums {
    my ($s) = @_;
    return [ map { $R->( num($_) ) } grep { $_ ne q{-} } split /,/x, $s ];
}

my %MODELS = (
    first     => sub { $_[0] },
    square    => sub { $_[0] * $_[0] },
    product2  => sub { $_[0] * $_[1] },
    linear    => sub { $_[0] + 2 * $_[1] - 3 * $_[2] },
    product   => sub { $_[0] * $_[1] / $_[2] },
    power     => sub { $_[0]->powi(2) * $_[1]->sqrt / $_[2]->powi(3) },
    decay     => sub { $_[0] * ( -( $_[1] * $_[2] ) )->exp },
    trig      => sub { $_[0] * $_[1]->sin + ( $_[0] * $_[1] )->cos },
    log_ratio => sub { $_[2] * ( $_[0] / $_[1] )->ln },
    gauge     => sub { ( $_[0] * ( 1 + $_[1] * $_[2] ) + $_[3] ) / ( 1 + $_[4] * $_[2] ) }
);

sub model {
    my ($name) = @_;
    return Math::RiceMath::Gum::Model->new( 'eval' => sub { $MODELS{$name}->( @{ $_[0] } ) } );
}

sub main_row {
    my ($f) = @_;
    my $a   = nums( $f->{args} );
    my $n   = $f->{n};
    my $fn  = Math::RiceMath::Gum->can( $f->{function} );
    return $fn->( [ splice @{$a}, 0, $n ], [ splice @{$a}, 0, $n ], $a )
        if $f->{function} eq 'effective_degrees_of_freedom';
    return $fn->( @{$a} ) if $f->{function} eq 'type_b_degrees_of_freedom';
    my ( $m, $corr, $field ) = split m{/}x, $f->{variant};
    my ( $x, $u, $nu ) = map { [ splice @{$a}, 0, $n ] } 1 .. 3;
    my $p = pop @{$a};
    my $b = uncertainty_budget(
        model($m), $x, $u, $nu, $corr eq 'corr' ? $a : undef,
        $p,
        [ (0) x $n ],
        [ (0) x $n ]
    );
    return $b->{ $FIELD{$field} // $field };
}

sub extra_row {
    my ($f) = @_;
    my $fn = Math::RiceMath::Gum->can( $f->{function} );
    return [ $fn->( $R->( num( $f->{a} ) ), $R->( num( $f->{b} ) ) ) ]
        if $f->{function} =~ /^type_b_/x;
    my ( $c, $x, $u ) = map { nums( $f->{$_} ) } qw(c x u);
    my @out = (0) x $f->{outlen};
    return [ $fn->( $c, $x, $u ) ] if $f->{function} eq 'relative_uncertainty_power_model';
    return [ $fn->( $c, $u, \@out ), @out ];
}

sub replay {
    my ( $rows, $code, $kind ) = @_;
    my @fail;
    for my $f ( @{$rows} ) {
        my $got = eval { $code->($f) };
        my $err = $@;
        my $why;
        if    ( $f->{error} ne q{-} ) { $why = check_error( $f->{error}, $err ) }
        elsif ( $err ne q{} )         { $why = "unexpected $err" }
        else                          { $why = compare( $f, $got, $kind ) }
        push @fail, "$f->{function} $f->{variant}: $why" if defined $why;
    }
    is( \@fail, [],
        "Given $kind fixture rows, when replayed, then values and error classes match" );
    return scalar @{$rows};
}

sub compare {
    my ( $f, $got, $kind ) = @_;
    my $why;
    return check_value( $f, $got, $EPS ) if $kind eq 'main';
    my @scale = map { num($_) } split /,/x, $f->{scale};
    for my $col (qw(o xref)) {
        my @want = map { num($_) } split /,/x,
            $f->{ $col eq 'xref' && !exists $f->{xref} ? 'x' : $col };
        for my $i ( 0 .. $#want ) {
            $why = "output $i: $got->[$i] versus $want[$i]"
                if !( abs( $got->[$i] - $want[$i] ) <= $f->{k} * $EPS * $scale[$i] );
        }
    }
    return $why;
}
my $total = 0;
for my $bits ( 64, 32 ) {
    local $Math::RiceMath::Gum::Combine::PRECISION = $bits;
    $EPS = $bits == 64 ? 2**-52 : 2**-23;
    my $sfx    = $bits == 64 ? q{} : '_f32';
    my %wanted = map { $_ => 1 }
        qw(effective_degrees_of_freedom type_b_degrees_of_freedom uncertainty_budget);
    my $rows = read_rows("$Bin/fixtures/values$sfx.tsv");
    $total += replay( [ grep { $wanted{ $_->{function} } } @{$rows} ], \&main_row, 'main' );
    for my $file (qw(contributions type_b)) {
        $total += replay( read_rows("$Bin/fixtures/$file$sfx.tsv"), \&extra_row, 'extra' );
    }
}
is( $total, 470, "all fixture rows replayed" );
diag("rows replayed: $total");
my $BAD = 'Math::RiceMath::Gum::Error::InvalidInput';
for my $name (
    qw(type_b_degrees_of_freedom type_b_rectangular type_b_triangular type_b_arcsine type_b_trapezoidal type_b_curvilinear_trapezoidal)
    )
{
    my $fn = Math::RiceMath::Gum->can($name);
    isa_ok( dies { $fn->( -1, 0 ) }, [$BAD], "$name: negative width or ratio" );
}
isa_ok(
    dies { effective_degrees_of_freedom( [0], [1], [1] ) },
    ['Math::RiceMath::Gum::Error::NoValue'],
    'Welch zero contributions'
);
isa_ok( dies { uncertainty_budget( model('first'), [1], [-1], [1], undef, 0, [0], [0] ) },
    [$BAD], 'budget validates u before p' );
for my $name (qw(uncertainty_contributions contribution_shares)) {
    my $fn = Math::RiceMath::Gum->can($name);
    isa_ok( dies { $fn->( [], [], [] ) }, [$BAD], "$name: empty" );
}
isa_ok( dies { relative_uncertainty_power_model( [1], [0], [1] ) }, [$BAD], 'power zero input' );
done_testing;
1;
