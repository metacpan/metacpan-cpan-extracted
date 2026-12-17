package Fixture;

use strict;
use warnings;

use Carp    qw(croak);
use FindBin ();

our $VERSION = 'v0.1.2';

# Rows of a file that only exists in a repository checkout; none in a tarball.
sub read_repo_file {
    my ($rel) = @_;
    my $path  = join q{/}, $FindBin::Bin, q{..}, q{..}, $rel;
    return -f $path ? @{ read_file($path) } : ();
}

# Rows of the bundled fixture, or of a data file of the repository checkout.
sub read_data {
    my ($name) = @_;
    return $name eq 'exact.tsv' ? read_bundled($name) : read_repo_file("tests/data/$name");
}

# True inside a repository checkout, where the data files outside perl/ exist.
sub in_checkout {
    return -d join q{/}, $FindBin::Bin, q{..}, q{..}, 'tests', 'data';
}

# The first value in a checkout; the second value in an unpacked tarball.
sub checkout_only {
    my ( $in_checkout, $standalone ) = @_;
    return in_checkout() ? $in_checkout : $standalone;
}

# Rows of a bundled fixture.
sub read_bundled {
    my ($name) = @_;
    return @{ read_file( join q{/}, $FindBin::Bin, 'fixtures', $name ) };
}

sub read_file {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = grep { !m{\A\#}xms } map {s{[\r\n]+\z}{}xmsr} <$fh>;
    close $fh or croak "$path: $!";
    my @columns = split m{\t}xms, shift @lines, -1;
    my @rows;
    for my $line (@lines) {
        my @f = split m{\t}xms, $line, -1;
        @f == @columns or croak "$path: bad row $line";
        my %row;
        @row{@columns} = map { scalar parse_field($_) } @f;
        push @rows, \%row;
    }
    return \@rows;
}

# '-' is none; nan and inf parse as numbers; other fields stay text.
sub parse_field {
    my ($f) = @_;
    return                   if $f eq q{-};
    return 9**9**9           if $f =~ m{\A\+?inf(?:inity)?\z}ixms;
    return -9**9**9          if $f =~ m{\A-inf(?:inity)?\z}ixms;
    return 9**9**9 / 9**9**9 if $f =~ m{\A[-+]?nan\z}ixms;
    return $f;
}

sub crossings {
    my ($f) = @_;
    return [] if !defined $f;
    return [ map { [ split m{,}xms ] } split m{;}xms, $f ];
}

sub braid {
    my ( $f, $k ) = @_;
    my ( $n, $letters ) = split m{:}xms, ( split m{\|}xms, $f )[$k], 2;
    return ( $n, [ grep {length} split m{,}xms, $letters ] );
}

sub exact_ok {
    my ( $got, $want ) = @_;
    my @w = defined $want ? split m{;}xms, $want : ();
    return @{$got} == @w && !grep { $got->[$_] != $w[$_] } 0 .. $#w;
}

sub error_ok {
    my ( $want, $err ) = @_;
    return 0 if !ref $err;
    if ( $want =~ m{\AInvalidInput:(.+)\z}xms ) {
        return $err->kind eq 'InvalidInput' && $err->name eq $1;
    }
    return $err->kind eq 'NoValue';
}

1;

__END__

=head1 NAME

Fixture - reader of the fixture files and the checks of the Rust test helpers

=head1 SYNOPSIS

    my $rows = Fixture::read_file('tests/fixtures/exact.tsv');

=head1 FUNCTIONS

=head2 read_file

Rows of a fixture file as hash references. C<#> lines are skipped, the first other
line names the columns, C<-> is undef.

=head2 parse_field

One field: C<->, C<nan> and C<inf> are parsed.

=head2 crossings

The PD field as an array reference of crossings.

=head2 braid

Strands and letters of braid number C<$k> of the braid field.

=head2 exact_ok

True when a list of integers equals a C<;> separated field.

=head2 error_ok

True when an error object is the error class named in the C<error> column.

=cut
