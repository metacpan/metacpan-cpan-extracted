package Fixture;

use 5.020;
use strict;
use warnings;
use Carp     qw(croak);
use Exporter qw(import);

our @EXPORT_OK = qw(read_fixture bound within float_failure);

sub _field {
    my ($text) = @_;
    return           if $text eq q{-};
    return 0 + $text if $text =~ m{\A[-+]?(?:nan|inf(?:inity)?)\z}ix;
    return $text;
}

sub read_fixture {
    my ($path) = @_;
    open my $in, '<', $path or croak "Cannot open $path: $!";
    my @lines = <$in>;
    close $in or croak "Cannot close $path: $!";
    my ( @columns, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ m{\A\#}x;
        my @f = split /\t/x, $line, -1;
        if ( !@columns ) { @columns = @f; next }
        croak "Bad row in $path: $line" if @f != @columns;
        my %row;
        @row{@columns} = map { _field($_) } @f;
        push @rows, \%row;
    }
    return \@rows;
}

sub bound {
    my ( $row, $epsilon, $min_positive ) = @_;
    return $row->{k} * ( $epsilon * $row->{scale} + $min_positive );
}

sub within {
    my ( $err, $limit ) = @_;
    return $err == $err && $err <= $limit;
}

sub float_failure {
    my ( $row, $y, $epsilon, $min_positive ) = @_;
    my $limit = bound( $row, $epsilon, $min_positive );
    if ( !within( abs( $y - $row->{o} ), $limit ) ) {
        return "route O: got $y, oracle $row->{o}, bound $limit";
    }
    my $x = $row->{x};
    if ( defined $x && !within( abs( $y - $x ), $limit + abs( $x - $row->{o} ) ) ) {
        return "route X: got $y, float64 $x";
    }
    return;
}

1;

__END__

=head1 NAME

Fixture - Fixture reader and the tolerance checks of C<tests/common/mod.rs>

=cut
