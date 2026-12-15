package Fixture;

use strict;
use warnings;
use Carp qw(croak);

our $VERSION = 'v0.1.1';

# Reads a fixture file: '#' lines skipped, the first other line names the columns.
# Gives an array ref of hash refs; '-' is undef; 'nan' and 'inf' parse as numbers.
sub read_rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    my ( @columns, @rows );
    for my $line (@lines) {
        chomp $line;
        next if $line =~ m{\A\#}msx;
        my @f = split /\t/msx, $line, -1;
        if ( !@columns ) { @columns = @f; next }
        croak "$path: bad row '$line'" if @f != @columns;
        my %row;
        @row{@columns} = map { $_ eq q{-} ? undef : $_ } @f;
        push @rows, \%row;
    }
    return \@rows;
}

# A number field: 'nan' and 'inf' parse, other text is numeric.
sub number {
    my ($text) = @_;
    return 9**9**9           if $text =~ m{\A\+?inf(?:inity)?\z}imsx;
    return -9**9**9          if $text =~ m{\A-inf(?:inity)?\z}imsx;
    return 9**9**9 / 9**9**9 if $text =~ m{\Anan\z}imsx;
    return $text + 0;
}

# The fields of a ';' list ('-' or undef is the empty list).
sub fields {
    my ($text) = @_;
    return () if !defined $text || $text eq q{-};
    return split /;/msx, $text, -1;
}

# Checks an error row: 'NoValue' or 'InvalidInput:<name>' against the thrown object.
sub error_ok {
    my ( $want, $err ) = @_;
    return 0 if !ref $err || !$err->isa('Math::RiceMath::Padic::Error');
    if ( $want =~ m{\AInvalidInput:(.*)\z}msx ) {
        return $err->kind eq 'InvalidInput' && $err->name eq $1 ? 1 : 0;
    }
    return $want eq 'NoValue' && $err->kind eq 'NoValue' ? 1 : 0;
}

# Exact check of the result fields against the fields of a row column.
sub fields_ok {
    my ( $got, $want ) = @_;
    my @w = fields($want);
    return 0 if @{$got} != @w;
    for my $i ( 0 .. $#w ) { return 0 if "$got->[$i]" ne $w[$i] }
    return 1;
}

1;

__END__

=head1 NAME

Fixture - the fixture reader of the Perl tests

=head1 SYNOPSIS

    use lib 't/lib';
    use Fixture;
    my $rows = Fixture::read_rows('../tests/fixtures/exact.tsv');

=head1 DESCRIPTION

Reads the fixture files of C<tests/> and holds the checks of
C<tests/common/mod.rs>: equality of text for each result field, and the error
class of an error row.

=head1 FUNCTIONS

=head2 read_rows

Reads a file and gives the rows as hash refs. C<-> is undef.

=head2 number

Parses a number field, also C<nan> and C<inf>.

=head2 fields

Splits a C<;> list.

=head2 error_ok

True when the thrown object is the error class that the row names.

=head2 fields_ok

True when the result fields equal the fields of a column text.

=head1 LICENSE

MIT OR Apache-2.0

=cut
