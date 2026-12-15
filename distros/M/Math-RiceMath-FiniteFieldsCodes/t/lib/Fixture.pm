package Fixture;

use strict;
use warnings;
use Carp     qw(croak);
use Exporter qw(import);

our $VERSION   = '0.1.1';
our @EXPORT_OK = qw(read_fixture parse_args parse_number close_enough);

sub parse_number {
    my ($text) = @_;
    return                   if $text eq q{-};
    return 9**9**9           if $text =~ m{ \A \+? inf \z }xmsi;
    return -( 9**9**9 )      if $text =~ m{ \A - inf \z }xmsi;
    return 9**9**9 - 9**9**9 if $text =~ m{ \A nan \z }xmsi;
    return $text;
}

sub read_fixture {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path: $!";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    my ( @columns, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ m{ \A \# }xms || $line eq q{};
        my @fields = split m{ \t }xms, $line, -1;
        if ( !@columns ) {
            @columns = @fields;
            next;
        }
        my %row;
        @row{@columns} = @fields;
        push @rows, \%row;
    }
    return \@rows;
}

sub parse_args {
    my ($text) = @_;
    my %arg;
    for my $pair ( split m{ ; }xms, $text ) {
        my ( $k, $v ) = split m{ = }xms, $pair, 2;
        $arg{$k} = $v;
    }
    return \%arg;
}

sub close_enough {
    my ( $got, $want, %tol ) = @_;
    my $abs = $tol{abs} // 0;
    my $rel = $tol{rel} // 0;
    return 1 if $got == $want;
    return 0 if $got != $got || $want != $want;
    my $diff = abs( $got - $want );
    return $diff <= $abs || $diff <= $rel * abs($want) ? 1 : 0;
}

1;

__END__

=head1 NAME

Fixture - Fixture reader for the Perl tests

=head1 SYNOPSIS

    use Fixture qw(read_fixture parse_args close_enough);
    my $rows = read_fixture('tests/fixtures/values.tsv');

=head1 DESCRIPTION

Reads a tab-separated fixture: lines that start with C<#> are skipped, the
first other line names the columns. Rows are hash refs.

=head1 FUNCTIONS

C<read_fixture> returns an array ref of row hash refs. C<parse_args> splits
C<k=v;k2=v2> into a hash ref. C<parse_number> gives undef for C<-> and parses
C<nan> and C<inf>. C<close_enough> compares two numbers with C<abs> and C<rel>.

=cut
