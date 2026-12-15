package Fixture;

use strict;
use warnings;

use Carp qw(croak);
use Exporter 'import';

our @EXPORT_OK = qw(read_rows error_matches within_abs within_rel parse_num);

sub parse_num {
    my ($text) = @_;
    return                   if !defined $text || $text eq q{-};
    return 9**9**9           if $text =~ /\A\+?inf(?:inity)?\z/xmsi;
    return -9**9**9          if $text =~ /\A-inf(?:inity)?\z/xmsi;
    return 9**9**9 - 9**9**9 if $text =~ /\Anan\z/xmsi;
    return $text;
}

sub read_rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    my ( @cols, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ /\A\#/xms || $line eq q{};
        my @f = split /\t/xms, $line, -1;
        if ( !@cols ) { @cols = @f; next }
        my %row;
        @row{@cols} = map { $_ eq q{-} ? undef : $_ } @f;
        push @rows, \%row;
    }
    return \@rows;
}

# The fixture values are exact: a result matches when its text equals the column.
sub error_matches {
    my ( $want, $err ) = @_;
    return 0 if !ref $err;
    my ( $kind, $name ) = split /:/xms, $want, 2;
    return 0 if !$err->isa("Math::RiceMath::Sequences::Error::$kind");
    return defined $name ? ( $err->name // q{} ) eq $name : 1;
}

sub within_abs {
    my ( $got, $want, $tol ) = @_;
    return abs( $got - $want ) <= $tol;
}

sub within_rel {
    my ( $got, $want, $tol ) = @_;
    return $got == $want || abs( $got - $want ) <= $tol * abs($want);
}

1;

__END__

=head1 NAME

Fixture - read fixture files and compare values in the tests

=head1 SYNOPSIS

    use Fixture qw(read_rows within_abs);
    my $rows = read_rows('tests/fixtures/values.tsv');

=head1 FUNCTIONS

=head2 read_rows

Returns the rows of a fixture file as hash references.

=head2 parse_num

Parses a number, C<nan> or C<inf>; returns nothing for C<->.

=head2 error_matches

True when an error object has the class named by a fixture column.

=head2 within_abs

True when two numbers differ by at most an absolute tolerance.

=head2 within_rel

True when two numbers differ by at most a relative tolerance.

=cut
