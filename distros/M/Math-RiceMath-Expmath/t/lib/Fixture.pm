package Fixture;
use 5.020;
use strict;
use warnings;
use Carp         qw(croak);
use Exporter     qw(import);
use POSIX        qw(HUGE_VAL nan);
use Scalar::Util qw(blessed);
our @EXPORT_OK = qw(rows parse_number check_value error_matches);

sub parse_number {
    my ($text) = @_;
    return             if !defined $text || $text eq '-';
    return nan(0)      if $text eq 'nan';
    return HUGE_VAL()  if $text eq 'inf';
    return -HUGE_VAL() if $text eq '-inf';
    return 0 + $text;
}

sub rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    my ( @columns, @rows );
    for my $line (@lines) {
        next if $line =~ /\A\s*(?:\#|\z)/xms;
        chomp $line;
        my @fields = split /\t/xms, $line, -1;
        if ( !@columns ) { @columns = @fields; next; }
        croak "Bad columns in $path" if @fields != @columns;
        my %row;
        @row{@columns} = map { $_ eq '-' ? undef : $_ } @fields;
        push @rows, \%row;
    }
    return \@rows;
}

sub error_matches {
    my ( $want, $error ) = @_;
    return 0 if !blessed($error) || !$error->isa('Math::RiceMath::Expmath::Error');
    my ( $kind, $name ) = split /:/xms, $want;
    return $error->kind eq $kind && ( !defined $name || $error->name eq $name );
}

sub check_value {
    my ( $row, $got, $eps ) = @_;
    return 0 if !defined $got;
    my $oracle = $row->{o};
    return "$got" eq $oracle if $oracle =~ /\A-?[0-9]+\z/xms;
    my $o     = parse_number($oracle);
    my $scale = parse_number( $row->{scale} );
    my $bound = parse_number( $row->{k} ) * $eps * $scale;
    my $valid = $scale == 0 ? pack( 'd', $got ) eq pack( 'd', $o ) : abs( $got - $o ) <= $bound;
    return 0 if !$valid;
    return 1 if !defined $row->{x};
    my $x = parse_number( $row->{x} );
    return abs( $got - $x ) <= $bound + abs( $x - $o );
}
1;
__END__
=head1 NAME

Fixture - Generated TSV reader and Rust tolerance checks

=head1 DESCRIPTION

C<rows(path)> returns hash references with header column names; comments are
skipped and dashes become undef. C<parse_number> parses numbers including nan and inf.
C<check_value(row, value, epsilon)> checks exact integer text, bitwise scale-zero
floats, and the O and X bounds from tests/common/mod.rs.
C<error_matches> checks the Rust variant and invalid argument name.

=cut
