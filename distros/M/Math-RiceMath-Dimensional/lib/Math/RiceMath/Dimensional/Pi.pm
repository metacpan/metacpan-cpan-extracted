package Math::RiceMath::Dimensional::Pi;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    qw(isfinite);
use Math::RiceMath::Dimensional::Matrix;
use Math::RiceMath::Dimensional::Rational;
use Math::RiceMath::Dimensional::Flow;
our $VERSION = 'v0.1.2';
our @EXPORT_OK
    = qw(default_repeating repeating_by_preference is_repeating_set pi_groups pi_value prototype_value);
my $R = 'Math::RiceMath::Dimensional::Rational';
my $M = 'Math::RiceMath::Dimensional::Matrix::Echelon';

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Dimensional::Error::InvalidInput->throw(
        name   => $name,
        reason => $reason
    );
}

sub _indices {
    my ( $vars, $indices, $name ) = @_;
    my %seen;
    for my $index ( @{$indices} ) {
        _invalid( $name, 'an index is not less than the number of variables' )
            if $index < 0 || $index >= @{$vars};
        _invalid( $name, 'an index is twice in it' ) if $seen{$index}++;
    }
    return;
}

sub _write_indices {
    my ( $indices, $out ) = @_;
    my $rank = @{$indices};
    _invalid( 'out', 'must hold rank indices' ) if @{$out} < $rank;
    @{$out}[ 0 .. $rank - 1 ] = @{$indices};
    return $rank;
}

sub default_repeating {
    my ( $vars, $out ) = @_;
    return _write_indices( $M->new($vars)->pivots, $out );
}

sub repeating_by_preference {
    my ( $vars, $order, $out ) = @_;
    Math::RiceMath::Dimensional::Matrix::check_variables($vars);
    _invalid( 'order', 'must be a permutation of the variable indices' ) if @{$order} != @{$vars};
    _indices( $vars, $order, 'order' );
    my $form = $M->new( [ @{$vars}[ @{$order} ] ] );
    return _write_indices( [ @{$order}[ @{ $form->pivots } ] ], $out );
}

sub _repeating_rank {
    my ( $vars, $repeating ) = @_;
    return @{$repeating} ? $M->new( [ @{$vars}[ @{$repeating} ] ] )->rank : 0;
}

sub is_repeating_set {
    my ( $vars, $repeating ) = @_;
    Math::RiceMath::Dimensional::Matrix::check_variables($vars);
    _indices( $vars, $repeating, 'repeating' );
    my $rank = $M->new($vars)->rank;
    return @{$repeating} == $rank && _repeating_rank( $vars, $repeating ) == $rank;
}

sub pi_groups {
    my ( $vars, $repeating, $out ) = @_;
    my $rank = $M->new($vars)->rank;
    _indices( $vars, $repeating, 'repeating' );
    _invalid( 'repeating', 'must hold rank indices' ) if @{$repeating} != $rank;
    _invalid( 'repeating', 'the repeating variables are not independent' )
        if _repeating_rank( $vars, $repeating ) != $rank;
    my $count = @{$vars} - $rank;
    _invalid( 'out', 'must hold n - rank groups' ) if @{$out} < $count;
    my %selected = map { $_ => 1 } @{$repeating};
    my @order    = ( @{$repeating}, grep { !$selected{$_} } 0 .. $#{$vars} );
    my $form     = $M->new( [ @{$vars}[@order] ] );

    for my $offset ( 0 .. $count - 1 ) {
        my @row = map { $R->zero } 1 .. 16;
        for my $j ( 0 .. $rank - 1 ) {
            $row[ $repeating->[$j] ] = $form->entry( $j, $rank + $offset )->checked_neg;
        }
        $row[ $order[ $rank + $offset ] ] = $R->one;
        $out->[$offset] = \@row;
    }
    return $count;
}

sub _half_powers {
    my ($group) = @_;
    _invalid( 'group', 'must hold 1 to 16 exponents' ) if !@{$group} || @{$group} > 16;
    my @powers;
    for my $a ( @{$group} ) {
        _invalid( 'group', 'requires half-integers within +/-16' )
            if $a->denom > 2 || abs( $a->numer ) > 16 * $a->denom;
        push @powers, $a->numer * ( 2 / $a->denom );
    }
    return \@powers;
}

sub _values {
    my ( $values, $n, $name ) = @_;
    _invalid( $name, 'must have the same length as group' ) if @{$values} != $n;
    for my $value ( @{$values} ) {
        _invalid( $name, 'must be finite and greater than 0' ) if !isfinite($value) || $value <= 0;
    }
    return;
}

sub _evaluate {
    my ( $powers, $model, $prototype, $unknown, $sign ) = @_;
    my ( @values, @num, @den );
    for my $j ( 0 .. $#{$model} ) {
        my $c = defined $prototype ? ( $j == $unknown ? 2 : $powers->[$j] * $sign ) : $powers->[$j];
        for ( 1 .. abs($c) ) {
            push @{ $c > 0 ? \@num : \@den }, scalar @values;
            push @values,                     $model->[$j];
            if ( defined $prototype && $j != $unknown ) {
                push @{ $c > 0 ? \@den : \@num }, scalar @values;
                push @values,                     $prototype->[$j];
            }
        }
    }
    return Math::RiceMath::Dimensional::Flow::evaluate( q{}, q{}, \@values, [ \@num, \@den, 1 ] );
}

sub pi_value {
    my ( $group, $values ) = @_;
    my $powers = _half_powers($group);
    _values( $values, scalar @{$group}, 'values' );
    return _evaluate( $powers, $values );
}

sub prototype_value {
    my ( $group, $model, $prototype, $unknown ) = @_;
    my $powers = _half_powers($group);
    _values( $model,     scalar @{$group}, 'model' );
    _values( $prototype, scalar @{$group}, 'prototype' );
    _invalid( 'unknown', 'must index an exponent of 1 or -1' )
        if $unknown < 0 || $unknown >= @{$group} || abs( $powers->[$unknown] ) != 2;
    return _evaluate( $powers, $model, $prototype, $unknown, $powers->[$unknown] / 2 );
}
1;
__END__
=head1 NAME

Math::RiceMath::Dimensional::Pi - Exact Buckingham groups and similarity scaling

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Pi qw(pi_value); use Math::RiceMath::Dimensional::Rational; print pi_value([Math::RiceMath::Dimensional::Rational->one], [2]);

=head1 DESCRIPTION

Build exact pi groups and evaluate similarity calculations. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Pi> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
