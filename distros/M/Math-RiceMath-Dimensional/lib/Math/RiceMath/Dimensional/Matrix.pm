package Math::RiceMath::Dimensional::Matrix;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::Dimensional::Dimension;
use Math::RiceMath::Dimensional::Rational;
use Math::RiceMath::Dimensional::Error;
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(rank product_dimension);
my $D = 'Math::RiceMath::Dimensional::Dimension';
my $R = 'Math::RiceMath::Dimensional::Rational';
my $E = 'Math::RiceMath::Dimensional::Error';

sub check_variables {
    my ($vars) = @_;
    ( $E . '::InvalidInput' )->throw( name => 'vars', reason => 'must hold 1 to 16 variables' )
        if !@{$vars} || @{$vars} > 16;
    ( $E . '::InvalidInput' )
        ->throw( name => 'vars', reason => 'an exponent is larger than 16 in magnitude' )
        if grep { abs($_) > 16 } map { @{ $_->{exponents} } } @{$vars};
    return;
}
sub rank { my ($vars) = @_; return Math::RiceMath::Dimensional::Matrix::Echelon->new($vars)->rank }

sub product_dimension {
    my ( $vars, $exponents ) = @_;
    check_variables($vars);
    ( $E . '::InvalidInput' )
        ->throw( name => 'exponents', reason => 'must have one exponent per variable' )
        if @{$vars} != @{$exponents};
    my @out;
    for my $i ( 0 .. 6 ) {
        my $sum = Math::BigInt->new(0);
        for my $j ( 0 .. $#{$vars} ) {
            $sum->badd( Math::BigInt->new("$exponents->[$j]")->bmul( $vars->[$j]{exponents}[$i] ) );
        }
        ( $E . '::NoValue' )->throw( reason => 'an exact result does not fit in its integer type' )
            if $sum < $D->I32_MIN || $sum > $D->I32_MAX;
        push @out, 0 + $sum->bstr;
    }
    return $D->new(@out);
}

## no critic (Modules::ProhibitMultiplePackages) -- Keep Echelon in its matrix module.
package Math::RiceMath::Dimensional::Matrix::Echelon;
## use critic

sub new {
    my ( $class, $vars ) = @_;
    Math::RiceMath::Dimensional::Matrix::check_variables($vars);
    my @rows;
    for my $i ( 0 .. 6 ) {
        push @rows, [ map { $R->from_int( $_->{exponents}[$i] ) } @{$vars} ];
    }
    my $self = bless { rows => \@rows, pivots => [], rank => 0, variables => scalar @{$vars} },
        $class;
    for my $column ( 0 .. $#{$vars} ) {
        last if $self->{rank} == 7;
        $self->_eliminate($column);
    }
    return $self;
}

sub _eliminate {
    my ( $self, $column ) = @_;
    my $r = $self->{rank};
    my ($p) = grep { !$self->entry( $_, $column )->is_zero } $r .. 6;
    return if !defined $p;
    my $rows = $self->{rows};
    @{$rows}[ $r, $p ] = @{$rows}[ $p, $r ];
    my $pivot = $rows->[$r][$column];
    $rows->[$r] = [ map { $_->checked_div($pivot) } @{ $rows->[$r] } ];

    for my $i ( grep { $_ != $r } 0 .. 6 ) {
        my $f = $rows->[$i][$column];
        next if $f->is_zero;
        for my $j ( 0 .. $self->{variables} - 1 ) {
            $rows->[$i][$j] = $rows->[$i][$j]->sub_mul( $f, $rows->[$r][$j] );
        }
    }
    push @{ $self->{pivots} }, $column;
    $self->{rank}++;
    return;
}
sub rank      { my ($self) = @_; return $self->{rank} }
sub variables { my ($self) = @_; return $self->{variables} }
sub pivots    { my ($self) = @_; return [ @{ $self->{pivots} } ] }

sub entry {
    my ( $self, $row, $column ) = @_;
    return $R->zero if $row < 0 || $row >= 7 || $column < 0 || $column >= $self->{variables};
    return $self->{rows}[$row][$column];
}
1;
__END__
=head1 NAME

Math::RiceMath::Dimensional::Matrix - Exact rank, product dimensions and reduced echelon forms

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Matrix qw(rank); use Math::RiceMath::Dimensional::Dimension; print rank([Math::RiceMath::Dimensional::Dimension->named('LENGTH')]);

=head1 DESCRIPTION

Calculate exact rank, product dimensions and reduced echelon forms. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Matrix> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
