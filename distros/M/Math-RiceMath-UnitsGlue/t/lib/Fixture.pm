package Fixture;

use strict;
use warnings;
use Exporter 'import';
use Carp qw(croak);
our @EXPORT_OK = qw(read_rows parse_number float_checks exact_checks code);

sub parse_number { my ($text) = @_; return $text eq '-' ? undef : 0 + $text; }

sub read_rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "fixture $path: $!";
    my @lines = <$fh>;
    close $fh or croak "fixture close: $!";
    my ( @columns, @rows );
    for my $line (@lines) {
        next if $line =~ m/\A\#/xms;
        chomp $line;
        if ( !@columns ) { @columns = split /\t/xms, $line, -1; next; }
        my @fields = split /\t/xms, $line, -1;
        croak 'fixture column count' if @fields != @columns;
        my %row;
        @row{@columns} = map { $_ eq '-' ? undef : $_ } @fields;
        for my $key (qw(o scale k x)) {
            $row{$key} = parse_number( $row{$key} ) if defined $row{$key};
        }
        $row{value} = parse_number( $row{value} ) if exists $row{units} && defined $row{value};
        push @rows, \%row;
    }
    return \@rows;
}

sub code {
    my ($error) = @_;
    my $kind = $error->kind;
    return "$kind:$error->{name}"      if $kind eq 'InvalidInput';
    return "$kind\@$error->{position}" if defined $error->{position};
    return $kind;
}

sub float_checks {
    my ( $row, $y, $f32 ) = @_;
    my ( $eps, $tiny ) = $f32 ? ( 2**-23, 2**-126 ) : ( 2**-52, 2**-1022 );
    my $bound = $row->{k} * ( $eps * $row->{scale} + $tiny );
    return 0 if !( abs( $y - $row->{o} ) <= $bound );
    return !defined $row->{x} || abs( $y - $row->{x} ) <= $bound + abs( $row->{x} - $row->{o} );
}

sub exact_checks {
    my ( $row, $text ) = @_;
    return 0 if $text ne $row->{value};
    return 1 if !defined $row->{x};
    my @parts = split /;/xms, $text;
    return 0 if @parts != 4;
    my ( $n, $d ) = split m{/}xms, $parts[1];
    my $factor = $n / $d * ( 4 * atan2( 1, 1 ) )**$parts[2];
    return abs( $factor - $row->{x} ) <= 8 * 2**-52 * abs( $row->{x} );
}

1;
__END__
=head1 NAME

Fixture - generated TSV reader and Rust replay tolerances

=head1 DESCRIPTION

C<read_rows(path)> returns hash references, skips comment lines and preserves exact
text. C<parse_number(text)> parses parse_numbers including nan and inf; a dash means undef.
C<float_checks(row,y,f32)> checks routes O and X using the type's epsilon and
smallest normal value. C<exact_checks(row,text)> checks exact text and route X.
C<code(error)> gives the fixture error code. Checks return booleans.

=cut
