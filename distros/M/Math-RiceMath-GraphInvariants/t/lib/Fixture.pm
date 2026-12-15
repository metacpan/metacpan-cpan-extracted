package Fixture;

use strict;
use warnings;

use Carp    qw(croak);
use FindBin qw($RealBin);
use File::Spec;
use Math::RiceMath::GraphInvariants::Graph ();

my $INF = 9**9**9;

sub num {
    my ($field) = @_;
    return $INF                 if $field eq 'inf';
    return -$INF                if $field eq '-inf';
    return $INF - $INF          if $field eq 'nan';
    croak "bad number '$field'" if $field !~ /\A[-+]?\d+(?:[.]\d+)?(?:e[-+]?\d+)?\z/xms;
    return 0 + $field;
}

sub nums {
    my ($field) = @_;
    return [] if $field eq q{-};
    return [ map { num($_) } split /;/xms, $field ];
}

# Exact integers stay decimal text, so no digit is lost.
sub exact {
    my ($field) = @_;
    return [] if $field eq q{-};
    return [ split /;/xms, $field ];
}

sub graph {
    my ($field) = @_;
    my $class = 'Math::RiceMath::GraphInvariants::Graph';
    return $class->empty(0) if $field eq q{-};
    my ( $n, $list ) = split /:/xms, $field, 2;
    croak "bad graph '$field'" if !defined $list;
    my @pair = map { [ split /-/xms ] } grep {length} split /,/xms, $list;
    return $class->from_edges( $n, \@pair );
}

# Reads t/fixtures/<name>: a list of hash refs, one per data row.
sub read_table {
    my ($name) = @_;
    my $path = File::Spec->catfile( $RealBin, 'fixtures', $name );
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    my @line = grep { !/\A\#/xms } <$handle>;
    chomp @line;
    close $handle or croak "Cannot close $path: $!";
    my @column = split /\t/xms, shift @line;
    my @row;

    for my $text (@line) {
        my @field = split /\t/xms, $text, -1;
        croak "$name: bad row '$text'" if @field != @column;
        my %row;
        @row{@column} = map { $_ eq q{-} ? undef : $_ } @field;
        push @row, \%row;
    }
    return \@row;
}

# The tolerance checks of tests/common/mod.rs.
sub within {
    my ( $err, $bound ) = @_;
    return $err <= $bound;
}

sub eps {
    my ($type) = @_;
    return $type eq 'f32' ? 2**-23 : 2**-52;
}

sub max_diff {
    my ( $got, $want ) = @_;
    return $INF if @{$got} != @{$want};
    my $max = 0;
    for my $i ( 0 .. $#{$got} ) {
        my $d = abs( $got->[$i] - $want->[$i] );
        $max = $d if $d > $max;
    }
    return $max;
}

sub close_to {
    my ( $got, $want, $k, $type ) = @_;
    my $scale = abs($want) > 1 ? abs $want : 1;
    return within( abs( $got - $want ), $k * eps($type) * $scale );
}

# "InvalidInput:<name>" wants that class and name; anything else wants NoValue.
sub error_ok {
    my ( $want, $got ) = @_;
    my $base = 'Math::RiceMath::GraphInvariants::Error::';
    return 0 if !ref $got;
    if ( $want =~ /\AInvalidInput:(.+)\z/xms ) {
        return $got->isa( $base . 'InvalidInput' ) && $got->name eq $1;
    }
    return $got->isa( $base . 'NoValue' );
}

1;

__END__

=head1 NAME

Fixture - Fixture reader and tolerance checks for the Perl tests

=head1 DESCRIPTION

C<read_table> reads a file of F<t/fixtures/> and gives the rows as hash
refs (C<#> lines skipped, tab fields, C<-> is C<undef>). C<num>, C<nums>,
C<exact> and C<graph> parse the fields. C<within>, C<eps>, C<max_diff>,
C<close_to> and C<error_ok> are the checks of F<tests/common/mod.rs>.

=cut
