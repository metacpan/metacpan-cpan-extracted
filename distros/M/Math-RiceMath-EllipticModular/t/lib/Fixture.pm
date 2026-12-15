package Fixture;

use 5.020;
use strict;
use warnings;
use autodie;
use Exporter qw(import);

our @EXPORT_OK = qw(read_fixture num opt within eps same_error_kind);

my $INF = 9**9**9;

# A number field: nan, inf, -inf or decimal text.
sub num {
    my ($field) = @_;
    return 9**9**9 - 9**9**9    if $field =~ /\A[+-]?nan\z/ix;
    return $INF                 if $field =~ /\A\+?inf(?:inity)?\z/ix;
    return -$INF                if $field =~ /\A-inf(?:inity)?\z/ix;
    die "bad number '$field'\n" if $field !~ /\A[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?\z/x;
    return $field + 0;
}

# An optional field: undef for '-'.
sub opt {
    my ($field) = @_;
    return $field eq q{-} ? undef : num($field);
}

# err <= bound, false for NaN.
sub within {
    my ( $err, $bound ) = @_;
    return $err <= $bound ? 1 : 0;
}

# The machine epsilon of the f64 file (2^-52) or of the f32 file (2^-23).
sub eps {
    my ($is_f32) = @_;
    return $is_f32 ? 2**-23 : 2**-52;
}

# The error class name of an error field: NoValue, InvalidInput:<name>, Unsupported:<name>.
sub same_error_kind {
    my ( $field, $error ) = @_;
    my ( $kind, $name ) = split /:/x, $field, 2;
    return 0 if !$error->isa("Math::RiceMath::EllipticModular::Error::$kind");
    return defined $name ? ( $error->name eq $name ? 1 : 0 ) : 1;
}

# Reads a fixture file into an array ref of hash refs (the column names are the keys).
sub read_fixture {
    my ($path) = @_;
    open my $fh, '<', $path or die "$path: $!\n";
    my @lines = <$fh>;
    close $fh;
    my ( @columns, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ /\A\#/x;
        my @field = split /\t/x, $line, -1;
        if ( !@columns ) {
            @columns = @field;
            next;
        }
        die "$path: bad row\n" if @field != @columns;
        my %row;
        @row{@columns} = @field;
        push @rows, \%row;
    }
    return \@rows;
}

1;

__END__

=head1 NAME

Fixture - Reader of the fixture files and the tolerance checks

=head1 SYNOPSIS

    use Fixture qw(read_fixture within);
    my $rows = read_fixture('tests/fixtures/reduce.tsv');

=head1 DESCRIPTION

Reads a fixture file (C<#> lines skipped, the first other line names the columns, tab
fields) and gives the rows as hash refs. The checks follow C<tests/common/mod.rs>.

=head1 FUNCTIONS

=head2 read_fixture

Gives an array ref of hash refs.

=head2 num

Parses a number field (C<nan>, C<inf>, C<-inf>).

=head2 opt

Parses an optional number field (C<-> is undef).

=head2 within

True when C<err E<lt>= bound>, false for NaN.

=head2 eps

The machine epsilon of the f64 file or, with a true argument, of the f32 file.

=head2 same_error_kind

True when an error object is of the class and input name of an error field.

=cut
