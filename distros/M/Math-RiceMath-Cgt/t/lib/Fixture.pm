package Fixture;

use strict;
use warnings;

use Carp     qw(croak);
use English  qw(-no_match_vars);
use Exporter qw(import);
use POSIX    qw(isfinite);

our @EXPORT_OK = qw(read_rows close_abs close_rel);

# Rows of a fixture file as hash refs. '-' is undef; 'nan' and 'inf' parse as numbers.
sub read_rows {
    my ($path) = @_;
    open my $fh, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    my ( @columns, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ m{\A \#}xms;
        my @field = split /\t/xms, $line, -1;
        if ( !@columns ) {
            @columns = @field;
            next;
        }
        croak "$path: bad row '$line'" if @field != @columns;
        my %row;
        @row{@columns} = map { _value($_) } @field;
        push @rows, \%row;
    }
    croak "$path: no column line" if !@columns;
    return \@rows;
}

sub _value {
    my ($text) = @_;
    return                   if $text eq q{-};
    return 9**9**9           if $text =~ m{\A \+? inf \z}xmsi;
    return -( 9**9**9 )      if $text =~ m{\A - inf \z}xmsi;
    return 9**9**9 - 9**9**9 if $text =~ m{\A nan \z}xmsi;
    return $text;
}

# Absolute tolerance check, as in tests/common/mod.rs: equal, both nan, or within eps.
sub close_abs {
    my ( $got, $want, $eps ) = @_;
    return 1 if $got != $got && $want != $want;
    return $got == $want || abs( $got - $want ) <= $eps ? 1 : 0;
}

# Relative tolerance check.
sub close_rel {
    my ( $got, $want, $eps ) = @_;
    return 1 if $got != $got && $want != $want;
    return 1 if $got == $want;
    return 0 if !isfinite($got) || !isfinite($want);
    my $scale = abs $want;
    return abs( $got - $want ) <= $eps * ( $scale > 1 ? $scale : 1 ) ? 1 : 0;
}

1;

__END__

=head1 NAME

Fixture - Reader of the fixture files and tolerance checks for the tests

=head1 SYNOPSIS

    use Fixture qw(read_rows close_abs close_rel);
    my $rows = read_rows('tests/fixtures/exact.tsv');

=head1 DESCRIPTION

C<read_rows> skips lines that start with C<#>. The first other line names the
columns. Fields are tab separated; C<-> gives undef, and C<nan> and C<inf>
parse as numbers. C<close_abs> and C<close_rel> are the tolerance checks.

=cut
