package Fixture;

use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use Exporter 'import';
our @EXPORT_OK = qw(read_rows num opt within check_error check_value);

my $INF = 9**9**9;

sub num {
    my ($f) = @_;
    return
          $f =~ /^\+?nan$/ix ? $INF - $INF
        : $f =~ /^\+?inf$/ix ? $INF
        : $f =~ /^-inf$/ix   ? -$INF
        :                      $f + 0;
}

sub opt { my ($f) = @_; return $f eq q{-} ? undef : num($f) }

# err <= bound, false for NaN: the form of every bound check.
sub within { my ( $err, $bound ) = @_; return $err <= $bound }

# Reads a fixture file; $columns (array ref) is for a file with no column line.
sub read_rows {
    my ( $path, $columns ) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "$path: $!";
    my @rows;
    for my $line (@lines) {
        chomp $line;
        next if $line =~ /^\#/x || $line eq q{};
        my @f = split /\t/x, $line, -1;
        if ( !$columns ) { $columns = [@f]; next }
        croak "$path: bad row $line" if @f != @{$columns};
        my %row;
        @row{ @{$columns} } = @f;
        push @rows, \%row;
    }
    return \@rows;
}

# Checks an error row. $err is the thrown object (or undef). Returns a failure text or undef.
sub check_error {
    my ( $want, $err ) = @_;
    my $kind = blessed($err) && $err->isa('Math::RiceMath::Gum::Error') ? $err->kind : 'none';
    if ( $want =~ /^InvalidInput:/x || $want !~ /^(?:NoValue|NoConvergence)$/x ) {
        my $name = $want;
        $name =~ s/^InvalidInput://x;
        return $kind eq 'InvalidInput' && $err->name eq $name ? undef : "expected $want, got $kind";
    }
    return $kind eq $want ? undef : "expected $want, got $kind";
}

# Checks a value against a row with the columns unit, scale, k, o, x. Returns a failure or undef.
sub check_value {
    my ( $row, $y, $eps ) = @_;
    my $o = num( $row->{o} );
    return $y == $o ? undef : "got $y, oracle $o" if abs($o) == $INF;
    my $unit  = $row->{unit} eq 'eps' ? $eps * num( $row->{scale} ) : num( $row->{scale} );
    my $bound = num( $row->{k} ) * $unit;
    my $exact = $bound <= 0 && $y == $o;
    return "route O: got $y, oracle $o, bound $bound"
        if !$exact && !within( abs( $y - $o ), $bound );
    my $x = opt( $row->{x} );
    return "route X: got $y, x $x"
        if defined $x && !within( abs( $y - $x ), $bound + abs( $x - $o ) );
    return;
}

1;

__END__

=head1 NAME

Fixture - the fixture reader and the tolerance checks of the Perl tests

=head1 SYNOPSIS

    use Fixture qw(read_rows check_value);
    my $rows = read_rows('tests/fixtures/values.tsv');

=head1 DESCRIPTION

Reads a fixture file (lines that start with C<#> are skipped, the first other
line names the columns, fields are separated by tabs, C<-> is none, C<nan> and
C<inf> parse) and gives the rows as hash references. The checks follow
C<tests/common/mod.rs>.

=head1 FUNCTIONS

=head2 read_rows( $path, $columns )

The rows of a file. Give C<$columns> for a file with no column line.

=head2 num( $field )

A number field.

=head2 opt( $field )

An optional number field.

=head2 within( $err, $bound )

True when C<$err E<lt>= $bound>.

=head2 check_error( $want, $err )

Undef when the thrown object has the wanted class, else the failure text.

=head2 check_value( $row, $y, $eps )

Undef when C<$y> is within the bound of the row (routes O and X), else the failure text.

=cut
